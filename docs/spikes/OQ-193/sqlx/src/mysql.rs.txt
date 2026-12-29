//! MySQL and MariaDB: the types of the shapes measured.
use mlua::prelude::*;
use sqlx::mysql::{MySqlConnection, MySqlRow};
use sqlx::{Column, Row, TypeInfo};

use crate::{date_time, Tuples};

crate::binding!(MySqlConnection, MySqlRow, i64);

enum Kind {
    Integer,
    Float,
    Text,
    DateTime,
}

fn tuples(lua: &Lua, rows: &[MySqlRow], null: &LuaValue, timestamp: Option<&LuaFunction>) -> LuaResult<Tuples> {
    let columns = rows.first().map(|row| row.columns()).unwrap_or_default();
    let mut names = Vec::with_capacity(columns.len());
    let mut kinds = Vec::with_capacity(columns.len());
    for column in columns {
        names.push(lua.create_string(column.name())?);
        kinds.push(match column.type_info().name() {
            "INT" | "BIGINT" | "BOOLEAN" => Kind::Integer,
            "DOUBLE" => Kind::Float,
            "VARCHAR" | "CHAR" | "TEXT" => Kind::Text,
            "DATETIME" => Kind::DateTime,
            other => return Err(LuaError::external(format!("type not handled: {other}"))),
        });
    }
    let list = lua.create_table_with_capacity(rows.len(), 0)?;
    let get = LuaError::external::<sqlx::Error>;
    for (index, row) in rows.iter().enumerate() {
        let tuple = lua.create_table_with_capacity(names.len(), names.len())?;
        for (i, kind) in kinds.iter().enumerate() {
            let value = match kind {
                Kind::Integer => row.try_get_unchecked::<Option<i64>, _>(i).map_err(get)?.map(LuaValue::Integer),
                Kind::Float => row.try_get_unchecked::<Option<f64>, _>(i).map_err(get)?.map(LuaValue::Number),
                Kind::Text => match row.try_get_unchecked::<Option<&str>, _>(i).map_err(get)? {
                    Some(v) => Some(LuaValue::String(lua.create_string(v)?)),
                    None => None,
                },
                Kind::DateTime => row
                    .try_get_unchecked::<Option<chrono::NaiveDateTime>, _>(i)
                    .map_err(get)?
                    .map(|v| date_time(timestamp, v))
                    .transpose()?,
            };
            let value = value.unwrap_or_else(|| null.clone());
            tuple.raw_set(&names[i], &value)?;
            tuple.raw_set(i + 1, value)?;
        }
        list.raw_set(index + 1, tuple)?;
    }
    Ok((names, list))
}
