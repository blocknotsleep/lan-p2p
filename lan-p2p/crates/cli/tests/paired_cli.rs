//! Independent CLI processes, private temporary identity stores, loopback only.
use std::io::{BufRead, BufReader, Write};
use std::path::Path;
use std::process::{Child, Command, Stdio};

fn cli(dir: &Path) -> Command {
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_lan-p2p"));
    cmd.arg("--state").arg(dir);
    cmd
}

struct Server(Child);
impl Drop for Server {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

fn start(host: &Path, inbox: &Path) -> (Server, String) {
    let mut server = Server(
        cli(host)
            .args(["serve", "--bind", "127.0.0.1:0", "--inbox"])
            .arg(inbox)
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap(),
    );
    let mut line = String::new();
    BufReader::new(server.0.stderr.as_mut().unwrap())
        .read_line(&mut line)
        .unwrap();
    let addr = line
        .split_whitespace()
        .find(|word| word.starts_with("127.0.0.1:"))
        .expect("server did not start");
    (server, addr.to_owned())
}

fn run(cmd: &mut Command, success: bool) -> String {
    let out = cmd.output().unwrap();
    assert_eq!(
        out.status.success(),
        success,
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    String::from_utf8(out.stdout).unwrap()
}

fn pair(state: &Path, invitation: &str) -> bool {
    let mut child = cli(state)
        .args(["pair", "--name", "测试手机"])
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .unwrap();
    child
        .stdin
        .take()
        .unwrap()
        .write_all(invitation.as_bytes())
        .unwrap();
    child.wait().unwrap().success()
}

#[test]
fn restart_readdress_transfer_and_revoke() {
    let temp = tempfile::tempdir().unwrap();
    let root = temp.path();
    let host = root.join("host");
    let mobile = root.join("android");
    let inbox = root.join("inbox");
    let (server, addr) = start(&host, &inbox);
    let ticket = run(cli(&host).args(["invite", &addr, "--text-only"]), true);
    assert!(pair(&mobile, &ticket));
    assert!(!pair(&root.join("replay"), &ticket));
    let list = run(cli(&host).arg("peers"), true);
    assert_eq!(list.lines().count(), 1);
    let id = list.split_whitespace().next().unwrap();
    drop(server);

    let (_second, new_addr) = start(&host, &inbox);
    let video = root.join("录屏 01.mp4");
    let bytes = (0u8..=255).cycle().take(262_147).collect::<Vec<_>>();
    std::fs::write(&video, &bytes).unwrap();
    run(
        cli(&mobile)
            .arg("send")
            .arg(&video)
            .args(["--address", &new_addr]),
        true,
    );
    run(cli(&mobile).arg("send").arg(&video), true);
    let daily = inbox.join(lan_p2p_core::node::today_folder().unwrap());
    for name in ["录屏 01.mp4", "录屏 01 (1).mp4"] {
        assert_eq!(std::fs::read(daily.join(name)).unwrap(), bytes);
    }
    let dest = root.join("phone-downloads");
    run(
        cli(&host)
            .args(["offer", id])
            .arg(host.join("identity.json")),
        false,
    );
    run(cli(&host).args(["offer", id]).arg(&video), true);
    run(cli(&host).args(["cancel", id]), true);
    run(cli(&mobile).arg("receive").arg(&dest), false);
    run(cli(&host).args(["offer", id]).arg(&video), true);
    run(cli(&mobile).arg("receive").arg(&dest), true);
    assert_eq!(std::fs::read(dest.join("录屏 01.mp4")).unwrap(), bytes);
    run(cli(&mobile).arg("receive").arg(&dest), false);
    run(cli(&host).args(["revoke", id]), true);
    run(cli(&mobile).arg("send").arg(&video), false);
    assert_eq!(std::fs::read_dir(daily).unwrap().count(), 2);
}
