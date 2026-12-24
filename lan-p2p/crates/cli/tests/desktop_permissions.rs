//! Drive the same JSON command/event bridge as SwiftUI, with two independent phone identities.
use anyhow::{Context, Result, ensure};
use lan_p2p_core::node::Node;
use serde_json::{Value, json};
use std::{
    io::{BufRead, BufReader, Write},
    path::Path,
    process::{Child, Command, Stdio},
    sync::mpsc::{self, Receiver},
    thread,
    time::Duration,
};

struct App {
    child: Child,
    lines: Receiver<Value>,
}

impl Drop for App {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

impl App {
    fn start(root: &Path) -> Result<Self> {
        let mut child = Command::new(env!("CARGO_BIN_EXE_lan-p2p"))
            .arg("--state")
            .arg(root.join("desktop"))
            .args([
                "desktop",
                "--bind",
                "127.0.0.1:0",
                "--name",
                "Mac",
                "--inbox",
            ])
            .arg(root.join("inbox"))
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()?;
        let stdout = child.stdout.take().unwrap();
        let (tx, lines) = mpsc::channel();
        thread::spawn(move || {
            for line in BufReader::new(stdout).lines().map_while(Result::ok) {
                if tx
                    .send(serde_json::from_str(&line).expect("event"))
                    .is_err()
                {
                    break;
                }
            }
        });
        let app = Self { child, lines };
        app.expect("ready")?;
        app.expect("peers")?;
        Ok(app)
    }

    fn command(&mut self, msg: Value) -> Result<()> {
        writeln!(self.child.stdin.as_mut().unwrap(), "{msg}")?;
        Ok(())
    }

    fn expect(&self, kind: &str) -> Result<Value> {
        loop {
            let e = self.lines.recv_timeout(Duration::from_secs(5))?;
            if e["type"] == kind {
                return Ok(e);
            }
            ensure!(
                matches!(e["type"].as_str(), Some("progress" | "online")),
                "unexpected event {} for {kind}",
                e["type"]
            );
        }
    }

    fn pair(&mut self, root: &Path, dir: &str) -> Result<Node> {
        self.command(json!({"op":"invite"}))?;
        let invite = self.expect("invite")?;
        let phone = Node::open(&root.join(dir))?;
        phone.pair(
            invite["token"].as_str().context("missing invite")?,
            "同型号测试机",
        )?;
        assert_eq!(self.expect("paired")?["id"], phone.local_id()?);
        self.expect("peers")?;
        Ok(phone)
    }
}

fn upload(phone: Node) -> thread::JoinHandle<Result<()>> {
    thread::spawn(move || {
        let mut body = &b"video"[..];
        phone.send_checked(
            None,
            "",
            &mut body,
            "录屏.mp4",
            5,
            &mut |_, _| {},
            &mut || Ok(()),
        )?;
        Ok(())
    })
}

#[test]
fn https_reservation_completes_the_approval_job_without_reporting_a_file() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let mut mac = App::start(temp.path())?;
    let phone = mac.pair(temp.path(), "phone")?;
    for action in ["reject", "accept"] {
        let node = phone.clone();
        let reserve = thread::spawn(move || {
            let target = node.active()?.context("no destination")?;
            node.reserve_upload(
                &target.id,
                &target.address,
                "share.mov",
                5,
                &"ab".repeat(32),
                &mut || Ok(()),
            )
        });
        let incoming = mac.expect("incoming")?;
        assert_eq!(incoming["name"], "share.mov");
        mac.command(json!({"op":action, "job":incoming["job"].to_string()}))?;
        let result = reserve.join().unwrap();
        if action == "accept" {
            let grant = result?;
            let event = mac.expect("reserved")?;
            assert_eq!(event["job"], incoming["job"]);
            assert!(!event.to_string().contains(&grant.upload_token));
        } else {
            assert!(result.is_err());
            assert_eq!(mac.expect("failed")?["job"], incoming["job"]);
            mac.expect("peers")?;
        }
        assert_eq!(
            std::fs::read_dir(
                temp.path()
                    .join("inbox")
                    .join(lan_p2p_core::node::today_folder()?)
            )?
            .count(),
            0
        );
    }
    Ok(())
}

#[test]
fn desktop_permissions_are_per_device_and_requests_are_one_shot() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let root = temp.path();
    let mut mac = App::start(root)?;
    let a = mac.pair(root, "phone1")?;
    let b = mac.pair(root, "phone2")?;
    let id = a.local_id()?;
    let transfer = upload(a.clone());
    let request = mac.expect("incoming")?;
    assert_eq!(request["id"], id);
    assert_eq!(request["name"], "录屏.mp4");
    assert_eq!(request["total"], 5);
    let today = root.join("inbox").join(lan_p2p_core::node::today_folder()?);
    assert_eq!(std::fs::read_dir(&today)?.count(), 0);
    let job = request["job"].to_string();
    mac.command(json!({"op":"reject","job":job}))?;
    assert!(transfer.join().unwrap().is_err());
    assert_eq!(mac.expect("failed")?["job"], request["job"]);
    mac.expect("peers")?;

    let transfer = upload(a.clone());
    let next = mac.expect("incoming")?;
    mac.command(json!({"op":"accept","job":job}))?;
    assert!(mac.lines.recv_timeout(Duration::from_millis(300)).is_err());
    mac.command(json!({"op":"accept","job":next["job"].to_string()}))?;
    transfer.join().unwrap()?;
    let started = mac.expect("progress")?;
    assert_eq!(started["name"], "录屏.mp4");
    assert_eq!(started["job"], next["job"]);
    let saved = mac.expect("finished")?;
    assert_eq!(
        saved["path"],
        today.canonicalize()?.join("录屏.mp4").to_str().unwrap()
    );
    assert_eq!(std::fs::read(saved["path"].as_str().unwrap())?, b"video");
    mac.expect("peers")?;

    mac.command(json!({"op":"preferences","id":id,"nickname":"回归机","autoAccept":"true"}))?;
    let devices = mac.expect("peers")?;
    let devices = devices["devices"].as_array().unwrap();
    assert!(
        devices
            .iter()
            .any(|p| p["id"] == id && p["nickname"] == "回归机" && p["autoAccept"] == true)
    );
    assert!(
        devices
            .iter()
            .any(|p| p["id"] != id && p["autoAccept"] == false)
    );
    let upload_a = upload(a.clone());
    assert_eq!(mac.expect("finished")?["id"], id);
    upload_a.join().unwrap()?;
    mac.expect("peers")?;
    let upload_b = upload(b.clone());
    let other = mac.expect("incoming")?;
    assert_eq!(other["id"], b.local_id()?);
    mac.command(json!({"op":"reject","job":other["job"].to_string()}))?;
    assert!(upload_b.join().unwrap().is_err());
    mac.expect("failed")?;
    mac.expect("peers")?;

    let file = root.join("退回.txt");
    std::fs::write(&file, "example")?;
    mac.command(json!({"op":"offer","id":id,"path":file}))?;
    mac.expect("offered")?;
    mac.expect("peers")?;
    let computer = a.active()?.unwrap();
    assert!(!computer.auto_accept);
    let pending = a.poll_peer(&computer.id, "")?.unwrap();
    assert_eq!(pending.name, "退回.txt");
    a.decline(&computer.id, "", &pending.id)?;
    assert_eq!(mac.expect("declined")?["id"], id);
    mac.expect("peers")?;
    assert!(a.poll_peer(&computer.id, "")?.is_none());
    Ok(())
}
