# 局域互传 · lan-p2p

**无需登录账号、无需云端中转**的局域网点对点加密文件互传工具，覆盖 **macOS · iOS / iPadOS · Android · CLI**。

设备间在局域网内基于 **Rust + TLS 1.3**（双向自签名证书绑定，支持后量子密钥协商）直连传输；一次扫码配对有效 **30 天**，网络切换或 IP 变动后自动通过 mDNS / Bonjour 寻址并由 Rust 校验既有证书身份，无需重复配对。

**[下载最新版本 (Releases)](https://github.com/blocknotsleep/lan-p2p/releases/latest)** · **[Android 测试指南](docs/ANDROID_TEST.md)** · **[iOS 构建与签名](ios/README.md)** · **[技术设计与验收](docs/TECHNICAL_DESIGN.md)**

---

## 下载与安装（v0.10.0）

| 平台 | 安装方式 | 系统要求 |
| --- | --- | --- |
| **macOS** | [下载个人签名 DMG](https://github.com/blocknotsleep/lan-p2p/releases/download/v0.10.0/lan-p2p-0.10.0-macos-arm64.dmg) | Apple Silicon，macOS 13.0+ |
| **Android** | [下载 Release APK](https://github.com/blocknotsleep/lan-p2p/releases/download/v0.10.0/lan-p2p-0.10.0-android-arm64-release.apk) | ARM64，Android 8.0+ |
| **iOS / iPadOS** | TestFlight 公测包（已上传 Apple 审核） · [下载签名 IPA](https://github.com/blocknotsleep/lan-p2p/releases/download/v0.10.0/lan-p2p-0.10.0-ios-arm64.ipa) | ARM64，iOS / iPadOS 16.0+ |

> **安装提示**
> - **macOS**：打开 DMG 将「局域互传」拖入 `Applications`。安装包使用开发者个人证书签名（未走 Developer ID 公证），首次启动若提示无法验证开发者，可在「系统设置 → 隐私与安全性」中点击「仍要打开」。
> - **Android**：使用独立发布密钥签名；若此前安装过 Debug 测试包，请先导出需保留的文件，卸载旧包后再安装 Release APK。
> - **iOS / iPadOS**：构建版本已提交至 Apple TestFlight，待外部测试审核通过后可在此通过公开邀请链接一键加入；也可下载源码使用个人 Apple ID 在 Xcode 真机编译安装（详见 [iOS 构建与签名](ios/README.md)）。

---

## 核心特性

- **点对点端到端加密**：全部控制信令与文件流均运行在 Rust `rustls` TLS 1.3 双向认证通道之上，配对指纹严格绑定，拒绝任何未授权局域网节点探测或投递。
- **macOS 零打扰菜单栏工作流**：
  - 纯菜单栏常驻（无 Dock 图标占屏），全面采用 macOS 原生系统通知与多文件传输进度防抖聚合；
  - 支持 **Finder 右键「服务 → 用局域互传发送」** 与 **系统「共享」扩展**，在任意位置右键即可唤起菜单栏发送面板。
- **两步式快捷发送与按需归档命名**：
  - 在 iOS、Android 系统分享面板或 macOS 右键发送时，点选目标设备进入确认页；
  - 默认一键极速直发，也可按需展开 **「重命名或分组存入」**：单文件支持就地改名（自动保留后缀），多文件支持在接收端今日目录下新建自定义子文件夹打包归档。
- **移动端「文件库（Vault）」与跨应用文件提供者**：
  - 电脑发送到手机的文件自动索引至应用内 **文件库**（支持 12 类精细文件筛选、横向展开式搜索、本地图片异步缩略图、文件夹层级浏览、调用外部应用打开及「导出到…」任意系统目录）；
  - **Android 系统级 `DocumentsProvider`**：在微信、邮件、浏览器等任意第三方应用中选择文件时，可直接从系统文件选择器的「局域互传」入口选取沙盒内已收到的文件；
  - 应用内向电脑发送时，同样支持直接从「文件库」多选回传。
- **大文件与后台传输**：
  - **iOS**：单文件 ≥ 32 MiB 时自动握手一次性加密凭证并交由系统后台 `URLSession` 托管上传，面板自动收起；
  - **Android**：发送期间自动拉起 `connectedDevice` 前台服务保活，并支持开启「后台接收」。
- **自定义设备名与双向独立权限**：
  - 支持自定义本机名称并通过心跳自动同步给已配对设备；
  - 每台配对设备在收、发两个方向独立配置「点按接受」或「完全自动接受」；
  - 全平台内置 **简体中文 / English** 双语支持。

---

## 快速上手

1. **配对设备**　将手机与 Mac 连入同一局域网。点击 Mac 菜单栏「局域互传 → 添加设备」，用手机端扫码（或输入 IP + 8 位配对码 / 粘贴邀请码），一次配对 30 天内有效。
2. **手机发往电脑**　在手机相册或文件管理器点「分享 → 局域互传」，点选在线电脑即可发送；需要改名或新建子目录归档时点开「重命名或分组存入」。
3. **电脑发往手机**　在 Finder 中选中一个或多个文件，右键「服务 → 用局域互传发送」（或「共享 → 局域互传」，也可直接把文件拖入菜单栏弹窗的设备卡片），确认即发。
4. **查收与导出**　Mac 端默认按日期保存在 `~/Downloads/LAN P2P/YYYY-MM-DD/`（含你指定的子分组目录）；手机端在底部 **「文件库」** 标签页按分类或搜索快速检索，点击即可用外部应用打开或导出到系统目录。

---

## 仓库架构

```text
lan-p2p/
├── crates/
│   ├── core/        # Rust TLS 1.3 传输内核、配对存储、目录归档与一次性后台上传通道
│   ├── cli/         # 桌面守护进程与命令行直连工具 (lan-p2p)
│   ├── mobile/      # 移动端跨平台控制与收发调度层
│   ├── android/     # Android JNI 桥接库 (liblanp2p.so)
│   └── ios/         # iOS C FFI 静态库 (liblanp2p_ios.a)
├── macOS/           # SwiftUI 菜单栏应用 + Finder 服务 + macOS ShareExtension
├── ios/             # SwiftUI iOS/iPadOS 客户端 + iOS ShareExtension
├── android/         # Kotlin + Jetpack Compose Material 3 客户端 + VaultDocumentsProvider
├── i18n/            # 多语言词典 (zh-Hans / en)
├── design/          # 历代交互与视觉原型稿 (离线自包含 HTML)
└── scripts/         # 原生库交叉编译、DMG 镜像压制与双端自动化回归脚本
```

---

## 命令行直连

图形端负责 mDNS 自动发现、逐设备审批与文件库管理；仅需命令行直连时，可在 `lan-p2p/` 目录运行：

```sh
./target/release/lan-p2p serve --bind 192.168.1.8:47831 \
  --inbox "$HOME/Downloads/LAN P2P" --invite 192.168.1.8:47831
```

另开终端管理配对与发送（默认状态目录为 `~/.lan-p2p`，也可用 `--state DIR` 指定独立目录）：

```sh
./target/release/lan-p2p invite 192.168.1.8:47831
./target/release/lan-p2p peers
./target/release/lan-p2p offer 0123456789ab "/实际路径/测试素材.mp4"
./target/release/lan-p2p cancel 0123456789ab
./target/release/lan-p2p revoke 0123456789ab
```

---

## 源码构建

在 Apple Silicon Mac 上准备 Xcode（当前验证环境为 27.3）、支持 Rust 2024 的稳定工具链、Android SDK 35、NDK `27.1.12297006` 和 JDK 17。更新 Rust 代码后请先重新执行对应平台的原生库脚本。

### macOS 与 Android

```sh
./scripts/build-swiftui.sh
rustup target add aarch64-linux-android
./scripts/android-native.sh
(cd android && ./gradlew :app:assembleDebug :app:lintDebug)
```

生成 macOS DMG 安装镜像（支持通过 `LANP2P_MAC_SIGN_ID` 指定钥匙串签名证书指纹，缺省使用本地临时签名 `-`）：

```sh
python3 -m venv target/dmg-tools
source target/dmg-tools/bin/activate
python3 -m pip install ds-store==1.3.4 mac-alias==2.2.4
./scripts/package-dmg.sh
```

### iOS / iPadOS

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
./scripts/ios-native.sh
./ios/build.sh simulator
./ios/build.sh device
python3 scripts/package-ios.py
```

真机与分享扩展需配置个人团队与共享 `App Group`，详见 [iOS 构建与签名](ios/README.md)。

---

## 自动化验证与回归

```sh
cargo fmt --all --check
cargo clippy --workspace --all-targets --locked -- -D warnings
cargo test --workspace --locked
./android/test-pair-input.sh
xcrun swiftc -parse-as-library -swift-version 5 -target arm64-apple-macosx13.0 \
  macOS/Sources/{Engine,HubModels,Hub,AddressHints,Bonjour,L10n}.swift macOS/Tests/HubTests.swift -o target/test-hub
./target/test-hub
./target/release/lan-p2p self-test
python3 scripts/test-large.py
```

更多 Android 只读模拟器分享弹窗回归（`test-target-picker.py`、`test-popup-batch.py`、`test-popup-large.py`）与 iOS 256 MiB 后台分享回归（`test-ios-ui.py`、`test-ios-share.py`、`test-ios-background.py`）见 `scripts/` 目录及 [技术设计与验收](docs/TECHNICAL_DESIGN.md)。
