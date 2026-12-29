//! Parameters to the server and values from it. A value is decoded here from the bytes of the wire: the text form of the
//! text protocol, or the binary form of a prepared statement. `TIME`, and a date that does not exist (the zero date), are
//! text.

use mlua::prelude::*;
use sqlx::mysql::MySqlRow;
use sqlx::{Column, Row, TypeInfo, ValueRef};

use crate::error::Failure;

/// A parameter.
#[derive(Debug, PartialEq)]
pub enum Value {
    Null,
    Bool(bool),
    Int(i64),
    Float(f64),
    Text(String),
    Bytes(Vec<u8>),
}

impl Value {
    pub fn from_lua(value: LuaValue, null: &LuaValue) -> Result<Value, Failure> {
        if value == *null {
            return Ok(Value::Null);
        }
        match value {
            LuaValue::Nil => Ok(Value::Null),
            LuaValue::Boolean(v) => Ok(Value::Bool(v)),
            LuaValue::Integer(v) => Ok(Value::Int(v)),
            LuaValue::Number(v) if v.is_finite() => Ok(Value::Float(v)),
            LuaValue::Number(_) => Err(Failure::new("argument", "MySQL has no NaN nor infinity")),
            LuaValue::String(v) => Ok(match std::str::from_utf8(&v.as_bytes()) {
                Ok(text) => Value::Text(text.to_string()),
                Err(_) => Value::Bytes(v.as_bytes().to_vec()),
            }),
            other => Err(Failure::new(
                "argument",
                format!("a parameter of type {} cannot be bound", other.type_name()),
            )),
        }
    }
}

/// What a column holds, from the type name of the library.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Kind {
    Signed,
    Unsigned,
    Float,
    Double,
    Decimal,
    Date,
    DateTime,
    Time,
    Bytes,
}

pub fn kind(type_name: &str) -> Kind {
    let unsigned = type_name.ends_with(" UNSIGNED");
    match type_name.split(' ').next().unwrap_or_default() {
        "BOOLEAN" | "TINYINT" | "SMALLINT" | "MEDIUMINT" | "INT" | "BIGINT" if unsigned => {
            Kind::Unsigned
        }
        "YEAR" => Kind::Unsigned,
        "BOOLEAN" | "TINYINT" | "SMALLINT" | "MEDIUMINT" | "INT" | "BIGINT" => Kind::Signed,
        "FLOAT" => Kind::Float,
        "DOUBLE" => Kind::Double,
        "DECIMAL" => Kind::Decimal,
        "DATE" => Kind::Date,
        "DATETIME" | "TIMESTAMP" => Kind::DateTime,
        "TIME" => Kind::Time,
        _ => Kind::Bytes,
    }
}

/// The name a column reports in a result, in lower case and without the sign.
pub fn column_type(type_name: &str) -> String {
    match type_name {
        "BOOLEAN" => "tinyint".into(),
        name => name.trim_end_matches(" UNSIGNED").to_ascii_lowercase(),
    }
}

/// Year, month, day, hour, minute, second, microsecond.
type Moment = (u16, u8, u8, u8, u8, u8, u32);

fn exists(m: &Moment) -> bool {
    let leap = m.0.is_multiple_of(4) && (!m.0.is_multiple_of(100) || m.0.is_multiple_of(400));
    let days = match m.1 {
        1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
        4 | 6 | 9 | 11 => 30,
        2 if leap => 29,
        2 => 28,
        _ => 0,
    };
    m.0 >= 1 && m.2 >= 1 && m.2 <= days && m.3 < 24 && m.4 < 60 && m.5 < 61
}

fn date_text(m: &Moment, with_time: bool) -> String {
    let mut text = format!("{:04}-{:02}-{:02}", m.0, m.1, m.2);
    if with_time {
        text.push_str(&format!(" {:02}:{:02}:{:02}", m.3, m.4, m.5));
        if m.6 != 0 {
            text.push_str(&format!(".{:06}", m.6));
        }
    }
    text
}

