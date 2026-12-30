//! `rusqlite` (bundled SQLite) bound to Lua 5.5 for `hecate.sqlite` (ADR 0037, OQ-182). The contract is in `../README.md`.
//!
//! One worker thread per connection owns the `rusqlite` connection; the Lua thread never blocks. Each operation is sent to
//! the worker through a channel, its outcome is stored and one byte is written to the completion socket, which the Lua
//! reactor watches. Lua state is touched on the Lua thread only: the worker produces owned values.

mod connect;
mod error;
mod value;

use std::io::Write;
use std::net::{Ipv4Addr, TcpStream};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use mlua::prelude::*;
use rusqlite::{Connection, InterruptHandle, Statement};

use connect::Options;
use error::{clean, Failure};
use value::{Constructors, ResultData, Value};

/// What the worker reports.
enum Outcome {
    Connected { version: &'static str },
    Set(ResultData),
    Count(usize),
}

enum Request {
    Query { sql: String, params: Vec<Value> },
    Prepare(String),
    Reset,
}

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

/// What the Lua thread and the worker share.
struct Shared {
    outcome: Mutex<Option<Result<Outcome, Failure>>>,
    busy: AtomicBool,
    interrupt: Mutex<Option<InterruptHandle>>,
    /// Set before the interruption: ends a wait for a lock, which `sqlite3_interrupt` does not.
    cancelled: Arc<AtomicBool>,
    completion: TcpStream,
}

impl Shared {
    /// Stores the outcome and announces it; false when the Lua side is gone.
    fn complete(&self, outcome: Result<Outcome, Failure>) -> bool {
        *lock(&self.outcome) = Some(outcome);
        (&self.completion).write_all(&[1]).is_ok()
    }

