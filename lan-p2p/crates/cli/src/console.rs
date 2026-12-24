use lan_p2p_core::{delivery::Receipt, node::Peer};
use qrcode::{QrCode, render::unicode::Dense1x2};
use std::io::{self, IsTerminal};
use std::time::{Duration, Instant};

pub fn invitation(token: &str, text_only: bool) {
    if !text_only && io::stderr().is_terminal() {
        if let Ok(code) = QrCode::new(token.as_bytes()) {
            let blocks = code.render::<Dense1x2>().build();
            // 显式指定黑白，在浅色和深色终端中均保留白色静区。
            let image = blocks
                .lines()
                .map(|line| format!("\x1b[30;107m{line}\x1b[0m"))
                .collect::<Vec<_>>()
                .join("\n");
            eprintln!("请用 Android 端扫码，邀请仅限一台设备，2 分钟内有效。\n{image}");
        } else {
            eprintln!("二维码生成失败，请粘贴下方邀请。");
        }
    }
    if text_only || io::stdout().is_terminal() {
        println!("{token}");
    }
}

pub fn peer_label(peer: &Peer) -> String {
    format!("{:.12}\t{}", peer.id, peer.name)
}

pub fn receipt(label: &str, file: &Receipt) {
    let name = file
        .path
        .as_ref()
        .map(|path| path.display().to_string())
        .unwrap_or_else(|| file.name.clone());
    println!(
        "{label} · {name} · {} 字节 · SHA-256 {}",
        file.size, file.sha256
    );
}

pub fn progress(label: &str) -> impl FnMut(u64, u64) + '_ {
    let mut start = None;
    let mut last = Instant::now();
    move |done, total| {
        let now = Instant::now();
        let elapsed = now.duration_since(*start.get_or_insert(now));
        if done == 0 || (done < total && now.duration_since(last) < Duration::from_millis(500)) {
            return;
        }
        last = now;
        let mib = 1024.0 * 1024.0;
        let speed = done as f64 / mib / elapsed.as_secs_f64().max(0.001);
        eprintln!(
            "{label} · {:.1}% · {:.2}/{:.2} MiB · {speed:.2} MiB/s",
            100.0 * done as f64 / total as f64,
            done as f64 / mib,
            total as f64 / mib
        );
    }
}
