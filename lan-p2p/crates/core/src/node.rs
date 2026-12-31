//! P1 直连协议。一条 TCP 连接执行一个操作。TLS 外只交换版本和公开证书。
pub use crate::store::{Node, Peer, Pending};
use crate::{
    delivery::{self, Receipt},
    pairing::{self, Role},
    session,
    store::random,
};
use anyhow::{Context, Result, bail, ensure};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as B64};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{
    fs::File,
    io::{Read, Write},
    net::{SocketAddr, TcpStream},
    path::{Path, PathBuf},
    time::Duration,
};

/// None 继续等待，Some(true) 接受，Some(false) 拒绝。
pub type Approve<'a> = dyn FnMut(&Peer, &str, u64) -> Result<Option<bool>> + 'a;
pub enum Approval {
    Accept(Option<String>),
    Reject,
}
pub type ApproveFolder<'a> =
    dyn FnMut(&Peer, &str, u64, Option<&str>) -> Result<Option<Approval>> + 'a;
pub type FileProgress<'a> = dyn FnMut(&Peer, bool, &str, u64, u64) + 'a;

/// Compute this per incoming file, not once when the long-running service starts.
/// Mid-transfer clock changes do not move a file away from its staging directory.
pub fn today_folder() -> Result<String> {
    Ok(time::OffsetDateTime::now_local()
        .context("无法读取本地时区")?
        .date()
        .to_string())
}

pub enum Event {
    Paired(Peer),
    Online(Peer),
    Renamed(Peer),
    Reserved(Peer),
    Declined(Peer),
    Received(Peer, Receipt),
    Sent(Peer, Receipt),
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct UploadGrant {
    pub upload_token: String,
    pub certificate: String,
    pub upload_port: u16,
    pub expires: u64,
}

#[derive(Debug)]
pub struct AuthDenied;

impl std::fmt::Display for AuthDenied {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("对端拒绝请求，邀请或设备授权无效，请重新配对")
    }
}
impl std::error::Error for AuthDenied {}

#[derive(Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case", deny_unknown_fields)]
enum Control {
    Pair { secret: [u8; 32], name: String },
    Code { hello: Vec<u8> },
    Challenge { hello: Vec<u8>, proof: [u8; 32] },
    Confirm { name: String, proof: [u8; 32] },
    CodeDenied,
    Ping,
    Pong { pending: bool },
    Poll {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        name: Option<String>,
    },
    Pending {
        offer: Option<Pending>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        name: Option<String>,
    },
    Accept { id: String },
    Decline { id: String },
    Paired { name: String },
    Upload,
    UploadChecked,
    ReserveUpload { sha256: [u8; 32] },
    Reserved { token: String, expires: u64 },
    Download,
    Ready,
    Denied,
    NoOffer,
    Stale,
}

fn configure(tcp: &TcpStream, seconds: u64) -> Result<()> {
    let timeout = Some(Duration::from_secs(seconds));
    tcp.set_read_timeout(timeout)?;
    tcp.set_write_timeout(timeout)?;
    tcp.set_nodelay(true)?;
    Ok(())
}

fn endpoint(address: &str) -> Result<SocketAddr> {
    let addr: SocketAddr = address
        .trim()
        .parse()
        .context("请输入 IP:端口，例如 192.168.1.8:47831")?;
    ensure!(
        addr.port() != 0 && !addr.ip().is_unspecified() && !addr.ip().is_multicast(),
        "电脑地址无效"
    );
    Ok(addr)
}

fn write_bytes(s: &mut impl Write, bytes: &[u8]) -> Result<()> {
    ensure!(bytes.len() <= 4096, "控制帧过长");
    s.write_all(&(bytes.len() as u16).to_be_bytes())?;
    s.write_all(bytes)?;
    s.flush()?;
    Ok(())
}

fn read_bytes(s: &mut impl Read) -> Result<Vec<u8>> {
    let mut prefix = [0; 2];
    s.read_exact(&mut prefix)
        .context("连接已中断，请确认对端在线")?;
    let len = u16::from_be_bytes(prefix) as usize;
    ensure!((1..=4096).contains(&len), "控制帧长度无效");
    let mut frame = vec![0; len];
    s.read_exact(&mut frame)?;
    Ok(frame)
}

