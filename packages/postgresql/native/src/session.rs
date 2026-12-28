//! An established session: statements, their cache, and the operations on them. Everything here runs on the runtime.

use std::collections::HashMap;
use std::pin::{pin, Pin};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use bytes::Bytes;
use futures_util::future::join_all;
use futures_util::{SinkExt, TryStreamExt};
use tokio::task::AbortHandle;
use tokio_postgres::types::Type;
use tokio_postgres::{
    Client, CopyInSink, CopyOutStream, Row, SimpleQueryMessage, SimpleQueryRow, Statement,
};

use crate::error::Failure;
use crate::value::Value;

pub enum Rows {
    Binary(Vec<Row>),
    /// Of the simple query protocol.
    Text(Vec<SimpleQueryRow>),
}

pub struct ResultData {
    pub columns: Vec<(String, Type)>,
    pub rows: Rows,
    pub affected: u64,
}

/// One item of a pipeline: the SQL and its parameters, or why they cannot be sent.
pub type Item = Result<(String, Vec<Value>), Failure>;

pub fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

struct Cached {
    statement: Statement,
    used: u64,
    bytes: usize,
}

/// Least recently used, bounded by number and by an estimate of the memory held. A dropped statement is closed on the
/// server by the library.
#[derive(Default)]
struct Cache {
    map: HashMap<String, Cached>,
    tick: u64,
    bytes: usize,
}

impl Cache {
    fn remove(&mut self, sql: &str) {
        if let Some(old) = self.map.remove(sql) {
            self.bytes -= old.bytes;
        }
    }

    fn insert(&mut self, sql: &str, statement: Statement, size: usize, limit: usize) {
        let bytes = sql.len()
            + 16 * statement.params().len()
            + statement
                .columns()
                .iter()
                .map(|c| c.name().len() + 64)
                .sum::<usize>();
        self.remove(sql);
        if size == 0 || bytes > limit {
            return;
        }
        while self.map.len() >= size || self.bytes + bytes > limit {
            let oldest = self.map.iter().min_by_key(|(_, c)| c.used);
            let Some(oldest) = oldest.map(|(k, _)| k.clone()) else {
                break;
            };
            self.remove(&oldest);
        }
        self.tick += 1;
        self.bytes += bytes;
        let used = self.tick;
        self.map.insert(
            sql.to_string(),
            Cached {
                statement,
                used,
                bytes,
            },
        );
    }
}

/// The statements of `prepare`, by id, with their SQL so that they can be prepared again.
#[derive(Default)]
struct Prepared {
    last_id: u64,
    by_id: HashMap<u64, (String, Statement)>,
}

pub struct Session {
    pub client: Client,
    pub driver: AbortHandle,
    pub cache_size: usize,
    pub cache_bytes: usize,
    pub max_rows: Option<usize>,
    cache: Mutex<Cache>,
    prepared: Mutex<Prepared>,
    copy_in: Mutex<Option<Pin<Box<CopyInSink<Bytes>>>>>,
    copy_out: Mutex<Option<Pin<Box<CopyOutStream>>>>,
}

/// The first word of a statement, past blanks, comments and parentheses, in lower case.
pub fn verb(sql: &str) -> String {
    let mut rest = sql;
    loop {
        rest = rest.trim_start_matches(|c: char| c.is_whitespace() || c == '(');
        if let Some(line) = rest.strip_prefix("--") {
            rest = line.split_once('\n').map_or("", |(_, after)| after);
        } else if let Some(comment) = rest.strip_prefix("/*") {
            rest = comment.split_once("*/").map_or("", |(_, after)| after);
        } else {
            break;
        }
    }
    rest.chars()
        .take_while(char::is_ascii_alphabetic)
        .map(|c| c.to_ascii_lowercase())
        .collect()
}

/// The library gives the count of the command tag, not the command: it is read from the statement. `affected` is the
/// count of INSERT, UPDATE, DELETE, MERGE and COPY, else 0.
pub fn affected(sql: &str, has_columns: bool, count: u64) -> u64 {
    match verb(sql).as_str() {
        "insert" | "update" | "delete" | "merge" | "copy" => count,
        "with" if !has_columns => count,
        _ => 0,
    }
}

/// The server forgot the statement (`DISCARD ALL`, a pooler) or its result type changed (after `ALTER TABLE`).
fn stale(failure: &Failure) -> bool {
    match failure.sqlstate() {
        Some("26000") => true,
        Some("0A000") => failure
            .message
            .contains("cached plan must not change result type"),
        _ => false,
    }
}

/// `COPY ... STDIN/STDOUT` would leave the protocol in a state this library cannot leave. `statement` gives the verb,
/// `text` is searched for the two words.
fn is_copy_stream(statement: &str, text: &str) -> bool {
    if verb(statement) != "copy" {
        return false;
    }
    let text = text.to_ascii_lowercase();
    text.contains("stdin") || text.contains("stdout")
}

