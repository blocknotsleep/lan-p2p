//! 手输短码使用 RustCrypto SPAKE2。角色 ID 绑定叶证书，确认标签绑定当前 TLS 会话。
use crate::store::random;
use anyhow::{Context, Result, ensure};
use hmac::{Hmac, Mac};
use sha2::{Digest, Sha256};
use spake2::{Ed25519Group, Identity, Password, Spake2};

pub const LABEL: &[u8] = b"EXPORTER-lanp2p-code-v1";

pub fn generate() -> Result<String> {
    // 0..=249 内各十进制数字的出现概率一致。
    let mut code = String::with_capacity(8);
    loop {
        for b in random()? {
            if b < 250 {
                code.push(char::from(b'0' + b % 10));
                if code.len() == 8 {
                    return Ok(code);
                }
            }
        }
    }
}

pub enum Role {
    Phone,
    Desktop,
}
impl Role {
    pub fn start(self, code: &str, phone: &[u8], desktop: &[u8]) -> (Exchange, Vec<u8>) {
        let a = Identity::new(&Sha256::digest(phone));
        let b = Identity::new(&Sha256::digest(desktop));
        let password = Password::new(code.as_bytes());
        let (state, hello) = match self {
            Self::Phone => Spake2::<Ed25519Group>::start_a(&password, &a, &b),
            Self::Desktop => Spake2::<Ed25519Group>::start_b(&password, &a, &b),
        };
        (Exchange(state), hello)
    }
}

pub struct Exchange(Spake2<Ed25519Group>);
impl Exchange {
    pub fn finish(self, hello: &[u8], channel: [u8; 32]) -> Result<Proofs> {
        let key = self
            .0
            .finish(hello)
            .map_err(|_| anyhow::anyhow!("配对握手无效"))?;
        let mut mac = Hmac::<Sha256>::new_from_slice(&key).context("无法验证配对")?;
        mac.update(LABEL);
        mac.update(&channel);
        Ok(Proofs(mac))
    }
}

pub struct Proofs(Hmac<Sha256>);
impl Proofs {
    fn mac(&self, role: Role) -> Hmac<Sha256> {
        let mut mac = self.0.clone();
        mac.update(match role {
            Role::Phone => b"phone",
            Role::Desktop => b"desktop",
        });
        mac
    }
    pub fn sign(&self, role: Role) -> [u8; 32] {
        self.mac(role).finalize().into_bytes().into()
    }
    pub fn verify(&self, role: Role, proof: &[u8]) -> Result<()> {
        ensure!(
            self.mac(role).verify_slice(proof).is_ok(),
            "配对码验证失败，请检查电脑地址与 8 位配对码"
        );
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn proofs_bind_both_certificates_channel_and_sender() -> Result<()> {
        for (phone, desktop, channel) in [
            (b"phone", b"desktop", [0; 32]),
            (b"other", b"desktop", [0; 32]),
            (b"phone", b"changed", [0; 32]),
            (b"phone", b"desktop", [1; 32]),
        ] {
            let (a, msg_a) = Role::Phone.start("01234567", b"phone", b"desktop");
            let (b, msg_b) = Role::Desktop.start("01234567", phone, desktop);
            let aa = a.finish(&msg_b, [0; 32])?;
            let bb = b.finish(&msg_a, channel)?;
            let proof = aa.sign(Role::Phone);
            assert!(bb.verify(Role::Desktop, &proof).is_err());
            assert_eq!(
                bb.verify(Role::Phone, &proof).is_ok(),
                phone == b"phone" && desktop == b"desktop" && channel == [0; 32]
            );
        }
        Ok(())
    }
}
