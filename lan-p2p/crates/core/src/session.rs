//! 双向 TLS 1.3。调用方负责设置 TCP 超时、验证邀请以及检查设备授权。
//! 配对时传入候选证书只证明对端拥有相应私钥，不代表设备已获授权。

use crate::trust::PeerId;
use anyhow::{Context, Result, ensure};
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use rustls::server::{ParsedCertificate, WebPkiClientVerifier};
use rustls::{
    ClientConfig, ClientConnection, CommonState, RootCertStore, ServerConfig, ServerConnection,
    StreamOwned, crypto::aws_lc_rs, version::TLS13,
};
use serde::{Deserialize, Serialize};
use std::net::TcpStream;
use std::sync::Arc;

// 仅用于 X.509 名称验证。TCP 的实际地址可随局域网变化。
const SERVER_NAME: &str = "lan-p2p.local";

/// 仅限本机保存。网络中只交换 cert，key 为 PKCS#8 DER 私钥。
#[derive(Serialize, Deserialize)]
pub struct Identity {
    pub cert: Vec<u8>,
    pub key: Vec<u8>,
}

impl Identity {
    pub fn generate() -> Result<Self> {
        let pair = rcgen::generate_simple_self_signed(vec![SERVER_NAME.to_owned()])?;
        Ok(Self {
            cert: pair.cert.der().to_vec(),
            key: pair.signing_key.serialize_der(),
        })
    }

    fn chain(&self) -> Vec<CertificateDer<'static>> {
        vec![CertificateDer::from(self.cert.clone())]
    }

    fn private_key(&self) -> PrivateKeyDer<'static> {
        PrivatePkcs8KeyDer::from(self.key.clone()).into()
    }
}

/// 提取公钥指纹。仅解析证书，实际持钥证明在握手中完成。
pub fn peer_id(cert: &[u8]) -> Result<PeerId> {
    let der = CertificateDer::from(cert);
    let spki = ParsedCertificate::try_from(&der)?.subject_public_key_info();
    Ok(PeerId::from_spki(spki.as_ref()))
}

fn roots(cert: &[u8]) -> Result<RootCertStore> {
    let mut roots = RootCertStore::empty();
    roots
        .add(CertificateDer::from(cert))
        .context("对端证书无效")?;
    Ok(roots)
}

// 信任锚验证还允许该锚签发的其他证书。只对完全匹配的叶子证书开放应用层。
fn check_leaf(state: &CommonState, expected: &[u8]) -> Result<()> {
    ensure!(!state.is_handshaking(), "TLS 握手未完成");
    let leaf = state
        .peer_certificates()
        .and_then(|chain| chain.first())
        .context("缺少对端证书")?;
    ensure!(leaf.as_ref() == expected, "对端证书与预期不符");
    Ok(())
}

pub fn client(
    tcp: TcpStream,
    me: &Identity,
    server_cert: &[u8],
) -> Result<StreamOwned<ClientConnection, TcpStream>> {
    let config = ClientConfig::builder_with_provider(Arc::new(aws_lc_rs::default_provider()))
        .with_protocol_versions(&[&TLS13])?
        .with_root_certificates(roots(server_cert)?)
        .with_client_auth_cert(me.chain(), me.private_key())?;
    let conn = ClientConnection::new(config.into(), SERVER_NAME.try_into()?)?;
    let mut stream = StreamOwned::new(conn, tcp);
    stream
        .conn
        .complete_io(&mut stream.sock)
        .context("连接对端时 TLS 握手失败")?;
    check_leaf(&stream.conn, server_cert)?;
    Ok(stream)
}

pub fn server(
    tcp: TcpStream,
    me: &Identity,
    client_cert: &[u8],
) -> Result<StreamOwned<ServerConnection, TcpStream>> {
    let provider = Arc::new(aws_lc_rs::default_provider());
    let verifier =
        WebPkiClientVerifier::builder_with_provider(roots(client_cert)?.into(), provider.clone())
            .build()?;
    let config = ServerConfig::builder_with_provider(provider)
        .with_protocol_versions(&[&TLS13])?
        .with_client_cert_verifier(verifier)
        .with_single_cert(me.chain(), me.private_key())?;
    let conn = ServerConnection::new(config.into())?;
    let mut stream = StreamOwned::new(conn, tcp);
    stream
        .conn
        .complete_io(&mut stream.sock)
        .context("接收连接时 TLS 握手失败")?;
    check_leaf(&stream.conn, client_cert)?;
    Ok(stream)
}