fn write(s: &mut impl Write, msg: Control) -> Result<()> {
    write_bytes(s, &serde_json::to_vec(&msg)?)
}

fn read(s: &mut impl Read) -> Result<Control> {
    let msg: Control =
        serde_json::from_slice(&read_bytes(s)?).map_err(|_| anyhow::anyhow!("控制帧无效"))?;
    match msg {
        Control::CodeDenied => bail!("配对码错误、已失效或尝试次数过多，请在电脑上刷新"),
        Control::Denied => bail!(AuthDenied),
        Control::NoOffer => bail!("电脑暂无待收文件，请先在电脑上选择此设备并发送文件"),
        Control::Stale => bail!("发件方已取消、请求已过期或文件已变更"),
        _ => Ok(msg),
    }
}

fn parse32(encoded: &str) -> Result<[u8; 32]> {
    B64.decode(encoded)?
        .try_into()
        .map_err(|_| anyhow::anyhow!("邀请长度无效"))
}

impl Node {
    /// 每台主机最多有一份有效邀请，新邀请覆盖旧邀请。
    pub fn invite(&self, address: &str) -> Result<String> {
        self.new_invite(address, None)
    }

    /// 扫码和手输共享一次性邀请。短码只保存在这个 Node 和它的克隆中。
    pub fn invite_both(&self, address: &str) -> Result<(String, String)> {
        let code = pairing::generate()?;
        Ok((self.new_invite(address, Some(code.clone()))?, code))
    }

    fn new_invite(&self, address: &str, code: Option<String>) -> Result<String> {
        let address = endpoint(address)?;
        let secret = random()?;
        self.authorize_invite(Sha256::digest(secret).into(), code)?;
        let pin = B64.encode(Sha256::digest(&self.me.cert));
        Ok(format!("lanp2p://{address}/{pin}/{}", B64.encode(secret)))
    }

    fn connect(
        &self,
        address: &str,
        pin: Option<[u8; 32]>,
        heartbeat: bool,
    ) -> Result<(
        rustls::StreamOwned<rustls::ClientConnection, TcpStream>,
        Vec<u8>,
    )> {
        let mut tcp = TcpStream::connect_timeout(
            &endpoint(address)?,
            Duration::from_secs(if heartbeat { 3 } else { 6 }),
        )
        .context("连接电脑失败，请检查电脑地址、监听端口和 Wi-Fi")?;
        configure(&tcp, if heartbeat { 3 } else { 30 })?;
        tcp.write_all(b"LP01")?;
        // 先校验电脑证书指纹，再发送本机公开证书。邀请秘密只在 mTLS 内提交。
        let cert = read_bytes(&mut tcp)?;
        // 手输码分支没有预置证书，必须在 SPAKE2 双方确认后才信任对端。
        if let Some(pin) = pin {
            ensure!(
                <[u8; 32]>::from(Sha256::digest(&cert)) == pin,
                "电脑证书不匹配，请检查地址或重新配对"
            );
        }
        write_bytes(&mut tcp, &self.me.cert)?;
        let channel = session::client(tcp, &self.me, &cert)?;
        Ok((channel, cert))
    }

    pub fn pair(&self, invite: &str, name: &str) -> Result<Peer> {
        Self::validate_name(name)?;
        ensure!(invite.len() <= 512, "邀请过长");
        let mut pieces = invite
            .trim()
            .strip_prefix("lanp2p://")
            .context("请粘贴完整的 lanp2p:// 邀请")?
            .split('/');
        let address = pieces.next().context("缺少电脑地址")?;
        let pin = parse32(pieces.next().context("邀请不完整")?)?;
        let secret = parse32(pieces.next().context("邀请不完整")?)?;
        ensure!(pieces.next().is_none(), "邀请格式无效");
        let (mut io, cert) = self.connect(address, Some(pin), false)?;
        write(
            &mut io,
            Control::Pair {
                secret,
                name: name.into(),
            },
        )?;
        let Control::Paired { name } = read(&mut io)? else {
            bail!("缺少配对回执")
        };
        self.register(cert, &name, address.into(), None)
    }

