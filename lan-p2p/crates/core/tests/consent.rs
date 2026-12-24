//! Two independent identity stores and real pinned TLS connections. Each exchange
//! uses a fresh connection, just as Android does when acting on a notification.
use anyhow::{Result, ensure};
use lan_p2p_core::node::{Event, Node, Peer, Pending};
use std::{
    fs,
    io::Cursor,
    net::TcpListener,
    sync::atomic::{AtomicBool, Ordering},
    thread,
};
use tempfile::TempDir;

struct Pair {
    dir: TempDir,
    phone: Node,
    desktop: Node,
    listener: TcpListener,
    desktop_id: String,
    phone_id: String,
}

impl Pair {
    fn new() -> Result<Self> {
        let dir = tempfile::tempdir()?;
        let phone = Node::open(&dir.path().join("phone"))?;
        let desktop = Node::open(&dir.path().join("desktop"))?;
        let d = Self {
            desktop_id: desktop.local_id()?,
            phone_id: phone.local_id()?,
            dir,
            phone,
            desktop,
            listener: TcpListener::bind("127.0.0.1:0")?,
        };
        d.pair()?;
        Ok(d)
    }

    fn pair(&self) -> Result<()> {
        let qr = self
            .desktop
            .invite(&self.listener.local_addr()?.to_string())?;
        self.exchange(|| self.phone.pair(&qr, "Redmi"))?;
        Ok(())
    }

    fn run<T>(
        &self,
        mut approve: impl FnMut(&Peer, &str, u64) -> Result<Option<bool>> + Send,
        request: impl FnOnce() -> Result<T>,
    ) -> (Result<T>, Result<Event>) {
        thread::scope(|scope| {
            let server = scope.spawn(move || {
                let (tcp, _) = self.listener.accept()?;
                self.desktop.handle_interactive(
                    tcp,
                    &self.dir.path().join("inbox"),
                    "Mac",
                    &mut |_, _, _, _| {},
                    &mut approve,
                    &mut || Ok(()),
                )
            });
            let result = request();
            (result, server.join().unwrap())
        })
    }

    fn exchange<T>(&self, request: impl FnOnce() -> Result<T>) -> Result<(T, Event)> {
        let (result, server) = self.run(|_, _, _| panic!("unexpected prompt"), request);
        Ok((result?, server?))
    }

    fn offer(&self, file: &str) -> Result<Pending> {
        let path = self.dir.path().join(file);
        fs::write(&path, b"hello")?;
        self.desktop.offer(&self.phone_id, &path)?;
        let (pending, _) = self.exchange(|| self.phone.poll_peer(&self.desktop_id, ""))?;
        let pending = pending.unwrap();
        assert_eq!((pending.name.as_str(), pending.size), (file, 5));
        Ok(pending)
    }
}

#[test]
fn permissions_are_directional_persistent_and_reset_on_repair() -> Result<()> {
    let d = Pair::new()?;
    let original = d.desktop.peers()?[0].expires;
    assert!(!d.desktop.peers()?[0].auto_accept);
    d.desktop.set_preferences(&d.phone_id, " 回归机 ", true)?;
    let desktop = Node::open(&d.dir.path().join("desktop"))?;
    let registered = &desktop.peers()?[0];
    assert_eq!(registered.display_name(), "回归机");
    assert_eq!(registered.expires, original);
    assert!(registered.auto_accept);
    assert!(!d.phone.active()?.unwrap().auto_accept);
    let (_, server) = d.exchange(|| {
        d.phone.send_checked(
            Some(&d.desktop_id),
            "",
            &mut &b"file"[..],
            "test.txt",
            4,
            &mut |_, _| {},
            &mut || Ok(()),
        )
    })?;
    assert!(matches!(server, Event::Received(..)));
    d.pair()?;
    assert!(!d.desktop.peers()?[0].auto_accept);
    Ok(())
}

