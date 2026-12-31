//! 跨进程持久化，网络 I/O 期间不持锁。
use crate::session::{self, Identity};
use crate::trust::{GRANT_TTL, Grant};
use anyhow::{Context, Result, ensure};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use sha2::{Digest, Sha256};
use std::{
    fs::{self, File, OpenOptions},
    io::ErrorKind,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard},
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};
use tempfile::NamedTempFile;

pub const INVITE_SECONDS: u64 = 120;
const OFFER_SECONDS: u64 = 120;

#[derive(Clone)]
pub struct Node {
    dir: PathBuf,
    pub(crate) me: Arc<Identity>,
    pub(crate) uploads: Arc<crate::upload::Reservations>,
    code: Arc<Mutex<Option<CodeWindow>>>,
}

// 短码只存在于同一主机进程的内存。磁盘记录只存随机二维码秘密的摘要。
struct CodeWindow {
    code: String,
    digest: [u8; 32],
    started: Instant,
    attempts: u8,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct Peer {
    pub id: String,
    pub name: String,
    /// 本机对这台设备的备注与收件权限。旧版记录默认点按接受。
    #[serde(default)]
    pub nickname: String,
    #[serde(default)]
    pub auto_accept: bool,
    pub address: String,
    pub expires: u64,
    pub(crate) cert: Vec<u8>,
    generation: String,
    offer: Option<Offer>,
}

#[derive(Clone, Serialize, Deserialize)]
pub(crate) struct Offer {
    pub path: PathBuf,
    pub size: u64,
    pub modified: SystemTime,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub display_name: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub folder: Option<String>,
    // 旧版未确认的任务不能被新版自动领取。
    #[serde(default)]
    nonce: [u8; 32],
    #[serde(default)]
    created: u64,
}

/// 只公布接收方可见的元数据。随机 ID 同时绑定本次展示的文件名与长度。
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Pending {
    pub id: String,
    pub name: String,
    pub size: u64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub folder: Option<String>,
}

impl Pending {
    fn request_id(nonce: &[u8; 32], name: &str, size: u64) -> String {
        let digest = Sha256::new()
            .chain_update(nonce)
            .chain_update(size.to_be_bytes())
            .chain_update(name.as_bytes())
            .finalize();
        format!("{}{}", hex::encode(nonce), hex::encode(digest))
    }

    pub(crate) fn matches(id: &str, name: &str, size: u64) -> bool {
        let mut nonce = [0; 32];
        id.len() == 128
            && id.is_ascii()
            && hex::decode_to_slice(&id[..64], &mut nonce).is_ok()
            && Self::request_id(&nonce, name, size) == id
    }
}

impl Offer {
    fn valid_at(&self, time: u64) -> bool {
        self.created > 0
            && (self.created..self.created.saturating_add(OFFER_SECONDS)).contains(&time)
    }

    pub(crate) fn file_name(&self) -> Option<String> {
        if let Some(custom) = &self.display_name {
            return Some(custom.clone());
        }
        self.path.file_name()?.to_str().map(str::to_owned)
    }

    fn pending(&self) -> Option<Pending> {
        let name = self.file_name()?;
        Some(Pending {
            id: Pending::request_id(&self.nonce, &name, self.size),
            name,
            size: self.size,
            folder: self.folder.clone(),
        })
    }

    fn expired_for(peer: &Peer, time: u64) -> bool {
        peer.offer
            .as_ref()
            .is_some_and(|o| !o.valid_at(time) || peer.check().is_err())
    }
}

#[derive(Serialize, Deserialize)]
struct Invitation {
    created: u64,
    digest: [u8; 32],
}

impl Invitation {
    fn check(&self, digest: [u8; 32]) -> Result<()> {
        let age = now()?.checked_sub(self.created).context("邀请时间异常")?;
        ensure!(
            age < INVITE_SECONDS && digest == self.digest,
            "邀请无效或已过期"
        );
        Ok(())
    }
}

#[derive(Default, Serialize, Deserialize)]
struct Registry {
    pending: Option<Invitation>,
    peers: Vec<Peer>,
    active: Option<String>,
}

pub(crate) fn now() -> Result<u64> {
    Ok(SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs())
}

pub(crate) fn random() -> Result<[u8; 32]> {
    let mut bytes = [0u8; 32];
    getrandom::getrandom(&mut bytes).map_err(|_| anyhow::anyhow!("系统随机数不可用"))?;
    Ok(bytes)
}

fn read<T: DeserializeOwned>(path: &Path) -> Result<Option<T>> {
    match File::open(path) {
        Ok(file) => Ok(Some(
            serde_json::from_reader(std::io::BufReader::new(file))
                .context("本机记录损坏，已停止读取")?,
        )),
        Err(e) if e.kind() == ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e.into()),
    }
}

