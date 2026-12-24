//! 文件正文的定长传输与完整性校验。

use sha2::{Digest, Sha256};
use std::io::{self, Read, Write};

const BUFFER_SIZE: usize = 64 * 1024;

/// 拷贝恰好 `len` 字节并返回其 SHA-256，后续数据留给调用方读取。
///
/// 提前读到 EOF 时返回 [`io::ErrorKind::UnexpectedEof`]。调用方负责刷新输出、
/// 核对摘要，并在失败时丢弃已写入的部分内容。
pub fn copy_exact<R: Read, W: Write>(
    reader: &mut R,
    writer: &mut W,
    len: u64,
) -> io::Result<[u8; 32]> {
    copy_observed(reader, writer, len, |_| Ok(()))
}

/// 每次完整写入一块后报告累计字节数。调用方可以返回错误提前中止。
pub(crate) fn copy_observed<E: From<io::Error>>(
    reader: &mut impl Read,
    writer: &mut impl Write,
    len: u64,
    mut on_chunk: impl FnMut(u64) -> Result<(), E>,
) -> Result<[u8; 32], E> {
    let mut hash = Sha256::new();
    let mut buffer = vec![0; len.min(BUFFER_SIZE as u64) as usize];
    let mut remaining = len;
    while remaining > 0 {
        let size = remaining.min(BUFFER_SIZE as u64) as usize;
        let chunk = &mut buffer[..size];
        reader.read_exact(chunk)?;
        writer.write_all(chunk)?;
        hash.update(chunk);
        remaining -= size as u64;
        on_chunk(len - remaining)?;
    }
    Ok(hash.finalize().into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn empty_body_leaves_input_untouched() {
        let mut input = &b"next"[..];
        let digest = copy_exact(&mut input, &mut io::sink(), 0).unwrap();
        assert_eq!(digest, <[u8; 32]>::from(Sha256::digest(b"")));
        assert_eq!(input, b"next");
    }

    #[test]
    fn hashes_only_the_declared_body() {
        let mut input = &b"abcnext"[..];
        let mut output = Vec::new();
        let digest = copy_exact(&mut input, &mut output, 3).unwrap();
        assert_eq!(output, b"abc");
        assert_eq!(input, b"next");
        assert_eq!(
            digest,
            [
                0xba, 0x78, 0x16, 0xbf, 0x8f, 0x01, 0xcf, 0xea, 0x41, 0x41, 0x40, 0xde, 0x5d, 0xae,
                0x22, 0x23, 0xb0, 0x03, 0x61, 0xa3, 0x96, 0x17, 0x7a, 0x9c, 0xb4, 0x10, 0xff, 0x61,
                0xf2, 0x00, 0x15, 0xad,
            ]
        );
    }

    #[test]
    fn includes_partial_final_chunk() {
        let mut body = vec![0; BUFFER_SIZE];
        body.push(42);
        let mut output = Vec::new();
        let digest = copy_exact(&mut body.as_slice(), &mut output, body.len() as u64).unwrap();
        assert_eq!(output, body);
        assert_eq!(digest, <[u8; 32]>::from(Sha256::digest(&body)));
    }

    #[test]
    fn rejects_truncated_body() {
        let err = copy_exact(&mut &b"ab"[..], &mut io::sink(), 3).unwrap_err();
        assert_eq!(err.kind(), io::ErrorKind::UnexpectedEof);
    }

    #[test]
    fn propagates_write_failure() {
        let mut output = &mut [0u8; 2][..];
        let err = copy_exact(&mut &b"abc"[..], &mut output, 3).unwrap_err();
        assert_eq!(err.kind(), io::ErrorKind::WriteZero);
    }
}
