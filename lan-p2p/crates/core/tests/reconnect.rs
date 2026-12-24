//! 发现层只提供候选地址。这里用同一台电脑在不同回环端口上的真实 TLS 会话验证地址迁移。
use anyhow::{Context, Result};
use lan_p2p_core::node::{AuthDenied, Event, Node, Peer};
use std::{
    fs,
    io::ErrorKind,
    net::TcpListener,
    path::{Path, PathBuf},
    thread,
    time::{Duration, Instant},
};

struct Endpoint {
    host: Node,
    inbox: PathBuf,
    listener: TcpListener,
    address: String,
}

impl Endpoint {
    fn start(root: &Path, identity: &str) -> Result<Self> {
        let listener = TcpListener::bind("127.0.0.1:0")?;
        listener.set_nonblocking(true)?;
        Ok(Self {
            host: Node::open(&root.join(identity))?,
            inbox: root.join("inbox"),
            address: listener.local_addr()?.to_string(),
            listener,
        })
    }

    fn exchange<T>(&self, client: impl FnOnce() -> Result<T>) -> (Result<T>, Result<Event>) {
        thread::scope(|scope| {
            let server = scope.spawn(|| {
                // 如果客户端错误地沿用旧地址，测试应失败而非永久阻塞在 accept。
                let deadline = Instant::now() + Duration::from_secs(5);
                loop {
                    match self.listener.accept() {
                        Ok((tcp, _)) => {
                            tcp.set_nonblocking(false)?;
                            return self.host.handle(tcp, &self.inbox, "Mac", &mut |_, _| {});
                        }
                        Err(e)
                            if e.kind() == ErrorKind::WouldBlock && Instant::now() < deadline =>
                        {
                            thread::sleep(Duration::from_millis(2));
                        }
                        Err(e) => return Err(e.into()),
                    }
                }
            });
            (client(), server.join().unwrap())
        })
    }

    fn pair(&self, phone: &Node) -> Result<Peer> {
        let invite = self.host.invite(&self.address)?;
        let (registered, event) = self.exchange(|| phone.pair(&invite, "手机"));
        assert!(matches!(event?, Event::Paired(_)));
        registered
    }
}

fn check_record(state: &Path, expected: &Peer, address: &str) -> Result<Node> {
    let phone = Node::open(state)?;
    let peer = phone.active()?.context("重启后丢失配对")?;
    assert_eq!(peer.address, address);
    assert_eq!(peer.id, expected.id);
    assert_eq!(peer.expires, expected.expires);
    Ok(phone)
}

#[test]
fn verified_move_survives_restart_and_bidirectional_transfer() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let state = temp.path().join("phone");
    let phone = Node::open(&state)?;
    let old = Endpoint::start(temp.path(), "desktop")?;
    let paired = old.pair(&phone)?;
    // 先绑定新端口，防止系统立即复用刚释放的旧端口。
    let new = Endpoint::start(temp.path(), "desktop")?;
    assert_ne!(old.address, new.address);
    drop(old);
    assert!(phone.ping("").is_err());
    let (ping, event) = new.exchange(|| phone.ping(&new.address));
    assert!(!ping?);
    assert!(matches!(event?, Event::Online(_)));

    let phone = check_record(&state, &paired, &new.address)?;
    let body = b"screen recording";
    let (sent, event) = new.exchange(|| {
        phone.send(
            "",
            &mut &body[..],
            "录屏.mp4",
            body.len() as u64,
            &mut |_, _| {},
        )
    });
    let Event::Received(sender, receipt) = event? else {
        panic!("电脑未收到上传文件");
    };
    assert_eq!(sent?.sha256, receipt.sha256);
    let file = receipt.path.context("缺少电脑落盘路径")?;
    assert_eq!(fs::read(&file)?, body);
    new.host.offer(&sender.id, &file)?;
    let downloads = temp.path().join("downloads");
    let (received, event) = new.exchange(|| phone.receive("", &downloads, &mut |_, _| {}));
    assert!(matches!(event?, Event::Sent(..)));
    assert_eq!(fs::read(received?.path.context("缺少手机落盘路径")?)?, body);
    Ok(())
}

