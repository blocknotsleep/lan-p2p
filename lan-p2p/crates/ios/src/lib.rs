//! Synchronous iOS adapter. Ownership of picked URLs stays in the Swift host.
use anyhow::{Context, Result, ensure};
use serde_json::{Value, json};
use std::{
    ffi::{CStr, CString, c_char, c_void},
    fs::File,
    panic::{AssertUnwindSafe, catch_unwind},
    path::Path,
};

type Progress = Option<unsafe extern "C" fn(*mut c_void, u64, u64)>;

fn call(state: &Path, request: &str, progress: &mut dyn FnMut(u64, u64)) -> Result<Value> {
    let mut args: Value = serde_json::from_str(request).context("无法读取请求")?;
    let mut input = None;
    if args["op"] == "send" {
        let raw = args
            .as_object_mut()
            .context("文件请求无效")?
            .remove("path")
            .context("缺少文件路径")?;
        let path = Path::new(raw.as_str().context("路径无效")?);
        ensure!(path.is_absolute(), "需要绝对路径");
        let path = path.canonicalize().context("所选文件已不可用")?;
        ensure!(
            !path.starts_with(state.canonicalize()?) && path.is_file(),
            "请重新选择普通文件"
        );
        let file = File::open(path).context("无法读取所选文件")?;
        let size = file.metadata()?.len();
        args["size"] = json!(size);
        input = Some(file);
    }
    lan_p2p_mobile::dispatch(state, &args.to_string(), input, progress)
}

/// # Safety
/// Both pointers must remain valid NUL-terminated UTF-8 strings for this call.
/// If provided, progress and ctx must be valid on the caller's thread until return.
/// The caller owns the returned string and must release it exactly once with lp_free.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lp_call(
    state_dir: *const c_char,
    request_json: *const c_char,
    progress: Progress,
    ctx: *mut c_void,
) -> *mut c_char {
    let output = catch_unwind(AssertUnwindSafe(|| -> Result<Value> {
        ensure!(!state_dir.is_null() && !request_json.is_null(), "缺少参数");
        // SAFETY: pointers are borrowed for the duration of this synchronous call.
        let state = unsafe { CStr::from_ptr(state_dir) }.to_str()?;
        let request = unsafe { CStr::from_ptr(request_json) }.to_str()?;
        call(Path::new(state), request, &mut |done, total| {
            if let Some(cb) = progress {
                // SAFETY: Swift retains the callback context until lp_call returns.
                unsafe { cb(ctx, done, total) };
            }
        })
    }));
    let reply = match output {
        Ok(Ok(value)) => value,
        Ok(Err(e)) => json!({"ok":false,"error":format!("{e:#}")}),
        Err(_) => json!({"ok":false,"error":"传输内核异常"}),
    };
    // JSON serialization escapes all NUL bytes.
    CString::new(reply.to_string())
        .expect("JSON contains no NUL")
        .into_raw()
}

/// # Safety
/// ptr must be null or an unmodified, still-owned result from lp_call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lp_free(ptr: *mut c_char) {
    if !ptr.is_null() {
        // SAFETY: caller transfers the original allocation back to Rust.
        drop(unsafe { CString::from_raw(ptr) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn share_and_main_app_use_the_same_paired_mac() -> Result<()> {
        use lan_p2p_core::node::{Event, Node, today_folder};
        use std::net::TcpListener;

        let root = tempfile::tempdir()?;
        let state = root.path().join("AppGroup");
        let mac = Node::open(&root.path().join("Mac"))?;
        let inbox = root.path().join("Downloads");
        let sample = root.path().join("测试录屏.mov");
        let body = vec![21; 512 * 1024 + 71];
        std::fs::write(&sample, &body)?;
        let listener = TcpListener::bind("127.0.0.1:0")?;
        let address = listener.local_addr()?.to_string();
        let (_, code) = mac.invite_both(&address)?;
        let state = CString::new(state.to_str().unwrap())?;
        let invoke = |request: Value| -> Result<Value> {
            let input = CString::new(request.to_string())?;
            let ptr =
                unsafe { lp_call(state.as_ptr(), input.as_ptr(), None, std::ptr::null_mut()) };
            let answer = serde_json::from_slice::<Value>(unsafe { CStr::from_ptr(ptr) }.to_bytes());
            unsafe { lp_free(ptr) };
            let answer = answer?;
            ensure!(answer["ok"] == true, "{}", answer["error"]);
            Ok(answer)
        };
        std::thread::scope(|scope| -> Result<()> {
            let serve = || -> Result<Event> {
                let (tcp, _) = listener.accept()?;
                mac.handle(tcp, &inbox, "Mac", &mut |_, _| {})
            };
            let server = scope.spawn(serve);
            let paired =
                invoke(json!({"op":"pair_code","name":"iPhone","address":address,"code":code}))?;
            assert!(matches!(server.join().unwrap()?, Event::Paired(_)));
            let peers = invoke(json!({"op":"peers"}))?;
            assert_eq!(paired["peerId"], peers["peers"][0]["id"]);
            let server = scope.spawn(serve);
            let grant = invoke(json!({"op":"reserve_upload","name":"后台录屏.mov","size":3,
                "sha256":"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
                "peerId":paired["peerId"],"address":address,"job":"ios-reserve"}))?;
            assert!(matches!(server.join().unwrap()?, Event::Reserved(_)));
            assert_eq!(grant["uploadPort"], listener.local_addr()?.port());
            assert_eq!(grant["uploadToken"].as_str().unwrap().len(), 64);
            assert!(!grant["certificate"].as_str().unwrap().is_empty());
            assert!(grant["expires"].as_u64().unwrap() <= paired["expires"].as_u64().unwrap());
            let server = scope.spawn(serve);
            let uploaded = invoke(json!({"op":"send","name":"测试录屏.mov","path":sample,
                "peerId":paired["peerId"],"address":address,"job":"ios-transfer"}))?;
            assert_eq!(uploaded["size"], body.len());
            let Event::Received(_, receipt) = server.join().unwrap()? else {
                anyhow::bail!("missing receipt")
            };
            let dest = inbox.join(today_folder()?).join("测试录屏.mov");
            assert_eq!(std::fs::read(&dest)?, body);
            assert_eq!(receipt.path, Some(dest.canonicalize()?));
            Ok(())
        })
    }
    #[test]
    fn roundtrip_and_reject_private_identity() -> Result<()> {
        let dir = tempfile::tempdir()?;
        let state = CString::new(dir.path().to_str().unwrap())?;
        let invoke = |args: Value| -> Result<Value> {
            let req = CString::new(args.to_string())?;
            let out = unsafe { lp_call(state.as_ptr(), req.as_ptr(), None, std::ptr::null_mut()) };
            let value = serde_json::from_slice(unsafe { CStr::from_ptr(out) }.to_bytes());
            unsafe { lp_free(out) };
            Ok(value?)
        };
        let status = invoke(json!({"op":"status"}))?;
        assert_eq!(status["ok"], true);
        assert_eq!(status["paired"], false);
        assert_eq!(invoke(json!({"op":"peers"}))?["peers"], json!([]));
        let result =
            invoke(json!({"op":"send","path":dir.path().join("identity.json"),"name":"test"}))?;
        assert_eq!(result["ok"], false);
        assert!(!result.to_string().contains("identity.json"));
        Ok(())
    }
}
