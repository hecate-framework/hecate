//! An established session and the operations on it. Everything here runs on the runtime.

use futures_util::TryStreamExt;
use sqlx::mysql::{MySqlConnectOptions, MySqlConnection, MySqlRow};
use sqlx::{AssertSqlSafe, Connection, Either, Executor, Row, SqlSafeStr, Statement};

use crate::error::Failure;
use crate::value::{columns_of, described, Value};

/// "This command is not supported in the prepared statement protocol yet".
const NOT_PREPARABLE: u16 = 1295;

#[derive(Default)]
pub struct ResultData {
    pub columns: Vec<(String, String)>,
    pub rows: Vec<MySqlRow>,
    /// Whether the rows are in the binary protocol.
    pub binary: bool,
    pub affected: u64,
    pub last_insert_id: u64,
}

fn too_many_rows() -> Failure {
    Failure::new("protocol", "a result exceeds max_rows").because("max_rows")
}

pub struct Session {
    pub connection: MySqlConnection,
    pub max_rows: Option<usize>,
}

impl Session {
    /// The first result of the statement; further results (of `CALL`) are read and dropped.
    async fn read(&mut self, sql: &str, params: Option<&[Value]>) -> Result<ResultData, Failure> {
        let mut result = ResultData {
            binary: params.is_some(),
            ..ResultData::default()
        };
        {
            let mut stream = match params {
                Some(params) => {
                    let mut query = sqlx::query(AssertSqlSafe(sql.to_string()));
                    for value in params {
                        query = match value {
                            Value::Null => query.bind(None::<i64>),
                            Value::Bool(v) => query.bind(*v),
                            Value::Int(v) => query.bind(*v),
                            Value::Float(v) => query.bind(*v),
                            Value::Text(v) => query.bind(v.clone()),
                            Value::Bytes(v) => query.bind(v.clone()),
                        };
                    }
                    (&mut self.connection).fetch_many(query)
                }
                None => {
                    sqlx::raw_sql(AssertSqlSafe(sql.to_string())).fetch_many(&mut self.connection)
                }
            };
            let mut first = true;
            while let Some(item) = stream.try_next().await? {
                match item {
                    Either::Right(row) if first => {
                        if self.max_rows.is_some_and(|max| result.rows.len() >= max) {
                            return Err(too_many_rows());
                        }
                        if result.rows.is_empty() {
                            result.columns = columns_of(&row);
                        }
                        result.rows.push(row);
                    }
                    Either::Left(done) if first => {
                        first = false;
                        if result.rows.is_empty() {
                            result.affected = done.rows_affected();
                            result.last_insert_id = done.last_insert_id();
                        }
                    }
                    _ => {}
                }
            }
        }
        Ok(result)
    }

    /// Runs one statement, prepared (and kept in the library's cache) unless the server cannot prepare it.
    pub async fn query(&mut self, sql: &str, params: &[Value]) -> Result<ResultData, Failure> {
        // The number of parameters is the server's answer, not a reading of the text. Sending another number would leave
        // the library waiting for an answer that never comes. A cached statement costs no round trip.
        let expected = match self.prepare(sql).await {
            Err(failure) if failure.number == Some(NOT_PREPARABLE) && params.is_empty() => {
                return self.read(sql, None).await;
            }
            expected => expected?,
        };
        if expected != params.len() as u64 {
            let given = params.len();
            let message = format!("the statement takes {expected} parameter(s), {given} given");
            return Err(Failure::new("argument", message));
        }
        let mut result = self.read(sql, Some(params)).await?;
        // The library gives the columns with the rows: an empty result takes them from the statement.
        if result.rows.is_empty() {
            let statement = (&mut self.connection)
                .prepare(AssertSqlSafe(sql.to_string()).into_sql_str())
                .await?;
            result.columns = described(statement.columns());
        }
        Ok(result)
    }

    /// Several statements in the text protocol: for the statements of this crate's callers that are constants.
    pub async fn batch(&mut self, sql: &str) -> Result<ResultData, Failure> {
        self.read(sql, None).await
    }

    /// Prepares `sql`, so that its errors are reported now; returns the number of its parameters.
    pub async fn prepare(&mut self, sql: &str) -> Result<u64, Failure> {
        let statement = (&mut self.connection)
            .prepare(AssertSqlSafe(sql.to_string()).into_sql_str())
            .await?;
        Ok(match statement.parameters() {
            Some(Either::Left(types)) => types.len() as u64,
            Some(Either::Right(count)) => count as u64,
            None => 0,
        })
    }
}

/// What the session is, asked once after login.
pub async fn open(
    options: &MySqlConnectOptions,
    max_rows: Option<usize>,
) -> Result<(Session, u64, String, bool), Failure> {
    let mut connection = MySqlConnection::connect_with(options).await?;
    // The library asks for `IGNORE_SPACE` at login, which changes how statements are read: the server's mode is put back.
    sqlx::raw_sql("SET sql_mode = @@GLOBAL.sql_mode")
        .execute(&mut connection)
        .await?;
    let row = sqlx::raw_sql("SELECT CONNECTION_ID(), VERSION()")
        .fetch_one(&mut connection)
        .await?;
    let id: u64 = row.try_get_unchecked(0)?;
    let version: String = row.try_get_unchecked(1)?;
    let row = sqlx::raw_sql("SHOW SESSION STATUS LIKE 'Ssl_cipher'")
        .fetch_optional(&mut connection)
        .await?;
    let secure = match row {
        Some(row) => !row.try_get_unchecked::<String, _>(1)?.is_empty(),
        None => false,
    };
    Ok((
        Session {
            connection,
            max_rows,
        },
        id,
        version,
        secure,
    ))
}
