//! Proof of concept (OQ-193), not production code: tokio-postgres behind a Lua module that yields the tuples Hecate uses.
//! The query runs on a tokio thread; the Lua reactor watches a socket that receives one byte when the rows are there.
use std::collections::HashMap;
use std::io::{Read, Write};
use std::os::fd::AsRawFd;
use std::os::unix::net::UnixStream;
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

use mlua::prelude::*;
use tokio::runtime::Runtime;
use tokio_postgres::types::{ToSql, Type};
use tokio_postgres::{Client, NoTls, Row, Statement};

type Outcome = Result<(Statement, Vec<Row>), tokio_postgres::Error>;

struct Connection {
    client: Arc<Client>,
    cache: Arc<Mutex<HashMap<String, Statement>>>,
    outcome: Arc<Mutex<Option<Outcome>>>,
    done: UnixStream,
    notify: Arc<UnixStream>,
    runtime: Runtime,
}

/// Days since 1970-01-01 to (year, month, day) (H. Hinnant, "chrono-Compatible Low-Level Date Algorithms").
fn civil(days: i64) -> (i64, i64, i64) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (yoe + era * 400 + i64::from(m <= 2), m, d)
}

impl LuaUserData for Connection {
    fn add_methods<M: LuaUserDataMethods<Self>>(methods: &mut M) {
        methods.add_method("fd", |_, this, ()| Ok(this.done.as_raw_fd()));
        methods.add_method("send", |_, this, (text, param): (String, Option<i32>)| {
            let (client, cache, outcome, notify) =
                (this.client.clone(), this.cache.clone(), this.outcome.clone(), this.notify.clone());
            this.runtime.spawn(async move {
                let result = async {
                    let cached = cache.lock().unwrap().get(&text).cloned();
                    let statement = match cached {
                        Some(statement) => statement,
                        None => {
                            let statement = client.prepare(&text).await?;
                            cache.lock().unwrap().insert(text, statement.clone());
                            statement
                        }
                    };
                    let parameters: Vec<&(dyn ToSql + Sync)> =
                        param.iter().map(|p| p as &(dyn ToSql + Sync)).collect();
                    let rows = client.query(&statement, &parameters).await?;
                    Ok((statement, rows))
                }
                .await;
                *outcome.lock().unwrap() = Some(result);
                let _ = (&*notify).write_all(b"x");
            });
            Ok(())
        });
        // collect(null, timestamp | false) -> names, tuples. `false`: a timestamp stays an integer (microseconds).
        methods.add_method("collect", |lua, this, (null, timestamp): (LuaValue, LuaValue)| {
            let mut byte = [0u8; 1];
            (&this.done).read_exact(&mut byte).map_err(LuaError::external)?;
            let (statement, rows) = this.outcome.lock().unwrap().take().expect("a result").map_err(LuaError::external)?;
            let timestamp = match timestamp {
                LuaValue::Function(function) => Some(function),
                _ => None,
            };
            let columns = statement.columns();
            let names = columns
                .iter()
                .map(|c| lua.create_string(c.name()))
                .collect::<LuaResult<Vec<_>>>()?;
            let tuples = lua.create_table_with_capacity(rows.len(), 0)?;
            for (index, row) in rows.iter().enumerate() {
                let tuple = lua.create_table_with_capacity(columns.len(), columns.len())?;
                for (i, column) in columns.iter().enumerate() {
                    let kind = column.type_();
                    let get = |e: tokio_postgres::Error| LuaError::external(e);
                    let value = if *kind == Type::INT4 {
                        row.try_get::<_, Option<i32>>(i).map_err(get)?.map(|v| LuaValue::Integer(v.into()))
                    } else if *kind == Type::INT8 {
                        row.try_get::<_, Option<i64>>(i).map_err(get)?.map(LuaValue::Integer)
                    } else if *kind == Type::FLOAT8 {
                        row.try_get::<_, Option<f64>>(i).map_err(get)?.map(LuaValue::Number)
                    } else if *kind == Type::BOOL {
                        row.try_get::<_, Option<bool>>(i).map_err(get)?.map(LuaValue::Boolean)
                    } else if *kind == Type::TEXT {
                        match row.try_get::<_, Option<&str>>(i).map_err(get)? {
                            Some(v) => Some(LuaValue::String(lua.create_string(v)?)),
                            None => None,
                        }
                    } else if *kind == Type::TIMESTAMPTZ {
                        match row.try_get::<_, Option<SystemTime>>(i).map_err(get)? {
                            Some(v) => {
                                let since = v.duration_since(UNIX_EPOCH).map_err(LuaError::external)?;
                                Some(match &timestamp {
                                    Some(build) => {
                                        let secs = since.as_secs() as i64;
                                        let (y, m, d) = civil(secs.div_euclid(86_400));
                                        let t = secs.rem_euclid(86_400);
                                        let second = if since.subsec_micros() == 0 {
                                            LuaValue::Integer(t % 60)
                                        } else {
                                            LuaValue::Number((t % 60) as f64 + f64::from(since.subsec_micros()) / 1e6)
                                        };
                                        build.call::<LuaValue>((y, m, d, t / 3600, t / 60 % 60, second))?
                                    }
                                    None => LuaValue::Integer(since.as_micros() as i64),
                                })
                            }
                            None => None,
                        }
                    } else {
                        return Err(LuaError::external(format!("type not handled by the proof of concept: {kind}")));
                    };
                    let value = value.unwrap_or_else(|| null.clone());
                    tuple.raw_set(&names[i], &value)?;
                    tuple.raw_set(i + 1, value)?;
                }
                tuples.raw_set(index + 1, tuple)?;
            }
            Ok((names, tuples))
        });
    }
}

#[mlua::lua_module]
fn pg_rs(lua: &Lua) -> LuaResult<LuaTable> {
    let module = lua.create_table()?;
    module.set(
        "connect",
        lua.create_function(|_, conninfo: String| {
            let runtime = tokio::runtime::Builder::new_multi_thread()
                .worker_threads(1)
                .enable_all()
                .build()
                .map_err(LuaError::external)?;
            let (client, connection) =
                runtime.block_on(tokio_postgres::connect(&conninfo, NoTls)).map_err(LuaError::external)?;
            runtime.spawn(connection);
            let (done, notify) = UnixStream::pair().map_err(LuaError::external)?;
            Ok(Connection {
                client: Arc::new(client),
                cache: Arc::default(),
                outcome: Arc::default(),
                done,
                notify: Arc::new(notify),
                runtime,
            })
        })?,
    )?;
    Ok(module)
}
