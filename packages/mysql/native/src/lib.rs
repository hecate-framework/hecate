//! `sqlx` (MySQL) bound to Lua 5.5 for `hecate.mysql` (ADR 0037). The contract is in `../README.md`.
//!
//! The Lua thread never blocks: each operation runs on a tokio thread, stores its outcome and writes one byte to the
//! completion socket, which the Lua reactor watches.

mod connect;
mod error;
mod session;
mod value;

use std::future::Future;
use std::io::Write;
use std::net::{Ipv4Addr, TcpStream};
use std::panic::AssertUnwindSafe;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::time::Duration;

use futures_util::FutureExt;
use mlua::prelude::*;
use sqlx::mysql::{MySqlConnectOptions, MySqlConnection};
use sqlx::{AssertSqlSafe, Connection};
use tokio::runtime::Runtime;
use tokio::task::JoinHandle;

use error::{clean, Failure};
use session::{ResultData, Session};
use value::{Constructors, DecodeError, Value};

/// The longest `close` waits for the goodbye to the server, then for the runtime.
const CLOSE_WAIT: Duration = Duration::from_millis(100);

/// The longest a `KILL QUERY` may take.
const CANCEL_WAIT: Duration = Duration::from_secs(5);

enum Outcome {
    Connected {
        server_version: String,
        connection_id: u64,
        secure: bool,
    },
    Set(ResultData),
    Count(u64),
}

type Shareable = Arc<tokio::sync::Mutex<Session>>;

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

/// What the Lua thread and the tasks share.
struct Shared {
    session: Mutex<Option<Shareable>>,
    /// The identifier the server gave the session, 0 before login.
    id: Mutex<u64>,
    running: Mutex<Option<JoinHandle<()>>>,
    outcome: Mutex<Option<Result<Outcome, Failure>>>,
    busy: AtomicBool,
    completion: TcpStream,
}

impl Shared {
    fn complete(&self, outcome: Result<Outcome, Failure>) {
        *lock(&self.outcome) = Some(outcome);
        // A failed write means the Lua side is gone.
        let _ = (&self.completion).write_all(&[1]);
    }
}

/// Stops the statement of session `id`, from a session of its own. Best effort: the server does not say what it did.
async fn kill(options: MySqlConnectOptions, id: u64) {
    let send = async {
        if let Ok(mut connection) = MySqlConnection::connect_with(&options).await {
            let _ = sqlx::raw_sql(AssertSqlSafe(format!("KILL QUERY {id}")))
                .execute(&mut connection)
                .await;
            let _ = connection.close().await;
        }
    };
    let _ = tokio::time::timeout(CANCEL_WAIT, send).await;
}

struct Handle {
    runtime: Option<Runtime>,
    shared: Arc<Shared>,
    constructors: Constructors,
    options: MySqlConnectOptions,
    port: u16,
}

impl Handle {
    /// Runs one operation on the runtime; its outcome is announced by one completion byte.
    fn start<F>(&self, operation: impl FnOnce(Shareable) -> F) -> LuaResult<()>
    where
        F: Future<Output = Result<Outcome, Failure>> + Send + 'static,
    {
        if self.shared.busy.swap(true, Ordering::SeqCst) {
            return Err(LuaError::runtime(
                "mysql: an operation is already in progress",
            ));
        }
        let session = lock(&self.shared.session).clone();
        let (Some(runtime), Some(session)) = (&self.runtime, session) else {
            self.shared
                .complete(Err(Failure::new("closed", "the connection is closed")));
            return Ok(());
        };
        let shared = self.shared.clone();
        let operation = operation(session);
        let task = runtime.spawn(async move {
            // A panic still ends in a completion.
            let outcome = AssertUnwindSafe(operation)
                .catch_unwind()
                .await
                .unwrap_or_else(|_| Err(Failure::new("protocol", "internal error")));
            if let Err(failure) = &outcome {
                if failure.kind == "protocol" || failure.kind == "closed" {
                    lock(&shared.session).take();
                }
            }
            shared.complete(outcome);
        });
        *lock(&self.shared.running) = Some(task);
        Ok(())
    }

    fn values(&self, params: Option<LuaTable>, count: usize) -> Result<Vec<Value>, Failure> {
        if count > usize::from(u16::MAX) {
            return Err(Failure::new("argument", "too many parameters"));
        }
        (1..=count)
            .map(|i| {
                let value = match &params {
                    Some(table) => table
                        .raw_get(i)
                        .map_err(|_| Failure::new("argument", "parameters"))?,
                    None => LuaValue::Nil,
                };
                Value::from_lua(value, &self.constructors.null)
            })
            .collect()
    }

    fn value(&self, lua: &Lua, outcome: Outcome) -> Result<LuaValue, DecodeError> {
        Ok(match outcome {
            Outcome::Connected {
                server_version,
                connection_id,
                secure,
            } => {
                let t = lua.create_table()?;
                t.set("server_version", server_version)?;
                t.set("connection_id", connection_id)?;
                t.set("secure", secure)?;
                LuaValue::Table(t)
            }
            Outcome::Set(data) => {
                let (columns, tuples) =
                    self.constructors
                        .result(lua, &data.columns, &data.rows, data.binary)?;
                let t = lua.create_table_with_capacity(0, 4)?;
                t.raw_set("columns", columns)?;
                t.raw_set("tuples", tuples)?;
                t.raw_set("affected", data.affected)?;
                if data.last_insert_id != 0 {
                    t.raw_set("last_insert_id", data.last_insert_id)?;
                }
                LuaValue::Table(t)
            }
            Outcome::Count(n) => n.into_lua(lua)?,
        })
    }

