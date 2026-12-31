//! JSON lines over private pipes between the signed desktop helper and SwiftUI.
//! A decision applies to exactly one incoming request. No network management API.
use anyhow::{Context, Result, ensure};
use lan_p2p_core::node::{Approval, Event, Node, Peer};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    cell::RefCell,
    collections::HashMap,
    io::{self, BufRead, Write},
    net::{SocketAddr, TcpListener, TcpStream},
    path::{Path, PathBuf},
    sync::{
        Arc, Mutex,
        atomic::{AtomicU64, Ordering},
    },
    thread,
    time::{Duration, Instant},
};

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "snake_case", deny_unknown_fields)]
enum Command {
    Invite,
    Dismiss,
    List,
    Offer {
        id: String,
        path: PathBuf,
        #[serde(default)]
        name: Option<String>,
        #[serde(default)]
        folder: Option<String>,
    },
    RenameSelf {
        name: String,
    },
    Cancel {
        id: String,
    },
    Revoke {
        id: String,
    },
    Preferences {
        id: String,
        nickname: String,
        #[serde(rename = "autoAccept")]
        auto_accept: String,
    },
    Accept {
        job: String,
        #[serde(default)]
        folder: Option<String>,
    },
    Reject {
        job: String,
    },
    Abort {
        job: String,
    },
    Stop,
}

fn emit(event: Value) {
    let mut out = io::stdout().lock();
    let _ = writeln!(out, "{event}");
    let _ = out.flush();
}

fn snapshot(node: &Node) -> Result<()> {
    // Read and publish snapshots in order even when two workers finish together.
    static SYNC: Mutex<()> = Mutex::new(());
    let _guard = SYNC.lock().unwrap_or_else(|e| e.into_inner());
    let mut peers = Vec::new();
    for peer in node.peers()? {
        let pending = peer.pending_info();
        peers.push(json!({
            "id":peer.id, "name":peer.name, "expires":peer.expires,
            "nickname":peer.nickname, "autoAccept":peer.auto_accept,
            "pending":pending.as_ref().map(|p| &p.name),
            "pendingSize":pending.map(|p|p.size),
        }));
    }
    emit(json!({"type":"peers","devices":peers}));
    Ok(())
}

#[derive(Default, Clone, PartialEq)]
enum Decision {
    #[default]
    Waiting,
    Accept(Option<String>),
    Reject,
    Cancel,
}

type Jobs = Arc<Mutex<HashMap<u64, Decision>>>;

fn decide(jobs: &Jobs, job: &str, value: Decision) -> Result<()> {
    let serial = job.parse::<u64>().context("任务编号无效")?;
    let mut jobs = jobs.lock().unwrap_or_else(|e| e.into_inner());
    // A delayed click on an expired sheet must not affect a later transfer.
    if let Some(current) = jobs.get_mut(&serial)
        && (*current == Decision::Waiting || value == Decision::Cancel)
    {
        *current = value;
    }
    Ok(())
}

fn handle_command(
    node: &Node,
    address: SocketAddr,
    cmd: Command,
    jobs: &Jobs,
    self_name: &Arc<Mutex<String>>,
) -> Result<()> {
    match cmd {
        Command::Invite => {
            let (token, code) = node.invite_both(&address.to_string())?;
            emit(json!({"type":"invite","token":token,"code":code}));
        }
        Command::Dismiss => node.cancel_invite()?,
        Command::Accept { job, folder } => decide(jobs, &job, Decision::Accept(folder))?,
        Command::Reject { job } => decide(jobs, &job, Decision::Reject)?,
        Command::Abort { job } => decide(jobs, &job, Decision::Cancel)?,
        Command::RenameSelf { name } => {
            let trimmed = name.trim();
            Node::validate_name(trimmed)?;
            *self_name.lock().unwrap_or_else(|e| e.into_inner()) = trimmed.to_owned();
            emit(json!({"type":"self_name","name":trimmed}));
        }
        Command::Preferences {
            id,
            nickname,
            auto_accept,
        } => {
            node.set_preferences(
                &id,
                &nickname,
                auto_accept.parse::<bool>().context("接收权限无效")?,
            )?;
            snapshot(node)?;
        }
        Command::Offer {
            id,
            path,
            name,
            folder,
        } => {
            node.offer_in_folder(&id, &path, name.as_deref(), folder.as_deref())?;
            emit(json!({"type":"offered","id":id}));
            snapshot(node)?;
        }
        Command::Cancel { id } => {
            node.cancel_offer(&id)?;
            snapshot(node)?;
        }
        Command::Revoke { id } => {
            node.revoke(&id)?;
            snapshot(node)?;
        }
        Command::List => snapshot(node)?,
        Command::Stop => unreachable!(),
    }
    Ok(())
}

