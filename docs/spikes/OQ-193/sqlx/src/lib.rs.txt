//! Proof of concept (OQ-193), not production code: sqlx behind a Lua module that yields the tuples Hecate uses. One module
//! per database, sharing nothing but the macro below, as two specialised packages would. A query runs on a tokio thread; the
//! Lua reactor watches a socket that receives one byte when the rows are there.
use mlua::prelude::*;

mod mysql;
mod postgres;

/// (column name strings, tuples reachable by position and by name)
type Tuples = (Vec<LuaString>, LuaTable);

/// The bridge every binding needs: the connection object, `fd`, `send` and `collect`.
#[macro_export]
macro_rules! binding {
    ($connection:ty, $row:ty, $parameter:ty) => {
        pub struct Bound {
            connection: std::sync::Arc<tokio::sync::Mutex<$connection>>,
            outcome: std::sync::Arc<std::sync::Mutex<Option<Result<Vec<$row>, sqlx::Error>>>>,
            done: std::os::unix::net::UnixStream,
            notify: std::sync::Arc<std::os::unix::net::UnixStream>,
            runtime: tokio::runtime::Runtime,
        }

        pub fn connect(_: &mlua::Lua, url: String) -> mlua::Result<Bound> {
            let runtime = tokio::runtime::Builder::new_multi_thread()
                .worker_threads(1)
                .enable_all()
                .build()
                .map_err(mlua::Error::external)?;
            let connection = runtime
                .block_on(<$connection as sqlx::Connection>::connect(&url))
                .map_err(mlua::Error::external)?;
            let (done, notify) = std::os::unix::net::UnixStream::pair().map_err(mlua::Error::external)?;
            Ok(Bound {
                connection: std::sync::Arc::new(tokio::sync::Mutex::new(connection)),
                outcome: Default::default(),
                done,
                notify: std::sync::Arc::new(notify),
                runtime,
            })
        }

        impl mlua::UserData for Bound {
            fn add_methods<M: mlua::UserDataMethods<Self>>(methods: &mut M) {
                methods.add_method("fd", |_, this, ()| Ok(std::os::fd::AsRawFd::as_raw_fd(&this.done)));
                methods.add_method("send", |_, this, (text, parameter): (String, Option<$parameter>)| {
                    let (connection, outcome, notify) =
                        (this.connection.clone(), this.outcome.clone(), this.notify.clone());
                    this.runtime.spawn(async move {
                        let mut connection = connection.lock().await;
                        let mut query = sqlx::query(sqlx::AssertSqlSafe(text));
                        if let Some(parameter) = parameter {
                            query = query.bind(parameter);
                        }
                        let result = query.fetch_all(&mut *connection).await;
                        *outcome.lock().unwrap() = Some(result);
                        let _ = std::io::Write::write_all(&mut &*notify, b"x");
                    });
                    Ok(())
                });
                methods.add_method("collect", |lua, this, (null, timestamp): (mlua::Value, mlua::Value)| {
                    let mut byte = [0u8; 1];
                    std::io::Read::read_exact(&mut &this.done, &mut byte).map_err(mlua::Error::external)?;
                    let rows = this
                        .outcome
                        .lock()
                        .unwrap()
                        .take()
                        .expect("a result")
                        .map_err(mlua::Error::external)?;
                    let timestamp = match timestamp {
                        mlua::Value::Function(function) => Some(function),
                        _ => None,
                    };
                    tuples(lua, &rows, &null, timestamp.as_ref())
                });
            }
        }
    };
}

/// A date and time as the value the reactor side asked for: its object, or an integer of microseconds.
fn date_time(
    build: Option<&LuaFunction>,
    value: chrono::NaiveDateTime,
) -> LuaResult<LuaValue> {
    use chrono::{Datelike, Timelike};
    match build {
        Some(build) => {
            let micros = value.nanosecond() / 1000;
            let second = if micros == 0 {
                LuaValue::Integer(value.second().into())
            } else {
                LuaValue::Number(f64::from(value.second()) + f64::from(micros) / 1e6)
            };
            build.call((value.year(), value.month(), value.day(), value.hour(), value.minute(), second))
        }
        None => Ok(LuaValue::Integer(value.and_utc().timestamp_micros())),
    }
}

#[mlua::lua_module]
fn pg_sqlx(lua: &Lua) -> LuaResult<LuaTable> {
    let module = lua.create_table()?;
    module.set("postgres", lua.create_function(postgres::connect)?)?;
    module.set("mysql", lua.create_function(mysql::connect)?)?;
    Ok(module)
}