    /// Stops the statement that is running, if any (`sqlite3_interrupt`, <https://sqlite.org/c3ref/interrupt.html>): it
    /// fails with `SQLITE_INTERRUPT`, and a transaction it was part of is rolled back by SQLite.
    fn interrupt(&self) -> bool {
        self.cancelled.store(true, Ordering::SeqCst);
        match lock(&self.interrupt).as_ref() {
            Some(handle) => {
                handle.interrupt();
                true
            }
            None => false,
        }
    }
}

/// Whether a statement may insert rows: it starts with `INSERT` or `REPLACE`, or is a `WITH` statement that holds one of
/// the two words (comments are skipped; a word inside a literal gives a false positive, whose cost is a stale id).
fn inserts(sql: &str) -> bool {
    let mut rest = sql;
    loop {
        rest = rest.trim_start();
        if let Some(line) = rest.strip_prefix("--") {
            rest = line.split_once('\n').map_or("", |(_, after)| after);
        } else if let Some(block) = rest.strip_prefix("/*") {
            rest = block.split_once("*/").map_or("", |(_, after)| after);
        } else {
            break;
        }
    }
    let word = |text: &str| {
        text.split(|c: char| !c.is_ascii_alphabetic())
            .any(|w| w.eq_ignore_ascii_case("insert") || w.eq_ignore_ascii_case("replace"))
    };
    let first = rest
        .split(|c: char| !c.is_ascii_alphabetic())
        .next()
        .unwrap_or("");
    word(first) || (first.eq_ignore_ascii_case("with") && word(rest))
}

fn run(
    connection: &Connection,
    sql: &str,
    statement: &mut Statement,
    params: &[Value],
    max_rows: Option<usize>,
) -> Result<ResultData, Failure> {
    if params.len() != statement.parameter_count() {
        return Err(rusqlite::Error::InvalidParameterCount(
            params.len(),
            statement.parameter_count(),
        )
        .into());
    }
    for (i, value) in params.iter().enumerate() {
        statement.raw_bind_parameter(i + 1, value.as_ref())?;
    }
    let width = statement.column_count();
    let mut data = ResultData {
        columns: statement.column_names().map(str::to_string).collect(),
        ..ResultData::default()
    };
    let changes = connection.total_changes();
    let mut rows = statement.raw_query();
    let mut count = 0usize;
    while let Some(row) = rows.next()? {
        if max_rows.is_some_and(|limit| count >= limit) {
            return Err(
                Failure::new("limit", "the result has more rows than max_rows").because("max_rows"),
            );
        }
        count += 1;
        data.cells.reserve(width);
        for i in 0..width {
            data.push(row.get_ref(i)?);
        }
    }
    drop(rows);
    // Counted by the connection: the count of the last statement is stale after a statement that changes no row.
    if connection.total_changes() != changes {
        data.affected = connection.changes();
        // The rowid of the last insertion is stale after an UPDATE or a DELETE.
        if inserts(sql) {
            data.last_insert_id = Some(connection.last_insert_rowid());
        }
    }
    Ok(data)
}

fn serve(connection: &Connection, options: &Options, request: Request) -> Result<Outcome, Failure> {
    let cached = options.statement_cache_size > 0;
    match request {
        Request::Query { sql, params } => {
            let data = if cached {
                let mut statement = connection.prepare_cached(&sql)?;
                run(connection, &sql, &mut statement, &params, options.max_rows)?
            } else {
                let mut statement = connection.prepare(&sql)?;
                run(connection, &sql, &mut statement, &params, options.max_rows)?
            };
            Ok(Outcome::Set(data))
        }
        Request::Prepare(sql) => Ok(Outcome::Count(if cached {
            connection.prepare_cached(&sql)?.parameter_count()
        } else {
            connection.prepare(&sql)?.parameter_count()
        })),
        Request::Reset => {
            if !connection.is_autocommit() {
                connection.execute_batch("ROLLBACK")?;
            }
            Ok(Outcome::Count(0))
        }
    }
}

/// The body of the worker thread: opens the database, then serves requests until the handle is dropped.
fn work(options: &Options, requests: &Receiver<Request>, shared: &Shared) {
    let opened = catch_unwind(AssertUnwindSafe(|| options.open(shared.cancelled.clone())));
    let connection = match opened {
        Ok(Ok(connection)) => connection,
        Ok(Err(failure)) => {
            shared.complete(Err(failure));
            return;
        }
        Err(_) => {
            shared.complete(Err(Failure::new("connect", "internal error")));
            return;
        }
    };
    *lock(&shared.interrupt) = Some(connection.get_interrupt_handle());
    let version = Ok(Outcome::Connected {
        version: rusqlite::version(),
    });
    if !shared.complete(version) {
        return;
    }
    while let Ok(request) = requests.recv() {
        shared.cancelled.store(false, Ordering::SeqCst);
        // A panic still ends in a completion, and ends the connection.
        let served = catch_unwind(AssertUnwindSafe(|| serve(&connection, options, request)));
        let (outcome, alive) = match served {
            Ok(outcome) => (outcome, true),
            Err(_) => (Err(Failure::new("closed", "internal error")), false),
        };
        if !shared.complete(outcome) || !alive {
            break;
        }
    }
    lock(&shared.interrupt).take();
}

struct Handle {
    requests: Option<Sender<Request>>,
    shared: Arc<Shared>,
    constructors: Constructors,
    port: u16,
}

impl Handle {
    /// Sends one operation to the worker; its outcome is announced by one completion byte.
    fn start(&self, request: Result<Request, Failure>) -> LuaResult<()> {
        if self.shared.busy.swap(true, Ordering::SeqCst) {
            return Err(LuaError::runtime(
                "sqlite: an operation is already in progress",
            ));
        }
        let sent = match (request, &self.requests) {
            (Err(failure), _) => Err(failure),
            (Ok(request), Some(requests)) => requests
                .send(request)
                .map_err(|_| Failure::new("closed", "the connection is closed")),
            (Ok(_), None) => Err(Failure::new("closed", "the connection is closed")),
        };
        if let Err(failure) = sent {
            self.shared.complete(Err(failure));
        }
        Ok(())
    }