/// `[length, year (2), month, day, [hour, minute, second, [microsecond (4)]]]`.
fn binary_moment(bytes: &[u8]) -> Option<Moment> {
    let (&length, rest) = bytes.split_first()?;
    let length = usize::from(length);
    if !matches!(length, 0 | 4 | 7 | 11) || rest.len() < length {
        return None;
    }
    let mut full = [0u8; 11];
    full[..length].copy_from_slice(&rest[..length]);
    let year = u16::from_le_bytes([full[0], full[1]]);
    let micro = u32::from_le_bytes([full[7], full[8], full[9], full[10]]);
    Some((year, full[2], full[3], full[4], full[5], full[6], micro))
}

/// `YYYY-MM-DD[ hh:mm:ss[.ffffff]]`.
fn text_moment(text: &str) -> Option<Moment> {
    fn number<T: std::str::FromStr>(text: &str, from: usize, to: usize) -> Option<T> {
        text.get(from..to)?.parse().ok()
    }
    let mut moment = (
        number(text, 0, 4)?,
        number(text, 5, 7)?,
        number(text, 8, 10)?,
        0,
        0,
        0,
        0,
    );
    if text.len() > 10 {
        moment.3 = number(text, 11, 13)?;
        moment.4 = number(text, 14, 16)?;
        moment.5 = number(text, 17, 19)?;
    }
    if let Some(fraction) = text.get(20..).filter(|f| !f.is_empty() && f.len() <= 6) {
        moment.6 = fraction.parse::<u32>().ok()? * 10u32.pow(6 - fraction.len() as u32);
    }
    Some(moment)
}

/// `[length, negative, days (4), hour, minute, second, [microsecond (4)]]`, as the text the server would write.
fn binary_time(bytes: &[u8]) -> Option<String> {
    let (&length, rest) = bytes.split_first()?;
    let length = usize::from(length);
    if !matches!(length, 0 | 8 | 12) || rest.len() < length {
        return None;
    }
    let mut full = [0u8; 12];
    full[..length].copy_from_slice(&rest[..length]);
    let days = u32::from_le_bytes([full[1], full[2], full[3], full[4]]);
    let micro = u32::from_le_bytes([full[8], full[9], full[10], full[11]]);
    let sign = if full[0] == 1 { "-" } else { "" };
    let hours = u64::from(days) * 24 + u64::from(full[5]);
    let mut text = format!("{sign}{hours:02}:{:02}:{:02}", full[6], full[7]);
    if micro != 0 {
        text.push_str(&format!(".{micro:06}"));
    }
    Some(text)
}

/// A little-endian integer of 1, 2, 4 or 8 bytes.
fn binary_integer(bytes: &[u8], unsigned: bool) -> Option<i128> {
    if !matches!(bytes.len(), 1 | 2 | 4 | 8) {
        return None;
    }
    let negative = !unsigned && bytes.last()? & 0x80 != 0;
    let mut full = [if negative { 0xff } else { 0 }; 16];
    full[..bytes.len()].copy_from_slice(bytes);
    Some(i128::from_le_bytes(full))
}

/// What the Lua side builds values with.
pub struct Constructors {
    pub null: LuaValue,
    date: LuaFunction,
    timestamp: LuaFunction,
    decimal: LuaFunction,
}

impl Constructors {
    pub fn new(table: &LuaTable) -> LuaResult<Self> {
        Ok(Constructors {
            null: table.get("null")?,
            date: table.get("date")?,
            timestamp: table.get("timestamp")?,
            decimal: table.get("decimal")?,
        })
    }

    fn integer(&self, value: i128) -> LuaResult<LuaValue> {
        match i64::try_from(value) {
            Ok(v) => Ok(LuaValue::Integer(v)),
            // BIGINT UNSIGNED beyond the integers of Lua.
            Err(_) => self.decimal.call(value.to_string()),
        }
    }

