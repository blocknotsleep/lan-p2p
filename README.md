# 局域互传 · LAN P2P

把测试机上的录屏、照片和文件直接发到同一局域网里的电脑。手机和电脑配对后，打开系统分享面板，轻点在线设备即可发送。文件通过加密连接直接传输，配对有效期为 30 天。

| 平台 | 实现 |
| --- | --- |
| [Rust 内核](lan-p2p/crates/core) | 设备配对、授权、加密传输和文件完整性校验 |
| [macOS](lan-p2p/macOS) | SwiftUI 设备网格、菜单栏接收、逐设备审批、按日期归档 |
| [iOS](lan-p2p/ios/README.md) | SwiftUI 主应用、分享扩展、大文件后台上传 |
| [Android](lan-p2p/android) | Jetpack Compose、系统分享和打开方式、前台传输服务 |

## 开发

安装稳定版 Rust 后，在仓库根目录运行以下命令。

```sh
cd lan-p2p
cargo test --workspace --locked
cargo run --locked -p lan-p2p -- self-test
```

各平台的编译与测试见[开发指南](lan-p2p/README.md)。安装包、开发者签名和设备配对记录不纳入版本控制。

## 文档

- [项目规划](PROJECT_PLAN.md)
- [技术设计与验收](lan-p2p/docs/TECHNICAL_DESIGN.md)
- [手机与 Mac 互传测试指南](lan-p2p/docs/ANDROID_TEST.md)
