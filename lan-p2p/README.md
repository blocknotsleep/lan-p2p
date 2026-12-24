# 局域互传 · lan-p2p

把多台测试机上的录屏、照片或下载文件直接发到 Mac。手机和电脑在局域网内通过 TLS 1.3 加密传输，一次配对有效 30 天，无需登录 IM 或部署中转服务。也支持从 Mac 回传单个文件。

Android 0.9.0 使用 Kotlin 和 Jetpack Compose Material 3。Mac 0.9.0 与 iOS 0.9.3 使用 SwiftUI。Rust 0.9.0 提供系统后台上传兼容通道。

**[Android 测试指南](docs/ANDROID_TEST.md)** · [iOS 构建与签名](ios/README.md) · [技术设计与验收](docs/TECHNICAL_DESIGN.md) · [项目规划](../PROJECT_PLAN.md)

## 直接测试

1. **启动与配对**　在同一局域网内打开 0.9.0 版 `局域互传.app`，点「添加设备」。Android 安装 `dist/lan-p2p-0.9.0-arm64-debug.apk` 后扫码，或输入电脑 IP 和 8 位配对码。iOS 通过 Xcode 签名安装后可扫码、输入 IP 与 8 位配对码或粘贴邀请。构建产物不纳入 Git。
2. **从手机发送**　Android 在相册或文件管理器中选择「分享」或「打开方式」→「局域互传」。在原应用上方的小窗里左右滑动，点在线电脑即发送。支持多文件分享。iOS 从「照片」或「文件」分享给「局域互传」，直接在分享扩展中横滑并点按电脑即可发送。也可在应用内点设备卡片选文件。
3. **在 Mac 接收**　默认「点按接受」，可在系统通知或菜单栏接受、拒绝。要自动保存，点该手机卡片的「⋯」将接收权限改为「完全接受」。每台设备和两个传输方向独立设置。
4. **查找文件**　Mac 按本地日期保存到 `~/Downloads/LAN P2P/YYYY-MM-DD/`。点完成通知在 Finder 中定位文件，或从菜单栏打开「今日文件夹」。大文件可在「传输列表」查看进度和取消。

## 离开应用后

- **Mac**　关闭窗口后仍可从菜单栏收件。电脑需保持唤醒，退出应用会停止接收。
- **Android**　发起发送后由前台服务跟进本次传输，结束后停止。需要后台收件时，在「传输列表」开启「后台接收」并允许通知，可从通知停止。
- **iOS**　主应用和扩展须共用 App Group。单个文件达到 32 MiB 时，先暂存并等电脑接受，交给系统后台上传后面板自动关闭。小文件和多选走原加密连接，送达前请保持面板打开。主应用仅在前台发现新请求。已通过模拟器系统分享测试，真机签名与锁屏仍待验证。

## 命令行直连

自动发现和逐设备审批由图形版提供。命令行 serve 仍为显式自动收件模式。仅需地址直连时，也可以在项目的 `lan-p2p/` 目录执行以下命令。把电脑局域网 IP 改为实际值。

```sh
./target/release/lan-p2p serve --bind 192.168.1.8:47831 \
  --inbox "$HOME/Downloads/LAN P2P" --invite 192.168.1.8:47831
```

另开终端管理设备。默认设备目录为 `~/.lan-p2p`，各命令也可以用 `--state DIR` 指向同一独立目录。

```sh
./target/release/lan-p2p invite 192.168.1.8:47831
./target/release/lan-p2p peers
./target/release/lan-p2p offer 0123456789ab "/实际路径/测试素材.mp4"
./target/release/lan-p2p cancel 0123456789ab
./target/release/lan-p2p revoke 0123456789ab
```

## 源码构建

在 Apple Silicon Mac 上准备 Xcode（当前验证环境为 27.3）、支持 Rust 2024 的稳定工具链、Android SDK 35、NDK 27.1.12297006 和 JDK 17。更新 Rust 代码后需重新执行原生库构建脚本，再运行 Gradle。脚本使用 `ANDROID_HOME` 与 `ANDROID_NDK_HOME`，在 macOS 默认查找 `~/Library/Android/sdk`。

```sh
./scripts/build-swiftui.sh
rustup target add aarch64-linux-android
./scripts/android-native.sh
(cd android && ./gradlew :app:assembleDebug :app:lintDebug)
./scripts/package-mac.sh
```

### 单独生成 Mac 安装镜像

在仓库根目录 `lan-p2p` 执行下面的命令。安装镜像只包含 Apple 芯片版应用和 Finder 安装入口，适用于 macOS 13 或更高版本。打包脚本使用单独的 Rust 输出目录，需要先缓存好 Cargo 依赖。

