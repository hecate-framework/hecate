//! The transport. The library sends a password in clear text whenever the server asks, with no setting to forbid it, so
//! the sockets are opened here and the plaintext answer of the server is read on its way to the library.

use std::io;
use std::pin::Pin;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::task::{ready, Context, Poll};
use std::time::Duration;

use socket2::{SockRef, TcpKeepalive};
use tokio::io::{AsyncRead, AsyncWrite, ReadBuf};
use tokio::net::TcpStream;

/// The idle time before a keepalive probe, the default of the library for the sockets it opens itself.
const KEEPALIVE_IDLE: Duration = Duration::from_secs(2 * 60 * 60);

pub trait Io: AsyncRead + AsyncWrite + Send + Unpin {}
impl<T: AsyncRead + AsyncWrite + Send + Unpin> Io for T {}

pub type Stream = Box<dyn Io>;

/// Where the server is: a host name or address, or (starting with `/`) the directory of its Unix socket.
#[derive(Clone)]
pub struct Address {
    pub host: String,
    pub port: u16,
}

impl Address {
    pub async fn dial(&self) -> io::Result<Stream> {
        #[cfg(unix)]
        if self.host.starts_with('/') {
            let path = format!("{}/.s.PGSQL.{}", self.host, self.port);
            return Ok(Box::new(tokio::net::UnixStream::connect(path).await?));
        }
        let stream = TcpStream::connect((self.host.as_str(), self.port)).await?;
        stream.set_nodelay(true)?;
        SockRef::from(&stream).set_tcp_keepalive(&TcpKeepalive::new().with_time(KEEPALIVE_IDLE))?;
        Ok(Box::new(stream))
    }
}

/// What the next byte from the server is, as long as it is still in clear text and worth reading.
pub enum Watch {
    /// The one-byte answer to the request for TLS; `required` when anything but `S` must fail.
    TlsAnswer {
        required: bool,
    },
    /// The first message: type, length and, for an authentication request, its code.
    First([u8; 9], usize),
    Done,
}

/// Fails the read that would let the library answer in clear text something it must not: a request for the password, or
/// a refusal of TLS where TLS was used before.
pub struct Guard {
    inner: Stream,
    watch: Watch,
    refused: Arc<AtomicBool>,
}

impl Guard {
    pub fn new(inner: Stream, watch: Watch, refused: Arc<AtomicBool>) -> Self {
        Guard {
            inner,
            watch,
            refused,
        }
    }

    /// True when the bytes must not reach the library.
    fn refuses(&mut self, bytes: &[u8]) -> bool {
        for &byte in bytes {
            match &mut self.watch {
                // What follows `S` is encrypted: the password cannot be read on the wire.
                Watch::TlsAnswer { .. } if byte == b'S' => self.watch = Watch::Done,
                Watch::TlsAnswer { required: true } => return true,
                Watch::TlsAnswer { .. } => self.watch = Watch::First([0; 9], 0),
                Watch::First(head, length) => {
                    head[*length] = byte;
                    *length += 1;
                    if head[0] != b'R' {
                        self.watch = Watch::Done;
                    } else if *length == head.len() {
                        // AuthenticationCleartextPassword is code 3.
                        let cleartext = head[5..] == [0, 0, 0, 3];
                        self.watch = Watch::Done;
                        return cleartext;
                    }
                }
                Watch::Done => break,
            }
        }
        false
    }
}

impl AsyncRead for Guard {
    fn poll_read(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buffer: &mut ReadBuf<'_>,
    ) -> Poll<io::Result<()>> {
        let before = buffer.filled().len();
        ready!(Pin::new(&mut self.inner).poll_read(cx, buffer))?;
        if self.refuses(&buffer.filled()[before..]) {
            self.refused.store(true, Ordering::Relaxed);
            return Poll::Ready(Err(io::ErrorKind::PermissionDenied.into()));
        }
        Poll::Ready(Ok(()))
    }
}

impl AsyncWrite for Guard {
    fn poll_write(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        data: &[u8],
    ) -> Poll<io::Result<usize>> {
        Pin::new(&mut self.inner).poll_write(cx, data)
    }

    fn poll_flush(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.inner).poll_flush(cx)
    }

    fn poll_shutdown(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.inner).poll_shutdown(cx)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn guard(watch: Watch) -> Guard {
        let (stream, _) = tokio::io::duplex(1);
        Guard::new(Box::new(stream), watch, Arc::default())
    }

    #[test]
    fn only_a_cleartext_request_in_clear_text_is_refused() {
        let cleartext = [b'R', 0, 0, 0, 8, 0, 0, 0, 3];
        let sasl = [b'R', 0, 0, 0, 23, 0, 0, 0, 10];
        assert!(guard(Watch::First([0; 9], 0)).refuses(&cleartext));
        assert!(!guard(Watch::First([0; 9], 0)).refuses(&sasl));
        // Split across reads, after the refusal of TLS.
        let mut split = guard(Watch::TlsAnswer { required: false });
        assert!(!split.refuses(b"N"));
        assert!(!split.refuses(&cleartext[..6]));
        assert!(split.refuses(&cleartext[6..]));
        // Encrypted bytes that happen to look like the request.
        let mut tls = guard(Watch::TlsAnswer { required: false });
        assert!(!tls.refuses(b"S"));
        assert!(!tls.refuses(&cleartext));
    }

    #[test]
    fn tls_cannot_be_refused_once_required() {
        assert!(guard(Watch::TlsAnswer { required: true }).refuses(b"N"));
        assert!(!guard(Watch::TlsAnswer { required: true }).refuses(b"S"));
    }
}