#[test]
fn same_name_and_revoked_candidates_cannot_change_cached_address() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let state = temp.path().join("phone");
    let phone = Node::open(&state)?;
    let old = Endpoint::start(temp.path(), "desktop")?;
    let paired = old.pair(&phone)?;
    let impostor = Endpoint::start(temp.path(), "other-desktop")?;
    assert_ne!(impostor.host.local_id()?, paired.id);
    let (ping, event) = impostor.exchange(|| phone.ping(&impostor.address));
    // 证书不符只能表示地址候选无效，不能误报原电脑已撤销授权。
    assert!(!ping.unwrap_err().is::<AuthDenied>());
    assert!(event.is_err());
    let phone = check_record(&state, &paired, &old.address)?;
    let (ping, event) = old.exchange(|| phone.ping(""));
    assert!(!ping?);
    assert!(matches!(event?, Event::Online(_)));

    let new = Endpoint::start(temp.path(), "desktop")?;
    new.host.revoke(&phone.local_id()?)?;
    let (ping, event) = new.exchange(|| phone.ping(&new.address));
    assert!(ping.unwrap_err().is::<AuthDenied>());
    assert!(event.is_err());
    check_record(&state, &paired, &old.address)?;
    Ok(())
}

#[test]
fn selected_non_default_computer_stays_bound_to_its_own_certificate() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let phone_dir = temp.path().join("phone");
    let phone = Node::open(&phone_dir)?;
    let first_dir = temp.path().join("first");
    let first = Endpoint::start(&first_dir, "desktop")?;
    let first_peer = first.pair(&phone)?;
    let default = Endpoint::start(&temp.path().join("second"), "desktop")?;
    let default_peer = default.pair(&phone)?;
    assert_eq!(first_peer.name, default_peer.name);
    assert_ne!(first_peer.id, default_peer.id);
    assert!(first.host.destinations()?.is_empty());
    let phone = Node::open(&phone_dir)?;
    let choices = phone.destinations()?;
    assert_eq!(choices.len(), 2);
    assert_eq!(choices[0].id, default_peer.id);
    assert_eq!(choices[1].id, first_peer.id);

    // 非默认电脑换地址，使用它自己的授权完成心跳，默认电脑保持不变。
    let moved = Endpoint::start(&first_dir, "desktop")?;
    drop(first);
    let id = Some(first_peer.id.as_str());
    let (ping, event) = moved.exchange(|| phone.ping_peer(id, &moved.address));
    assert!(!ping?);
    assert!(matches!(event?, Event::Online(_)));
    assert_eq!(phone.destinations()?[1].address, moved.address);
    assert_eq!(phone.destinations()?[1].expires, first_peer.expires);

    let body = b"targeted transfer";
    let send = |address: &str| {
        phone.send_to(
            id,
            address,
            &mut &body[..],
            "下载.zip",
            body.len() as u64,
            &mut |_, _| {},
        )
    };
    // 即使另一台同名电脑也有授权，目标 ID 和实际证书不符时不得发送。
    let (attempt, wrong) = default.exchange(|| send(&default.address));
    assert!(attempt.is_err() && wrong.is_err());
    assert_eq!(phone.destinations()?[1].address, moved.address);
    let (transfer, correct) = moved.exchange(|| send(""));
    transfer?;
    let Event::Received(_, receipt) = correct? else {
        panic!("指定的电脑未收到文件");
    };
    assert_eq!(fs::read(receipt.path.unwrap())?, body);
    assert!(!default.inbox.exists());

    // 弹窗确认与实际上传之间也可能发生远端撤销、本地解除配对。
    moved.host.revoke(&phone.local_id()?)?;
    let (attempt, rejected) = moved.exchange(|| send(""));
    assert!(attempt.unwrap_err().is::<AuthDenied>() && rejected.is_err());
    phone.revoke(&first_peer.id)?;
    assert_eq!(phone.destinations()?.len(), 1);
    assert!(send("").is_err());
    let phone = check_record(&phone_dir, &default_peer, &default.address)?;
    let (ping, online) = default.exchange(|| phone.ping(""));
    assert!(!ping? && matches!(online?, Event::Online(_)));
    Ok(())
}
