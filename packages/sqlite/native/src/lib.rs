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
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::time::Duration;

use mlua::prelude::*;
use rusqlite::{Connection, InterruptHandle, Statement};

use connect::{Gate, Options};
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
    /// The database. The worker locks it for each request; the Lua thread only `try_lock`s it, for a short read (see
    /// `Handle::inline`). `None` once the worker has ended.
    connection: Mutex<Option<Connection>>,
    gate: Arc<Gate>,
    /// Statements run on the Lua thread, and requests sent to the worker (what `stats` reports).
    inline: AtomicU64,
    worker: AtomicU64,
    /// Statements that started on the Lua thread and were run again by the worker (budget spent, lock found).
    retried: AtomicU64,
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

/// Whether a statement may insert rows: it starts with `INSERT` or `REPLACE`, or is a `WITH` statement that holds the
/// word `insert`, or `replace into` (the function `replace()` and `UPDATE OR REPLACE` insert nothing). Comments are
/// skipped; those words inside a literal give a false positive, whose cost is a stale id.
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
    let mut words = rest
        .split(|c: char| !c.is_ascii_alphabetic())
        .filter(|word| !word.is_empty())
        .peekable();
    let Some(first) = words.next() else {
        return false;
    };
    if first.eq_ignore_ascii_case("insert") || first.eq_ignore_ascii_case("replace") {
        return true;
    }
    if !first.eq_ignore_ascii_case("with") {
        return false;
    }
    while let Some(word) = words.next() {
        if word.eq_ignore_ascii_case("insert")
            || (word.eq_ignore_ascii_case("replace")
                && words
                    .peek()
                    .is_some_and(|next| next.eq_ignore_ascii_case("into")))
        {
            return true;
        }
    }
    false
}

/// A `$n` placeholder is, for SQLite, a named parameter numbered by first appearance
/// (<https://sqlite.org/lang_expr.html#varparam>): in another order than `$1`, `$2`, ... the values would be bound to the
/// wrong places without an error.
fn numbered_in_order(statement: &Statement) -> Result<(), Failure> {
    for index in 1..=statement.parameter_count() {
        let number = statement
            .parameter_name(index)
            .and_then(|name| name.strip_prefix('$'))
            .and_then(|digits| digits.parse::<usize>().ok());
        if number.is_some_and(|number| number != index) {
            return Err(Failure::new(
                "argument",
                "the $n parameters must first appear in the order $1, $2, ...; use ? or :name",
            ));
        }
    }
    Ok(())
}

