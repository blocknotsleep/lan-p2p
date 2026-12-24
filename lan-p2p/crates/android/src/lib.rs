//! JNI 在调用线程上同步运行。仅传递 JSON 元数据，正文通过文件描述符流式读取。
#![cfg(unix)]

use anyhow::{Result, ensure};
use jni::{
    JNIEnv,
    objects::{JObject, JString, JValue},
    sys::{jint, jstring},
};
use lan_p2p_mobile::dispatch;
use serde_json::{Value, json};
use std::{
    fs::File,
    os::fd::FromRawFd,
    panic::{AssertUnwindSafe, catch_unwind},
    path::Path,
    ptr,
};
fn invoke(
    env: &mut JNIEnv,
    bridge: &JObject,
    state_dir: &JString,
    request: &JString,
    input: Option<File>,
) -> Result<Value> {
    ensure!(!state_dir.is_null() && !request.is_null(), "缺少请求参数");
    let state_dir: String = env.get_string(state_dir)?.into();
    let request: String = env.get_string(request)?.into();
    let mut failed = false;
    dispatch(
        Path::new(&state_dir),
        &request,
        input,
        &mut |done, total| {
            // 出现 Java 异常后不再调用 JNI 回调，原始异常在返回调用方时传播。
            if !failed {
                let args = [JValue::Long(done as i64), JValue::Long(total as i64)];
                failed = env
                    .call_method(bridge, "onProgress", "(JJ)V", &args)
                    .is_err();
            }
        },
    )
}

/// # Safety
/// 仅由 NativeBridge.call 调用。fd 为 -1 或经 ParcelFileDescriptor.detachFd()
/// 转移所有权的有效文件描述符。传入的 JNI 引用只在本次调用中使用。
#[unsafe(no_mangle)]
pub unsafe extern "system" fn Java_dev_lanp2p_app_NativeBridge_call(
    mut env: JNIEnv,
    bridge: JObject,
    state_dir: JString,
    request: JString,
    fd: jint,
) -> jstring {
    let result = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Java 在调用时独占转交 fd。先取得所有权，确保后续任何失败都会关闭它。
        let input = (fd >= 0).then(|| unsafe { File::from_raw_fd(fd) });
        match invoke(&mut env, &bridge, &state_dir, &request, input) {
            Ok(value) => value,
            Err(err) => json!({"ok": false, "error": format!("{err:#}")}),
        }
        .to_string()
    }));
    if env.exception_check().unwrap_or(true) {
        return ptr::null_mut();
    }
    let reply = result
        .as_deref()
        .unwrap_or(r#"{"ok":false,"error":"传输内核异常，请重试"}"#);
    env.new_string(reply)
        .map_or(ptr::null_mut(), JString::into_raw)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Read;
    use std::os::{fd::OwnedFd, unix::net::UnixStream};

    #[test]
    fn rejected_requests_release_transferred_descriptors() {
        for invalid in [
            "{",
            r#"{"op":"status"}"#,
            r#"{"op":"send","name":"x","size":-1}"#,
        ] {
            let (reader, mut other) = UnixStream::pair().unwrap();
            other.set_nonblocking(true).unwrap();
            let input = File::from(OwnedFd::from(reader));
            let result = dispatch(Path::new(""), invalid, Some(input), &mut |_, _| {});
            assert!(result.is_err());
            // 对端立即收到 EOF，说明描述符未泄漏。
            assert_eq!(other.read(&mut [0; 1]).unwrap(), 0);
        }
    }
}
