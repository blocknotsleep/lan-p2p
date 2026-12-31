//! 已认证连接上的单文件交付。每次连接只传一个文件，出错后调用方关闭连接。

use crate::stream::copy_observed;
use anyhow::{Context, Result, bail, ensure};
use serde::{Deserialize, Serialize};
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};
use tempfile::NamedTempFile;

const MAX_FRAME: usize = 4096;
const MAX_NAME: usize = 240; // 为同名文件的数字后缀留出空间。
const CHECK_INTERVAL: Duration = Duration::from_millis(200);

#[derive(Debug, Serialize, Deserialize)]
pub struct Receipt {
    pub name: String,
    pub size: u64,
    pub sha256: String,
    /// 仅限本地接收方，不能序列化到网络回执。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub path: Option<PathBuf>,
}

// 控制帧采用 4 字节大端长度和有界 JSON。正文和 32 字节摘要直接传输。
#[derive(Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
enum Frame {
    Offer {
        name: String,
        size: u64,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        folder: Option<String>,
    },
    Ready,
    Waiting,
    Continue,
    Stored {
        name: String,
        size: u64,
        sha256: String,
    },
    Rejected {
        reason: String,
    },
}

fn write_frame(io: &mut impl Write, frame: Frame) -> Result<()> {
    let data = serde_json::to_vec(&frame)?;
    ensure!(data.len() <= MAX_FRAME, "文件控制帧过长");
    io.write_all(&(data.len() as u32).to_be_bytes())?;
    io.write_all(&data)?;
    io.flush()?;
    Ok(())
}

fn read_frame(io: &mut impl Read) -> Result<Frame> {
    let mut prefix = [0; 4];
    io.read_exact(&mut prefix).context("读取文件控制帧失败")?;
    let length = u32::from_be_bytes(prefix) as usize;
    ensure!((1..=MAX_FRAME).contains(&length), "无效的文件控制帧长度");
    let mut bytes = vec![0; length];
    io.read_exact(&mut bytes)?;
    let frame = serde_json::from_slice(&bytes).context("文件控制帧格式错误")?;
    if let Frame::Rejected { reason } = frame {
        ensure!(
            reason.len() <= 256 && !reason.chars().any(char::is_control),
            "对端拒绝文件"
        );
        bail!("对端拒绝文件：{reason}");
    }
    Ok(frame)
}

// 本地具体的文件系统错误可含绝对路径，仅向网络写入预定义的说明。
fn reject(io: &mut impl Write, reason: &'static str) -> anyhow::Error {
    let _ = write_frame(
        io,
        Frame::Rejected {
            reason: reason.into(),
        },
    );
    anyhow::anyhow!(reason)
}

fn valid_name(name: &str) -> bool {
    if name.is_empty()
        || name.len() > 255
        || name.starts_with('.')
        || name.ends_with('.')
        || name.trim() != name
        || name.chars().any(|ch| {
            ch.is_control()
                || r#"\/:*?"<>|"#.contains(ch)
                || matches!(ch, '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')
        })
    {
        return false;
    }
    // Windows 设备名加扩展名仍然是保留名称。
    let base = name
        .split('.')
        .next()
        .unwrap_or_default()
        .trim_end()
        .to_ascii_uppercase();
    if matches!(
        base.as_str(),
        "AUX" | "CON" | "NUL" | "PRN" | "CONIN$" | "CONOUT$"
    ) {
        return false;
    }
    match base
        .strip_prefix("COM")
        .or_else(|| base.strip_prefix("LPT"))
    {
        Some(n) => !(n.chars().count() == 1 && "0123456789¹²³".contains(n)),
        None => true,
    }
}

pub(crate) fn valid_offer_name(name: &str) -> bool {
    name.len() <= MAX_NAME && valid_name(name)
}

pub(crate) fn copy_body(
    reader: &mut impl Read,
    writer: &mut impl Write,
    size: u64,
    progress: &mut dyn FnMut(u64, u64),
    check: &mut dyn FnMut() -> Result<()>,
) -> Result<[u8; 32]> {
    check()?;
    progress(0, size);
    let mut last = Instant::now();
    copy_observed(reader, writer, size, |done| {
        if done < size && last.elapsed() >= CHECK_INTERVAL {
            check()?;
            progress(done, size);
            last = Instant::now();
        }
        Ok(())
    })
}