fn copy_refused() -> Failure {
    let message = "COPY with STDIN or STDOUT is not a query: use copy_from or copy_to";
    Failure::new("argument", message)
}

fn too_many_rows() -> Failure {
    Failure::new("protocol", "a result exceeds max_rows").because("max_rows")
}

impl Session {
    pub fn new(
        client: Client,
        driver: AbortHandle,
        cache_size: usize,
        cache_bytes: usize,
        max_rows: Option<usize>,
    ) -> Self {
        Session {
            client,
            driver,
            cache_size,
            cache_bytes,
            max_rows,
            cache: Mutex::default(),
            prepared: Mutex::default(),
            copy_in: Mutex::default(),
            copy_out: Mutex::default(),
        }
    }

    async fn new_statement(&self, sql: &str) -> Result<Statement, Failure> {
        if is_copy_stream(sql, sql) {
            return Err(copy_refused());
        }
        Ok(self.client.prepare(sql).await?)
    }

    /// The statement of `sql` from the cache, prepared on first use.
    async fn statement(&self, sql: &str) -> Result<Statement, Failure> {
        {
            let mut cache = lock(&self.cache);
            cache.tick += 1;
            let tick = cache.tick;
            if let Some(cached) = cache.map.get_mut(sql) {
                cached.used = tick;
                return Ok(cached.statement.clone());
            }
        }
        let statement = self.new_statement(sql).await?;
        lock(&self.cache).insert(sql, statement.clone(), self.cache_size, self.cache_bytes);
        Ok(statement)
    }

    fn take_rows(&self, total: &mut usize) -> Result<(), Failure> {
        *total += 1;
        match self.max_rows {
            Some(max) if *total > max => Err(too_many_rows()),
            _ => Ok(()),
        }
    }

    async fn execute_statement(
        &self,
        sql: &str,
        statement: &Statement,
        params: &[Value],
    ) -> Result<ResultData, Failure> {
        let mut stream = pin!(self.client.query_raw(statement, params.iter()).await?);
        let mut rows = Vec::new();
        let mut total = 0;
        while let Some(row) = stream.try_next().await? {
            self.take_rows(&mut total)?;
            rows.push(row);
        }
        let columns: Vec<_> = statement
            .columns()
            .iter()
            .map(|c| (c.name().to_string(), c.type_().clone()))
            .collect();
        let count = stream.rows_affected().unwrap_or(0);
        Ok(ResultData {
            affected: affected(sql, !columns.is_empty(), count),
            columns,
            rows: Rows::Binary(rows),
        })
    }

    /// Runs a statement, preparing it again once if the server's copy is stale. The failure happens before execution. In
    /// an aborted transaction preparing fails, and the first error is the one returned.
    async fn retrying(
        &self,
        sql: &str,
        mut statement: Statement,
        params: &[Value],
    ) -> Result<(Statement, ResultData), Failure> {
        let first = match self.execute_statement(sql, &statement, params).await {
            Ok(result) => return Ok((statement, result)),
            Err(failure) if stale(&failure) => failure,
            Err(failure) => return Err(failure),
        };
        lock(&self.cache).remove(sql);
        statement = match self.statement(sql).await {
            Ok(statement) => statement,
            Err(_) => return Err(first),
        };
        let result = self.execute_statement(sql, &statement, params).await?;
        Ok((statement, result))
    }

    pub async fn query(&self, sql: &str, params: &[Value]) -> Result<ResultData, Failure> {
        let statement = self.statement(sql).await?;
        Ok(self.retrying(sql, statement, params).await?.1)
    }

    pub async fn prepare(&self, sql: &str) -> Result<(u64, usize), Failure> {
        // A statement of its own, outside the cache.
        let statement = self.new_statement(sql).await?;
        let parameters = statement.params().len();
        let mut prepared = lock(&self.prepared);
        prepared.last_id += 1;
        let id = prepared.last_id;
        prepared.by_id.insert(id, (sql.to_string(), statement));
        Ok((id, parameters))
    }

    pub async fn execute(&self, id: u64, params: &[Value]) -> Result<ResultData, Failure> {
        let found = lock(&self.prepared).by_id.get(&id).cloned();
        let Some((sql, statement)) = found else {
            return Err(Failure::new("argument", "the statement is closed"));
        };
        let (current, result) = self.retrying(&sql, statement, params).await?;
        if let Some(entry) = lock(&self.prepared).by_id.get_mut(&id) {
            entry.1 = current;
        }
        Ok(result)
    }

    pub fn close_statement(&self, id: u64) {
        lock(&self.prepared).by_id.remove(&id);
    }