fn save(path: &Path, value: &impl Serialize) -> Result<()> {
    let mut tmp = NamedTempFile::new_in(path.parent().context("缺少设备目录")?)?;
    serde_json::to_writer(&mut tmp, value)?;
    tmp.as_file().sync_all()?;
    tmp.persist(path)?;
    Ok(())
}

fn lock(dir: &Path) -> Result<File> {
    let guard = OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(dir.join("state.lock"))?;
    fs2::FileExt::lock_exclusive(&guard)?;
    Ok(guard)
}

// DNS-SD hint only. Access is still checked against the entire pinned certificate.
fn discovery_tag(id: &str) -> String {
    id.chars().take(16).collect()
}

impl Peer {
    pub fn display_name(&self) -> &str {
        if self.nickname.is_empty() {
            &self.name
        } else {
            &self.nickname
        }
    }

    pub fn pending_info(&self) -> Option<Pending> {
        let offer = self.offer.as_ref()?;
        if !offer.valid_at(now().ok()?) || self.check().is_err() {
            return None;
        }
        offer.pending()
    }

    pub fn discovery_tag(&self) -> String {
        discovery_tag(&self.id)
    }

    pub fn pending_file(&self) -> Option<&Path> {
        let offer = self.offer.as_ref()?;
        (offer.valid_at(now().ok()?) && self.check().is_ok()).then_some(offer.path.as_path())
    }

    pub(crate) fn check(&self) -> Result<()> {
        let start = self
            .expires
            .checked_sub(GRANT_TTL.as_secs())
            .context("授权日期无效")?;
        let paired = UNIX_EPOCH
            .checked_add(Duration::from_secs(start))
            .context("时间越界")?;
        let id = session::peer_id(&self.cert)?;
        ensure!(self.id == hex::encode(id.0), "本地授权身份不匹配");
        Grant::new(id, paired)?.check(id, SystemTime::now())?;
        Ok(())
    }
}

fn select(reg: &Registry, prefix: &str) -> Result<usize> {
    ensure!(prefix.len() >= 12, "请指定至少 12 位设备 ID");
    let mut matches = reg
        .peers
        .iter()
        .enumerate()
        .filter(|(_, p)| p.id.starts_with(prefix));
    let (index, _) = matches.next().context("找不到已配对设备")?;
    ensure!(matches.next().is_none(), "设备 ID 前缀重复，请使用完整 ID");
    Ok(index)
}

impl Node {
    pub fn validate_name(name: &str) -> Result<()> {
        ensure!(
            !name.trim().is_empty()
                && name.len() <= 128
                && !name.chars().any(|c| c.is_control()
                    || matches!(c,'\u{202a}'..='\u{202e}'|'\u{2066}'..='\u{2069}')),
            "设备名称无效"
        );
        Ok(())
    }

    pub fn local_id(&self) -> Result<String> {
        Ok(hex::encode(session::peer_id(&self.me.cert)?.0))
    }

    pub fn discovery_tag(&self) -> Result<String> {
        Ok(discovery_tag(&self.local_id()?))
    }

    pub fn open(state: &Path) -> Result<Self> {
        let mut dirs = fs::DirBuilder::new();
        #[cfg(unix)]
        {
            use std::os::unix::fs::DirBuilderExt;
            dirs.mode(0o700);
        }
        dirs.recursive(true)
            .create(state)
            .context("无法创建设备目录")?;
        let dir = state.canonicalize()?;
        let _guard = lock(&dir)?;
        let path = dir.join("identity.json");
        let me = if let Some(id) = read(&path)? {
            id
        } else {
            ensure!(
                !dir.join("peers.json").exists(),
                "本机密钥已丢失，请使用新设备目录重新配对"
            );
            let id = Identity::generate()?;
            save(&path, &id)?;
            id
        };
        Ok(Self {
            dir,
            me: Arc::new(me),
            uploads: Arc::default(),
            code: Arc::default(),
        })
    }

    fn registry<T>(&self, write: bool, f: impl FnOnce(&mut Registry) -> Result<T>) -> Result<T> {
        let _guard = lock(&self.dir)?;
        let path = self.dir.join("peers.json");
        let mut reg = read(&path)?.unwrap_or_default();
        let output = f(&mut reg)?;
        if write {
            save(&path, &reg)?;
        }
        Ok(output)
    }

