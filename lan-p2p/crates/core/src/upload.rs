//! iOS URLSession body transport. One HTTP/1.1 PUT per TLS 1.3 connection.
//! The paired mTLS channel authorizes a single immutable file before this request.
use crate::{
    delivery::{self, Receipt},
    node::{Event, FileProgress, Node, Peer},
    session,
    store::{now, random},
};
use anyhow::{Context, Result, ensure};
use sha2::{Digest, Sha256};
use std::{
    collections::HashMap,
    io::{BufRead, BufReader, Read, Write},
    net::TcpStream,
    path::Path,
    sync::Mutex,
    time::{Duration, Instant},
};

const TTL: Duration = Duration::from_secs(20 * 60);
const MAX_GRANTS: usize = 256;
const MAX_HEAD: usize = 16 * 1024;

struct Reservation {
    peer: Peer,
    name: String,
    size: u64,
    digest: [u8; 32],
    folder: Option<String>,
    issued: Instant,
    expires: u64,
}

impl Reservation {
    fn valid(&self, unix: u64) -> bool {
        unix < self.expires && self.issued.elapsed() < TTL
    }
}

// Only a token fingerprint is retained, and only in this listener's node clones.
// Taking the entry and consuming the capability is one atomic operation.
#[derive(Default)]
pub(crate) struct Reservations(Mutex<HashMap<[u8; 32], Reservation>>);

impl Reservations {
    #[allow(dead_code)]
    pub(crate) fn issue(
        &self,
        peer: &Peer,
        name: String,
        size: u64,
        digest: [u8; 32],
    ) -> Result<(String, u64)> {
        self.issue_in_folder(peer, name, size, digest, None)
    }

    pub(crate) fn issue_in_folder(
        &self,
        peer: &Peer,
        name: String,
        size: u64,
        digest: [u8; 32],
        folder: Option<String>,
    ) -> Result<(String, u64)> {
        let mut permits = self.0.lock().unwrap_or_else(|e| e.into_inner());
        let unix = now()?;
        permits.retain(|_, grant| grant.valid(unix));
        ensure!(permits.len() < MAX_GRANTS, "待上传任务过多");
        let expires = (unix + TTL.as_secs()).min(peer.expires);
        ensure!(unix < expires, "设备授权已过期");
        let token = hex::encode(random()?);
        let key = Sha256::digest(token.as_bytes()).into();
        permits.insert(
            key,
            Reservation {
                peer: peer.clone(),
                name,
                size,
                digest,
                folder,
                issued: Instant::now(),
                expires,
            },
        );
        Ok((token, expires))
    }

    fn take(&self, key: &[u8; 32]) -> Option<Reservation> {
        let grant = self
            .0
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .remove(key)?;
        grant.valid(now().ok()?).then_some(grant)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Failure {
    Malformed,
    Unauthorized,
    Forbidden,
    TooLarge,
    LengthRequired,
    Expectation,
    Cancelled,
    Truncated,
    Digest,
    Storage,
}

impl Failure {
    fn status(self) -> &'static str {
        match self {
            Self::Malformed | Self::Truncated => "400 Bad Request",
            Self::Unauthorized => "401 Unauthorized",
            Self::Forbidden => "403 Forbidden",
            Self::Cancelled => "409 Conflict",
            Self::LengthRequired => "411 Length Required",
            Self::Expectation => "417 Expectation Failed",
            Self::Digest => "422 Unprocessable Content",
            Self::TooLarge => "431 Request Header Fields Too Large",
            Self::Storage => "507 Insufficient Storage",
        }
    }

    fn message(self) -> &'static str {
        match self {
            Self::Malformed => "上传请求或文件长度无效",
            Self::Unauthorized => "上传凭证无效或已过期",
            Self::Forbidden => "设备授权已失效",
            Self::TooLarge => "上传请求头过大",
            Self::LengthRequired => "缺少文件长度",
            Self::Expectation => "未知上传请求",
            Self::Cancelled => "传输已取消",
            Self::Truncated => "文件传输中断",
            Self::Digest => "文件 SHA-256 校验失败",
            Self::Storage => "接收目录不可用、空间不足或写入失败",
        }
    }
}

type HttpResult<T> = Result<T, Failure>;

#[derive(Debug)]
struct Request {
    key: [u8; 32],
    length: u64,
    expect_continue: bool,
}

fn token_char(c: u8) -> bool {
    c.is_ascii_alphanumeric() || b"!#$%&'*+-.^_`|~".contains(&c)
}

