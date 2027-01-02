//! What Lua receives when an operation fails. The message of SQLite names objects (`UNIQUE constraint failed: t.name`),
//! but it can quote a fragment of the statement text (`near "'x'": syntax error`, a `CHECK` expression), and a few
//! messages quote a parameter SQLite could not use (`bad JSON path`, a full-text expression, the file of `ATTACH`), so
//! values can appear in it (OQ-111). The text of the whole statement is never added. `hecate.sqlite.errors` maps the code.

use mlua::prelude::*;
use rusqlite::Error;

const MAX_TEXT: usize = 512;

#[derive(Debug)]
pub struct Failure {
    pub kind: &'static str,
    pub message: String,
    pub reason: Option<&'static str>,
    /// The extended result code of SQLite (<https://sqlite.org/rescode.html>).
    pub number: Option<i32>,
}

impl Failure {
    pub fn new(kind: &'static str, message: impl Into<String>) -> Self {
        Failure {
            kind,
            message: message.into(),
            reason: None,
            number: None,
        }
    }

    pub fn because(mut self, reason: &'static str) -> Self {
        self.reason = Some(reason);
        self
    }

    pub fn to_table(&self, lua: &Lua) -> LuaResult<LuaTable> {
        let table = lua.create_table()?;
        table.set("kind", self.kind)?;
        table.set("message", self.message.as_str())?;
        table.set("reason", self.reason)?;
        table.set("number", self.number)?;
        Ok(table)
    }
}

/// Text made safe to show: no control characters, at most `MAX_TEXT` bytes.
pub fn clean(text: &str) -> String {
    let mut out = String::new();
    for c in text.chars().filter(|c| !c.is_control()) {
        if out.len() + c.len_utf8() > MAX_TEXT {
            break;
        }
        out.push(c);
    }
    out
}

impl From<Error> for Failure {
    fn from(error: Error) -> Self {
        match error {
            Error::SqliteFailure(code, message) => Failure {
                number: Some(code.extended_code.get()),
                ..Failure::new(
                    "server",
                    clean(&message.unwrap_or_else(|| code.to_string())),
                )
            },
            // Not `to_string`: that text quotes the statement, which may hold values (OQ-111).
            Error::SqlInputError { error, msg, .. } => Failure {
                number: Some(error.extended_code.get()),
                ..Failure::new("server", clean(&msg))
            },
            Error::Empty => Failure::new("argument", "the statement is empty"),
            Error::MultipleStatement => Failure::new("argument", "one statement at a time"),
            Error::InvalidParameterCount(given, expected) => Failure::new(
                "argument",
                format!("the statement takes {expected} parameter(s), {given} given"),
            ),
            Error::InvalidParameterName(_) | Error::InvalidQuery | Error::NulError(_) => {
                Failure::new("argument", "the statement cannot be used")
            }
            _ => Failure::new("internal", "unexpected error"),
        }
    }
}
