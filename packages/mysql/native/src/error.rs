//! What Lua receives when an operation fails. Nothing here holds a parameter, a row value or the password (OQ-111):
//! the server's message is mapped by `hecate.mysql.errors`, which replaces the messages that quote values.

use mlua::prelude::*;
use sqlx::mysql::MySqlDatabaseError;
use sqlx::Error;

const MAX_TEXT: usize = 512;

#[derive(Debug)]
pub struct Failure {
    pub kind: &'static str,
    pub message: String,
    pub reason: Option<&'static str>,
    pub number: Option<u16>,
    pub sqlstate: Option<String>,
}

impl Failure {
    pub fn new(kind: &'static str, message: impl Into<String>) -> Self {
        Failure {
            kind,
            message: message.into(),
            reason: None,
            number: None,
            sqlstate: None,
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
        table.set("sqlstate", self.sqlstate.as_deref())?;
        Ok(table)
    }
}

/// Server or library text made safe to show: no control characters, at most `MAX_TEXT` bytes.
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
            Error::Database(database) => match database.try_downcast::<MySqlDatabaseError>() {
                Ok(server) => Failure {
                    number: Some(server.number()),
                    sqlstate: server.code().map(str::to_string),
                    ..Failure::new("server", clean(server.message()))
                },
                Err(_) => Failure::new("protocol", "unreadable server error"),
            },
            Error::Io(io) => {
                // A certificate refused during the handshake arrives as a transport error.
                let text = clean(&io.to_string());
                if text.contains("invalid peer certificate") {
                    tls_failure(text)
                } else {
                    Failure::new("closed", text)
                }
            }
            Error::Tls(tls) => {
                let text = tls.to_string();
                // The library's message repeats the whole of `tls.ca_pem`, which may be a bundle with a private key.
                if text.starts_with("Invalid certificate ") {
                    tls_failure("a certificate of tls.ca_pem cannot be read".to_string())
                } else {
                    tls_failure(clean(&text))
                }
            }
            Error::Configuration(cause) => {
                let text = cause.to_string();
                if text.contains("RSA") {
                    let message = "a full caching_sha2_password login needs TLS";
                    Failure::new("auth", message).because("rsa_unsupported")
                } else {
                    Failure::new("argument", clean(&text))
                }
            }
            // The library's text may quote what the server sent: it is kept out.
            Error::Protocol(text) if text.contains("authentication plugin") => {
                Failure::new("auth", "unsupported authentication method")
                    .because("unsupported_method")
            }
            Error::Encode(_) => Failure::new("argument", "a parameter cannot be encoded"),
            _ => Failure::new("protocol", "protocol error"),
        }
    }
}

fn tls_failure(text: String) -> Failure {
    let reason = tls_reason(&text);
    Failure::new("tls", text).because(reason)
}

/// The identifiers of `hecate.net` (ADR 0021), from the text of the certificate error.
fn tls_reason(text: &str) -> &'static str {
    let has = |part| text.contains(part);
    if has("does not support TLS") {
        "tls_unsupported"
    } else if has("UnknownIssuer") {
        "untrusted_issuer"
    } else if has("NotValidForName") || has("not valid for name") {
        "name_mismatch"
    } else if has("Expired") {
        "expired"
    } else if has("NotValidYet") {
        "not_yet_valid"
    } else if has("Revoked") {
        "revoked"
    } else {
        "handshake"
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_certificate_the_library_refuses_is_not_repeated() {
        let error = Error::Tls("Invalid certificate -----BEGIN PRIVATE KEY-----MIIEv".into());
        let failure = Failure::from(error);
        assert_eq!(failure.kind, "tls");
        assert!(!failure.message.contains("MIIEv"), "{}", failure.message);
    }
}
