//! PostgreSQL: the types of the shapes measured.
use mlua::prelude::*;
use sqlx::postgres::{PgConnection, PgRow};
use sqlx::{Column, Row, TypeInfo};

use crate::{date_time, Tuples};

crate::binding!(PgConnection, PgRow, i32);

enum Kind {
    Int4,
    Int8,
    Float8,
    Bool,
    Text,
    TimestampTz,
}

fn tuples(lua: &Lua, rows: &[PgRow], null: &LuaValue, timestamp: Option<&LuaFunction>) -> LuaResult<Tuples> {
    let columns = rows.first().map(|row| row.columns()).unwrap_or_default();
    let mut names = Vec::with_capacity(columns.len());
    let mut kinds = Vec::with_capacity(columns.len());
    for column in columns {
        names.push(lua.create_string(column.name())?);
        kinds.push(match column.type_info().name() {
            "INT4" => Kind::Int4,
            "INT8" => Kind::Int8,
            "FLOAT8" => Kind::Float8,
            "BOOL" => Kind::Bool,
            "TEXT" => Kind::Text,
            "TIMESTAMPTZ" => Kind::TimestampTz,
            other => return Err(LuaError::external(format!("type not handled: {other}"))),
        });
    }
    let list = lua.create_table_with_capacity(rows.len(), 0)?;
    let get = LuaError::external::<sqlx::Error>;
    for (index, row) in rows.iter().enumerate() {
        let tuple = lua.create_table_with_capacity(names.len(), names.len())?;
        for (i, kind) in kinds.iter().enumerate() {
            let value = match kind {
                Kind::Int4 => row.try_get_unchecked::<Option<i32>, _>(i).map_err(get)?.map(|v| LuaValue::Integer(v.into())),
                Kind::Int8 => row.try_get_unchecked::<Option<i64>, _>(i).map_err(get)?.map(LuaValue::Integer),
                Kind::Float8 => row.try_get_unchecked::<Option<f64>, _>(i).map_err(get)?.map(LuaValue::Number),
                Kind::Bool => row.try_get_unchecked::<Option<bool>, _>(i).map_err(get)?.map(LuaValue::Boolean),
                Kind::Text => match row.try_get_unchecked::<Option<&str>, _>(i).map_err(get)? {
                    Some(v) => Some(LuaValue::String(lua.create_string(v)?)),
                    None => None,
                },
                Kind::TimestampTz => row
                    .try_get_unchecked::<Option<chrono::DateTime<chrono::Utc>>, _>(i)
                    .map_err(get)?
                    .map(|v| date_time(timestamp, v.naive_utc()))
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
