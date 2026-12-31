# 局域互传 · LAN P2P

**无需登录账号、无需云端中转**的局域网点对点加密文件互传工具，覆盖 **macOS · iOS / iPadOS · Android · CLI**。

手机与电脑在同一局域网内通过 **Rust + TLS 1.3**（双向自签名证书指纹绑定，启用后量子密钥协商）直连收发照片、录屏与任意文件。一次扫码配对有效期 **30 天**，网络切换或 IP 变动后自动通过 mDNS / Bonjour 寻址并校验既有设备身份，免重复配对。

---

## 下载与安装（v0.10.0）

| 平台 | 安装包 / 入口 | 系统要求 |
| --- | --- | --- |
| **macOS** | [下载个人签名 DMG](https://github.com/blocknotsleep/lan-p2p/releases/download/v0.10.0/lan-p2p-0.10.0-macos-arm64.dmg) | Apple Silicon，macOS 13.0+ |
| **Android** | [下载 Release APK](https://github.com/blocknotsleep/lan-p2p/releases/download/v0.10.0/lan-p2p-0.10.0-android-arm64-release.apk) | ARM64，Android 8.0+ |
| **iOS / iPadOS** | TestFlight 公测包（已提交 Apple 审核） · [下载签名 IPA](https://github.com/blocknotsleep/lan-p2p/releases/download/v0.10.0/lan-p2p-0.10.0-ios-arm64.ipa) | ARM64，iOS / iPadOS 16.0+ |

- **[查看全部版本与 SHA-256 校验值 (Releases)](https://github.com/blocknotsleep/lan-p2p/releases/latest)**
- **macOS 首次启动**：打开 DMG 将「局域互传」拖入 `Applications`。安装包使用开发者个人证书签名（未走 Developer ID 公证），首次打开若提示无法验证开发者，请在「系统设置 → 隐私与安全性」底部点击「仍要打开」。
- **iOS 安装说明**：`v0.10.0` 构建已上传至 Apple TestFlight，待 Apple Beta 外部测试审核通过后将在此公布公开邀请链接；也可按 [iOS 构建与签名指南](lan-p2p/ios/README.md) 使用个人 Apple ID 在 Xcode 真机编译安装。

---

## 核心特性

- **端到端 TLS 1.3 直连**：控制指令与文件流全程双向证书认证与 SHA-256 完整性校验，不经过任何外部服务器。
- **macOS 纯菜单栏极简体验**：
  - 常驻菜单栏、无 Dock 图标占屏，全面采用 macOS 原生系统通知与多文件进度防抖聚合；
  - 支持 **Finder 右键「服务 → 用局域互传发送」**、**系统「共享」扩展** 以及拖拽发送。
- **两步式快捷发送与按需归档命名**：
  - 在 iOS / Android 系统分享面板或 macOS 右键发送时，点选目标设备即可一键直发；
  - 按需展开 **「重命名或分组存入」**：单文件就地重命名（自动保留原后缀），多文件可在接收端今日文件夹下新建自定义子目录打包归档。
- **移动端「文件库（Vault）」与系统级文件提供者**：
  - 电脑发往手机的文件自动归档至类 iCloud Drive / Google Drive 风格的 **文件库**（支持 12 类精细筛选、展开式搜索、图片异步缩略图、文件夹层级浏览、外部应用打开及「导出到…」任意目录）；
  - **Android `DocumentsProvider`**：在微信、邮件、浏览器等第三方应用选文件时，可直接从系统文件选择器的「局域互传」入口选取已收到的文件；应用内也支持从文件库多选回传电脑。
- **大文件后台与保活传输**：
  - **iOS**：单文件 ≥ 32 MiB 时自动协商一次性加密上传凭证并交由系统后台 `URLSession` 托管上传；
  - **Android**：发送期间由 `connectedDevice` 前台服务保活，并支持开启常驻「后台接收」。
- **自定义设备名与独立权限**：
  - 支持自定义本机显示名称并通过心跳自动同步给已配对设备；
  - 每台设备、收发双向独立设置「点按接受」或「完全自动接受」，内置 **简体中文 / English** 双语切换。

---

## 跨平台组件

| 模块 | 技术栈与职责 |
| --- | --- |
| [Rust 传输内核](lan-p2p/crates/core) | SPAKE2 / 配对邀请、双向 TLS 1.3、子目录归档校验、一次性后台上传通道 |
| [桌面守护与 CLI](lan-p2p/crates/cli) | 桌面后台传输引擎与无界面命令行直连工具 `lan-p2p` |
| [macOS 客户端](lan-p2p/macOS) | SwiftUI 菜单栏 Popover、Finder 服务 (`NSServices`)、macOS 共享扩展 (`LanP2PShare.appex`) |
| [iOS / iPadOS 客户端](lan-p2p/ios/README.md) | SwiftUI 主应用与文件库、iOS 分享扩展、大文件后台 `URLSession` 上传 |
| [Android 客户端](lan-p2p/android) | Kotlin + Jetpack Compose Material 3、快捷分享小窗、`VaultDocumentsProvider`、前台传输服务 |
| [多语言与原型](lan-p2p/design) | 中英双语词典（`lan-p2p/i18n`）与历代交互视觉原型稿（`lan-p2p/design/v4` ~ `v9`） |

---

## 快速验证与源码构建

安装稳定版 Rust（支持 Rust 2024）后，即可运行内核全量测试与本机回环自检：

```sh
cd lan-p2p
cargo test --workspace --locked
cargo run --locked -p lan-p2p -- self-test
```

各平台客户端编译、DMG 安装镜像压制与双端模拟器回归脚本详见 **[完整开发与构建指南](lan-p2p/README.md)**。

## 文档索引

- [完整开发与构建指南](lan-p2p/README.md)
- [iOS 构建与签名说明](lan-p2p/ios/README.md)
- [手机与 Mac 互传测试指南](lan-p2p/docs/ANDROID_TEST.md)
- [技术设计与安全验收](lan-p2p/docs/TECHNICAL_DESIGN.md)
- [项目规划](PROJECT_PLAN.md)
