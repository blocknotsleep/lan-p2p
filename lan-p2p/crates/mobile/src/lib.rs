//! Shared mobile API. Bindings own platform file selection and JSON string lifetimes.
mod jobs;
use anyhow::{Context, Result, anyhow, ensure};
use lan_p2p_core::{
    node::{AuthDenied, Node, Peer},
    trust::GrantError,
};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    fs::File,
    path::{Path, PathBuf},
};
// Only an omitted key means "default computer"; explicit null must fail closed.
fn explicit_peer<'de, D: serde::Deserializer<'de>>(
    deserializer: D,
) -> std::result::Result<Option<String>, D::Error> {
    String::deserialize(deserializer).map(Some)
}

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "snake_case", deny_unknown_fields)]
enum Request {
    Status,
    Peers,
    Pair {
        invite: String,
        name: String,
    },
    PairCode {
        address: String,
        code: String,
        name: String,
    },
    Ping {
        #[serde(default, rename = "peerId", deserialize_with = "explicit_peer")]
        peer_id: Option<String>,
        #[serde(default)]
        address: String,
        #[serde(default)]
        name: Option<String>,
    },
    Forget,
    Preferences {
        #[serde(rename = "peerId")]
        peer_id: String,
        nickname: String,
        #[serde(rename = "autoAccept")]
        auto_accept: bool,
    },
    Revoke {
        #[serde(rename = "peerId")]
        peer_id: String,
    },
    Abort {
        job: String,
    },
    Decline {
        #[serde(rename = "peerId")]
        peer_id: String,
        #[serde(default)]
        address: String,
        #[serde(rename = "offerId")]
        offer_id: String,
    },
    ReserveUpload {
        job: String,
        #[serde(rename = "peerId")]
        peer_id: String,
        address: String,
        name: String,
        size: u64,
        sha256: String,
        #[serde(default)]
        folder: Option<String>,
    },
    Send {
        job: Option<String>,
        #[serde(default, rename = "peerId", deserialize_with = "explicit_peer")]
        peer_id: Option<String>,
        #[serde(default)]
        address: String,
        name: String,
        size: u64,
        #[serde(default)]
        folder: Option<String>,
    },
    Receive {
        job: Option<String>,
        #[serde(default, rename = "peerId", deserialize_with = "explicit_peer")]
        peer_id: Option<String>,
        #[serde(default, rename = "offerId", deserialize_with = "explicit_peer")]
        offer_id: Option<String>,
        #[serde(default)]
        address: String,
        dir: PathBuf,
    },
}

fn status(peer: Option<Peer>) -> Value {
    match peer {
        Some(peer) => json!({
            "paired": true,
            "peerId": peer.id,
            "peerTag": peer.discovery_tag(),
            "peer": peer.name,
            "nickname": peer.nickname,
            "autoAccept": peer.auto_accept,
            "expires": peer.expires,
            "address": peer.address,
        }),
        None => json!({"paired": false}),
    }
}

