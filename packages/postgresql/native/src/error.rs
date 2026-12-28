//! The error `take` returns. It never holds a DETAIL, a CONTEXT, an internal query, a value or the password.

use std::error::Error as _;
use std::io;

use mlua::prelude::*;
use tokio_postgres::error::{DbError, ErrorPosition};
use tokio_postgres::Error;

/// The longest server-provided text kept in a message or hint.
const MAX_TEXT: usize = 512;

#[derive(Debug, Default)]
pub struct Failure {
    pub kind: &'static str,
    pub message: String,
    pub reason: Option<&'static str>,
    /// What the server said: `sqlstate`, `severity`, `hint`, `constraint`, `table`, `column`, `schema`.
    fields: Vec<(&'static str, String)>,
    position: Option<u32>,
}

impl Failure {
    pub fn new(kind: &'static str, message: impl Into<String>) -> Self {
        Failure {
            kind,
            message: message.into(),
            ..Failure::default()
        }
    }

    pub fn because(mut self, reason: &'static str) -> Self {
        self.reason = Some(reason);
        self
    }

    /// The error reported by the server. A data exception (class 22) quotes the value that failed: only the name of the
    /// condition is kept (OQ-111).
    pub fn server(db: &DbError) -> Self {
        let sqlstate = db.code().code().to_string();
        let data = sqlstate.starts_with("22");
        // The parsers of text search values report a syntax error that quotes the value.
        let quoted = sqlstate == "42601"
            && (db.message().contains("tsquery") || db.message().contains("tsvector"));
        let (kind, reason) = if sqlstate.starts_with("28") {
            ("auth", Some("rejected"))
        } else {
            ("server", None)
        };
        let fields = [
            ("severity", Some(db.severity())),
            ("hint", db.hint().filter(|_| !data && !quoted)),
            ("constraint", db.constraint()),
            ("table", db.table()),
            ("column", db.column()),
            ("schema", db.schema()),
        ];
        let mut fields: Vec<_> = fields
            .into_iter()
            .filter_map(|(name, value)| Some((name, clean(value?))))
            .collect();
        let message = if quoted {
            "syntax error in a tsquery or tsvector value".to_string()
        } else if data {
            format!("data exception: {}", condition(&sqlstate))
        } else {
            clean(db.message())
        };
        fields.push(("sqlstate", sqlstate));
        Failure {
            kind,
            reason,
            message,
            fields,
            position: match db.position() {
                Some(ErrorPosition::Original(at)) => Some(*at),
                _ => None,
            },
        }
    }

    pub fn sqlstate(&self) -> Option<&str> {
        let found = self.fields.iter().find(|(name, _)| *name == "sqlstate");
        found.map(|(_, value)| value.as_str())
    }

    pub fn to_table(&self, lua: &Lua) -> LuaResult<LuaTable> {
        let t = lua.create_table()?;
        t.set("kind", self.kind)?;
        t.set("message", self.message.as_str())?;
        t.set("reason", self.reason)?;
        for (name, value) in &self.fields {
            t.set(*name, value.as_str())?;
        }
        t.set("position", self.position)?;
        Ok(t)
    }
}

/// `tokio_postgres::Error` does not expose its kind: apart from `DbError` and `is_closed`, its fixed `Display` text is all
/// there is.
impl From<Error> for Failure {
    fn from(error: Error) -> Self {
        if let Some(db) = error.as_db_error() {
            return Failure::server(db);
        }
        let what = error.to_string();
        let cause = error.source().map(ToString::to_string).unwrap_or_default();
        let full = if cause.is_empty() {
            what.clone()
        } else {
            clean(&format!("{what}: {cause}"))
        };
        match what.as_str() {
            "error performing TLS handshake" => {
                let failure = Failure::new("tls", full);
                match tls_reason(&error, &cause) {
                    Some(reason) => failure.because(reason),
                    None => failure,
                }
            }
            "authentication error" => Failure::new("auth", full).because(match cause.as_str() {
                c if c.starts_with("unsupported") => "unsupported_method",
                "SCRAM verification error" => "server_not_verified",
                _ => "scram_failed",
            }),
            "invalid configuration" if cause == "password missing" => {
                Failure::new("auth", full).because("password_required")
            }
            "invalid configuration" => Failure::new("argument", full),
            "error connecting to server" => Failure::new("connect", full).because("unreachable"),
            "connection closed" | "error communicating with the server" => {
                Failure::new("closed", full)
            }
            w if w.starts_with("error serializing parameter") || w.starts_with("expected ") => {
                Failure::new("argument", full)
            }
            _ => Failure::new("protocol", full),
        }
    }
}

/// The same identifiers as `hecate.net` (ADR 0021), from the variant of the `rustls` error.
fn tls_reason(error: &Error, cause: &str) -> Option<&'static str> {
    use rustls::CertificateError as Cert;
    if cause == "server does not support TLS" {
        return Some("tls_unsupported");
    }
    let tls = error
        .source()?
        .downcast_ref::<io::Error>()?
        .get_ref()?
        .downcast_ref::<rustls::Error>()?;
    let rustls::Error::InvalidCertificate(certificate) = tls else {
        return None;
    };
    match certificate {
        Cert::UnknownIssuer => Some("untrusted_issuer"),
        Cert::NotValidForName | Cert::NotValidForNameContext { .. } => Some("name_mismatch"),
        Cert::NotValidYet | Cert::NotValidYetContext { .. } => Some("not_yet_valid"),
        Cert::Expired | Cert::ExpiredContext { .. } => Some("expired"),
        Cert::Revoked => Some("revoked"),
        _ => None,
    }
}

/// Server text made safe to show: no control characters, at most `MAX_TEXT` bytes.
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

fn condition(sqlstate: &str) -> &'static str {
    match sqlstate {
        "22001" => "string data right truncation",
        "22003" => "numeric value out of range",
        "22007" => "invalid datetime format",
        "22008" => "datetime field overflow",
        "22012" => "division by zero",
        "22021" => "character not in repertoire",
        "22023" => "invalid parameter value",
        "22P02" => "invalid text representation",
        "22P03" => "invalid binary representation",
        "22P05" => "untranslatable character",
        _ => "see the SQLSTATE",
    }
}