    fn moment(&self, lua: &Lua, m: Moment, with_time: bool) -> LuaResult<LuaValue> {
        if !exists(&m) {
            return Ok(LuaValue::String(
                lua.create_string(date_text(&m, with_time))?,
            ));
        }
        if !with_time {
            return self.date.call((m.0, m.1, m.2));
        }
        let second = if m.6 == 0 {
            LuaValue::Integer(m.5.into())
        } else {
            LuaValue::Number(f64::from(m.5) + f64::from(m.6) / 1e6)
        };
        self.timestamp.call((m.0, m.1, m.2, m.3, m.4, second, 0))
    }

    /// The value of the bytes of a column that is not NULL; `None` when they do not have the form of the column.
    pub fn decode(
        &self,
        lua: &Lua,
        kind: Kind,
        binary: bool,
        bytes: &[u8],
    ) -> Option<LuaResult<LuaValue>> {
        let text = || std::str::from_utf8(bytes).ok();
        let string = |v: &[u8]| lua.create_string(v).map(LuaValue::String);
        Some(match kind {
            Kind::Signed | Kind::Unsigned if binary => {
                self.integer(binary_integer(bytes, kind == Kind::Unsigned)?)
            }
            Kind::Signed | Kind::Unsigned => self.integer(text()?.parse().ok()?),
            Kind::Float if binary => Ok(LuaValue::Number(
                f32::from_le_bytes(bytes.try_into().ok()?).into(),
            )),
            Kind::Double if binary => {
                Ok(LuaValue::Number(f64::from_le_bytes(bytes.try_into().ok()?)))
            }
            Kind::Float | Kind::Double => Ok(LuaValue::Number(text()?.parse().ok()?)),
            Kind::Decimal => self.decimal.call(text()?),
            Kind::Date | Kind::DateTime => {
                let moment = if binary {
                    binary_moment(bytes)?
                } else {
                    text_moment(text()?)?
                };
                self.moment(lua, moment, kind == Kind::DateTime)
            }
            Kind::Time if binary => string(binary_time(bytes)?.as_bytes()),
            Kind::Time | Kind::Bytes => string(bytes),
        })
    }

    /// The tuples of `rows`, reachable by position and by name, and the column metadata.
    pub fn result(
        &self,
        lua: &Lua,
        columns: &[(String, String)],
        rows: &[MySqlRow],
        binary: bool,
    ) -> Result<(LuaTable, LuaTable), DecodeError> {
        let metadata = lua.create_table_with_capacity(columns.len(), 0)?;
        let mut names = Vec::with_capacity(columns.len());
        let mut kinds = Vec::with_capacity(columns.len());
        for (i, (name, type_name)) in columns.iter().enumerate() {
            let name = lua.create_string(name)?;
            let column = lua.create_table_with_capacity(0, 2)?;
            column.raw_set("name", &name)?;
            column.raw_set("type", column_type(type_name))?;
            metadata.raw_set(i + 1, column)?;
            names.push(name);
            kinds.push(kind(type_name));
        }
        let tuples = lua.create_table_with_capacity(rows.len(), 0)?;
        for (n, row) in rows.iter().enumerate() {
            if row.columns().len() != names.len() {
                return Err(DecodeError::Value(Failure::new(
                    "protocol",
                    "a row has another number of columns",
                )));
            }
            let tuple = lua.create_table_with_capacity(names.len(), names.len())?;
            for (i, kind) in kinds.iter().enumerate() {
                let raw = row.try_get_raw(i).map_err(Failure::from)?;
                // The library reads the zero date of a prepared statement as NULL: its bytes are still there.
                let value = match <&[u8] as sqlx::Decode<sqlx::MySql>>::decode(raw.clone()) {
                    Err(_) if raw.is_null() => self.null.clone(),
                    Err(_) => {
                        return Err(DecodeError::Value(Failure::new(
                            "protocol",
                            "unreadable value",
                        )))
                    }
                    Ok(bytes) => match self.decode(lua, *kind, binary, bytes) {
                        Some(value) => value?,
                        None => {
                            let message =
                                format!("unreadable value in a column of type {}", columns[i].1);
                            return Err(DecodeError::Value(Failure::new("protocol", message)));
                        }
                    },
                };
                tuple.raw_set(&names[i], &value)?;
                tuple.raw_set(i + 1, value)?;
            }
            tuples.raw_set(n + 1, tuple)?;
        }
        Ok((metadata, tuples))
    }
}