    pub fn pair_code(&self, address: &str, code: &str, name: &str) -> Result<Peer> {
        Self::validate_name(name)?;
        ensure!(
            code.len() == 8 && code.bytes().all(|c| c.is_ascii_digit()),
            "请输入 8 位数字配对码"
        );
        let address = address.trim();
        let (mut io, cert) = self.connect(address, None, false)?;
        let binding = io
            .conn
            .export_keying_material([0; 32], pairing::LABEL, None)?;
        let (exchange, hello) = Role::Phone.start(code, &self.me.cert, &cert);
        write(&mut io, Control::Code { hello })?;
        let Control::Challenge { hello, proof } = read(&mut io)? else {
            bail!("缺少电脑配对确认")
        };
        let proofs = exchange.finish(&hello, binding)?;
        proofs.verify(Role::Desktop, &proof)?;
        write(
            &mut io,
            Control::Confirm {
                name: name.into(),
                proof: proofs.sign(Role::Phone),
            },
        )?;
        let Control::Paired { name } = read(&mut io)? else {
            bail!("缺少配对回执")
        };
        self.register(cert, &name, address.into(), None)
    }

    fn begin(
        &self,
        peer_id: Option<&str>,
        address: &str,
        request: Control,
    ) -> Result<(impl Read + Write + use<>, Peer, Control)> {
        let peer = self.destination(peer_id)?;
        peer.check()?;
        let addr = if address.trim().is_empty() {
            &peer.address
        } else {
            address.trim()
        };
        let heartbeat = matches!(request, Control::Ping | Control::Poll { .. });
        let reservation = matches!(request, Control::ReserveUpload { .. });
        let (mut io, _) = self.connect(addr, Some(Sha256::digest(&peer.cert).into()), heartbeat)?;
        self.still_authorized(&peer)?;
        peer.check()?;
        write(&mut io, request)?;
        let reply = match read(&mut io) {
            Err(e) if reservation && !e.is::<AuthDenied>() => {
                bail!("无法协商后台上传，请确认电脑在线并更新局域互传");
            }
            result => result?,
        };
        ensure!(
            matches!(
                (heartbeat, &reply),
                (false, Control::Ready) | (true, Control::Pong { .. } | Control::Pending { .. })
            ),
            "缺少对端确认"
        );
        self.update_address(&peer, addr)?;
        Ok((io, peer, reply))
    }

    pub fn ping(&self, address: &str) -> Result<bool> {
        self.ping_peer(None, address)
    }

    /// 指定 ID 时，地址仅作连接候选，不影响首页的默认电脑。
    pub fn ping_peer(&self, peer_id: Option<&str>, address: &str) -> Result<bool> {
        let (_, _, reply) = self.begin(peer_id, address, Control::Ping)?;
        Ok(matches!(reply, Control::Pong { pending: true }))
    }

    pub fn poll_peer(&self, id: &str, address: &str) -> Result<Option<Pending>> {
        self.poll_peer_named(id, address, None).map(|(offer, _)| offer)
    }

    pub fn poll_peer_named(
        &self,
        id: &str,
        address: &str,
        self_name: Option<&str>,
    ) -> Result<(Option<Pending>, Option<String>)> {
        let name = self_name
            .map(str::trim)
            .filter(|n| !n.is_empty() && Self::validate_name(n).is_ok())
            .map(str::to_owned);
        let (_, peer, response) = self.begin(Some(id), address, Control::Poll { name })?;
        let Control::Pending {
            offer,
            name: peer_name,
        } = response
        else {
            bail!("对端未提供待收文件信息")
        };
        if let Some(p) = &offer {
            ensure!(
                delivery::valid_offer_name(&p.name) && Pending::matches(&p.id, &p.name, p.size),
                "待收文件信息无效"
            );
            if let Some(f) = &p.folder {
                ensure!(delivery::valid_offer_name(f), "待收文件分组无效");
            }
        }
        let renamed = if let Some(remote_name) = peer_name {
            match self.update_peer_name(&peer, &remote_name) {
                Ok(true) => Some(remote_name),
                _ => None,
            }
        } else {
            None
        };
        Ok((offer, renamed))
    }