/// 只有收到接收端校验、落盘后的回执才返回成功。
pub fn send(
    io: &mut (impl Read + Write),
    reader: &mut impl Read,
    name: &str,
    size: u64,
    progress: &mut dyn FnMut(u64, u64),
    check: &mut dyn FnMut() -> Result<()>,
) -> Result<Receipt> {
    send_in_folder(io, reader, name, size, None, progress, check)
}

/// 发送文件并附带可选的分组子文件夹名（接收端校验合法后存入今日目录的对应子文件夹）。
#[allow(clippy::too_many_arguments)]
pub fn send_in_folder(
    io: &mut (impl Read + Write),
    reader: &mut impl Read,
    name: &str,
    size: u64,
    folder: Option<&str>,
    progress: &mut dyn FnMut(u64, u64),
    check: &mut dyn FnMut() -> Result<()>,
) -> Result<Receipt> {
    send_offer_in_folder(io, name, size, folder, check)?;
    let digest = copy_body(reader, io, size, progress, check)?;
    check()?;
    io.write_all(&digest)?;
    io.flush()?;
    let Frame::Stored {
        name,
        size: received,
        sha256,
    } = read_frame(io)?
    else {
        bail!("缺少文件落盘回执");
    };
    ensure!(
        valid_name(&name) && received == size && sha256 == hex::encode(digest),
        "文件落盘回执无效"
    );
    progress(size, size);
    Ok(Receipt {
        name,
        size,
        sha256,
        path: None,
    })
}

#[allow(dead_code)]
pub(crate) fn send_offer(
    io: &mut (impl Read + Write),
    name: &str,
    size: u64,
    check: &mut dyn FnMut() -> Result<()>,
) -> Result<()> {
    send_offer_in_folder(io, name, size, None, check)
}

pub(crate) fn send_offer_in_folder(
    io: &mut (impl Read + Write),
    name: &str,
    size: u64,
    folder: Option<&str>,
    check: &mut dyn FnMut() -> Result<()>,
) -> Result<()> {
    check()?;
    if !valid_offer_name(name) {
        return Err(reject(io, "文件名不适合跨平台保存，请改名后重试"));
    }
    let clean_folder = match folder.map(str::trim).filter(|s| !s.is_empty()) {
        Some(f) => {
            if !valid_offer_name(f) {
                return Err(reject(io, "分组文件夹名称不合法，请修改后重试"));
            }
            Some(f.to_owned())
        }
        None => None,
    };
    write_frame(
        io,
        Frame::Offer {
            name: name.into(),
            size,
            folder: clean_folder,
        },
    )?;
    let started = Instant::now();
    loop {
        let response = read_frame(io)?;
        if let Err(e) = check() {
            let _ = reject(io, "发送方已取消");
            return Err(e);
        }
        match response {
            Frame::Ready => break,
            Frame::Waiting if started.elapsed() < Duration::from_secs(90) => {
                write_frame(io, Frame::Continue)?;
            }
            Frame::Waiting => return Err(reject(io, "等待接收超时")),
            _ => bail!("未收到接收确认"),
        }
    }
    Ok(())
}

/// 使用调用方指定的目录。接收端不解释远端提供的目录或绝对路径。
pub fn receive(
    io: &mut (impl Read + Write),
    dir: &Path,
    progress: &mut dyn FnMut(u64, u64),
    check: &mut dyn FnMut() -> Result<()>,
) -> Result<Receipt> {
    receive_gated(
        io,
        dir,
        &mut |_, done, total| progress(done, total),
        check,
        &mut |_, _| Ok(Some(true)),
        false,
    )
}

pub(crate) enum GateDecision {
    Wait,
    Reject,
    Accept(PathBuf),
}

/// 判断同意之后才建立临时文件并返回 Ready。等待时双向心跳检测断开和取消。
#[allow(dead_code)]
pub(crate) fn approve_offer(
    io: &mut (impl Read + Write),
    dir: &Path,
    check: &mut dyn FnMut() -> Result<()>,
    approve: &mut dyn FnMut(&str, u64) -> Result<Option<bool>>,
    heartbeat: bool,
) -> Result<(String, u64, PathBuf)> {
    let base = dir.to_path_buf();
    approve_offer_to(
        io,
        dir,
        check,
        &mut |name, size, _| match approve(name, size)? {
            Some(true) => Ok(GateDecision::Accept(base.clone())),
            Some(false) => Ok(GateDecision::Reject),
            None => Ok(GateDecision::Wait),
        },
        heartbeat,
    )
}