// Accept just one narrowly framed request. Never accept transfer-encoding, a
// duplicated framing field, folded fields or a second request on this socket.
fn read_head(input: &mut impl BufRead) -> HttpResult<Request> {
    use Failure::*;
    let mut input = input.take(MAX_HEAD as u64);
    let mut line = Vec::new();
    let mut host = false;
    let mut key = None;
    let mut length = None;
    let mut expect_continue = false;
    let started = Instant::now();
    for index in 0..=65 {
        if started.elapsed() > Duration::from_secs(12) {
            return Err(Truncated);
        }
        line.clear();
        input.read_until(b'\n', &mut line).map_err(|_| Truncated)?;
        if input.limit() == 0 {
            return Err(TooLarge);
        }
        let bytes = line.strip_suffix(b"\r\n").ok_or(Malformed)?;
        if index == 0 {
            if bytes != b"PUT /v1/upload HTTP/1.1" {
                return Err(Malformed);
            }
            continue;
        }
        if bytes.is_empty() {
            if !host {
                return Err(Malformed);
            }
            return Ok(Request {
                key: key.ok_or(Unauthorized)?,
                length: length.ok_or(LengthRequired)?,
                expect_continue,
            });
        }
        let header = std::str::from_utf8(bytes).map_err(|_| Malformed)?;
        let (name, value) = header.split_once(':').ok_or(Malformed)?;
        if name.is_empty()
            || !name.bytes().all(token_char)
            || value.bytes().any(|c| c.is_ascii_control() && c != b'\t')
        {
            return Err(Malformed);
        }
        let value = value.trim_matches([' ', '\t']);
        match name.to_ascii_lowercase().as_str() {
            "host" if !host && !value.is_empty() && !value.contains(char::is_whitespace) => {
                host = true
            }
            "content-length" if length.is_none() && value.bytes().all(|b| b.is_ascii_digit()) => {
                length = Some(value.parse::<u64>().map_err(|_| Malformed)?);
            }
            "authorization" if key.is_none() => {
                let (scheme, value) = value.split_once(' ').ok_or(Unauthorized)?;
                if !scheme.eq_ignore_ascii_case("Bearer")
                    || value.len() != 64
                    || !value.bytes().all(|b| b.is_ascii_hexdigit())
                {
                    return Err(Unauthorized);
                }
                key = Some(Sha256::digest(value.as_bytes()).into());
            }
            "host" | "content-length" | "authorization" | "transfer-encoding"
            | "content-encoding" | "content-range" | "trailer" => return Err(Malformed),
            "expect" if !expect_continue && value.eq_ignore_ascii_case("100-continue") => {
                expect_continue = true;
            }
            "expect" => return Err(Expectation),
            _ => {}
        }
    }
    Err(TooLarge)
}

impl Node {
    pub(crate) fn handle_https(
        &self,
        tcp: TcpStream,
        inbox: &Path,
        progress: &mut FileProgress<'_>,
        check: &mut dyn FnMut() -> Result<()>,
    ) -> Result<Event> {
        tcp.set_read_timeout(Some(Duration::from_secs(10)))?;
        let mut io = BufReader::new(session::https(tcp, &self.me)?);
        let result = self.accept_put(&mut io, inbox, progress, check);
        let stream = io.get_mut();
        // A receipt/close failure after an atomic commit must not hide the file
        // from the desktop UI. The spent capability cannot commit a second copy.
        let response = match &result {
            Ok((_, receipt)) => format!("201 Created\r\nX-LanP2P-SHA256: {}", receipt.sha256),
            Err(Failure::Unauthorized) => "401 Unauthorized\r\nWWW-Authenticate: Bearer".to_owned(),
            Err(e) => e.status().to_owned(),
        };
        let _ = write!(
            stream,
            "HTTP/1.1 {response}\r\nConnection: close\r\nContent-Length: 0\r\nCache-Control: no-store\r\n\r\n"
        );
        stream.conn.send_close_notify();
        let _ = stream.flush();
        let (peer, receipt) = result.map_err(|e| anyhow::anyhow!(e.message()))?;
        Ok(Event::Received(peer, receipt))
    }