    fn close(&mut self) {
        let Some(runtime) = self.runtime.take() else {
            return;
        };
        let running =
            self.shared.busy.load(Ordering::SeqCst) && lock(&self.shared.outcome).is_none();
        let session = lock(&self.shared.session).take();
        let task = lock(&self.shared.running).take();
        if running && *lock(&self.shared.id) == 0 {
            // Still logging in: there is no statement to stop, the attempt is dropped.
            if let Some(task) = task {
                task.abort();
            }
            runtime.shutdown_background();
            return;
        }
        if running {
            // Nothing is waited for: the task is dropped, and the statement stopped from a thread of its own, which
            // outlives this call (the module is never unloaded, OQ-163).
            if let Some(task) = task {
                task.abort();
            }
            let (options, id) = (self.options.clone(), *lock(&self.shared.id));
            std::thread::spawn(move || {
                runtime.block_on(kill(options, id));
                runtime.shutdown_background();
            });
            return;
        }
        if let Some(session) = session.and_then(Arc::into_inner) {
            let goodbye = session.into_inner().connection.close();
            let _ = runtime.block_on(async { tokio::time::timeout(CLOSE_WAIT, goodbye).await });
        }
        // Not `shutdown_background`: waiting a little lets the threads end before the process can exit or unload them.
        runtime.shutdown_timeout(CLOSE_WAIT);
    }
}

impl Drop for Handle {
    fn drop(&mut self) {
        self.close();
    }
}

impl LuaUserData for Handle {
    fn add_methods<M: LuaUserDataMethods<Self>>(methods: &mut M) {
        methods.add_method(
            "query",
            |_, this, (sql, params, count): (String, Option<LuaTable>, usize)| {
                let params = this.values(params, count);
                this.start(|s| async move {
                    let params = params?;
                    s.lock().await.query(&sql, &params).await.map(Outcome::Set)
                })
            },
        );
        methods.add_method("batch", |_, this, sql: String| {
            this.start(|s| async move { s.lock().await.batch(&sql).await.map(Outcome::Set) })
        });
        methods.add_method("prepare", |_, this, sql: String| {
            this.start(|s| async move { s.lock().await.prepare(&sql).await.map(Outcome::Count) })
        });
        methods.add_method("take", |lua, this, ()| {
            let Some(outcome) = lock(&this.shared.outcome).take() else {
                let failure = Failure::new("argument", "there is no result to take");
                return Ok((LuaValue::Nil, Some(failure.to_table(lua)?)));
            };
            this.shared.busy.store(false, Ordering::SeqCst);
            match outcome.map(|outcome| this.value(lua, outcome)) {
                Ok(Ok(value)) => Ok((value, None)),
                Ok(Err(DecodeError::Lua(e))) => Err(e),
                Ok(Err(DecodeError::Value(f))) | Err(f) => {
                    Ok((LuaValue::Nil, Some(f.to_table(lua)?)))
                }
            }
        });
        methods.add_method("port", |_, this, ()| Ok(this.port));
        methods.add_method("cancel", |_, this, ()| {
            let id = *lock(&this.shared.id);
            let Some(runtime) = this.runtime.as_ref().filter(|_| id != 0) else {
                return Ok(false);
            };
            runtime.spawn(kill(this.options.clone(), id));
            Ok(true)
        });
        methods.add_method_mut("close", |_, this, ()| {
            this.close();
            Ok(())
        });
    }
}

fn open(_: &Lua, (config, port, constructors): (LuaTable, u16, LuaTable)) -> LuaResult<Handle> {
    let options = connect::parse(&config)?;
    let constructors = Constructors::new(&constructors)?;
    let what = |e| LuaError::runtime(clean(&format!("mysql: cannot wake Lua: {e}")));
    let completion = TcpStream::connect((Ipv4Addr::LOCALHOST, port)).map_err(what)?;
    completion.set_nodelay(true).map_err(what)?;
    let port = completion.local_addr().map_err(what)?.port();
    let runtime = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(1)
        .enable_all()
        .build()
        .map_err(LuaError::external)?;
    let shared = Arc::new(Shared {
        session: Mutex::default(),
        id: Mutex::default(),
        running: Mutex::default(),
        outcome: Mutex::default(),
        busy: AtomicBool::new(true),
        completion,
    });
    let task = shared.clone();
    let connect = options.connect.clone();
    let login = runtime.spawn(async move {
        let max_rows = options.max_rows;
        let opened = AssertUnwindSafe(session::open(&options.connect, max_rows))
            .catch_unwind()
            .await
            .unwrap_or_else(|_| Err(Failure::new("protocol", "internal error")));
        let outcome = match opened {
            Ok((session, connection_id, server_version, secure)) => {
                *lock(&task.id) = connection_id;
                *lock(&task.session) = Some(Arc::new(tokio::sync::Mutex::new(session)));
                Ok(Outcome::Connected {
                    server_version,
                    connection_id,
                    secure,
                })
            }
            // Before the session exists, a transport failure means the server was not reached.
            Err(failure) if failure.kind == "closed" => {
                Err(Failure::new("connect", failure.message).because("unreachable"))
            }
            Err(failure) => Err(failure),
        };
        task.complete(outcome);
    });
    *lock(&shared.running) = Some(login);
    Ok(Handle {
        runtime: Some(runtime),
        shared,
        constructors,
        options: connect,
        port,
    })
}

#[mlua::lua_module(name = "hecate_mysql_native")]
fn module(lua: &Lua) -> LuaResult<LuaTable> {
    let module = lua.create_table()?;
    module.set("open", lua.create_function(open)?)?;
    Ok(module)
}
