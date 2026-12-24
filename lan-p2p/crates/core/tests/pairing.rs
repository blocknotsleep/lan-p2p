//! TLS 回环覆盖手输、扫码、共享邀请和已授权心跳。
use anyhow::Result;
use lan_p2p_core::node::{AuthDenied, Event, Node};
use std::{net::TcpListener, thread};
use tempfile::TempDir;

struct Devices {
    temp: TempDir,
    host: Node,
    mobile: Node,
    listener: TcpListener,
    addr: String,
}

impl Devices {
    fn new() -> Result<Self> {
        let temp = tempfile::tempdir()?;
        let host = Node::open(&temp.path().join("host"))?;
        let mobile = Node::open(&temp.path().join("mobile"))?;
        let listener = TcpListener::bind("127.0.0.1:0")?;
        let addr = listener.local_addr()?.to_string();
        Ok(Self {
            temp,
            host,
            mobile,
            listener,
            addr,
        })
    }

    fn exchange<T>(&self, client: impl FnOnce() -> Result<T>) -> (Result<T>, Result<Event>) {
        let server = self.host.clone();
        thread::scope(|scope| {
            let task = scope.spawn(|| {
                let (tcp, _) = self.listener.accept()?;
                server.handle(
                    tcp,
                    &self.temp.path().join("inbox"),
                    "Desktop",
                    &mut |_, _| {},
                )
            });
            (client(), task.join().unwrap())
        })
    }

    fn denied<T>(&self, client: impl FnOnce() -> Result<T>) {
        let (attempt, host) = self.exchange(client);
        assert!(attempt.is_err() && host.is_err())
    }
}

#[test]
fn code_pairing_grants_presence_and_rejects_reused_invites() -> Result<()> {
    let d = Devices::new()?;
    let (ticket, code) = d.host.invite_both(&d.addr)?;
    assert!(code.len() == 8 && code.bytes().all(|c| c.is_ascii_digit()));
    let (registered, phone) = d.exchange(|| d.mobile.pair_code(&d.addr, &code, "Mobile"));
    assert_eq!(registered?.id, d.host.local_id()?);
    assert_eq!(
        d.mobile.active()?.unwrap().discovery_tag(),
        d.host.discovery_tag()?
    );
    let Event::Paired(phone) = phone? else {
        panic!("expected pairing")
    };
    assert_eq!(phone.id, d.mobile.local_id()?);
    d.denied(|| d.mobile.pair(&ticket, "Mobile"));
    d.denied(|| d.mobile.pair_code(&d.addr, &code, "Mobile"));

    let restarted = Node::open(&d.temp.path().join("mobile"))?;
    let (pong, event) = d.exchange(|| restarted.ping(""));
    assert!(!pong?);
    let Event::Online(online) = event? else {
        panic!("expected presence")
    };
    assert_eq!(phone.id, online.id);
    assert_eq!(phone.expires, online.expires);
    let file = d.temp.path().join("recording.mp4");
    std::fs::write(&file, b"sample")?;
    d.host.offer(&phone.id, &file)?;
    let (pong, event) = d.exchange(|| restarted.ping(""));
    assert!(pong?);
    let Event::Online(online) = event? else {
        panic!("expected presence")
    };
    assert_eq!(online.pending_file(), Some(file.canonicalize()?.as_path()));
    d.host.revoke(&phone.id)?;
    let (pong, event) = d.exchange(|| restarted.ping(""));
    assert!(pong.unwrap_err().is::<AuthDenied>() && event.is_err());
    Ok(())
}

#[test]
fn attempts_are_bounded_and_qr_stays_available() -> Result<()> {
    let d = Devices::new()?;
    let (ticket, code) = d.host.invite_both(&d.addr)?;
    let wrong = if code == "00000000" {
        "11111111"
    } else {
        "00000000"
    };
    for _ in 0..5 {
        d.denied(|| d.mobile.pair_code(&d.addr, wrong, "Mobile"));
    }
    d.denied(|| d.mobile.pair_code(&d.addr, &code, "Mobile"));
    assert!(d.host.peers()?.is_empty() && d.mobile.active()?.is_none());
    let (registered, phone) = d.exchange(|| d.mobile.pair(&ticket, "Mobile"));
    registered?;
    assert!(matches!(phone?, Event::Paired(_)));
    Ok(())
}

#[test]
fn cancelled_and_refreshed_codes_never_authorize_other_devices() -> Result<()> {
    let d = Devices::new()?;
    let (qr, code) = d.host.invite_both(&d.addr)?;
    d.host.cancel_invite()?;
    d.denied(|| d.mobile.pair(&qr, "Other"));
    d.denied(|| d.mobile.pair_code(&d.addr, &code, "Other"));
    let (previous, _) = d.host.invite_both(&d.addr)?;
    let (qr, code) = d.host.invite_both(&d.addr)?;
    d.denied(|| d.mobile.pair(&previous, "Other"));
    assert!(d.host.peers()?.is_empty() && d.mobile.active()?.is_none());
    let (registered, phone) = d.exchange(|| d.mobile.pair(&qr, "Mobile"));
    registered?;
    assert!(matches!(phone?, Event::Paired(_)));
    let other = Node::open(&d.temp.path().join("other"))?;
    d.denied(|| other.pair_code(&d.addr, &code, "Other"));
    assert_eq!(d.host.peers()?.len(), 1);
    Ok(())
}