    fn values(&self, params: Option<LuaTable>, count: usize) -> Result<Vec<Value>, Failure> {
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

    fn value(&self, lua: &Lua, outcome: Outcome) -> LuaResult<LuaValue> {
        Ok(match outcome {
            Outcome::Connected { version } => {
                let t = lua.create_table()?;
                t.set("version", version)?;
                LuaValue::Table(t)
            }
            Outcome::Set(data) => {
                let (columns, tuples) = self.constructors.result(lua, &data)?;
                let t = lua.create_table_with_capacity(0, 4)?;
                t.raw_set("columns", columns)?;
                t.raw_set("tuples", tuples)?;
                t.raw_set("affected", data.affected)?;
                if let Some(id) = data.last_insert_id.filter(|_| data.affected > 0) {
                    t.raw_set("last_insert_id", id)?;
                }
                LuaValue::Table(t)
            }
            Outcome::Count(n) => LuaValue::Integer(i64::try_from(n).unwrap_or(i64::MAX)),
        })
    }

    /// Never blocks: a statement that is running is interrupted, and the worker ends when it has answered.
    fn close(&mut self) {
        if self.requests.take().is_some() && self.shared.busy.load(Ordering::SeqCst) {
            self.shared.interrupt();
        }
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
                let request = this
                    .values(params, count)
                    .map(|params| Request::Query { sql, params });
                this.start(request)
            },
        );
        methods.add_method("prepare", |_, this, sql: String| {
            this.start(Ok(Request::Prepare(sql)))
        });
        methods.add_method("reset", |_, this, ()| this.start(Ok(Request::Reset)));
        methods.add_method("take", |lua, this, ()| {
            let Some(outcome) = lock(&this.shared.outcome).take() else {
                let failure = Failure::new("argument", "there is no result to take");
                return Ok((LuaValue::Nil, Some(failure.to_table(lua)?)));
            };
            this.shared.busy.store(false, Ordering::SeqCst);
            match outcome {
                Ok(outcome) => Ok((this.value(lua, outcome)?, None)),
                Err(failure) => Ok((LuaValue::Nil, Some(failure.to_table(lua)?))),
            }
        });
        methods.add_method("port", |_, this, ()| Ok(this.port));
        methods.add_method("cancel", |_, this, ()| {
            Ok(this.shared.busy.load(Ordering::SeqCst) && this.shared.interrupt())
        });
        methods.add_method_mut("close", |_, this, ()| {
            this.close();
            Ok(())
        });
    }
}

fn open(_: &Lua, (config, port, constructors): (LuaTable, u16, LuaTable)) -> LuaResult<Handle> {
    let options = Options::parse(&config)?;
    let constructors = Constructors::new(&constructors)?;
    let what = |e| LuaError::runtime(clean(&format!("sqlite: cannot wake Lua: {e}")));
    let completion = TcpStream::connect((Ipv4Addr::LOCALHOST, port)).map_err(what)?;
    completion.set_nodelay(true).map_err(what)?;
    let port = completion.local_addr().map_err(what)?.port();
    let shared = Arc::new(Shared {
        outcome: Mutex::default(),
        busy: AtomicBool::new(true),
        interrupt: Mutex::default(),
        cancelled: Arc::new(AtomicBool::new(false)),
        completion,
    });
    let (sender, receiver) = channel();
    let worker = shared.clone();
    std::thread::Builder::new()
        .name("hecate-sqlite".to_string())
        .spawn(move || work(&options, &receiver, &worker))
        .map_err(LuaError::external)?;
    Ok(Handle {
        requests: Some(sender),
        shared,
        constructors,
        port,
    })
}

#[mlua::lua_module(name = "hecate_sqlite_native")]
fn module(lua: &Lua) -> LuaResult<LuaTable> {
    let module = lua.create_table()?;
    module.set("open", lua.create_function(open)?)?;
    module.set(
        "compile_options",
        lua.create_function(|_, ()| {
            let connection = Connection::open_in_memory().map_err(LuaError::external)?;
            let mut statement = connection
                .prepare("PRAGMA compile_options")
                .map_err(LuaError::external)?;
            let options = statement
                .query_map([], |row| row.get::<_, String>(0))
                .map_err(LuaError::external)?
                .collect::<Result<Vec<_>, _>>()
                .map_err(LuaError::external)?;
            Ok(options)
        })?,
    )?;
    module.set(
        "version",
        lua.create_function(|_, ()| Ok(rusqlite::version()))?,
    )?;
    Ok(module)
}
