//! The configuration: `tokio_postgres::Config` and the TLS connector, both built before anything is opened.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use mlua::prelude::*;
use rustls::pki_types::pem::PemObject;
use rustls::pki_types::{CertificateDer, PrivateKeyDer, ServerName};
use rustls::{ClientConfig, RootCertStore};
use rustls_platform_verifier::Verifier;
use tokio::io::{AsyncRead, AsyncWrite};
use tokio_postgres::config::SslMode;
use tokio_postgres::tls::{MakeTlsConnect, TlsConnect};
use tokio_postgres::Config;
use tokio_postgres_rustls::MakeRustlsConnect;

use crate::dial::Address;
use crate::error::Failure;

type Rustls<S> = <MakeRustlsConnect as MakeTlsConnect<S>>::TlsConnect;

/// `MakeRustlsConnect`, plus the `server_name` option and a record of whether TLS was used.
#[derive(Clone)]
pub struct Tls {
    inner: MakeRustlsConnect,
    server_name: Option<String>,
    pub used: Arc<AtomicBool>,
}

impl Tls {
    pub fn connector<S>(&self, host: &str) -> Result<Marked<Rustls<S>>, Failure>
    where
        S: AsyncRead + AsyncWrite + Unpin + Send + 'static,
    {
        // A Unix socket has no name and never uses TLS, yet the library asks for a connector.
        let name = match &self.server_name {
            Some(name) => name,
            None if host.starts_with('/') => "localhost",
            None => host,
        };
        // The library validates the name only during the handshake: refuse it before anything is sent.
        ServerName::try_from(name)
            .map_err(|_| Failure::new("tls", "the server name is not a host name or an address"))?;
        let Ok(inner) = MakeTlsConnect::<S>::make_tls_connect(&mut self.inner.clone(), name);
        Ok(Marked(inner, self.used.clone()))
    }
}

pub struct Marked<C>(C, Arc<AtomicBool>);

impl<S, C: TlsConnect<S>> TlsConnect<S> for Marked<C> {
    type Stream = C::Stream;
    type Error = C::Error;
    type Future = C::Future;

    // The library calls this only when the server accepted TLS, and a failed handshake fails the connection.
    fn connect(self, stream: S) -> Self::Future {
        self.1.store(true, Ordering::Relaxed);
        self.0.connect(stream)
    }
}

pub struct Options {
    pub config: Config,
    pub address: Address,
    pub allow_cleartext_auth: bool,
    pub tls: Result<Tls, Failure>,
    pub statement_cache_size: usize,
    pub statement_cache_bytes: usize,
    pub max_rows: Option<usize>,
}

fn malformed(what: &str) -> LuaError {
    LuaError::runtime(format!("postgresql: invalid configuration: {what}"))
}

/// Run-time parameters as the `options` of the startup message: `-c name=value`, spaces and backslashes escaped.
fn run_time_parameters(table: LuaTable) -> LuaResult<String> {
    let mut list = Vec::new();
    for pair in table.pairs::<String, String>() {
        list.push(pair?);
    }
    list.sort();
    let mut out = String::new();
    for (name, value) in list {
        let valid = |c: char| c.is_ascii_alphanumeric() || c == '_' || c == '.';
        if name.is_empty() || !name.chars().all(valid) {
            return Err(malformed("the name of a run-time parameter"));
        }
        out.push_str(" -c ");
        out.push_str(&name);
        out.push('=');
        for c in value.chars() {
            if c.is_ascii_whitespace() || c == '\\' || c == '\x0b' {
                out.push('\\');
            }
            out.push(c);
        }
    }
    Ok(out.trim_start().to_string())
}

