//! 已配对设备的本地授权策略。调用方须先完成网络身份认证，再传入已验证的指纹。

use sha2::{Digest, Sha256};
use std::fmt;
use std::time::{Duration, SystemTime};

/// 自配对成功起固定 30 天，传输不会续期。
pub const GRANT_TTL: Duration = Duration::from_secs(30 * 24 * 60 * 60);

/// 对端公钥指纹，与设备名称和网络地址无关。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct PeerId(pub [u8; 32]);

impl PeerId {
    /// 输入证书中的完整 DER SubjectPublicKeyInfo，不能用显示名称替代。
    pub fn from_spki(der: &[u8]) -> Self {
        Self(Sha256::digest(der).into())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GrantError {
    PeerMismatch,
    Revoked,
    InvalidTime,
    Expired,
}

impl fmt::Display for GrantError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::PeerMismatch => "设备身份与授权记录不匹配",
            Self::Revoked => "设备授权已撤销",
            Self::InvalidTime => "授权时间超出范围或当前时间早于配对时间",
            Self::Expired => "设备授权已到期",
        })
    }
}

impl std::error::Error for GrantError {}

/// 单个设备的内存授权记录，撤销后需要重新配对才能创建新授权。
#[derive(Debug)]
pub struct Grant {
    peer: PeerId,
    paired_at: SystemTime,
    expires_at: SystemTime,
    revoked: bool,
}

impl Grant {
    pub fn new(peer: PeerId, paired_at: SystemTime) -> Result<Self, GrantError> {
        let expires_at = paired_at
            .checked_add(GRANT_TTL)
            .ok_or(GrantError::InvalidTime)?;
        Ok(Self {
            peer,
            paired_at,
            expires_at,
            revoked: false,
        })
    }

    /// 每次开始新传输时检查，包括复用连接的情形。到期瞬间即拒绝。
    pub fn check(&self, peer: PeerId, now: SystemTime) -> Result<(), GrantError> {
        if peer != self.peer {
            return Err(GrantError::PeerMismatch);
        }
        if self.revoked {
            return Err(GrantError::Revoked);
        }
        if now < self.paired_at {
            return Err(GrantError::InvalidTime);
        }
        if now >= self.expires_at {
            return Err(GrantError::Expired);
        }
        Ok(())
    }

    pub fn expires_at(&self) -> SystemTime {
        self.expires_at
    }

    pub fn revoke(&mut self) {
        self.revoked = true;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::UNIX_EPOCH;

    const PHONE: PeerId = PeerId([1; 32]);
    const TABLET: PeerId = PeerId([2; 32]);
    const SECOND: Duration = Duration::from_secs(1);

    #[test]
    fn checks_do_not_extend_the_thirty_day_window() {
        let start = UNIX_EPOCH + SECOND;
        let end = start + Duration::from_secs(2_592_000);
        let grant = Grant::new(PHONE, start).unwrap();
        assert_eq!(grant.check(PHONE, start), Ok(()));
        assert_eq!(grant.check(PHONE, end - SECOND), Ok(()));
        assert_eq!(grant.expires_at(), end);
        assert_eq!(grant.check(PHONE, end), Err(GrantError::Expired));
        assert_eq!(grant.check(PHONE, end + SECOND), Err(GrantError::Expired));
    }

    #[test]
    fn rejects_another_peer_and_time_before_pairing() {
        let start = UNIX_EPOCH + SECOND;
        let grant = Grant::new(PHONE, start).unwrap();
        assert_eq!(grant.check(TABLET, start), Err(GrantError::PeerMismatch));
        assert_eq!(grant.check(PHONE, UNIX_EPOCH), Err(GrantError::InvalidTime));
    }

    #[test]
    fn revocation_is_idempotent_and_scoped_to_one_grant() {
        let mut phone = Grant::new(PHONE, UNIX_EPOCH).unwrap();
        let tablet = Grant::new(TABLET, UNIX_EPOCH).unwrap();
        phone.revoke();
        phone.revoke();
        assert_eq!(phone.check(PHONE, UNIX_EPOCH), Err(GrantError::Revoked));
        assert_eq!(tablet.check(TABLET, UNIX_EPOCH), Ok(()));
    }
}