#[test]
fn prompt_gates_all_bytes_and_can_be_cancelled_before_reading() -> Result<()> {
    let d = Pair::new()?;
    let dir = d
        .dir
        .path()
        .join("inbox")
        .join(lan_p2p_core::node::today_folder()?);
    let mut body = Cursor::new(b"hello");
    for mode in ["reject", "timeout", "cancel", "accept"] {
        let cancelled = AtomicBool::new(false);
        let mut first = true;
        let (client, server) = d.run(
            |peer, name, size| {
                assert_eq!(peer.id, d.phone_id);
                assert_eq!((name, size), ("录屏.mp4", 5));
                assert_eq!(fs::read_dir(&dir)?.count(), 0);
                match mode {
                    "reject" => Ok(Some(false)),
                    "timeout" => anyhow::bail!("等待超时"),
                    "cancel" => {
                        cancelled.store(true, Ordering::Release);
                        Ok(None)
                    }
                    _ => {
                        let accept = !first;
                        first = false;
                        Ok(accept.then_some(true))
                    }
                }
            },
            || {
                d.phone.send_checked(
                    Some(&d.desktop_id),
                    "",
                    &mut body,
                    "录屏.mp4",
                    5,
                    &mut |_, _| {},
                    &mut || {
                        ensure!(!cancelled.load(Ordering::Acquire), "传输已取消");
                        Ok(())
                    },
                )
            },
        );
        if mode == "accept" {
            assert_eq!(client?.size, 5);
            assert!(matches!(server?, Event::Received(..)));
            assert_eq!(fs::read(dir.join("录屏.mp4"))?, b"hello");
        } else {
            assert!(server.is_err());
            let error = client.unwrap_err().to_string();
            assert!(
                error.contains(match mode {
                    "reject" => "拒绝",
                    "timeout" => "超时",
                    _ => "取消",
                }),
                "{error}"
            );
            assert_eq!(body.position(), 0);
            assert_eq!(fs::read_dir(&dir)?.count(), 0);
        }
    }
    Ok(())
}

#[test]
fn decline_and_download_consume_only_the_displayed_request() -> Result<()> {
    let d = Pair::new()?;
    let first = d.offer("a.zip")?;
    let second = d.offer("a.zip")?;
    assert_ne!(first.id, second.id);
    let take = |id: &str| {
        d.phone.receive_from(
            &d.desktop_id,
            "",
            id,
            &d.dir.path().join("received"),
            &mut |_, _| {},
            &mut || Ok(()),
        )
    };
    let decline = |id: &str| d.phone.decline(&d.desktop_id, "", id);
    assert!(d.exchange(|| take(&first.id)).is_err());
    assert!(d.exchange(|| decline(&first.id)).is_err());
    assert_eq!(d.desktop.peers()?[0].pending_info(), Some(second.clone()));
    let (_, event) = d.exchange(|| decline(&second.id))?;
    assert!(matches!(event, Event::Declined(..)));
    assert!(d.desktop.peers()?[0].pending_info().is_none());

    let third = d.offer("b.zip")?;
    d.desktop.cancel_offer(&d.phone_id)?;
    assert!(d.exchange(|| take(&third.id)).is_err());
    let fourth = d.offer("c.zip")?;
    let (received, event) = d.exchange(|| take(&fourth.id))?;
    assert!(matches!(event, Event::Sent(..)));
    assert_eq!(fs::read(received.path.unwrap())?, b"hello");
    assert!(d.exchange(|| take(&fourth.id)).is_err());
    Ok(())
}

impl Pair {
    fn reserve(&self, data: &[u8]) -> Result<lan_p2p_core::node::UploadGrant> {
        use sha2::{Digest, Sha256};
        self.desktop.set_preferences(&self.phone_id, "", true)?;
        let (grant, event) = self.exchange(|| {
            self.phone.reserve_upload(
                &self.desktop_id,
                &self.listener.local_addr()?.to_string(),
                "视频.mov",
                data.len() as u64,
                &hex::encode(Sha256::digest(data)),
                &mut || Ok(()),
            )
        })?;
        assert!(matches!(event, Event::Reserved(_)));
        Ok(grant)
    }