fn run(
    connection: &Connection,
    sql: &str,
    statement: &mut Statement,
    params: &[Value],
    max_rows: Option<usize>,
    gate: Option<&Gate>,
) -> Result<ResultData, Failure> {
    if params.len() != statement.parameter_count() {
        return Err(rusqlite::Error::InvalidParameterCount(
            params.len(),
            statement.parameter_count(),
        )
        .into());
    }
    numbered_in_order(statement)?;
    for (i, value) in params.iter().enumerate() {
        statement.raw_bind_parameter(i + 1, value.as_ref())?;
    }
    let width = statement.column_count();
    let mut data = ResultData {
        columns: statement
            .columns()
            .map(|column| {
                (
                    column.name().to_string(),
                    column.decl_type().map(str::to_string),
                )
            })
            .collect(),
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
        if let Some(gate) = gate {
            // A result of more than a few rows is not a short read: the worker builds it.
            let spent = count > INLINE_ROWS
                || data.bytes.len() > INLINE_BYTES
                || (count.is_multiple_of(32) && gate.expired());
            if spent {
                return Err(Failure::new("budget", "the bound of a short read is spent"));
            }
        }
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
                run(
                    connection,
                    &sql,
                    &mut statement,
                    &params,
                    options.max_rows,
                    None,
                )?
            } else {
                let mut statement = connection.prepare(&sql)?;
                run(
                    connection,
                    &sql,
                    &mut statement,
                    &params,
                    options.max_rows,
                    None,
                )?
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
    let opened = catch_unwind(AssertUnwindSafe(|| {
        options.open(shared.cancelled.clone(), shared.gate.clone())
    }));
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
    *lock(&shared.connection) = Some(connection);
    let version = Ok(Outcome::Connected {
        version: rusqlite::version(),
    });
    if !shared.complete(version) {
        return;
    }
    while let Ok(request) = requests.recv() {
        // A panic still ends in a completion, and ends the connection.
        let served = catch_unwind(AssertUnwindSafe(|| {
            match lock(&shared.connection).as_ref() {
                Some(connection) => serve(connection, options, request),
                None => Err(Failure::new("closed", "the connection is closed")),
            }
        }));
        let (outcome, alive) = match served {
            Ok(outcome) => (outcome, true),
            Err(_) => (Err(Failure::new("closed", "internal error")), false),
        };
        if !shared.complete(outcome) || !alive {
            break;
        }
    }
    lock(&shared.interrupt).take();
    // The database closes here, whichever way the loop ended.
    lock(&shared.connection).take();
}

/// The most rows, and bytes of text, a short read may return on the Lua thread: building more would hold the reactor (and
/// its memory) for nothing, and is the worker's job.
const INLINE_ROWS: usize = 256;
const INLINE_BYTES: usize = 64 * 1024;

/// The longest a statement run on the Lua thread may take, the progress handler and the row loop being the judges. The
/// reactor is held for about this time at most (`hecate.sqlite` documents the measured worst case).
const BUDGET: Duration = Duration::from_micros(250);

/// Whether the text of a statement may be run on the Lua thread: a `SELECT`, `VALUES` or `WITH` statement (the first
/// word, after comments and parentheses), with no `PRAGMA` in it. Which statements only read is decided again by
/// SQLite, with `sqlite3_stmt_readonly`, which is true for `BEGIN`, `SAVEPOINT`, `ATTACH` and the like as well.
fn reads(sql: &str) -> bool {
    let mut rest = sql;
    loop {
        rest = rest.trim_start_matches(|c: char| c.is_whitespace() || c == '(');
        if let Some(line) = rest.strip_prefix("--") {
            rest = line.split_once('\n').map_or("", |(_, after)| after);
        } else if let Some(block) = rest.strip_prefix("/*") {
            rest = block.split_once("*/").map_or("", |(_, after)| after);
        } else {
            break;
        }
    }
    let first = rest
        .split(|c: char| !c.is_ascii_alphabetic())
        .next()
        .unwrap_or("");
    ["select", "values", "with"]
        .iter()
        .any(|word| first.eq_ignore_ascii_case(word))
        && !sql
            .as_bytes()
            .windows(6)
            .any(|window| window.eq_ignore_ascii_case(b"pragma"))
}

enum Inline {
    Done(Result<Outcome, Failure>),
    /// Not for the Lua thread, or it could not finish there: the worker runs it.
    Worker,
}

struct Handle {
    requests: Option<Sender<Request>>,
    options: Arc<Options>,
    shared: Arc<Shared>,
    constructors: Constructors,
    port: u16,
}

impl Handle {
    /// Runs a short read on the Lua thread, when the worker is idle and the statement only reads, within `BUDGET`. A
    /// statement that is interrupted (`SQLITE_INTERRUPT`, the budget), finds a lock (`SQLITE_BUSY`, `SQLITE_LOCKED`; the busy
    /// handler gives up at once) or is not read-only is not run here, or run again by the worker: nothing that writes ever
    /// runs here, and SQLite does not roll a transaction back for the interruption of a statement that only reads.
    fn inline(&self, sql: &str, params: &[Value]) -> Inline {
        if !self.options.inline || self.requests.is_none() || !reads(sql) {
            return Inline::Worker;
        }
        let guard = match self.shared.connection.try_lock() {
            Ok(guard) => guard,
            Err(std::sync::TryLockError::Poisoned(poisoned)) => poisoned.into_inner(),
            Err(std::sync::TryLockError::WouldBlock) => return Inline::Worker,
        };
        let Some(connection) = guard.as_ref() else {
            return Inline::Worker;
        };
        let gate = &self.shared.gate;
        gate.arm(BUDGET);
        // A panic (a column name of the file that is not UTF-8) must not leave the gate armed and the handle busy: the
        // worker runs the statement again, panics there and ends the connection.
        let ran = catch_unwind(AssertUnwindSafe(|| {
            let options = &self.options;
            if options.statement_cache_size > 0 {
                let mut statement = connection.prepare_cached(sql)?;
                if !statement.readonly() {
                    return Ok(None);
                }
                run(
                    connection,
                    sql,
                    &mut statement,
                    params,
                    options.max_rows,
                    Some(gate),
                )
                .map(Some)
            } else {
                let mut statement = connection.prepare(sql)?;
                if !statement.readonly() {
                    return Ok(None);
                }
                run(
                    connection,
                    sql,
                    &mut statement,
                    params,
                    options.max_rows,
                    Some(gate),
                )
                .map(Some)
            }
        }));
        gate.disarm();
        let Ok(ran) = ran else {
            return Inline::Worker;
        };
        match ran {
            Ok(Some(data)) => Inline::Done(Ok(Outcome::Set(data))),
            Ok(None) => Inline::Worker,
            Err(failure) => {
                let primary = failure.number.map(|code| code & 0xff);
                if failure.kind == "budget" || matches!(primary, Some(5 | 6 | 9)) {
                    self.shared.retried.fetch_add(1, Ordering::Relaxed);
                    Inline::Worker
                } else {
                    Inline::Done(Err(failure))
                }
            }
        }
    }

    /// Sends one operation to the worker; its outcome is announced by one completion byte. Returns true when the outcome
    /// is already there (a short read run on the Lua thread): there is no completion byte then, `take` at once.
    fn start(&self, request: Result<Request, Failure>) -> LuaResult<bool> {
        if self.shared.busy.swap(true, Ordering::SeqCst) {
            return Err(LuaError::runtime(
                "sqlite: an operation is already in progress",
            ));
        }
        // Cleared here, before the request leaves: a `cancel` or `close` that follows is then never lost, even when the
        // worker has not started yet (`sqlite3_interrupt` alone does nothing before the statement runs).
        self.shared.cancelled.store(false, Ordering::SeqCst);
        if let Ok(Request::Query { sql, params }) = &request {
            if let Inline::Done(outcome) = self.inline(sql, params) {
                self.shared.inline.fetch_add(1, Ordering::Relaxed);
                *lock(&self.shared.outcome) = Some(outcome);
                return Ok(true);
            }
        }
        self.shared.worker.fetch_add(1, Ordering::Relaxed);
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
        Ok(false)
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
        methods.add_method("stats", |lua, this, ()| {
            let t = lua.create_table()?;
            t.set("inline", this.shared.inline.load(Ordering::Relaxed))?;
            t.set("worker", this.shared.worker.load(Ordering::Relaxed))?;
            t.set("retried", this.shared.retried.load(Ordering::Relaxed))?;
            Ok(t)
        });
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
    let options = Arc::new(options);
    let shared = Arc::new(Shared {
        connection: Mutex::default(),
        gate: Arc::new(Gate::new()),
        inline: AtomicU64::new(0),
        worker: AtomicU64::new(0),
        retried: AtomicU64::new(0),
        outcome: Mutex::default(),
        busy: AtomicBool::new(true),
        interrupt: Mutex::default(),
        cancelled: Arc::new(AtomicBool::new(false)),
        completion,
    });
    let (sender, receiver) = channel();
    let worker = shared.clone();
    let worker_options = options.clone();
    std::thread::Builder::new()
        .name("hecate-sqlite".to_string())
        .spawn(move || work(&worker_options, &receiver, &worker))
        .map_err(LuaError::external)?;
    Ok(Handle {
        requests: Some(sender),
        options,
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