    fn accept_put(
        &self,
        io: &mut BufReader<rustls::StreamOwned<rustls::ServerConnection, TcpStream>>,
        inbox: &Path,
        progress: &mut FileProgress<'_>,
        check: &mut dyn FnMut() -> Result<()>,
    ) -> HttpResult<(Peer, Receipt)> {
        use Failure::*;
        let request = read_head(io)?;
        let grant = self.uploads.take(&request.key).ok_or(Unauthorized)?;
        if request.length != grant.size {
            return Err(Malformed);
        }
        let verify = || -> HttpResult<()> {
            check().map_err(|_| Cancelled)?;
            grant.peer.check().map_err(|_| Forbidden)?;
            self.still_authorized(&grant.peer).map_err(|_| Forbidden)?;
            Ok(())
        };
        let mut verify = verify;
        verify()?;
        let dir = self
            .upload_dir_named(inbox, grant.folder.as_deref())
            .map_err(|_| Storage)?;
        if fs2::available_space(&dir).map_err(|_| Storage)? < grant.size {
            return Err(Storage);
        }
        let mut file = tempfile::Builder::new()
            .prefix(".lan-p2p-")
            .suffix(".part")
            .tempfile_in(&dir)
            .map_err(|_| Storage)?;
        let stream = io.get_mut();
        stream
            .sock
            .set_read_timeout(Some(Duration::from_secs(30)))
            .map_err(|_| Truncated)?;
        if request.expect_continue {
            stream
                .write_all(b"HTTP/1.1 100 Continue\r\n\r\n")
                .and_then(|_| stream.flush())
                .map_err(|_| Truncated)?;
        }
        let mut failure = Truncated;
        let digest = delivery::copy_body(
            io,
            &mut file,
            grant.size,
            &mut |done, total| progress(&grant.peer, false, &grant.name, done, total),
            &mut || {
                verify().map_err(|e| {
                    failure = e;
                    anyhow::anyhow!(e.message())
                })
            },
        )
        .map_err(|_| failure)?;
        if digest != grant.digest {
            return Err(Digest);
        }
        file.as_file().sync_all().map_err(|_| Storage)?;
        verify()?;
        let mut reason = Forbidden;
        let name = self
            .while_authorized(&grant.peer, || {
                reason = Storage;
                delivery::commit(file, &dir, &grant.name).context("保存文件失败")
            })
            .map_err(|_| reason)?;
        progress(&grant.peer, false, &name, grant.size, grant.size);
        Ok((
            grant.peer,
            Receipt {
                path: Some(dir.join(&name)),
                name,
                size: grant.size,
                sha256: hex::encode(digest),
            },
        ))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn grants_are_ephemeral_expire_and_have_only_one_winner() -> Result<()> {
        let dir = tempfile::tempdir()?;
        let host = Node::open(dir.path())?;
        let peer = host.register(
            session::Identity::generate()?.cert,
            "iPhone",
            String::new(),
            None,
        )?;
        let grant = || -> Result<[u8; 32]> {
            let (secret, expires) = host.uploads.issue(&peer, "test.txt".into(), 1, [0; 32])?;
            assert!(expires > now()? && expires <= now()? + TTL.as_secs());
            Ok(Sha256::digest(secret.as_bytes()).into())
        };
        let expired = grant()?;
        host.uploads
            .0
            .lock()
            .unwrap()
            .get_mut(&expired)
            .unwrap()
            .expires = now()?;
        assert!(host.uploads.take(&expired).is_none());
        let stale = grant()?;
        host.uploads
            .0
            .lock()
            .unwrap()
            .get_mut(&stale)
            .unwrap()
            .issued -= TTL;
        assert!(host.uploads.take(&stale).is_none());
        let key = grant()?;
        let reopened = Node::open(dir.path())?;
        assert!(reopened.uploads.take(&key).is_none());
        let competing = host.clone();
        std::thread::scope(|scope| {
            let t = scope.spawn(|| competing.uploads.take(&key));
            let result = host.uploads.take(&key);
            assert_ne!(result.is_some(), t.join().unwrap().is_some());
        });
        Ok(())
    }

    #[test]
    fn bounded_framing_requires_one_exact_request() {
        let key = "b2".repeat(32);
        let head = format!(
            "PUT /v1/upload HTTP/1.1\r\nHost: 10.0.0.2:47831\r\nauthorization: Bearer {key}\r\n"
        );
        for (tail, expected) in [
            ("", Failure::LengthRequired),
            (
                "Content-Length: 1\r\nContent-Length: 1\r\n",
                Failure::Malformed,
            ),
            (
                "Content-Length: 1\r\nTransfer-Encoding: chunked\r\n",
                Failure::Malformed,
            ),
            ("Content-Length: -1\r\n", Failure::Malformed),
            (
                "Content-Length: 1\r\n Authorization: bad\r\n",
                Failure::Malformed,
            ),
            (
                "Content-Length: 1\r\nAuthorization: bad\r\n",
                Failure::Malformed,
            ),
            (
                "Content-Length: 1\r\nExpect: something\r\n",
                Failure::Expectation,
            ),
            ("Content-Length: 0\r\nX-A: \0\r\n", Failure::Malformed),
        ] {
            let input = format!("{head}{tail}\r\n");
            assert_eq!(read_head(&mut input.as_bytes()).unwrap_err(), expected);
        }
        let oversized = format!(
            "{head}Content-Length: 1\r\nX: {}\r\n\r\n",
            "A".repeat(MAX_HEAD)
        );
        assert_eq!(
            read_head(&mut oversized.as_bytes()).unwrap_err(),
            Failure::TooLarge
        );
        let request = format!("{head}Content-length: 3\r\nExpect: 100-continue\r\n\r\nabc");
        let mut bytes = request.as_bytes();
        let parsed = read_head(&mut bytes).unwrap();
        assert_eq!(parsed.length, 3);
        assert!(parsed.expect_continue);
        assert_eq!(bytes, b"abc");
    }
}