    fn put(
        &self,
        grant: &lan_p2p_core::node::UploadGrant,
        body: &[u8],
        wait: bool,
    ) -> Result<(String, Result<Event>)> {
        use base64::{Engine, engine::general_purpose::STANDARD};
        use rustls::{
            ClientConfig, ClientConnection, RootCertStore, StreamOwned, crypto::aws_lc_rs,
            version::TLS13,
        };
        use std::{
            io::{Read, Write},
            net::TcpStream,
            sync::Arc,
            time::Duration,
        };
        let (response,event) = self.run(|_,_,_|panic!("PUT must not ask for approval again"), || -> Result<String> {
            let mut roots = RootCertStore::empty();
            roots.add(STANDARD.decode(&grant.certificate)?.into())?;
            let config = ClientConfig::builder_with_provider(Arc::new(aws_lc_rs::default_provider()))
                .with_protocol_versions(&[&TLS13])?.with_root_certificates(roots).with_no_client_auth();
            let conn = ClientConnection::new(config.into(), "lan-p2p.local".try_into()?)?;
            let mut addr = self.listener.local_addr()?;
            addr.set_port(grant.upload_port);
            let tcp = TcpStream::connect(addr)?;
            tcp.set_read_timeout(Some(Duration::from_secs(5)))?;
            let mut io = StreamOwned::new(conn,tcp);
            write!(io,"PUT /v1/upload HTTP/1.1\r\nHost: {addr}\r\nAuthorization: Bearer {}\r\nContent-Length: {}\r\n",grant.upload_token,body.len())?;
            if wait {
                io.write_all(b"Expect: 100-continue\r\n\r\n")?;
                io.flush()?;
                let mut reply = [0u8; 25];
                io.read_exact(&mut reply)?;
                if &reply != b"HTTP/1.1 100 Continue\r\n\r\n" {
                    return Ok(String::from_utf8(reply.to_vec())?);
                }
            } else {
                io.write_all(b"\r\n")?;
            }
            io.write_all(body)?;
            io.flush()?;
            let mut reply = String::new();
            io.read_to_string(&mut reply)?;
            Ok(reply)
        });
        Ok((response?, event))
    }

    fn no_files(&self) -> Result<()> {
        let dir = self
            .dir
            .path()
            .join("inbox")
            .join(lan_p2p_core::node::today_folder()?);
        assert_eq!(fs::read_dir(dir)?.count(), 0);
        Ok(())
    }
}

#[test]
fn ios_https_upload_requires_approval_then_consumes_one_capability() -> Result<()> {
    use sha2::{Digest, Sha256};
    let d = Pair::new()?;
    let bytes = vec![0x43; 256 * 1024 + 1];
    let hash = hex::encode(Sha256::digest(&bytes));
    let mut waited = false;
    let (reservation, approved) = d.run(
        move |_, name, size| {
            assert_eq!(name, "视频.mov");
            assert_eq!(size, 256 * 1024 + 1);
            if !waited {
                waited = true;
                Ok(None)
            } else {
                Ok(Some(true))
            }
        },
        || {
            d.phone.reserve_upload(
                &d.desktop_id,
                &d.listener.local_addr()?.to_string(),
                "视频.mov",
                bytes.len() as u64,
                &hash,
                &mut || Ok(()),
            )
        },
    );
    let ticket = reservation?;
    assert!(matches!(approved?, Event::Reserved(_)));
    d.no_files()?;
    let (status, event) = d.put(&ticket, &bytes, true)?;
    assert!(status.starts_with("HTTP/1.1 201 Created\r\n"), "{status}");
    assert!(status.contains(&format!("X-LanP2P-SHA256: {hash}\r\n")));
    let Event::Received(peer, receipt) = event? else {
        anyhow::bail!("missing receipt")
    };
    assert_eq!(peer.id, d.phone_id);
    assert_eq!(receipt.sha256, hash);
    assert_eq!(fs::read(receipt.path.unwrap())?, bytes);
    let (status, event) = d.put(&ticket, &bytes, true)?;
    assert!(event.is_err() && status.starts_with("HTTP/1.1 401"));
    let another = d.reserve(&[])?;
    let (status, event) = d.put(&another, &[], false)?;
    assert!(status.starts_with("HTTP/1.1 201"));
    let Event::Received(_, receipt) = event? else {
        anyhow::bail!("missing receipt")
    };
    assert_eq!(receipt.name, "视频 (1).mov");
    Ok(())
}

#[test]
fn ios_https_rejects_changed_length_digest_revocation_and_repair() -> Result<()> {
    let d = Pair::new()?;
    for (data, expected, wait) in [(&b"ABC"[..], "422", false), (&b"ab"[..], "400", true)] {
        let grant = d.reserve(b"abc")?;
        let (status, event) = d.put(&grant, data, wait)?;
        assert!(
            event.is_err() && status.starts_with(&format!("HTTP/1.1 {expected}")),
            "{status}"
        );
        assert!(d.put(&grant, b"abc", true)?.0.starts_with("HTTP/1.1 401"));
        d.no_files()?;
    }
    for repair in [false, true] {
        let grant = d.reserve(b"abc")?;
        d.desktop.revoke(&d.phone_id)?;
        if repair {
            d.pair()?;
        }
        let (status, event) = d.put(&grant, b"abc", true)?;
        assert!(event.is_err() && status.starts_with("HTTP/1.1 403"));
        d.no_files()?;
        if !repair {
            d.pair()?;
        }
    }
    Ok(())
}