    pub fn decline(&self, id: &str, address: &str, offer_id: &str) -> Result<()> {
        self.begin(
            Some(id),
            address,
            Control::Decline {
                id: offer_id.into(),
            },
        )?;
        Ok(())
    }

    /// The credential is issued after the same receiver approval used by send_checked.
    /// Never retry on the legacy channel if the desktop cannot reserve this upload.
    pub fn reserve_upload(
        &self,
        peer_id: &str,
        address: &str,
        name: &str,
        size: u64,
        sha256: &str,
        check: &mut dyn FnMut() -> Result<()>,
    ) -> Result<UploadGrant> {
        self.reserve_upload_in_folder(peer_id, address, name, size, sha256, None, check)
    }

    #[allow(clippy::too_many_arguments)]
    pub fn reserve_upload_in_folder(
        &self,
        peer_id: &str,
        address: &str,
        name: &str,
        size: u64,
        sha256: &str,
        folder: Option<&str>,
        check: &mut dyn FnMut() -> Result<()>,
    ) -> Result<UploadGrant> {
        check()?;
        ensure!(delivery::valid_offer_name(name), "文件名无效");
        let mut digest = [0; 32];
        hex::decode_to_slice(sha256, &mut digest).context("文件摘要无效")?;
        let port = endpoint(address)?.port();
        let (mut io, peer, _) = self.begin(
            Some(peer_id),
            address,
            Control::ReserveUpload { sha256: digest },
        )?;
        delivery::send_offer_in_folder(&mut io, name, size, folder, &mut || {
            check()?;
            self.still_authorized(&peer)
        })?;
        let Control::Reserved { token, expires } = read(&mut io)? else {
            bail!("未收到后台上传凭证")
        };
        check()?;
        self.still_authorized(&peer)?;
        peer.check()?;
        ensure!(
            token.len() == 64 && token.bytes().all(|b| b.is_ascii_hexdigit()),
            "后台上传凭证无效"
        );
        Ok(UploadGrant {
            upload_token: token,
            upload_port: port,
            certificate: base64::engine::general_purpose::STANDARD.encode(peer.cert),
            expires,
        })
    }

    /// 上传时，收到接收同意前只交换元数据和小型确认帧。
    #[allow(clippy::too_many_arguments)]
    pub fn send_checked(
        &self,
        peer_id: Option<&str>,
        address: &str,
        reader: &mut impl Read,
        name: &str,
        size: u64,
        progress: &mut dyn FnMut(u64, u64),
        check: &mut dyn FnMut() -> Result<()>,
    ) -> Result<Receipt> {
        self.send_checked_in_folder(peer_id, address, reader, name, size, None, progress, check)
    }

    #[allow(clippy::too_many_arguments)]
    pub fn send_checked_in_folder(
        &self,
        peer_id: Option<&str>,
        address: &str,
        reader: &mut impl Read,
        name: &str,
        size: u64,
        folder: Option<&str>,
        progress: &mut dyn FnMut(u64, u64),
        check: &mut dyn FnMut() -> Result<()>,
    ) -> Result<Receipt> {
        check()?;
        let (mut io, peer, _) = self.begin(peer_id, address, Control::UploadChecked)?;
        delivery::send_in_folder(&mut io, reader, name, size, folder, progress, &mut || {
            check()?;
            self.still_authorized(&peer)
        })
    }

    /// 接受时必须携带本机展示或自动认可的那一条请求 ID。正文之前再次验证文件元数据。
    pub fn receive_from(
        &self,
        id: &str,
        address: &str,
        offer_id: &str,
        dir: &Path,
        progress: &mut dyn FnMut(u64, u64),
        check: &mut dyn FnMut() -> Result<()>,
    ) -> Result<Receipt> {
        check()?;
        self.check_inbox(dir)?;
        let (mut io, peer, _) = self.begin(
            Some(id),
            address,
            Control::Accept {
                id: offer_id.into(),
            },
        )?;
        delivery::receive_gated(
            &mut io,
            dir,
            &mut |_, done, total| progress(done, total),
            &mut || {
                check()?;
                self.still_authorized(&peer)
            },
            &mut |name, size| {
                ensure!(
                    Pending::matches(offer_id, name, size),
                    "待收文件与已确认信息不符"
                );
                Ok(Some(true))
            },
            false,
        )
    }