/// 与 `approve_offer` 相同，但允许同意回调返回最终目标目录（例如今日文件夹下的自定义子目录）。
pub(crate) fn approve_offer_to(
    io: &mut (impl Read + Write),
    dir: &Path,
    check: &mut dyn FnMut() -> Result<()>,
    approve: &mut dyn FnMut(&str, u64, Option<&str>) -> Result<GateDecision>,
    heartbeat: bool,
) -> Result<(String, u64, PathBuf)> {
    let Frame::Offer { name, size, folder } = read_frame(io)? else {
        bail!("缺少文件信息");
    };
    if !valid_offer_name(&name) {
        return Err(reject(io, "文件名无效"));
    }
    let sender_folder = match folder.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
        Some(f) => {
            if !valid_offer_name(f) {
                return Err(reject(io, "分组文件夹名称无效"));
            }
            Some(f.to_owned())
        }
        None => None,
    };
    let dir = dir.canonicalize().context("接收目录不可用")?;
    if size > fs2::available_space(&dir)? {
        return Err(reject(io, "接收端可用空间不足"));
    }
    let start = Instant::now();
    let deadline = Duration::from_secs(if heartbeat { 75 } else { 25 });
    let target_dir = loop {
        check()?;
        if start.elapsed() >= deadline {
            return Err(reject(io, "等待接收超时"));
        }
        match approve(&name, size, sender_folder.as_deref()) {
            Ok(GateDecision::Accept(chosen)) => break chosen,
            Ok(GateDecision::Reject) => return Err(reject(io, "接收方已拒绝")),
            Err(e) => {
                // Never relay arbitrary local errors (paths, etc.) to a remote peer.
                let _ = reject(io, "接收方未同意，请求已超时或取消");
                return Err(e);
            }
            Ok(GateDecision::Wait) => {
                std::thread::sleep(CHECK_INTERVAL);
                if heartbeat {
                    write_frame(io, Frame::Waiting)?;
                    ensure!(matches!(read_frame(io)?, Frame::Continue), "发送方已取消");
                }
            }
        }
    };
    let target_dir = target_dir.canonicalize().context("接收目录不可用")?;
    if size > fs2::available_space(&target_dir)? {
        return Err(reject(io, "接收端可用空间不足"));
    }
    check()?;
    Ok((name, size, target_dir))
}

pub(crate) fn confirm_offer(io: &mut impl Write) -> Result<()> {
    write_frame(io, Frame::Ready)
}

pub(crate) fn receive_gated(
    io: &mut (impl Read + Write),
    dir: &Path,
    progress: &mut dyn FnMut(&str, u64, u64),
    check: &mut dyn FnMut() -> Result<()>,
    approve: &mut dyn FnMut(&str, u64) -> Result<Option<bool>>,
    heartbeat: bool,
) -> Result<Receipt> {
    let base = dir.to_path_buf();
    receive_gated_to(
        io,
        dir,
        progress,
        check,
        &mut |name, size, _| match approve(name, size)? {
            Some(true) => Ok(GateDecision::Accept(base.clone())),
            Some(false) => Ok(GateDecision::Reject),
            None => Ok(GateDecision::Wait),
        },
        heartbeat,
    )
}

pub(crate) fn receive_gated_to(
    io: &mut (impl Read + Write),
    dir: &Path,
    progress: &mut dyn FnMut(&str, u64, u64),
    check: &mut dyn FnMut() -> Result<()>,
    approve: &mut dyn FnMut(&str, u64, Option<&str>) -> Result<GateDecision>,
    heartbeat: bool,
) -> Result<Receipt> {
    let (name, size, dir) = approve_offer_to(io, dir, check, approve, heartbeat)?;
    let mut file = tempfile::Builder::new()
        .prefix(".lan-p2p-")
        .suffix(".part")
        .tempfile_in(&dir)
        .map_err(|e| reject(io, "无法创建接收文件").context(e))?;
    check()?;
    confirm_offer(io)?;
    let digest = copy_body(
        io,
        &mut file,
        size,
        &mut |done, total| progress(&name, done, total),
        check,
    )?;
    let mut expected = [0; 32];
    io.read_exact(&mut expected).context("未收到完整文件摘要")?;
    if expected != digest {
        return Err(reject(io, "文件 SHA-256 校验失败"));
    }
    file.as_file()
        .sync_all()
        .map_err(|e| reject(io, "接收端写入失败").context(e))?;
    check()?;
    let name = commit(file, &dir, &name).map_err(|e| reject(io, "保存文件失败").context(e))?;
    let sha256 = hex::encode(digest);
    write_frame(
        io,
        Frame::Stored {
            name: name.clone(),
            size,
            sha256: sha256.clone(),
        },
    )
    .context("文件已保存，回执发送失败")?;
    progress(&name, size, size);
    Ok(Receipt {
        path: Some(dir.join(&name)),
        name,
        size,
        sha256,
    })
}