    /// Statements not in the cache are prepared first; the executions are then sent without waiting for each other.
    pub async fn pipeline(&self, items: Vec<Item>) -> Vec<Result<ResultData, Failure>> {
        let mut ready = Vec::with_capacity(items.len());
        for item in items {
            ready.push(match item {
                Ok((sql, params)) => self.statement(&sql).await.map(|s| (sql, s, params)),
                Err(failure) => Err(failure),
            });
        }
        join_all(ready.into_iter().map(|item| async move {
            let (sql, statement, params) = item?;
            let result = self.execute_statement(&sql, &statement, &params).await;
            if result.as_ref().is_err_and(stale) {
                lock(&self.cache).remove(&sql);
            }
            result
        }))
        .await
    }

    /// The simple query protocol; the result is the last statement's.
    pub async fn batch(&self, sql: &str) -> Result<ResultData, Failure> {
        // Split at every `;`: at worst a literal that reads like such a COPY is refused too.
        if sql.split(';').any(|part| is_copy_stream(part, sql)) {
            return Err(copy_refused());
        }
        let mut stream = pin!(self.client.simple_query_raw(sql).await?);
        let empty = || ResultData {
            columns: Vec::new(),
            rows: Rows::Text(Vec::new()),
            affected: 0,
        };
        let (mut last, mut columns, mut rows, mut total) = (empty(), Vec::new(), Vec::new(), 0);
        while let Some(message) = stream.try_next().await? {
            match message {
                SimpleQueryMessage::RowDescription(description) => {
                    columns = description
                        .iter()
                        .map(|c| (c.name().to_string(), Type::TEXT))
                        .collect();
                }
                SimpleQueryMessage::Row(row) => {
                    self.take_rows(&mut total)?;
                    rows.push(row);
                }
                SimpleQueryMessage::CommandComplete(count) => {
                    // The text may hold several statements: a count without rows, or the verb of a single one.
                    let count = if columns.is_empty() {
                        count
                    } else {
                        affected(sql, true, count)
                    };
                    last = ResultData {
                        affected: count,
                        columns: std::mem::take(&mut columns),
                        rows: Rows::Text(std::mem::take(&mut rows)),
                    };
                }
                _ => {}
            }
        }
        Ok(last)
    }

    pub async fn copy_in_start(&self, sql: &str) -> Result<(), Failure> {
        let sink = self.client.copy_in::<_, Bytes>(sql).await?;
        *lock(&self.copy_in) = Some(Box::pin(sink));
        Ok(())
    }

    fn sink(&self) -> Result<Pin<Box<CopyInSink<Bytes>>>, Failure> {
        lock(&self.copy_in)
            .take()
            .ok_or_else(|| Failure::new("argument", "no COPY FROM STDIN is in progress"))
    }

    pub async fn copy_in_send(&self, chunk: Bytes) -> Result<(), Failure> {
        let mut sink = self.sink()?;
        sink.send(chunk).await?;
        *lock(&self.copy_in) = Some(sink);
        Ok(())
    }

    pub async fn copy_in_finish(&self) -> Result<u64, Failure> {
        Ok(self.sink()?.as_mut().finish().await?)
    }

    /// Dropping the sink sends `CopyFail`. The library sends its own, empty, reason.
    pub fn copy_in_abort(&self) -> Result<(), Failure> {
        self.sink().map(drop)
    }

    pub async fn copy_out_start(&self, sql: &str) -> Result<(), Failure> {
        let stream = self.client.copy_out(sql).await?;
        *lock(&self.copy_out) = Some(Box::pin(stream));
        Ok(())
    }

    /// The next chunk, `None` at the end.
    pub async fn copy_out_read(&self) -> Result<Option<Bytes>, Failure> {
        let stream = lock(&self.copy_out).take();
        let Some(mut stream) = stream else {
            return Err(Failure::new("argument", "no COPY TO STDOUT is in progress"));
        };
        let chunk = stream.try_next().await?;
        if chunk.is_some() {
            *lock(&self.copy_out) = Some(stream);
        }
        Ok(chunk)
    }
}

pub type Shared = Arc<Session>;

#[cfg(test)]
mod tests {
    use super::affected;

    #[test]
    fn affected_counts_modifications_only() {
        assert_eq!(affected("-- a\n /* b */ update t set a = 1", false, 3), 3);
        assert_eq!(affected("INSERT INTO t VALUES (1) RETURNING a", true, 1), 1);
        assert_eq!(affected("select 1", true, 1), 0);
        assert_eq!(affected("CREATE TABLE u AS SELECT 1", false, 1), 0);
        assert_eq!(affected("with x as (select 1) delete from t", false, 2), 2);
    }
}
