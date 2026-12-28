//! `tokio-postgres` bound to Lua 5.5 for `hecate.postgresql` (ADR 0037). The contract is in `../README.md`.
//!
//! The Lua thread never blocks: each operation runs on a tokio thread, stores its outcome and writes one byte to the
//! completion socket, which the Lua reactor watches.

mod connect;
mod dial;
mod error;
mod session;
mod value;

use std::collections::VecDeque;
use std::future::{poll_fn, Future};
use std::io::Write;
use std::net::{Ipv4Addr, TcpStream};
use std::panic::AssertUnwindSafe;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use bytes::Bytes;
use futures_util::FutureExt;
use mlua::prelude::*;
use tokio::runtime::Runtime;
use tokio::task::JoinHandle;
use tokio_postgres::config::SslMode;
use tokio_postgres::{AsyncMessage, CancelToken, SimpleQueryMessage};

use connect::{Options, Tls};
use dial::{Address, Guard, Watch};
use error::{clean, Failure};
use session::{lock, Item, ResultData, Rows, Session};
use value::{type_name, Constructors, DecodeError, Value};

/// Events kept while Lua does not read them; the oldest are dropped beyond.
const MAX_EVENTS: usize = 4096;

/// The longest `close` waits for the Terminate message, then for the runtime.
const CLOSE_WAIT: Duration = Duration::from_millis(100);

/// The longest a `CancelRequest` may take to be sent.
const CANCEL_WAIT: Duration = Duration::from_secs(5);

enum Outcome {
    Connected {
        server_version: String,
        backend_pid: Option<i64>,
        secure: bool,
    },
    Set(ResultData),
    Done,
    Count(u64),
    Chunk(Option<Bytes>),
    List(Vec<Result<ResultData, Failure>>),
}

enum Event {
    Notification {
        pid: i32,
        channel: String,
        payload: String,
    },
    Notice(Failure),
    Closed,
}

/// What the Lua thread and the tasks share.
struct Shared {
    session: Mutex<Option<session::Shared>>,
    driver: Mutex<Option<JoinHandle<()>>>,
    outcome: Mutex<Option<Result<Outcome, Failure>>>,
    events: Mutex<VecDeque<Event>>,
    busy: AtomicBool,
    completion: TcpStream,
    event: TcpStream,
}

impl Shared {
    fn complete(&self, outcome: Result<Outcome, Failure>) {
        *lock(&self.outcome) = Some(outcome);
        // A failed write means the Lua side is gone.
        let _ = (&self.completion).write_all(&[1]);
    }

    fn push(&self, event: Event) {
        let mut events = lock(&self.events);
        // One byte per transition from empty, so that the write never blocks.
        if events.is_empty() {
            let _ = (&self.event).write_all(&[1]);
        }
        if events.len() == MAX_EVENTS {
            events.pop_front();
        }
        events.push_back(event);
    }

    /// A message the library did not expect leaves the session unusable.
    fn abandon(&self) {
        if lock(&self.session).take().is_some() {
            if let Some(driver) = lock(&self.driver).as_ref() {
                driver.abort();
            }
        }
    }
}

/// Held by the task that drives the connection: however it ends (lost, aborted, a panic), Lua hears of it.
struct ClosedOnDrop(Arc<Shared>);

impl Drop for ClosedOnDrop {
    fn drop(&mut self) {
        self.0.push(Event::Closed);
    }
}