pub(crate) fn commit(mut file: NamedTempFile, dir: &Path, name: &str) -> io::Result<String> {
    let (stem, extension) = name
        .rsplit_once('.')
        .map_or((name, ""), |(stem, _)| (stem, &name[stem.len()..]));
    for i in 0..10_000 {
        let candidate = if i == 0 {
            name.to_owned()
        } else {
            format!("{stem} ({i}){extension}")
        };
        // 不先检查 exists，避免并发同名请求在检查与改名之间覆盖彼此。
        match file.persist_noclobber(dir.join(&candidate)) {
            Ok(_) => return Ok(candidate),
            Err(e) if e.error.kind() == io::ErrorKind::AlreadyExists => file = e.file,
            Err(e) => return Err(e.error),
        }
    }
    Err(io::Error::new(io::ErrorKind::AlreadyExists, "同名文件过多"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use sha2::{Digest, Sha256};
    use std::cell::Cell;
    use std::fs;
    use std::io::Cursor;
    use tempfile::tempdir;

    // 分开模拟两个方向的数据，无需 TCP 权限，便于构造截断和错误回执。
    #[derive(Default)]
    struct Pipe {
        input: Cursor<Vec<u8>>,
        output: Vec<u8>,
    }

    impl Read for Pipe {
        fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
            self.input.read(buf)
        }
    }

    impl Write for Pipe {
        fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
            self.output.write(buf)
        }

        fn flush(&mut self) -> io::Result<()> {
            Ok(())
        }
    }

    fn offer(name: &str, size: u64, payload: &[u8]) -> Pipe {
        let mut pipe = Pipe::default();
        let frame = Frame::Offer {
            name: name.into(),
            size,
            folder: None,
        };
        write_frame(pipe.input.get_mut(), frame).unwrap();
        pipe.input.get_mut().extend_from_slice(payload);
        pipe
    }

    #[test]
    fn offer_folder_round_trip_and_rejects_traversal() -> Result<()> {
        let dir = tempdir()?;
        let body = b"hello folder";
        let mut pipe = Pipe::default();
        write_frame(
            pipe.input.get_mut(),
            Frame::Offer {
                name: "invoice.pdf".into(),
                size: body.len() as u64,
                folder: Some("出差报销".into()),
            },
        )?;
        pipe.input.get_mut().extend_from_slice(body);
        pipe.input.get_mut().extend_from_slice(&Sha256::digest(body));
        let mut seen = None;
        let receipt = receive_gated_to(
            &mut pipe,
            dir.path(),
            &mut |_, _, _| {},
            &mut || Ok(()),
            &mut |_, _, folder| {
                seen = folder.map(str::to_owned);
                Ok(GateDecision::Accept(dir.path().to_path_buf()))
            },
            false,
        )?;
        assert_eq!(seen.as_deref(), Some("出差报销"));
        assert_eq!(receipt.name, "invoice.pdf");

        for bad in ["../evil", "a/b", ".hidden"] {
            let mut bad_pipe = Pipe::default();
            write_frame(
                bad_pipe.input.get_mut(),
                Frame::Offer {
                    name: "a.txt".into(),
                    size: 1,
                    folder: Some(bad.into()),
                },
            )?;
            assert!(
                approve_offer_to(
                    &mut bad_pipe,
                    dir.path(),
                    &mut || Ok(()),
                    &mut |_, _, _| Ok(GateDecision::Accept(dir.path().to_path_buf())),
                    false
                )
                .is_err()
            );
        }
        Ok(())
    }

    #[test]
    fn round_trip_renames_collisions_and_keeps_paths_private() -> Result<()> {
        let dir = tempdir()?;
        let name = "录屏 01.mp4";
        fs::write(dir.path().join(name), b"old")?;
        let body = vec![42; 65537];
        let size = body.len() as u64;
        let mut rx = offer(name, size, &body);
        rx.input.get_mut().extend_from_slice(&Sha256::digest(&body));
        let received = receive(&mut rx, dir.path(), &mut |_, _| {}, &mut || Ok(()))?;
        assert_eq!(fs::read(dir.path().join(name))?, b"old");
        assert_eq!(received.name, "录屏 01 (1).mp4");
        assert_eq!(fs::read(received.path.unwrap())?, body);
        assert!(!String::from_utf8_lossy(&rx.output).contains("\"path\""));

        let mut tx = Pipe {
            input: Cursor::new(rx.output),
            ..Pipe::default()
        };
        let mut events = Vec::new();
        let sent = send(
            &mut tx,
            &mut body.as_slice(),
            name,
            size,
            &mut |done, total| events.push((done, total)),
            &mut || Ok(()),
        )?;
        assert_eq!(sent.name, received.name);
        assert_eq!(sent.sha256, received.sha256);
        assert!(sent.path.is_none());
        assert_eq!(tx.output, rx.input.into_inner());
        assert_eq!(events.first(), Some(&(0, size)));
        assert_eq!(events.last(), Some(&(size, size)));
        Ok(())
    }

    #[test]
    fn invalid_offers_are_rejected_before_creating_files() -> Result<()> {
        let dir = tempdir()?;
        for name in [
            "",
            ".",
            "..",
            "../a",
            "/tmp/a",
            "a\\b",
            "c:foo",
            "a:stream",
            "AUX.txt",
            "CON",
            "lpt1.log",
            "com²",
            "a.",
            "a ",
            "a\nb",
            "a\0b",
            "\u{202e}txt.exe",
            &"x".repeat(MAX_NAME + 1),
        ] {
            let mut rx = offer(name, 0, &[]);
            assert!(
                receive(&mut rx, dir.path(), &mut |_, _| {}, &mut || Ok(())).is_err(),
                "{name:?}"
            );
            assert!(read_frame(&mut rx.output.as_slice()).is_err());
        }
        let mut rx = offer("large", u64::MAX, &[]);
        let err = receive(&mut rx, dir.path(), &mut |_, _| {}, &mut || Ok(())).unwrap_err();
        assert!(err.to_string().contains("空间不足"));
        assert!(read_frame(&mut u32::MAX.to_be_bytes().as_slice()).is_err());
        assert_eq!(fs::read_dir(dir.path())?.count(), 0);
        Ok(())
    }

    #[test]
    fn truncation_mismatch_and_revocation_do_not_leave_partial_files() -> Result<()> {
        let dir = tempdir()?;
        for payload in [&b"ab"[..], b"abc", &[0u8; 35]] {
            let mut rx = offer("test.mp4", 3, payload);
            assert!(receive(&mut rx, dir.path(), &mut |_, _| {}, &mut || Ok(())).is_err());
        }
        let mut rx = offer("empty", 0, &Sha256::digest([]));
        let revoked = Cell::new(false);
        let result = receive(
            &mut rx,
            dir.path(),
            &mut |_, _| revoked.set(true),
            &mut || {
                ensure!(!revoked.get(), "已撤销");
                Ok(())
            },
        );
        assert_eq!(result.unwrap_err().to_string(), "已撤销");
        assert_eq!(fs::read_dir(dir.path())?.count(), 0);
        Ok(())
    }

    #[test]
    fn invalid_receipt_never_reports_success() -> Result<()> {
        let mut tx = Pipe::default();
        write_frame(tx.input.get_mut(), Frame::Ready)?;
        write_frame(
            tx.input.get_mut(),
            Frame::Stored {
                name: "test".into(),
                size: 3,
                sha256: "00".repeat(32),
            },
        )?;
        let result = send(
            &mut tx,
            &mut &b"abc"[..],
            "test",
            3,
            &mut |done, _| {
                assert_ne!(done, 3);
            },
            &mut || Ok(()),
        );
        assert!(result.unwrap_err().to_string().contains("回执无效"));
        Ok(())
    }
}
