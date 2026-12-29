//! The configuration: `MySqlConnectOptions`, built before anything is opened.

use mlua::prelude::*;
use sqlx::mysql::{MySqlConnectOptions, MySqlSslMode};

pub struct Options {
    pub connect: MySqlConnectOptions,
    pub max_rows: Option<usize>,
}

fn malformed(what: &str) -> LuaError {
    LuaError::runtime(format!("mysql: invalid configuration: {what}"))
}

pub fn parse(config: &LuaTable) -> LuaResult<Options> {
    let text = |key: &str| config.get::<Option<String>>(key);
    let host = text("host")?.ok_or_else(|| malformed("host"))?;
    let user = text("user")?.ok_or_else(|| malformed("user"))?;
    let mode = match text("tls")?.as_deref() {
        Some("disable") => MySqlSslMode::Disabled,
        // Encrypted without verification: the Lua layer allows it for loopback hosts only.
        Some("prefer") => MySqlSslMode::Preferred,
        Some("require") => MySqlSslMode::VerifyIdentity,
        _ => return Err(malformed("tls")),
    };
    // The defaults of the library that change the meaning of statements are turned off; the session is in UTC.
    let mut connect = MySqlConnectOptions::new()
        .username(&user)
        .port(config.get("port")?)
        .ssl_mode(mode)
        .pipes_as_concat(false)
        .no_engine_substitution(false)
        .found_rows(false)
        .statement_cache_capacity(config.get("statement_cache_size")?);
    connect = if host.starts_with('/') {
        connect.socket(&host)
    } else {
        connect.host(&host)
    };
    if let Some(password) = text("password")? {
        connect = connect.password(&password);
    }
    if let Some(database) = text("database")? {
        connect = connect.database(&database);
    }
    if let Some(name) = text("server_name")? {
        connect = connect.tls_sni_servername(&name);
    }
    if let Some(pem) = text("ca_pem")? {
        connect = connect.ssl_ca_from_pem(pem.into_bytes());
    }
    if let Some(pem) = text("cert_pem")? {
        connect = connect.ssl_client_cert_from_pem(pem);
    }
    if let Some(pem) = text("key_pem")? {
        connect = connect.ssl_client_key_from_pem(pem);
    }
    Ok(Options {
        connect,
        max_rows: config.get("max_rows")?,
    })
}
