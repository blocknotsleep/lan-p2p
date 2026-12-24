//! 仅用于单机自测。两个身份在本进程内预先互信，不提供网络配对入口。

use crate::Result;
use lan_p2p_core::stream::copy_exact;
use lan_p2p_core::trust::{Grant, PeerId};
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use rustls::server::{ParsedCertificate, WebPkiClientVerifier};
use rustls::{
    ClientConfig, ClientConnection, CommonState, RootCertStore, ServerConfig, ServerConnection,
    StreamOwned, version::TLS13,
};
use std::io::{self, Read, Write};
use std::net::{Ipv4Addr, TcpListener, TcpStream};
use std::sync::Arc;
use std::time::{Duration, SystemTime};

const TIMEOUT: Duration = Duration::from_secs(10);

struct Identity {
    cert: CertificateDer<'static>,
    key: PrivateKeyDer<'static>,
}

impl Identity {
    fn temporary() -> Result<Self> {
        let pair = rcgen::generate_simple_self_signed(vec!["localhost".to_owned()])?;
        Ok(Self {
            cert: pair.cert.der().clone(),
            key: PrivatePkcs8KeyDer::from(pair.signing_key.serialize_der()).into(),
        })
    }

    fn trust_store(&self) -> Result<RootCertStore> {
        let mut roots = RootCertStore::empty();
        roots.add(self.cert.clone())?;
        Ok(roots)
    }
}

fn fingerprint(cert: &CertificateDer<'_>) -> Result<PeerId> {
    let spki = ParsedCertificate::try_from(cert)?.subject_public_key_info();
    Ok(PeerId::from_spki(spki.as_ref()))
}

fn authorize(connection: &CommonState, grant: &Grant) -> Result<()> {
    if connection.is_handshaking() {
        return Err("TLS 握手尚未完成".into());
    }
    let cert = connection
        .peer_certificates()
        .and_then(|chain| chain.first())
        .ok_or("缺少对端证书")?;
    grant.check(fingerprint(cert)?, SystemTime::now())?;
    Ok(())
}

fn sockets() -> io::Result<(TcpStream, TcpStream)> {
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0))?;
    let outgoing = TcpStream::connect_timeout(&listener.local_addr()?, TIMEOUT)?;
    let (incoming, address) = listener.accept()?;
    if address != outgoing.local_addr()? {
        return Err(io::Error::other("自测端口收到了其他连接"));
    }
    for socket in [&outgoing, &incoming] {
        socket.set_read_timeout(Some(TIMEOUT))?;
        socket.set_write_timeout(Some(TIMEOUT))?;
    }
    Ok((outgoing, incoming))
}

pub fn check(mut input: impl Read, length: u64) -> Result<[u8; 32]> {
    let phone = Identity::temporary()?;
    let desktop = Identity::temporary()?;
    let now = SystemTime::now();
    let allow_phone = Grant::new(fingerprint(&phone.cert)?, now)?;
    let allow_desktop = Grant::new(fingerprint(&desktop.cert)?, now)?;

    let provider = Arc::new(rustls::crypto::aws_lc_rs::default_provider());
    let verifier =
        WebPkiClientVerifier::builder_with_provider(phone.trust_store()?.into(), provider.clone())
            .build()?;
    let client = ClientConfig::builder_with_provider(provider.clone())
        .with_protocol_versions(&[&TLS13])?
        .with_root_certificates(desktop.trust_store()?)
        .with_client_auth_cert(vec![phone.cert], phone.key)?;
    let server = ServerConfig::builder_with_provider(provider)
        .with_protocol_versions(&[&TLS13])?
        .with_client_cert_verifier(verifier)
        .with_single_cert(vec![desktop.cert], desktop.key)?;

    let (outgoing, incoming) = sockets()?;
    let sender = ClientConnection::new(client.into(), "localhost".try_into()?)?;
    let receiver = ServerConnection::new(server.into())?;
    std::thread::scope(|scope| {
        let worker = scope.spawn(move || -> Result<()> {
            let mut peer = StreamOwned::new(receiver, incoming);
            peer.conn.complete_io(&mut peer.sock)?;
            authorize(&peer.conn, &allow_phone)?;
            // 长度由自测两端共享，仅在加密通道中传输正文和摘要回执。
            let digest = copy_exact(&mut peer, &mut io::sink(), length)?;
            peer.write_all(&digest)?;
            peer.flush()?;
            Ok(())
        });

        let sent = send(sender, outgoing, &allow_desktop, &mut input, length);
        let received = worker.join().map_err(|_| "接收线程异常退出")?;
        let digest = sent?;
        received?;
        Ok(digest)
    })
}

fn send(
    sender: ClientConnection,
    outgoing: TcpStream,
    grant: &Grant,
    input: &mut impl Read,
    length: u64,
) -> Result<[u8; 32]> {
    let mut peer = StreamOwned::new(sender, outgoing);
    peer.conn.complete_io(&mut peer.sock)?;
    authorize(&peer.conn, grant)?;
    let digest = copy_exact(input, &mut peer, length)?;
    peer.flush()?;
    let mut receipt = [0; 32];
    peer.read_exact(&mut receipt)?;
    if digest != receipt {
        return Err("接收端 SHA-256 不匹配".into());
    }
    Ok(digest)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn temporary_identities_with_the_same_name_have_different_keys() {
        let first = Identity::temporary().unwrap();
        let other = Identity::temporary().unwrap();
        assert_ne!(
            fingerprint(&first.cert).unwrap(),
            fingerprint(&other.cert).unwrap()
        );
    }

    #[test]
    fn verifies_empty_and_multichunk_receipts() {
        for size in [0, 131_073] {
            let expected = copy_exact(&mut io::repeat(17), &mut io::sink(), size).unwrap();
            assert_eq!(check(io::repeat(17), size).unwrap(), expected);
        }
    }

    #[test]
    fn truncated_input_does_not_produce_a_receipt() {
        let error = check(io::empty(), 1).unwrap_err();
        assert_eq!(
            error.downcast_ref::<io::Error>().unwrap().kind(),
            io::ErrorKind::UnexpectedEof
        );
    }
}