    fn code_window(&self) -> Result<MutexGuard<'_, Option<CodeWindow>>> {
        self.code
            .lock()
            .map_err(|_| anyhow::anyhow!("无法读取配对码状态"))
    }

    pub(crate) fn authorize_invite(&self, digest: [u8; 32], code: Option<String>) -> Result<()> {
        let mut window = self.code_window()?;
        self.registry(true, |r| {
            r.pending = Some(Invitation {
                created: now()?,
                digest,
            });
            Ok(())
        })?;
        *window = code.map(|code| CodeWindow {
            code,
            digest,
            started: Instant::now(),
            attempts: 5,
        });
        Ok(())
    }

    pub fn cancel_invite(&self) -> Result<()> {
        let mut window = self.code_window()?;
        self.registry(true, |r| {
            r.pending = None;
            Ok(())
        })?;
        *window = None;
        Ok(())
    }

    // 在发送握手材料之前扣减配额，避免并发连接绕过尝试次数限制。
    pub(crate) fn reserve_code(&self) -> Result<(String, [u8; 32])> {
        let mut window = self.code_window()?;
        let slot = window.as_mut().context("请在电脑上刷新配对码")?;
        ensure!(
            slot.attempts > 0 && slot.started.elapsed().as_secs() < INVITE_SECONDS,
            "请在电脑上刷新配对码"
        );
        self.registry(false, |r| {
            let invitation = r.pending.as_ref().context("邀请已失效")?;
            invitation.check(slot.digest)
        })?;
        slot.attempts -= 1;
        Ok((slot.code.clone(), slot.digest))
    }

    // 主机在同一把锁内校验、消费邀请并写入授权。
    pub(crate) fn register(
        &self,
        cert: Vec<u8>,
        name: &str,
        address: String,
        digest: Option<[u8; 32]>,
    ) -> Result<Peer> {
        Self::validate_name(name)?;
        let id = hex::encode(session::peer_id(&cert)?.0);
        ensure!(cert != self.me.cert, "无法与本机配对");
        let mut window = self.code_window()?;
        let peer = self.registry(true, |r| {
            let current = now()?;
            if let Some(candidate) = digest {
                let pending = r.pending.take().context("邀请已失效")?;
                pending.check(candidate)?;
            } else {
                r.active = Some(id.clone());
            }
            let peer = Peer {
                id,
                name: name.trim().into(),
                nickname: String::new(),
                auto_accept: false,
                address,
                cert,
                expires: current + GRANT_TTL.as_secs(),
                generation: hex::encode(random()?),
                offer: None,
            };
            r.peers.retain(|p| p.id != peer.id);
            r.peers.push(peer.clone());
            Ok(peer)
        })?;
        if digest.is_some() {
            *window = None;
        }
        Ok(peer)
    }

    pub fn peers(&self) -> Result<Vec<Peer>> {
        self.registry(false, |r| Ok(std::mem::take(&mut r.peers)))
    }

    /// 心跳同步对端自报的原名；不覆盖本地手工备注 `nickname`。
    pub fn update_peer_name(&self, peer: &Peer, name: &str) -> Result<bool> {
        let name = name.trim();
        Self::validate_name(name)?;
        if peer.name == name {
            return Ok(false);
        }
        self.registry(true, |r| {
            let Some(current) = r.peers.iter_mut().find(|p| p.generation == peer.generation) else {
                return Ok(false);
            };
            if current.name == name {
                return Ok(false);
            }
            current.name = name.to_owned();
            Ok(true)
        })
    }

    pub fn set_preferences(&self, id: &str, nickname: &str, auto_accept: bool) -> Result<()> {
        let nickname = nickname.trim();
        if !nickname.is_empty() {
            Self::validate_name(nickname)?;
        }
        self.registry(true, |r| {
            let peer = r
                .peers
                .iter_mut()
                .find(|p| p.id == id)
                .context("设备已移除")?;
            peer.check()?;
            peer.nickname = nickname.to_owned();
            peer.auto_accept = auto_accept;
            Ok(())
        })
    }

    /// 本地可用的电脑授权，默认电脑排在前面。是否在线需用各自的身份执行心跳。
    pub fn destinations(&self) -> Result<Vec<Peer>> {
        let mut registry = self.registry(false, |r| Ok(std::mem::take(r)))?;
        registry
            .peers
            .retain(|p| !p.address.is_empty() && p.check().is_ok());
        registry
            .peers
            .sort_by_key(|p| Some(&p.id) != registry.active.as_ref());
        Ok(registry.peers)
    }

    /// 只有未指定 ID 的旧调用才读取默认设备。前缀、地址和设备名不能替代已选 ID。
    pub(crate) fn destination(&self, peer_id: Option<&str>) -> Result<Peer> {
        let Some(id) = peer_id else {
            return self.active()?.context("请先与电脑配对");
        };
        ensure!(id.len() == 64, "请指定完整设备 ID");
        self.peers()?
            .into_iter()
            .find(|p| p.id == id && !p.address.is_empty())
            .context("所选电脑已移除或未配对，请重新选择")
    }

    pub fn active(&self) -> Result<Option<Peer>> {
        self.registry(false, |r| {
            Ok(r.peers
                .iter()
                .find(|p| Some(&p.id) == r.active.as_ref())
                .cloned())
        })
    }

    pub fn forget(&self) -> Result<()> {
        self.registry(true, |r| {
            if let Some(id) = r.active.take() {
                r.peers.retain(|p| p.id != id);
            }
            Ok(())
        })
    }

    pub fn revoke(&self, id: &str) -> Result<()> {
        self.registry(true, |r| {
            let idx = select(r, id)?;
            let peer = r.peers.remove(idx);
            if Some(&peer.id) == r.active.as_ref() {
                r.active = None;
            }
            Ok(())
        })
    }
    pub(crate) fn lookup(&self, cert: &[u8]) -> Result<Peer> {
        let peer = self
            .peers()?
            .into_iter()
            .find(|p| p.cert == cert)
            .context("此设备未配对或已被移除")?;
        peer.check()?;
        Ok(peer)
    }

    // 自然过期允许当前文件完成。撤销或重新配对会使原 generation 失效。
    pub(crate) fn still_authorized(&self, peer: &Peer) -> Result<()> {
        self.registry(false, |r| {
            ensure!(
                r.peers.iter().any(|p| p.generation == peer.generation),
                "设备授权已撤销"
            );
            Ok(())
        })
    }

    /// Serialize the final rename with revoke/re-pair. No network I/O takes place here.
    pub(crate) fn while_authorized<T>(
        &self,
        peer: &Peer,
        commit: impl FnOnce() -> Result<T>,
    ) -> Result<T> {
        self.registry(false, |r| {
            let current = r
                .peers
                .iter()
                .find(|p| p.generation == peer.generation && p.cert == peer.cert)
                .context("设备授权已撤销")?;
            current.check()?;
            commit()
        })
    }

    pub(crate) fn update_address(&self, peer: &Peer, addr: &str) -> Result<()> {
        if addr == peer.address {
            return Ok(());
        }
        self.registry(true, |r| {
            r.peers
                .iter_mut()
                .find(|p| p.generation == peer.generation)
                .context("授权已撤销")?
                .address = addr.into();
            Ok(())
        })
    }

    pub fn check_export(&self, path: &Path) -> Result<()> {
        let path = path.canonicalize()?;
        ensure!(!path.starts_with(&self.dir), "禁止分享设备密钥目录内的文件");
        ensure!(path.is_file(), "请选择普通文件");
        Ok(())
    }

    pub fn offer(&self, id: &str, path: &Path) -> Result<()> {
        self.offer_named(id, path, None)
    }

    pub fn offer_named(&self, id: &str, path: &Path, custom_name: Option<&str>) -> Result<()> {
        self.offer_in_folder(id, path, custom_name, None)
    }

    pub fn offer_in_folder(
        &self,
        id: &str,
        path: &Path,
        custom_name: Option<&str>,
        folder: Option<&str>,
    ) -> Result<()> {
        let path = path.canonicalize()?;
        self.check_export(&path)?;
        let meta = path.metadata()?;
        ensure!(meta.is_file(), "请选择普通文件");
        let display_name = match custom_name.map(str::trim).filter(|s| !s.is_empty()) {
            Some(custom) => {
                ensure!(
                    crate::delivery::valid_offer_name(custom),
                    "文件名不适合跨平台保存，请改名后重试"
                );
                Some(custom.to_owned())
            }
            None => {
                let name = path
                    .file_name()
                    .and_then(|s| s.to_str())
                    .context("文件名无效")?;
                ensure!(
                    crate::delivery::valid_offer_name(name),
                    "文件名不适合跨平台保存，请改名后重试"
                );
                None
            }
        };
        let clean_folder = match folder.map(str::trim).filter(|s| !s.is_empty()) {
            Some(f) => {
                ensure!(
                    crate::delivery::valid_offer_name(f),
                    "分组文件夹名称不适合跨平台保存，请改名后重试"
                );
                Some(f.to_owned())
            }
            None => None,
        };
        let offer = Offer {
            path,
            size: meta.len(),
            modified: meta.modified()?,
            display_name,
            folder: clean_folder,
            nonce: random()?,
            created: now()?,
        };
        self.registry(true, |r| {
            let idx = select(r, id)?;
            r.peers[idx].check()?;
            r.peers[idx].offer = Some(offer);
            Ok(())
        })
    }

    pub fn cancel_offer(&self, id: &str) -> Result<()> {
        self.registry(true, |r| {
            let idx = select(r, id)?;
            r.peers[idx].offer = None;
            Ok(())
        })
    }

    /// 常驻桌面进程定时调用。无任务过期时避免改写磁盘。
    pub fn expire_offers(&self) -> Result<Vec<Peer>> {
        let time = now()?;
        if !self.registry(false, |r| {
            Ok(r.peers.iter().any(|p| Offer::expired_for(p, time)))
        })? {
            return Ok(Vec::new());
        }
        self.registry(true, |r| {
            let mut removed = Vec::new();
            let time = now()?;
            for peer in &mut r.peers {
                if Offer::expired_for(peer, time) {
                    removed.push(peer.clone());
                    peer.offer = None;
                }
            }
            Ok(removed)
        })
    }

    pub(crate) fn take_offer(&self, peer: &Peer, expected: Option<&str>) -> Result<Offer> {
        self.registry(true, |r| {
            let p = r
                .peers
                .iter_mut()
                .find(|p| p.generation == peer.generation)
                .context("授权已撤销")?;
            p.check()?;
            let offer = p.offer.take().context("电脑暂无待收文件")?;
            ensure!(offer.valid_at(now()?), "请求已过期");
            if let Some(id) = expected {
                ensure!(
                    offer.pending().is_some_and(|info| info.id == id),
                    "待收文件已变更"
                );
            }
            Ok(offer)
        })
    }

    pub fn check_inbox(&self, dir: &Path) -> Result<()> {
        fs::create_dir_all(dir)?;
        ensure!(
            !dir.canonicalize()?.starts_with(&self.dir),
            "请将接收目录和设备密钥目录分开"
        );
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn legacy_preferences_and_expired_offers_fail_closed() -> Result<()> {
        let root = tempfile::tempdir()?;
        let host = Node::open(&root.path().join("desktop"))?;
        let peer = host.register(Identity::generate()?.cert, "phone", String::new(), None)?;
        let file = root.path().join("test.mp4");
        fs::write(&file, b"data")?;
        host.offer(&peer.id, &file)?;
        let pending = host.peers()?[0].pending_info().unwrap();
        assert!(Pending::matches(&pending.id, "test.mp4", 4));
        assert!(!Pending::matches(&pending.id, "test.mp4", 3));
        assert!(!Pending::matches(&pending.id, "changed.mp4", 4));
        host.registry(true, |r| {
            r.peers[0].offer.as_mut().unwrap().created -= OFFER_SECONDS;
            Ok(())
        })?;
        assert!(host.take_offer(&peer, Some(&pending.id)).is_err());
        assert!(host.peers()?[0].pending_info().is_none());
        assert_eq!(host.expire_offers()?.len(), 1);
        assert!(host.expire_offers()?.is_empty());

        host.offer(&peer.id, &file)?;
        let mut old = serde_json::to_value(&host.peers()?[0])?;
        let object = old.as_object_mut().unwrap();
        object.remove("auto_accept");
        object.remove("nickname");
        let old_offer = object["offer"].as_object_mut().unwrap();
        old_offer.remove("created");
        old_offer.remove("nonce");
        let legacy: Peer = serde_json::from_value(old)?;
        assert!(
            legacy.nickname.is_empty() && !legacy.auto_accept && legacy.pending_info().is_none()
        );
        Ok(())
    }
    #[test]
    fn destinations_exclude_expired_grants_and_require_complete_ids() -> Result<()> {
        let root = tempfile::tempdir()?;
        let phone = Node::open(root.path())?;
        let peer = phone.register(
            Identity::generate()?.cert,
            "Mac",
            "127.0.0.1:47831".into(),
            None,
        )?;
        for bad in ["", &peer.id[..12], &"0".repeat(64)] {
            assert!(phone.destination(Some(bad)).is_err());
        }
        assert_eq!(phone.destinations()?.len(), 1);
        phone.registry(true, |r| {
            r.peers[0].expires = now()?;
            Ok(())
        })?;
        assert!(phone.destinations()?.is_empty());
        let error = phone.ping_peer(Some(&peer.id), "").unwrap_err();
        assert_eq!(
            error.downcast_ref::<crate::trust::GrantError>(),
            Some(&crate::trust::GrantError::Expired)
        );
        Ok(())
    }

    #[test]
    fn invitations_expire_and_wrong_secrets_do_not_consume_them() -> Result<()> {
        let root = tempfile::tempdir()?;
        let host = Node::open(root.path())?;
        let phone = Identity::generate()?;
        host.authorize_invite([2; 32], Some("01234567".to_owned()))?;
        assert!(
            host.register(phone.cert.clone(), "phone", String::new(), Some([1; 32]))
                .is_err()
        );
        host.registry(true, |r| {
            r.pending.as_mut().unwrap().created -= INVITE_SECONDS;
            Ok(())
        })?;
        assert!(
            host.register(phone.cert, "phone", String::new(), Some([2; 32]))
                .is_err()
        );
        assert!(host.peers()?.is_empty());
        assert!(host.reserve_code().is_err());
        Ok(())
    }

    #[test]
    fn custom_offer_name_and_peer_rename_and_subfolder() -> Result<()> {
        let root = tempfile::tempdir()?;
        let host = Node::open(&root.path().join("desktop"))?;
        let phone = Identity::generate()?;
        let peer = host.register(phone.cert, "iPhone", String::new(), None)?;
        host.set_preferences(&peer.id, "主力机", false)?;

        // Heartbeat rename updates peer.name without clobbering nickname.
        assert!(host.update_peer_name(&peer, "瀚文的 iPhone 13 Pro")?);
        let updated = host.peers()?.into_iter().find(|p| p.id == peer.id).unwrap();
        assert_eq!(updated.name, "瀚文的 iPhone 13 Pro");
        assert_eq!(updated.nickname, "主力机");
        assert!(!host.update_peer_name(&updated, "瀚文的 iPhone 13 Pro")?);

        // Custom display name for single-file offer matches Pending ID.
        let file = root.path().join("Screenshot_001.png");
        fs::write(&file, b"png-bytes")?;
        host.offer_named(&peer.id, &file, Some("支付页Bug.png"))?;
        let pending = host
            .peers()?
            .into_iter()
            .find(|p| p.id == peer.id)
            .unwrap()
            .pending_info()
            .unwrap();
        assert_eq!(pending.name, "支付页Bug.png");
        assert!(pending.folder.is_none());
        assert!(Pending::matches(&pending.id, "支付页Bug.png", 9));
        assert!(host.offer_named(&peer.id, &file, Some("../evil.png")).is_err());

        // Offer with safe group folder propagates folder in Pending and rejects traversal.
        host.offer_in_folder(&peer.id, &file, Some("走查_01.png"), Some("设计评审"))?;
        let grouped = host
            .peers()?
            .into_iter()
            .find(|p| p.id == peer.id)
            .unwrap()
            .pending_info()
            .unwrap();
        assert_eq!(grouped.name, "走查_01.png");
        assert_eq!(grouped.folder.as_deref(), Some("设计评审"));
        assert!(Pending::matches(&grouped.id, "走查_01.png", 9));
        assert!(host.offer_in_folder(&peer.id, &file, None, Some("../evil")).is_err());
        assert!(host.offer_in_folder(&peer.id, &file, None, Some("a/b")).is_err());
        assert!(host.offer_in_folder(&peer.id, &file, None, Some(".hidden")).is_err());

        // Safe subfolder creation under today's folder.
        let inbox = root.path().join("inbox");
        let sub = host.upload_dir_named(&inbox, Some("设计评审"))?;
        assert_eq!(sub.file_name().and_then(|s| s.to_str()), Some("设计评审"));
        assert!(sub.is_dir());
        assert!(host.upload_dir_named(&inbox, Some("../escape")).is_err());
        assert!(host.upload_dir_named(&inbox, Some("a/b")).is_err());
        assert!(host.upload_dir_named(&inbox, Some(".hidden")).is_err());
        Ok(())
    }
}