```sh
python3 -m venv target/dmg-tools
source target/dmg-tools/bin/activate
python3 -m pip install ds-store==1.3.4 mac-alias==2.2.4
./scripts/package-dmg.sh
```

脚本在 `dist` 中生成压缩的 DMG 和 SHA-256 校验文件。构建时核对应用版本与内置传输端版本，检查权限和文件清单，并挂载成品验证拖拷后签名。使用本地临时签名，未做 Developer ID 签名或 Apple 公证。正式公开分发需另行完成[分发签名和公证](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)。

iOS 可单独构建。下列 `device` 命令只检查无签名构建，打包脚本生成模拟器应用和含 Rust 静态库的 Xcode 工程。真机安装请按 [iOS 说明](ios/README.md)配置签名。

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
./scripts/ios-native.sh
./ios/build.sh simulator
./ios/build.sh device
python3 scripts/package-ios.py
```

## 验证

```sh
cargo fmt --all --check
cargo clippy --workspace --all-targets --locked -- -D warnings
cargo test --workspace --locked
./android/test-pair-input.sh
xcrun swiftc macOS/Sources/AddressHints.swift macOS/Tests/AddressHintTests.swift -o target/test-address-hints
./target/test-address-hints
./target/release/lan-p2p self-test
python3 scripts/test-large.py
```

上述网络测试仅使用本机 TCP 回环。最后一项需要约 1.1 GiB 临时空间。依赖已缓存时可使用 `--frozen` 离线检查。

此前已在 Android 16 的 REDMI Note 17 Pro 和 Mac 上验证失效地址恢复、证书认证和免重新配对。真机测试在应用内模拟了旧地址失效，未修改系统 Wi-Fi。iOS 使用 Bonjour 查找地址，也可在设备详情手动更新。传输中断后需要重发。

在已安装的 Android 测试机上，可用 <code>ANDROID_SERIAL=设备序列号 ./android/test-open-with.sh</code> 验证打开和分享的系统候选。脚本只查询匹配规则，不读取文件内容。

## 双端回归

在无配对记录的 Android 15 ARM64 只读模拟器上安装 0.9.0，启动参数需包含 `-read-only -port 5576`。保留通知权限的初始状态，以便验证应用内接收提示。

```sh
python3 scripts/test-target-picker.py emulator-5576 --picker --screenshots dist/android-0.9.0-preview
```

脚本会创建两台临时桌面端，验证打开方式、系统分享、发送目标、后台发送、确认、拒绝、自动保存、重启以及收件权限互不影响。它只支持只读模拟器。`--picker` 额外通过 AOSP 系统文件选择器验证从设备卡片发起发送。`--screenshots` 只截取测试界面，跳过输入配对码和扫码页面。

多文件分享回归请另起一个无配对记录的只读模拟器会话，安装相同 APK 后执行以下命令。它会临时安装一个独立的分享来源应用，使用五台本地测试电脑检查横向滑动和点按发送，验证来源应用恢复后两份私有文件仍能依次送达。

```sh
python3 scripts/test-popup-batch.py emulator-5576 --screenshots dist/android-0.9.0-preview
```

Mac 状态测试可在项目目录运行以下命令。

```sh
xcrun swiftc -parse-as-library -swift-version 5 -target arm64-apple-macosx13.0 macOS/Sources/{Hub,AddressHints,Bonjour}.swift macOS/Tests/HubTests.swift -o target/test-hub
./target/test-hub
```


## 移动端大文件回归

在独立的只读 Android 模拟器上通过 `python3 scripts/test-popup-large.py emulator-5576` 验证来源应用恢复、熄屏、延迟批准、前台服务生命周期与 256 MiB 文件校验。

iOS 脚本需要 Xcode、Python 3.11 及以上、已编译的 CLI、iOS 静态库和模拟器应用。为每项测试使用独立的、已启动的 iOS 18 模拟器，名称以 `LanP2P-iOS09-` 开头。仅测试用模拟器执行这些脚本，测试会写入临时配对和模拟器共享容器。

```sh
python3 scripts/test-ios-ui.py "$SIM" --screenshots dist/ios-preview
python3 scripts/test-ios-share.py "$SIM" --screenshots dist/ios-preview
python3 scripts/test-ios-background.py "$SIM" --share-only --screenshots dist/ios-preview
python3 scripts/test-ios-background.py "$SIM" --swipe --screenshots dist/ios-preview
python3 scripts/test-ios-background.py "$SIM" --screenshots dist/ios-preview
```

最后一项通过系统分享扩展上传 256 MiB，临时暂停测试接收进程，等来源应用回到桌面后才继续。确认收件内容、回执、共享记录和暂存清理。系统后台能力和真机限制见 [iOS 说明](ios/README.md)。
