//! Parameters to SQLite and values from it. A result is copied into owned memory by the worker (`ResultData`) and turned
//! into Lua tables by `take`, on the Lua thread: Lua state is never touched from the worker.

use mlua::prelude::*;
use rusqlite::types::ValueRef;

use crate::error::Failure;

/// A parameter.
#[derive(Debug, PartialEq)]
pub enum Value {
    Null,
    Int(i64),
    Real(f64),
    Text(String),
    Blob(Vec<u8>),
}

impl Value {
    /// A Lua value: nil and the `null` sentinel are NULL, a boolean is 0 or 1, a string is TEXT when it is UTF-8 and
    /// a BLOB otherwise. NaN is refused: SQLite would store it as NULL.
    pub fn from_lua(value: LuaValue, null: &LuaValue) -> Result<Value, Failure> {
        if value == *null {
            return Ok(Value::Null);
        }
        match value {
            LuaValue::Nil => Ok(Value::Null),
            LuaValue::Boolean(v) => Ok(Value::Int(i64::from(v))),
            LuaValue::Integer(v) => Ok(Value::Int(v)),
            LuaValue::Number(v) if v.is_nan() => Err(Failure::new("argument", "SQLite has no NaN")),
            LuaValue::Number(v) => Ok(Value::Real(v)),
            LuaValue::String(v) => Ok(match std::str::from_utf8(&v.as_bytes()) {
                Ok(text) => Value::Text(text.to_string()),
                Err(_) => Value::Blob(v.as_bytes().to_vec()),
            }),
            other => Err(Failure::new(
                "argument",
                format!("a parameter of type {} cannot be bound", other.type_name()),
            )),
        }
    }
}

impl Value {
    /// The value as SQLite binds it (`ValueRef` is a `ToSql`).
    pub fn as_ref(&self) -> ValueRef<'_> {
        match self {
            Value::Null => ValueRef::Null,
            Value::Int(v) => ValueRef::Integer(*v),
            Value::Real(v) => ValueRef::Real(*v),
            Value::Text(v) => ValueRef::Text(v.as_bytes()),
            Value::Blob(v) => ValueRef::Blob(v),
        }
    }
}

/// A value of a result: text and blobs are a range of `ResultData::bytes`.
#[derive(Clone, Copy, Debug)]
pub enum Cell {
    Null,
    Int(i64),
    Real(f64),
    Bytes(usize, usize),
}

/// A result, owned: `cells` holds the rows one after the other, `columns.len()` cells each.
#[derive(Debug, Default)]
pub struct ResultData {
    /// Name and declared type (`sqlite3_column_decltype`; none for an expression or an aggregate).
    pub columns: Vec<(String, Option<String>)>,
    pub cells: Vec<Cell>,
    pub bytes: Vec<u8>,
    pub affected: u64,
    pub last_insert_id: Option<i64>,
}

impl ResultData {
    pub fn rows(&self) -> usize {
        self.cells
            .len()
            .checked_div(self.columns.len())
            .unwrap_or(0)
    }

    pub fn push(&mut self, value: ValueRef<'_>) {
        self.cells.push(match value {
            ValueRef::Null => Cell::Null,
            ValueRef::Integer(v) => Cell::Int(v),
            ValueRef::Real(v) => Cell::Real(v),
            ValueRef::Text(b) | ValueRef::Blob(b) => {
                let start = self.bytes.len();
                self.bytes.extend_from_slice(b);
                Cell::Bytes(start, b.len())
            }
        });
    }
}

/// What the Lua layer gives to build values with (`null`).
pub struct Constructors {
    pub null: LuaValue,
}

impl Constructors {
    pub fn new(table: &LuaTable) -> LuaResult<Constructors> {
        Ok(Constructors {
            null: table.get("null")?,
        })
    }

    /// The columns (`{ { name =, type? }, ... }`) and the tuples, reachable by position and by name.
    pub fn result(&self, lua: &Lua, data: &ResultData) -> LuaResult<(LuaTable, LuaTable)> {
        let width = data.columns.len();
        let metadata = lua.create_table_with_capacity(width, 0)?;
        let mut names = Vec::with_capacity(width);
        for (i, (name, declared)) in data.columns.iter().enumerate() {
            let name = lua.create_string(name)?;
            let column = lua.create_table_with_capacity(0, 2)?;
            column.raw_set("name", &name)?;
            if let Some(declared) = declared {
                column.raw_set("type", declared.as_str())?;
            }
            metadata.raw_set(i + 1, column)?;
            names.push(name);
        }
        let tuples = lua.create_table_with_capacity(data.rows(), 0)?;
        if width > 0 {
            for (n, row) in data.cells.chunks_exact(width).enumerate() {
                let tuple = lua.create_table_with_capacity(width, width)?;
                for (i, cell) in row.iter().enumerate() {
                    let value = match *cell {
                        Cell::Null => self.null.clone(),
                        Cell::Int(v) => LuaValue::Integer(v),
                        Cell::Real(v) => LuaValue::Number(v),
                        Cell::Bytes(start, len) => {
                            LuaValue::String(lua.create_string(&data.bytes[start..start + len])?)
                        }
                    };
                    tuple.raw_set(&names[i], &value)?;
                    tuple.raw_set(i + 1, value)?;
                }
                tuples.raw_set(n + 1, tuple)?;
            }
        }
        Ok((metadata, tuples))
    }
}