    pub fn send(
        &self,
        address: &str,
        reader: &mut impl Read,
        name: &str,
        size: u64,
        progress: &mut dyn FnMut(u64, u64),
    ) -> Result<Receipt> {
        self.send_to(None, address, reader, name, size, progress)
    }

    /// 即使已经探测过在线状态，发送前也必须重新查验所选电脑的授权和证书。
    pub fn send_to(
        &self,
        peer_id: Option<&str>,
        address: &str,
        reader: &mut impl Read,
        name: &str,
        size: u64,
        progress: &mut dyn FnMut(u64, u64),
    ) -> Result<Receipt> {
        let (mut io, peer, _) = self.begin(peer_id, address, Control::Upload)?;
        delivery::send(&mut io, reader, name, size, progress, &mut || {
            self.still_authorized(&peer)
        })
    }

    pub fn receive(
        &self,
        address: &str,
        dir: &Path,
        progress: &mut dyn FnMut(u64, u64),
    ) -> Result<Receipt> {
        self.check_inbox(dir)?;
        let (mut io, peer, _) = self.begin(None, address, Control::Download)?;
        delivery::receive(&mut io, dir, progress, &mut || self.still_authorized(&peer))
    }
    pub fn handle(
        &self,
        tcp: TcpStream,
        inbox: &Path,
        name: &str,
        progress: &mut dyn FnMut(u64, u64),
    ) -> Result<Event> {
        self.handle_tracked(tcp, inbox, name, &mut |_, _, done, total| {
            progress(done, total)
        })
    }

    pub fn handle_tracked(
        &self,
        tcp: TcpStream,
        inbox: &Path,
        name: &str,
        progress: &mut dyn FnMut(&Peer, bool, u64, u64),
    ) -> Result<Event> {
        // 旧版 CLI serve 明确启用自动收件，图形端必须调用 handle_interactive。
        self.handle_interactive(
            tcp,
            inbox,
            name,
            progress,
            &mut |_, _, _| Ok(Some(true)),
            &mut || Ok(()),
        )
    }

    pub fn handle_interactive(
        &self,
        tcp: TcpStream,
        inbox: &Path,
        name: &str,
        progress: &mut dyn FnMut(&Peer, bool, u64, u64),
        approve: &mut Approve<'_>,
        check: &mut dyn FnMut() -> Result<()>,
    ) -> Result<Event> {
        self.handle_named(
            tcp,
            inbox,
            name,
            &mut |peer, sending, _, done, total| progress(peer, sending, done, total),
            approve,
            check,
        )
    }

    pub fn handle_named(
        &self,
        tcp: TcpStream,
        inbox: &Path,
        name: &str,
        progress: &mut FileProgress<'_>,
        approve: &mut Approve<'_>,
        check: &mut dyn FnMut() -> Result<()>,
    ) -> Result<Event> {
        self.handle_named_with_folder(
            tcp,
            inbox,
            name,
            progress,
            &mut |peer, filename, size, _| match approve(peer, filename, size)? {
                Some(true) => Ok(Some(Approval::Accept(None))),
                Some(false) => Ok(Some(Approval::Reject)),
                None => Ok(None),
            },
            check,
        )
    }