pub fn dispatch(
    state_dir: &Path,
    request: &str,
    input: Option<File>,
    progress: &mut dyn FnMut(u64, u64),
) -> Result<Value> {
    // 避免将包含一次性邀请的原始请求写入诊断消息。
    let request: Request =
        serde_json::from_str(request).map_err(|_| anyhow!("应用请求格式无效"))?;
    ensure!(
        matches!(request, Request::Send { .. }) == input.is_some(),
        "文件句柄与操作不匹配"
    );
    if let Request::Abort { job } = request {
        jobs::abort(job)?;
        return Ok(json!({"ok":true}));
    }
    let node = Node::open(state_dir)?;
    let mut reply = match request {
        Request::Status => status(node.active()?),
        Request::Peers => {
            // Peer is also the on-disk record. Only expose UI fields over JNI.
            let peers: Vec<_> = node
                .peers()?
                .into_iter()
                .filter(|peer| !peer.address.is_empty())
                .map(|p| {
                    json!({
                        "id": p.id,
                        "name": p.name,
                        "nickname": p.nickname,
                        "autoAccept": p.auto_accept,
                        "address": p.address,
                        "expires": p.expires,
                        "peerTag": p.discovery_tag(),
                    })
                })
                .collect();
            json!({"peers": peers})
        }
        Request::Pair { invite, name } => status(Some(node.pair(invite.trim(), &name)?)),
        Request::PairCode {
            address,
            code,
            name,
        } => status(Some(node.pair_code(address.trim(), &code, &name)?)),
        Request::Ping {
            peer_id,
            address,
            name,
        } => {
            let res = if let Some(id) = peer_id {
                node.poll_peer_named(&id, address.trim(), name.as_deref())
                    .map(|(pending, peer_name)| {
                        let offer = pending.map(|p| {
                            let mut obj = json!({"id":p.id,"name":p.name,"size":p.size});
                            if let Some(folder) = p.folder {
                                obj["folder"] = json!(folder);
                            }
                            obj
                        });
                        let mut value =
                            json!({"state":"online","pending":offer.is_some(),"offer":offer});
                        if let Some(peer_name) = peer_name {
                            value["peerName"] = json!(peer_name);
                        }
                        value
                    })
            } else {
                node.ping(address.trim())
                    .map(|pending| json!({"state":"online","pending":pending}))
            };
            match res {
                Ok(value) => value,
                Err(e) if e.is::<AuthDenied>() => json!({"state": "denied"}),
                Err(e) if matches!(e.downcast_ref::<GrantError>(), Some(GrantError::Expired)) => {
                    json!({"state": "expired"})
                }
                Err(e) => return Err(e),
            }
        }
        Request::Forget => {
            node.forget()?;
            status(None)
        }
        Request::Preferences {
            peer_id,
            nickname,
            auto_accept,
        } => {
            ensure!(peer_id.len() == 64, "设备编号不完整");
            node.set_preferences(&peer_id, &nickname, auto_accept)?;
            json!({})
        }
        Request::Revoke { peer_id } => {
            ensure!(peer_id.len() == 64, "设备编号不完整");
            node.revoke(&peer_id)?;
            json!({})
        }
        Request::Decline {
            peer_id,
            address,
            offer_id,
        } => {
            node.decline(&peer_id, address.trim(), &offer_id)?;
            json!({})
        }
        Request::Abort { .. } => unreachable!(),
        Request::ReserveUpload {
            job,
            peer_id,
            address,
            name,
            size,
            sha256,
            folder,
        } => {
            let job = jobs::Job::start(Some(job))?;
            serde_json::to_value(node.reserve_upload_in_folder(
                &peer_id,
                address.trim(),
                &name,
                size,
                &sha256,
                folder.as_deref(),
                &mut || job.check(),
            )?)?
        }
        Request::Send {
            job,
            peer_id,
            address,
            name,
            size,
            folder,
        } => {
            let mut file = input.context("无法读取所选文件")?;
            let job = jobs::Job::start(job)?;
            serde_json::to_value(node.send_checked_in_folder(
                peer_id.as_deref(),
                address.trim(),
                &mut file,
                &name,
                size,
                folder.as_deref(),
                progress,
                &mut || job.check(),
            )?)?
        }
        Request::Receive {
            address,
            dir,
            peer_id,
            offer_id,
            job,
        } => match (peer_id, offer_id) {
            (Some(peer), Some(offer)) => {
                let job = jobs::Job::start(job)?;
                serde_json::to_value(node.receive_from(
                    &peer,
                    address.trim(),
                    &offer,
                    &dir,
                    progress,
                    &mut || job.check(),
                )?)?
            }
            (None, None) if job.is_none() => {
                serde_json::to_value(node.receive(address.trim(), &dir, progress)?)?
            }
            _ => anyhow::bail!("缺少接收设备或文件请求编号"),
        },
    };
    if reply.get("paired").is_some() {
        reply["localId"] = json!(&node.local_id()?[..12]);
    }
    reply["ok"] = Value::Bool(true);
    Ok(reply)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn json_cannot_select_an_existing_process_descriptor() {
        let forged = r#"{"op":"send","fd":1,"size":0,"name":"x"}"#;
        assert!(serde_json::from_str::<Request>(forged).is_err());
    }

    #[test]
    fn explicit_peer_cannot_be_confused_with_legacy_default() {
        let id = "a".repeat(64);
        for mut request in [
            json!({"op":"ping"}),
            json!({"op":"send","name":"x","size":1}),
        ] {
            let target = |value| match serde_json::from_value::<Request>(value).unwrap() {
                Request::Ping { peer_id, .. } | Request::Send { peer_id, .. } => peer_id,
                _ => panic!("unexpected command"),
            };
            assert_eq!(target(request.clone()), None);
            request["peerId"] = json!(id);
            assert_eq!(target(request.clone()).as_deref(), Some(id.as_str()));
            request["peerId"] = Value::Null;
            assert!(serde_json::from_value::<Request>(request).is_err());
        }
    }
}