pub fn parse(table: &LuaTable) -> LuaResult<Options> {
    let mut config = Config::new();
    let host: String = table.get("host")?;
    let unix = host.starts_with('/');
    if unix && !cfg!(unix) {
        return Err(malformed("Unix-domain sockets are not available here"));
    }
    let name = host.strip_prefix('[').and_then(|h| h.strip_suffix(']'));
    let address = Address {
        host: name.unwrap_or(&host).to_string(),
        port: table.get("port")?,
    };
    config.user(table.get::<String>("user")?);
    if let Some(password) = table.get::<Option<LuaString>>("password")? {
        config.password(&*password.as_bytes());
    }
    if let Some(database) = table.get::<Option<String>>("database")? {
        config.dbname(database);
    }
    if let Some(name) = table.get::<Option<String>>("application_name")? {
        config.application_name(name);
    }
    if let Some(parameters) = table.get::<Option<LuaTable>>("options")? {
        let options = run_time_parameters(parameters)?;
        if !options.is_empty() {
            config.options(options);
        }
    }
    let mode = match table.get::<String>("tls")?.as_str() {
        "disable" => SslMode::Disable,
        "prefer" => SslMode::Prefer,
        "require" => SslMode::Require,
        _ => return Err(malformed("tls")),
    };
    if unix && matches!(mode, SslMode::Require) {
        return Err(malformed("a Unix-domain socket cannot use TLS"));
    }
    config.ssl_mode(if unix { SslMode::Disable } else { mode });
    let pem = |key: &str| -> LuaResult<Option<Vec<u8>>> {
        let value = table.get::<Option<LuaString>>(key)?;
        Ok(value.map(|s| s.as_bytes().to_vec()))
    };
    let (ca, cert, key) = (pem("ca_pem")?, pem("cert_pem")?, pem("key_pem")?);
    let used = !matches!(config.get_ssl_mode(), SslMode::Disable);
    let tls = client_config(used, ca, cert, key).map(|client| Tls {
        inner: MakeRustlsConnect::new(client),
        server_name: table.get("server_name").ok().flatten(),
        used: Arc::default(),
    });
    Ok(Options {
        config,
        address,
        allow_cleartext_auth: table
            .get::<Option<bool>>("allow_cleartext_auth")?
            .unwrap_or(false),
        tls,
        statement_cache_size: table.get("statement_cache_size")?,
        statement_cache_bytes: table.get("statement_cache_bytes")?,
        max_rows: table.get("max_rows")?,
    })
}

/// Verification is always on (ADR 0024): the operating system's store, or only the anchors of `ca_pem`.
fn client_config(
    used: bool,
    ca: Option<Vec<u8>>,
    cert: Option<Vec<u8>>,
    key: Option<Vec<u8>>,
) -> Result<ClientConfig, Failure> {
    let failure = |what: &str, e: &dyn std::fmt::Display| {
        Failure::new("tls", crate::error::clean(&format!("{what}: {e}")))
    };
    // `ring`, the only provider the project uses (OQ-169), as `hecate.net` does.
    #[allow(deprecated)]
    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let builder = ClientConfig::builder_with_provider(provider.clone())
        .with_safe_default_protocol_versions()
        .map_err(|e| failure("TLS", &e))?;
    let certificates = |pem: &[u8], what: &str| {
        let list = CertificateDer::pem_slice_iter(pem)
            .collect::<Result<Vec<_>, _>>()
            .map_err(|e| failure(what, &e))?;
        if list.is_empty() {
            return Err(failure(what, &"no certificate in the PEM data"));
        }
        Ok(list)
    };
    let builder = match ca {
        _ if !used => builder.with_root_certificates(RootCertStore::empty()),
        Some(pem) => {
            let mut store = RootCertStore::empty();
            for certificate in certificates(&pem, "ca_pem")? {
                store.add(certificate).map_err(|e| failure("ca_pem", &e))?;
            }
            builder.with_root_certificates(store)
        }
        None => {
            let verifier =
                Verifier::new(provider).map_err(|e| failure("the system certificate store", &e))?;
            builder
                .dangerous()
                .with_custom_certificate_verifier(Arc::new(verifier))
        }
    };
    match (cert, key) {
        (None, None) => Ok(builder.with_no_client_auth()),
        (Some(cert), Some(key)) => {
            let key = PrivateKeyDer::from_pem_slice(&key).map_err(|e| failure("key_pem", &e))?;
            builder
                .with_client_auth_cert(certificates(&cert, "cert_pem")?, key)
                .map_err(|e| failure("cert_pem", &e))
        }
        _ => Err(Failure::new("argument", "cert_pem and key_pem go together")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_server_name_that_is_no_name_is_refused_before_the_handshake() {
        let tls = Tls {
            inner: MakeRustlsConnect::new(client_config(false, None, None, None).unwrap()),
            server_name: Some("not a name".into()),
            used: Arc::default(),
        };
        let failure = tls
            .connector::<tokio::net::TcpStream>("localhost")
            .err()
            .expect("refused");
        assert_eq!(failure.kind, "tls");
    }
}