    pub fn handle_named_with_folder(
        &self,
        mut tcp: TcpStream,
        inbox: &Path,
        name: &str,
        progress: &mut FileProgress<'_>,
        approve: &mut ApproveFolder<'_>,
        check: &mut dyn FnMut() -> Result<()>,
    ) -> Result<Event> {
        Self::validate_name(name)?;
        configure(&tcp, 30)?;
        let mut first = [0u8; 1];
        if tcp.peek(&mut first)? == 1 && first[0] == 0x16 {
            return self.handle_https(tcp, inbox, progress, check);
        }
        let mut header = [0; 4];
        tcp.read_exact(&mut header)?;
        ensure!(&header == b"LP01", "未知协议版本");
        write_bytes(&mut tcp, &self.me.cert)?;
        let cert = read_bytes(&mut tcp)?;
        // 候选证书只用于建立加密通道并验证持钥。未授权者只能提交配对邀请。
        let mut io = session::server(tcp, &self.me, &cert)?;
        let request = read(&mut io)?;
        if let Control::Code { hello } = request {
            let pair = (|| -> Result<Peer> {
                let (code, digest) = self.reserve_code()?;
                let binding = io
                    .conn
                    .export_keying_material([0; 32], pairing::LABEL, None)?;
                let (exchange, reply) = Role::Desktop.start(&code, &cert, &self.me.cert);
                let proofs = exchange.finish(&hello, binding)?;
                write(
                    &mut io,
                    Control::Challenge {
                        hello: reply,
                        proof: proofs.sign(Role::Desktop),
                    },
                )?;
                let Control::Confirm { name: phone, proof } = read(&mut io)? else {
                    bail!("缺少手机配对确认")
                };
                proofs.verify(Role::Phone, &proof)?;
                self.register(cert, &phone, String::new(), Some(digest))
            })()
            .inspect_err(|_| {
                let _ = write(&mut io, Control::CodeDenied);
            })?;
            write(&mut io, Control::Paired { name: name.into() })?;
            return Ok(Event::Paired(pair));
        }
        if let Control::Pair {
            secret,
            name: phone,
        } = request
        {
            let peer = self
                .register(
                    cert,
                    &phone,
                    String::new(),
                    Some(Sha256::digest(secret).into()),
                )
                .inspect_err(|_| {
                    let _ = write(&mut io, Control::Denied);
                })?;
            write(&mut io, Control::Paired { name: name.into() })?;
            return Ok(Event::Paired(peer));
        }
        let peer = self.lookup(&cert).inspect_err(|_| {
            let _ = write(&mut io, Control::Denied);
        })?;
        match request {
            Control::Poll { name: peer_name } => {
                let mut renamed = false;
                let mut updated = peer.clone();
                if let Some(remote_name) = peer_name
                    && let Ok(true) = self.update_peer_name(&peer, &remote_name)
                {
                    updated.name = remote_name;
                    renamed = true;
                }
                write(
                    &mut io,
                    Control::Pending {
                        offer: updated.pending_info(),
                        name: Some(name.into()),
                    },
                )?;
                Ok(if renamed {
                    Event::Renamed(updated)
                } else {
                    Event::Online(updated)
                })
            }
            Control::Decline { id } => {
                self.take_offer(&peer, Some(&id)).inspect_err(|_| {
                    let _ = write(&mut io, Control::Stale);
                })?;
                write(&mut io, Control::Ready)?;
                Ok(Event::Declined(peer))
            }
            Control::Ping => {
                write(
                    &mut io,
                    Control::Pong {
                        pending: peer.pending_file().is_some(),
                    },
                )?;
                Ok(Event::Online(peer))
            }
            Control::Upload | Control::UploadChecked | Control::ReserveUpload { .. } => {
                let dir = self.upload_dir(inbox)?;
                write(&mut io, Control::Ready)?;
                // A peer can pause before supplying the metadata. Re-read permissions once
                // on receipt; never convert a dialog already in flight to auto-accept.
                let mut prompted = false;
                let mut chosen_folder: Option<String> = None;
                let mut verify = || {
                    check()?;
                    self.still_authorized(&peer)
                };
                let mut gate =
                    |filename: &str, size, sender_folder: Option<&str>| -> Result<delivery::GateDecision> {
                        peer.check()?;
                        let sender_clean = sender_folder
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                            .map(str::to_owned);
                        if !prompted && peer.auto_accept && self.lookup(&peer.cert)?.auto_accept {
                            let dest = self.upload_dir_named(inbox, sender_clean.as_deref())?;
                            chosen_folder = sender_clean;
                            return Ok(delivery::GateDecision::Accept(dest));
                        }
                        prompted = true;
                        match approve(&peer, filename, size, sender_clean.as_deref())? {
                            Some(Approval::Accept(folder)) => {
                                let clean = folder
                                    .as_deref()
                                    .map(str::trim)
                                    .filter(|s| !s.is_empty())
                                    .map(str::to_owned)
                                    .or(sender_clean);
                                let dest = self.upload_dir_named(inbox, clean.as_deref())?;
                                chosen_folder = clean;
                                Ok(delivery::GateDecision::Accept(dest))
                            }
                            Some(Approval::Reject) => Ok(delivery::GateDecision::Reject),
                            None => Ok(delivery::GateDecision::Wait),
                        }
                    };
                if let Control::ReserveUpload { sha256 } = request {
                    let (file, size, _) =
                        delivery::approve_offer_to(&mut io, &dir, &mut verify, &mut gate, true)?;
                    peer.check()?;
                    let (token, expires) =
                        self.uploads
                            .issue_in_folder(&peer, file, size, sha256, chosen_folder)?;
                    delivery::confirm_offer(&mut io)?;
                    write(&mut io, Control::Reserved { token, expires })?;
                    return Ok(Event::Reserved(peer));
                }
                let receipt = delivery::receive_gated_to(
                    &mut io,
                    &dir,
                    &mut |filename, done, total| progress(&peer, false, filename, done, total),
                    &mut verify,
                    &mut gate,
                    matches!(request, Control::UploadChecked),
                )?;
                Ok(Event::Received(peer, receipt))
            }
            Control::Download | Control::Accept { .. } => {
                let expected = match &request {
                    Control::Accept { id } => Some(id.as_str()),
                    _ => None,
                };
                check()?;
                let offer = self.take_offer(&peer, expected).inspect_err(|_| {
                    let _ = write(
                        &mut io,
                        if expected.is_some() {
                            Control::Stale
                        } else {
                            Control::NoOffer
                        },
                    );
                })?;
                let filename = offer.file_name().context("文件名无效")?;
                progress(&peer, true, &filename, 0, offer.size);
                ensure!(
                    offer.path.canonicalize()? == offer.path && offer.path.is_file(),
                    "待发送文件已变更"
                );
                let mut file = File::open(&offer.path)?;
                let meta = file.metadata()?;
                ensure!(
                    meta.len() == offer.size && meta.modified()? == offer.modified,
                    "文件已变更，请重新指定待发送文件"
                );
                write(&mut io, Control::Ready)?;
                let receipt = delivery::send(
                    &mut io,
                    &mut file,
                    &filename,
                    offer.size,
                    &mut |done, total| progress(&peer, true, &filename, done, total),
                    &mut || {
                        check()?;
                        self.still_authorized(&peer)
                    },
                )?;
                Ok(Event::Sent(peer, receipt))
            }
            _ => bail!("未知请求"),
        }
    }

    pub(crate) fn upload_dir(&self, inbox: &Path) -> Result<PathBuf> {
        let dir = inbox.join(today_folder()?);
        ensure!(!dir.is_symlink(), "日期目录不能是符号链接");
        self.check_inbox(&dir)?;
        let dir = dir.canonicalize()?;
        ensure!(
            dir.parent() == Some(inbox.canonicalize()?.as_path()),
            "接收目录已变更"
        );
        Ok(dir)
    }

    pub(crate) fn upload_dir_named(&self, inbox: &Path, subfolder: Option<&str>) -> Result<PathBuf> {
        let today = self.upload_dir(inbox)?;
        let Some(sub) = subfolder.map(str::trim).filter(|s| !s.is_empty()) else {
            return Ok(today);
        };
        ensure!(
            delivery::valid_offer_name(sub),
            "文件夹名称不合法，请勿包含路径符号或以句点开头"
        );
        let dir = today.join(sub);
        ensure!(!dir.is_symlink(), "子文件夹不能是符号链接");
        self.check_inbox(&dir)?;
        let dir = dir.canonicalize()?;
        ensure!(dir.parent() == Some(today.as_path()), "接收子目录已变更");
        Ok(dir)
    }
}