pub fn columns_of(row: &MySqlRow) -> Vec<(String, String)> {
    described(row.columns())
}

pub fn described(columns: &[sqlx::mysql::MySqlColumn]) -> Vec<(String, String)> {
    columns
        .iter()
        .map(|c| (c.name().to_string(), corrected(c.type_info())))
        .collect()
}

/// The type name of a column, where the library's loses what matters: a `TINYINT(1) UNSIGNED` is named `BOOLEAN`, and a
/// text column of a `_bin` collation is named as a binary one.
fn corrected(info: &sqlx::mysql::MySqlTypeInfo) -> String {
    let name = info.name();
    let text = <&str as sqlx::Type<sqlx::MySql>>::compatible(info);
    match name {
        "BOOLEAN" if <u8 as sqlx::Type<sqlx::MySql>>::compatible(info) => "TINYINT UNSIGNED",
        "BINARY" if text => "CHAR",
        "VARBINARY" if text => "VARCHAR",
        "TINYBLOB" if text => "TINYTEXT",
        "BLOB" if text => "TEXT",
        "MEDIUMBLOB" if text => "MEDIUMTEXT",
        "LONGBLOB" if text => "LONGTEXT",
        _ => name,
    }
    .to_string()
}

pub enum DecodeError {
    Lua(LuaError),
    Value(Failure),
}

impl From<LuaError> for DecodeError {
    fn from(error: LuaError) -> Self {
        DecodeError::Lua(error)
    }
}

impl From<Failure> for DecodeError {
    fn from(failure: Failure) -> Self {
        DecodeError::Value(failure)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn integers_keep_their_sign() {
        assert_eq!(binary_integer(&[0xff], false), Some(-1));
        assert_eq!(binary_integer(&[0xff], true), Some(255));
        assert_eq!(binary_integer(&[0xff; 8], true), Some(u64::MAX.into()));
        assert_eq!(binary_integer(&[1, 2, 3], true), None);
    }

    #[test]
    fn a_zero_date_does_not_exist() {
        let zero = binary_moment(&[0]).unwrap();
        assert!(!exists(&zero));
        assert_eq!(date_text(&zero, true), "0000-00-00 00:00:00");
        assert!(exists(&binary_moment(&[4, 0xe8, 7, 2, 29]).unwrap()));
        assert_eq!(binary_moment(&[5, 0, 0, 0, 0, 0]), None);
    }

    #[test]
    fn times_are_written_as_text() {
        let time = [12, 1, 1, 0, 0, 0, 2, 3, 4, 5, 0, 0, 0];
        assert_eq!(binary_time(&time).as_deref(), Some("-26:03:04.000005"));
        assert_eq!(binary_time(&[0]).as_deref(), Some("00:00:00"));
    }

    #[test]
    fn text_fractions_are_microseconds() {
        assert_eq!(
            text_moment("2024-01-02 03:04:05.5").map(|m| m.6),
            Some(500_000)
        );
        assert_eq!(text_moment("2024-01"), None);
    }

    #[test]
    fn kinds_follow_the_type_names() {
        assert_eq!(kind("BIGINT UNSIGNED"), Kind::Unsigned);
        assert_eq!(kind("BOOLEAN"), Kind::Signed);
        assert_eq!(kind("VARBINARY"), Kind::Bytes);
        assert_eq!(column_type("INT UNSIGNED"), "int");
    }
}