/// URLSession uses a pinned server certificate and a single-use capability
/// issued over the separate mutual TLS channel. Never parse LP01 on this path.
pub(crate) fn https(
    tcp: TcpStream,
    me: &Identity,
) -> Result<StreamOwned<ServerConnection, TcpStream>> {
    let mut config = ServerConfig::builder_with_provider(Arc::new(aws_lc_rs::default_provider()))
        .with_protocol_versions(&[&TLS13])?
        .with_no_client_auth()
        .with_single_cert(me.chain(), me.private_key())?;
    config.alpn_protocols = vec![b"http/1.1".to_vec()];
    config.send_tls13_tickets = 0;
    let conn = ServerConnection::new(config.into())?;
    let mut io = StreamOwned::new(conn, tcp);
    io.conn
        .complete_io(&mut io.sock)
        .context("HTTPS 握手失败")?;
    Ok(io)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{Read, Write};
    use std::net::{Ipv4Addr, TcpListener};
    use std::time::Duration;

    fn sockets() -> (TcpStream, TcpStream) {
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
        let outgoing = TcpStream::connect(listener.local_addr().unwrap()).unwrap();
        let (incoming, _) = listener.accept().unwrap();
        let timeout = Some(Duration::from_secs(5));
        for socket in [&outgoing, &incoming] {
            socket.set_read_timeout(timeout).unwrap();
            socket.set_write_timeout(timeout).unwrap();
        }
        (outgoing, incoming)
    }

    #[test]
    fn authenticated_stream_is_bidirectional() {
        let a = Identity::generate().unwrap();
        let b = Identity::generate().unwrap();
        let (outgoing, incoming) = sockets();
        std::thread::scope(|scope| {
            scope.spawn(|| {
                let mut connection = server(incoming, &b, &a.cert).unwrap();
                let mut input = [0; 4];
                connection.read_exact(&mut input).unwrap();
                assert_eq!(&input, b"ping");
                connection.write_all(b"pong").unwrap();
                connection.flush().unwrap();
            });
            let mut connection = client(outgoing, &a, &b.cert).unwrap();
            connection.write_all(b"ping").unwrap();
            connection.flush().unwrap();
            let mut response = [0; 4];
            connection.read_exact(&mut response).unwrap();
            assert_eq!(&response, b"pong");
        });
    }

    #[test]
    fn rejects_an_unregistered_client_certificate() {
        let trusted = Identity::generate().unwrap();
        let unknown = Identity::generate().unwrap();
        let host = Identity::generate().unwrap();
        let (outgoing, incoming) = sockets();
        std::thread::scope(|scope| {
            scope.spawn(|| {
                if let Ok(mut stream) = client(outgoing, &unknown, &host.cert) {
                    // TLS 1.3 客户端可先结束本地握手。保持连接直到服务端作出判断。
                    let _ = stream.read_exact(&mut [0]);
                }
            });
            assert!(server(incoming, &host, &trusted.cert).is_err());
        });
    }

    #[test]
    fn rejects_a_reissued_server_certificate_even_with_the_same_key() {
        let phone = Identity::generate().unwrap();
        let host = Identity::generate().unwrap();
        let key = rcgen::KeyPair::try_from(host.key.as_slice()).unwrap();
        let mut params = rcgen::CertificateParams::new(vec![SERVER_NAME.to_owned()]).unwrap();
        params.serial_number = Some(123u64.into());
        let pin = params.self_signed(&key).unwrap().der().to_vec();
        assert_ne!(pin, host.cert);
        assert_eq!(peer_id(&pin).unwrap(), peer_id(&host.cert).unwrap());
        let (outgoing, incoming) = sockets();
        std::thread::scope(|scope| {
            scope.spawn(|| {
                let _ = server(incoming, &host, &phone.cert);
            });
            let Err(err) = client(outgoing, &phone, &pin) else {
                panic!("同一把密钥签发的新证书不应自动获得信任");
            };
            assert_eq!(err.to_string(), "对端证书与预期不符");
        });
    }
}