fn serve_one(node: &Node, tcp: TcpStream, ip: String, inbox: &Path, name: &str, jobs: &Jobs) {
    static NEXT: AtomicU64 = AtomicU64::new(1);
    let serial = NEXT.fetch_add(1, Ordering::Relaxed);
    let target: RefCell<Option<(String, bool)>> = RefCell::new(None);
    let mut requested_at = None;
    let mut rejection = None;
    let decision = || {
        jobs.lock()
            .unwrap_or_else(|e| e.into_inner())
            .get(&serial)
            .cloned()
            .unwrap_or_default()
    };
    let attach = |peer: &Peer, sending: bool| {
        if target.borrow().is_none() {
            target.replace(Some((peer.id.clone(), sending)));
            jobs.lock()
                .unwrap_or_else(|e| e.into_inner())
                .insert(serial, Decision::Waiting);
        }
    };
    let result = node.handle_named_with_folder(
        tcp, inbox, name,
        &mut |peer,sending,filename,done,total|{
            attach(peer,sending);
            emit(json!({"type":"progress","id":peer.id,"ip":ip,"job":serial,
                         "sending":sending,"name":filename,"done":done,"total":total}));
        },
        &mut |peer,filename,size,folder|{
            let start=requested_at.get_or_insert_with(|| {
                attach(peer,false);
                let mut evt = json!({"type":"incoming","id":peer.id,"ip":ip,"job":serial,"name":filename,"total":size});
                if let Some(f) = folder { evt["folder"] = json!(f); }
                emit(evt);
                Instant::now()
            });
            if start.elapsed() >= Duration::from_secs(60) {
                rejection=Some("接收请求已超时");
                anyhow::bail!("接收请求已超时")
            }
            match decision(){
                Decision::Waiting=>Ok(None),
                Decision::Reject=>{
                    rejection=Some("已拒绝接收");
                    Ok(Some(Approval::Reject))
                }
                Decision::Cancel=>anyhow::bail!("传输已取消"),
                Decision::Accept(folder)=>Ok(Some(Approval::Accept(folder))),
            }
        },
        &mut ||{
            ensure!(decision()!=Decision::Cancel,"传输已取消");
            Ok(())
        },
    );
    if target.borrow().is_some() {
        jobs.lock()
            .unwrap_or_else(|e| e.into_inner())
            .remove(&serial);
    }
    match result {
        Ok(Event::Online(p)) => {
            emit(json!({"type":"online","id":p.id,"ip":ip}));
            return;
        }
        Ok(Event::Renamed(p)) => {
            emit(json!({"type":"online","id":p.id,"ip":ip}));
        }
        Ok(Event::Paired(p)) => emit(json!({"type":"paired","id":p.id,"ip":ip})),
        Ok(Event::Reserved(p)) => {
            emit(json!({"type":"reserved","job":serial,"id":p.id,"ip":ip}));
            return;
        }
        Ok(Event::Declined(p)) => emit(json!({"type":"declined","id":p.id,"ip":ip})),
        Ok(event @ (Event::Sent(..) | Event::Received(..))) => {
            let sending = matches!(&event, Event::Sent(..));
            if let Event::Received(p, r) | Event::Sent(p, r) = event {
                emit(json!({"type":"finished","job":serial,"sending":sending,
                    "id":p.id,"ip":ip,"name":r.name,"path":r.path,"total":r.size}));
            }
        }
        Err(error) => {
            // Only authenticated jobs reach the UI. A peer may disconnect before approval.
            let Some((id, sending)) = target.into_inner() else {
                return;
            };
            let reason = rejection
                .map(str::to_owned)
                .unwrap_or_else(|| error.to_string());
            emit(json!({"type":"failed","id":id,"job":serial,"sending":sending,"error":reason}));
        }
    }
    let _ = snapshot(node);
}

pub fn run(node: Node, bind: SocketAddr, inbox: PathBuf, name: String) -> Result<()> {
    Node::validate_name(&name)?;
    ensure!(!bind.ip().is_unspecified(), "请指定一张局域网网卡");
    let listener =
        Arc::new(TcpListener::bind(bind).context("端口不可用，请关闭其他接收窗口或切换网卡")?);
    let address = listener.local_addr()?;
    node.check_inbox(&inbox)?;
    let jobs = Jobs::default();
    node.expire_offers()?;
    emit(json!({"type":"ready","address":address.to_string(),"tag":node.discovery_tag()?}));
    snapshot(&node)?;
    let self_name = Arc::new(Mutex::new(name));
    for _ in 0..8 {
        let (node, listener, self_name, inbox, jobs) = (
            node.clone(),
            listener.clone(),
            self_name.clone(),
            inbox.clone(),
            jobs.clone(),
        );
        thread::spawn(move || {
            loop {
                match listener.accept() {
                    Ok((tcp, source)) => {
                        let current_name = self_name
                            .lock()
                            .unwrap_or_else(|e| e.into_inner())
                            .clone();
                        serve_one(
                            &node,
                            tcp,
                            source.ip().to_string(),
                            &inbox,
                            &current_name,
                            &jobs,
                        )
                    }
                    Err(_) => thread::sleep(Duration::from_millis(300)),
                }
            }
        });
    }
    let host = node.clone();
    thread::spawn(move || {
        loop {
            thread::sleep(Duration::from_secs(2));
            if let Ok(expired) = host.expire_offers()
                && !expired.is_empty()
            {
                for peer in expired {
                    emit(json!({"type":"timeout","id":peer.id}));
                }
                let _ = snapshot(&host);
            }
        }
    });
    for line in io::stdin().lock().lines() {
        let result = match serde_json::from_str(&line?) {
            Ok(Command::Stop) => break,
            Ok(cmd) => handle_command(&node, address, cmd, &jobs, &self_name),
            Err(_) => Err(anyhow::anyhow!("控制命令格式错误")),
        };
        if let Err(error) = result {
            emit(json!({"type":"error","error":error.to_string()}));
        }
    }
    node.cancel_invite()?;
    Ok(())
}