async fn establish(
    shared: Arc<Shared>,
    options: Options,
    tls: Result<Tls, Failure>,
) -> Result<Outcome, Failure> {
    let tls = tls?;
    let used = tls.used.clone();
    let unreachable = |e: &dyn std::fmt::Display| {
        let message = clean(&format!("error connecting to server: {e}"));
        Failure::new("connect", message).because("unreachable")
    };
    let stream = options.address.dial().await.map_err(|e| unreachable(&e))?;
    let refused = Arc::new(AtomicBool::new(false));
    let watch = match options.config.get_ssl_mode() {
        _ if options.allow_cleartext_auth => Watch::Done,
        SslMode::Disable => Watch::First([0; 9], 0),
        _ => Watch::TlsAnswer { required: false },
    };
    let stream = Guard::new(stream, watch, refused.clone());
    let connector = tls.connector::<Guard>(&options.address.host)?;
    let connected = options.config.connect_raw(stream, connector).await;
    let (client, mut connection) = connected.map_err(|e| {
        if refused.load(Ordering::Relaxed) {
            let message = "the server asks for the password in clear text on a connection that is not encrypted: \
                           use tls, or set allow_cleartext_auth = true";
            return Failure::new("auth", message).because("cleartext_refused");
        }
        let failure = Failure::from(e);
        if failure.kind == "closed" {
            return unreachable(&failure.message);
        }
        failure
    })?;
    let server_version = connection
        .parameter("server_version")
        .unwrap_or_default()
        .to_string();
    let events = ClosedOnDrop(shared.clone());
    let driver = tokio::spawn(async move {
        while let Some(Ok(message)) = poll_fn(|cx| connection.poll_message(cx)).await {
            match message {
                AsyncMessage::Notification(n) => events.0.push(Event::Notification {
                    pid: n.process_id(),
                    channel: n.channel().to_string(),
                    payload: n.payload().to_string(),
                }),
                AsyncMessage::Notice(n) => events.0.push(Event::Notice(Failure::server(&n))),
                _ => {}
            }
        }
    });
    *lock(&shared.driver) = Some(driver);
    // The library keeps the BackendKeyData to itself.
    let backend_pid = client
        .simple_query("SELECT pg_catalog.pg_backend_pid()")
        .await
        .ok()
        .and_then(|messages| {
            messages.iter().find_map(|m| match m {
                SimpleQueryMessage::Row(row) => row.get(0)?.parse().ok(),
                _ => None,
            })
        });
    let session = Session::new(
        client,
        options.statement_cache_size,
        options.statement_cache_bytes,
        options.max_rows,
    );
    *lock(&shared.session) = Some(Arc::new(session));
    Ok(Outcome::Connected {
        server_version,
        backend_pid,
        secure: used.load(Ordering::Relaxed),
    })
}

/// Sends a `CancelRequest` on a connection of its own. Best effort: the server does not say whether it cancelled.
async fn cancel(token: CancelToken, address: Address, tls: Tls) {
    let send = async {
        let Ok(stream) = address.dial().await else {
            return;
        };
        // The request holds the key of the session: after TLS, an answer that refuses it ends the attempt.
        let watch = if tls.used.load(Ordering::Relaxed) {
            Watch::TlsAnswer { required: true }
        } else {
            Watch::Done
        };
        let stream = Guard::new(stream, watch, Arc::default());
        if let Ok(connector) = tls.connector::<Guard>(&address.host) {
            let _ = token.cancel_query_raw(stream, connector).await;
        }
    };
    let _ = tokio::time::timeout(CANCEL_WAIT, send).await;
}

struct Handle {
    runtime: Option<Runtime>,
    shared: Arc<Shared>,
    constructors: Constructors,
    /// What a `CancelRequest` needs to open its own connection.
    server: Option<(Address, Tls)>,
    ports: (u16, u16),
}

