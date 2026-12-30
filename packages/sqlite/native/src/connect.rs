//! The configuration of a connection, read from the table of the Lua layer and applied when the database is opened.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

use mlua::prelude::*;
use rusqlite::config::DbConfig;
use rusqlite::{Connection, OpenFlags};

use crate::error::Failure;

/// The journal modes `PRAGMA journal_mode` accepts (<https://sqlite.org/pragma.html#pragma_journal_mode>). The text of the
/// pragma is built from one of these only.
const JOURNAL_MODES: [&str; 6] = ["delete", "truncate", "persist", "memory", "wal", "off"];

pub struct Options {
    path: String,
    readonly: bool,
    pub busy_timeout: Duration,
    foreign_keys: bool,
    journal_mode: Option<&'static str>,
    pub statement_cache_size: usize,
    pub max_rows: Option<usize>,
}

fn malformed(what: &str) -> LuaError {
    LuaError::runtime(format!("sqlite: invalid configuration: {what}"))
}

impl Options {
    pub fn parse(config: &LuaTable) -> LuaResult<Options> {
        let journal_mode = match config.get::<Option<String>>("journal_mode")? {
            None => None,
            Some(mode) => Some(
                JOURNAL_MODES
                    .iter()
                    .find(|known| known.eq_ignore_ascii_case(&mode))
                    .copied()
                    .ok_or_else(|| malformed("journal_mode"))?,
            ),
        };
        Ok(Options {
            path: config
                .get::<Option<String>>("path")?
                .unwrap_or_else(|| ":memory:".to_string()),
            readonly: config.get::<Option<bool>>("readonly")?.unwrap_or(false),
            busy_timeout: Duration::from_millis(
                config.get::<Option<u64>>("busy_timeout")?.unwrap_or(5000),
            ),
            foreign_keys: config.get::<Option<bool>>("foreign_keys")?.unwrap_or(true),
            journal_mode,
            statement_cache_size: config
                .get::<Option<usize>>("statement_cache_size")?
                .unwrap_or(100),
            max_rows: config.get("max_rows")?,
        })
    }

    /// Opens the database and applies the settings. Extensions cannot be loaded (the `load_extension` feature of the
    /// library is off), and a double-quoted token is an identifier, never a string (<https://sqlite.org/quirks.html>, 8).
    ///
    /// While a statement waits for a lock the busy handler sleeps and retries until `busy_timeout` has passed or `cancelled`
    /// is set, which `sqlite3_interrupt` alone would not end (<https://sqlite.org/c3ref/busy_handler.html>).
    pub fn open(&self, cancelled: Arc<AtomicBool>) -> Result<Connection, Failure> {
        let access = if self.readonly {
            OpenFlags::SQLITE_OPEN_READ_ONLY
        } else {
            OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_CREATE
        };
        // `NO_MUTEX`: the connection is used by its worker thread only.
        let flags = access | OpenFlags::SQLITE_OPEN_URI | OpenFlags::SQLITE_OPEN_NO_MUTEX;
        // Whatever fails here is a failure to connect; the code of SQLite stays in `number`.
        let apply = |error: rusqlite::Error| Failure {
            kind: "connect",
            reason: Some("unreachable"),
            ..Failure::from(error)
        };
        let mut connection = Connection::open_with_flags(&self.path, flags).map_err(apply)?;
        connection
            .set_db_config(DbConfig::SQLITE_DBCONFIG_DQS_DML, false)
            .and_then(|_| connection.set_db_config(DbConfig::SQLITE_DBCONFIG_DQS_DDL, false))
            .and_then(|_| {
                connection.set_db_config(DbConfig::SQLITE_DBCONFIG_ENABLE_FKEY, self.foreign_keys)
            })
            .and_then(|_| connection.set_db_config(DbConfig::SQLITE_DBCONFIG_DEFENSIVE, true))
            .map_err(apply)?;
        let timeout = self.busy_timeout;
        let mut started: Option<Instant> = None;
        connection
            .busy_handler(Some(move |count: i32| {
                if count == 0 {
                    started = Some(Instant::now());
                }
                let waited = started.map_or(Duration::ZERO, |at| at.elapsed());
                if cancelled.load(Ordering::SeqCst) || waited >= timeout {
                    return false;
                }
                let step = Duration::from_millis(u64::from(count.unsigned_abs()).clamp(1, 20));
                std::thread::sleep(step.min(timeout - waited));
                true
            }))
            .map_err(apply)?;
        if let Some(mode) = self.journal_mode {
            // The answer is the mode in effect; a file system without shared memory keeps another, which is not an error.
            connection
                .query_row(&format!("PRAGMA journal_mode = {mode}"), [], |_| Ok(()))
                .map_err(apply)?;
        }
        connection.set_prepared_statement_cache_capacity(self.statement_cache_size);
        Ok(connection)
    }
}