impl Handle {
    /// Runs one operation on the runtime; its outcome is announced by one completion byte.
    fn start<F>(
        &self,
        operation: impl FnOnce(session::Shared) -> F + Send + 'static,
    ) -> LuaResult<()>
    where
        F: Future<Output = Result<Outcome, Failure>> + Send + 'static,
    {
        if self.shared.busy.swap(true, Ordering::SeqCst) {
            return Err(LuaError::runtime(
                "postgresql: an operation is already in progress",
            ));
        }
        let session = lock(&self.shared.session).clone();
        let (Some(runtime), Some(session)) = (&self.runtime, session) else {
            self.shared
                .complete(Err(Failure::new("closed", "the connection is closed")));
            return Ok(());
        };
        let shared = self.shared.clone();
        runtime.spawn(async move {
            // A panic still ends in a completion. No task of its own: each hop between tasks delays the answer.
            let outcome = AssertUnwindSafe(operation(session.clone()))
                .catch_unwind()
                .await
                .unwrap_or_else(|_| Err(Failure::new("protocol", "internal error")));
            if let Err(failure) = &outcome {
                if failure.kind == "protocol" && failure.reason.is_none() {
                    shared.abandon();
                } else if failure.kind == "closed" || session.client.is_closed() {
                    lock(&shared.session).take();
                }
            }
            drop(session);
            shared.complete(outcome);
        });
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

    fn result(&self, lua: &Lua, data: ResultData) -> Result<LuaTable, DecodeError> {
        let columns = lua.create_table_with_capacity(data.columns.len(), 0)?;
        let mut names = Vec::with_capacity(data.columns.len());
        for (i, (name, ty)) in data.columns.iter().enumerate() {
            let name = lua.create_string(name)?;
            let column = lua.create_table_with_capacity(0, 2)?;
            column.raw_set("name", &name)?;
            column.raw_set("type", type_name(ty))?;
            columns.raw_set(i + 1, column)?;
            names.push(name);
        }
        let width = names.len();
        let tuple = |values: &mut dyn Iterator<Item = Result<LuaValue, DecodeError>>| {
            let tuple = lua.create_table_with_capacity(width, width)?;
            for (i, value) in values.enumerate() {
                let value = value?;
                tuple.raw_set(&names[i], &value)?;
                tuple.raw_set(i + 1, value)?;
            }
            Ok::<_, DecodeError>(tuple)
        };
        let null = &self.constructors.null;
        let tuples = lua.create_table()?;
        match data.rows {
            Rows::Binary(rows) => {
                for (n, row) in rows.iter().enumerate() {
                    let mut values = data.columns.iter().enumerate().map(|(i, (_, ty))| match row
                        .try_get::<_, Option<Raw>>(i)
                        .map_err(Failure::from)?
                    {
                        Some(raw) => self.constructors.decode(lua, ty, raw.0),
                        None => Ok(null.clone()),
                    });
                    tuples.raw_set(n + 1, tuple(&mut values)?)?;
                }
            }
            Rows::Text(rows) => {
                for (n, row) in rows.iter().enumerate() {
                    let mut values = (0..width).map(|i| {
                        Ok(match row.try_get(i).map_err(Failure::from)? {
                            Some(text) => LuaValue::String(lua.create_string(text)?),
                            None => null.clone(),
                        })
                    });
                    tuples.raw_set(n + 1, tuple(&mut values)?)?;
                }
            }
        }
        let result = lua.create_table_with_capacity(0, 3)?;
        result.raw_set("columns", columns)?;
        result.raw_set("tuples", tuples)?;
        result.raw_set("affected", data.affected)?;
        Ok(result)
    }

    fn value(&self, lua: &Lua, outcome: Outcome) -> Result<LuaValue, DecodeError> {
        Ok(match outcome {
            Outcome::Connected {
                server_version,
                backend_pid,
                secure,
            } => {
                let t = lua.create_table()?;
                t.set("server_version", server_version)?;
                t.set("backend_pid", backend_pid)?;
                t.set("secure", secure)?;
                LuaValue::Table(t)
            }
            Outcome::Set(data) => LuaValue::Table(self.result(lua, data)?),
            Outcome::Done => LuaValue::Boolean(true),
            Outcome::Count(n) => n.into_lua(lua)?,
            Outcome::Chunk(Some(chunk)) => LuaValue::String(lua.create_string(chunk)?),
            Outcome::Chunk(None) => LuaValue::Boolean(false),
            Outcome::List(items) => {
                let list = lua.create_table_with_capacity(items.len(), 0)?;
                for (i, item) in items.into_iter().enumerate() {
                    let entry = lua.create_table_with_capacity(0, 1)?;
                    match item.map(|data| self.result(lua, data)) {
                        Ok(Ok(result)) => entry.set("result", result)?,
                        Ok(Err(DecodeError::Lua(e))) => return Err(e.into()),
                        Ok(Err(DecodeError::Value(f))) | Err(f) => {
                            entry.set("error", f.to_table(lua)?)?
                        }
                    }
                    list.raw_set(i + 1, entry)?;
                }
                LuaValue::Table(list)
            }
        })
    }

    fn close(&mut self) {
        let Some(runtime) = self.runtime.take() else {
            return;
        };
        let running =
            self.shared.busy.load(Ordering::SeqCst) && lock(&self.shared.outcome).is_none();
        let session = lock(&self.shared.session).take();
        let driver = lock(&self.shared.driver).take();
        if running {
            // Nothing is waited for: the connection is dropped, and the statement cancelled from a thread of its own,
            // which outlives this call (the module is never unloaded, OQ-163).
            if let Some(driver) = driver {
                driver.abort();
            }
            match (session, self.server.take()) {
                (Some(session), Some((address, tls))) => {
                    let token = session.client.cancel_token();
                    std::thread::spawn(move || {
                        runtime.block_on(cancel(token, address, tls));
                        runtime.shutdown_background();
                    });
                }
                _ => runtime.shutdown_background(),
            }
            return;
        }
        // Dropping the client makes the connection send Terminate and end.
        drop(session);
        if let Some(driver) = driver {
            let _ = runtime.block_on(async { tokio::time::timeout(CLOSE_WAIT, driver).await });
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

/// The bytes of a value of any type.
struct Raw<'a>(&'a [u8]);

impl<'a> tokio_postgres::types::FromSql<'a> for Raw<'a> {
    fn from_sql(
        _: &tokio_postgres::types::Type,
        raw: &'a [u8],
    ) -> Result<Self, Box<dyn std::error::Error + Sync + Send>> {
        Ok(Raw(raw))
    }

    fn accepts(_: &tokio_postgres::types::Type) -> bool {
        true
    }
}

impl LuaUserData for Handle {
    fn add_methods<M: LuaUserDataMethods<Self>>(methods: &mut M) {
        methods.add_method(
            "query",
            |_, this, (sql, params, count): (String, Option<LuaTable>, usize)| {
                let params = this.values(params, count);
                this.start(|s| async move { Ok(Outcome::Set(s.query(&sql, &params?).await?)) })
            },
        );
        methods.add_method("prepare", |_, this, sql: String| {
            this.start(|s| async move { s.prepare(&sql).await.map(Outcome::Count) })
        });
        methods.add_method("batch", |_, this, sql: String| {
            this.start(|s| async move { Ok(Outcome::Set(s.batch(&sql).await?)) })
        });
        methods.add_method("copy_in_start", |_, this, sql: String| {
            this.start(|s| async move { s.copy_in_start(&sql).await.map(|()| Outcome::Done) })
        });
        methods.add_method("copy_in_send", |_, this, chunk: LuaString| {
            let chunk = Bytes::copy_from_slice(&chunk.as_bytes());
            this.start(|s| async move { s.copy_in_send(chunk).await.map(|()| Outcome::Done) })
        });
        methods.add_method("copy_in_finish", |_, this, ()| {
            this.start(|s| async move { s.copy_in_finish().await.map(Outcome::Count) })
        });
        methods.add_method("copy_in_abort", |_, this, ()| {
            this.start(|s| async move { s.copy_in_abort().map(|()| Outcome::Done) })
        });
        methods.add_method("copy_out_start", |_, this, sql: String| {
            this.start(|s| async move { s.copy_out_start(&sql).await.map(|()| Outcome::Done) })
        });
        methods.add_method("copy_out_read", |_, this, ()| {
            this.start(|s| async move { s.copy_out_read().await.map(Outcome::Chunk) })
        });
        methods.add_method("pipeline", |_, this, list: LuaTable| {
            let mut items: Vec<Item> = Vec::new();
            for item in list.sequence_values::<LuaTable>() {
                let item = item?;
                let sql: String = item.get("sql")?;
                let values = this.values(item.get("params")?, item.get("count")?);
                items.push(values.map(|values| (sql, values)));
            }
            this.start(|s| async move { Ok(Outcome::List(s.pipeline(items).await)) })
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
        methods.add_method("ports", |_, this, ()| Ok(this.ports));
        methods.add_method("events", |lua, this, ()| {
            let events = std::mem::take(&mut *lock(&this.shared.events));
            let list = lua.create_table_with_capacity(events.len(), 0)?;
            for event in events {
                let t = match event {
                    Event::Notification {
                        pid,
                        channel,
                        payload,
                    } => {
                        let t = lua.create_table()?;
                        t.set("kind", "notification")?;
                        t.set("pid", pid)?;
                        t.set("channel", channel)?;
                        t.set("payload", payload)?;
                        t
                    }
                    Event::Notice(notice) => {
                        let t = notice.to_table(lua)?;
                        t.set("kind", "notice")?;
                        t.set("reason", LuaValue::Nil)?;
                        t
                    }
                    Event::Closed => lua.create_table_from([("kind", "closed")])?,
                };
                list.push(t)?;
            }
            Ok(list)
        });
        methods.add_method("cancel", |_, this, ()| {
            let session = lock(&this.shared.session).clone();
            let (Some(runtime), Some(session), Some((address, tls))) =
                (&this.runtime, session, &this.server)
            else {
                return Ok(false);
            };
            let token: CancelToken = session.client.cancel_token();
            let (address, tls) = (address.clone(), tls.clone());
            runtime.spawn(cancel(token, address, tls));
            Ok(true)
        });
        methods.add_method_mut("close", |_, this, ()| {
            this.close();
            Ok(())
        });
    }
}

fn open(_: &Lua, (config, port, constructors): (LuaTable, u16, LuaTable)) -> LuaResult<Handle> {
    let mut options = connect::parse(&config)?;
    let tls = std::mem::replace(&mut options.tls, Err(Failure::new("tls", "")));
    let constructors = Constructors::new(&constructors)?;
    let socket = || -> LuaResult<(TcpStream, u16)> {
        let what = |e| LuaError::runtime(clean(&format!("postgresql: cannot wake Lua: {e}")));
        let stream = TcpStream::connect((Ipv4Addr::LOCALHOST, port)).map_err(what)?;
        stream.set_nodelay(true).map_err(what)?;
        let local = stream.local_addr().map_err(what)?.port();
        Ok((stream, local))
    };
    let (completion, completion_port) = socket()?;
    let (event, event_port) = socket()?;
    let runtime = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(1)
        .enable_all()
        .build()
        .map_err(LuaError::external)?;
    let shared = Arc::new(Shared {
        session: Mutex::default(),
        driver: Mutex::default(),
        outcome: Mutex::default(),
        events: Mutex::default(),
        busy: AtomicBool::new(true),
        completion,
        event,
    });
    let server = tls
        .as_ref()
        .ok()
        .map(|tls| (options.address.clone(), tls.clone()));
    let task = shared.clone();
    runtime.spawn(async move {
        let outcome = tokio::spawn(establish(task.clone(), options, tls))
            .await
            .unwrap_or_else(|_| Err(Failure::new("protocol", "internal error")));
        task.complete(outcome);
    });
    Ok(Handle {
        runtime: Some(runtime),
        shared,
        constructors,
        server,
        ports: (completion_port, event_port),
    })
}

#[mlua::lua_module(name = "hecate_postgresql_native")]
fn module(lua: &Lua) -> LuaResult<LuaTable> {
    let module = lua.create_table()?;
    module.set("open", lua.create_function(open)?)?;
    Ok(module)
}
