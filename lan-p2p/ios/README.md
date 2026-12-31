# 局域互传 iOS 0.10.0

iPhone 与 iPad 使用 SwiftUI，支持 iOS 16 及以上和 arm64。手机直接向局域网里的电脑双向互传，分享扩展与主应用共用 Rust 配对身份、设备列表、自定义设备名和最近 30 条记录。系统后台上传需要配套的 **Mac 0.10.0**（兼容 0.9.0+），旧电脑可继续使用前台直连。

## 安装到 iPhone 或 iPad

工程不绑定公司或个人团队。主应用和分享扩展需要相同的 App Group，只有获得该共享组授权的应用才能访问配对目录。若只在自己的设备调试，可先参考 [Apple 的 iOS 能力表](https://developer.apple.com/help/account/reference/supported-capabilities-ios/)和[个人调试账号说明](https://developer.apple.com/help/account/basics/about-your-developer-account)。使用免费账号时，Xcode 管理描述文件，需定期重新签名。计划在 TestFlight 或 App Store 分发时，请选择个人 Apple Developer Program 会员。

1. 在 Xcode 的 Settings → Accounts 中登录个人 Apple 账号。打开 `ios/LanP2P.xcodeproj`，选中 `LanP2P` 和 `LanP2PShare`，在 Signing & Capabilities 中选择同一个个人团队。
2. 先使用个人独有的反向域名设置 `ios/App.xcconfig` 中的 `LAN_BASE_BUNDLE_ID` 与 `LAN_APP_GROUP`。缺省应用标识为 `dev.lanp2p.ios`，扩展为 `dev.lanp2p.ios.share`，共享组为 `group.dev.lanp2p.ios`。扩展 ID 与共享组名都由主应用 ID 派生。两个 target 都要启用 App Groups，勾选同一组，且两份描述文件均需包含该组。参见 [Apple 的配置步骤](https://developer.apple.com/help/account/identifiers/enable-app-capabilities/)。只将本工具的两个 target 加入该组。
3. 选择已启用开发者模式的真机，构建运行。允许局域网访问，按需允许通知和相机。若照片的分享列表里暂时没有「局域互传」，在分享目标末尾的「更多」中查找。
4. Mac 打开「添加设备」。在手机上扫码、输入电脑地址和 8 位数字码，或粘贴完整邀请。默认端口为 TCP 47831。一次配对有效 30 天。请勿转发邀请或复制身份目录。

切换签名团队时建议使用新的应用 ID，与旧版并存。新应用的配对与已接收文件不会自动从旧容器迁入，请用新应用重新配对。确认所需文件已导出后再自行处理旧版。

## 日常操作

- **系统分享**　在「照片」或「文件」中选择文件，点「分享」→「局域互传」。在线设备始终显示在同一横排，左右滑动可查看更多。轻点设备图标或名称即向该设备发送，不需要二次确认。未发送时点 × 或小窗外侧可以关闭，滑动不会触发传输。iOS 决定哪些来源允许使用该入口。
- **单个大文件**　单份文件达到 32 MiB 时，分享扩展自动准备后台上传。先等文件就绪及电脑批准。系统接手后面板自动收起，可以去做其他事。Mac 设为「完全接受」可省去电脑端的批准。面板关闭表示已交接，收到回执才会写入「传输记录」。
- **小文件或多选**　使用原加密直连，依次上传，保持面板开启至完成。多选按单个文件分别审批，失败后可以继续剩余文件。不会重新发送已经获得回执的文件。
- **应用内选文件**　点电脑卡片 → 选择「照片或视频」或「选择文件」→「确认发送」。大文件可关闭「系统后台上传」，便于连接旧版电脑。系统「分享」只走独立小窗。0.9.1 移除了会将主应用拉到前台的通用文档打开入口。
- **设备管理**　点卡片「⋯」设置备注、接收权限、更改地址或解除配对。权限仅决定本机如何接收对方发来的文件。电脑换 IP 后，优先验证上次地址，失败后通过 Bonjour 查找候选地址，并由 Rust 校验原有身份。
- **接收文件**　打开主应用等待新请求。通知可以接受、拒绝或定位到已收到的文件。无通知权限时在「传输」页操作。文件保存在 `Documents/已接收`，可预览或再分享，也可以在「文件」→「我的 iPhone」或「我的 iPad」中访问。

## 后台与失败处理

iOS 没有常驻接收服务。主应用挂起后不轮询新请求。普通直连任务可申请有限后台时间，系统要求结束时会尝试取消。已交给后台 URLSession 的任务由系统调度，可能被延迟。不要强制退出应用。电脑需要保持唤醒，手机和电脑需要在可互访的网络中。

大文件会先复制到共享容器，分块计算 SHA-256，再通过现有配对通道申请只允许当前文件的一次性上传凭证。请为暂存和系统拷贝留出空间。凭证在签发后 20 分钟或设备授权到期时失效，以较早的时刻为准。电脑端进程重启也会使未用凭证失效。电脑收到 HTTPS PUT 后核对权限、字节数和摘要，保存后回传校验结果。路径与授权凭证不会写入传输历史。

若电脑不支持新入口、未批准、换网、系统延迟过久或网络中断，不会自动改用其他设备或重发。先核对 Mac 今日文件夹，确认没有收到后再重试。当前没有断点续传。后台回调可能延迟，进度以系统提供的回调为准。

## 从源码构建

已使用 Apple Silicon Mac、Xcode 27.3、iOS 18.3.1 模拟器与 Rust 稳定版验证。Xcode 工程压缩包附带两种 Rust 静态库，解压时保留 `ios` 和 `target` 的相对位置。使用仓库源码时，在 `lan-p2p` 目录执行以下命令。

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
./scripts/ios-native.sh
./ios/build.sh simulator
./ios/build.sh device
python3 scripts/package-ios.py
```

模拟器产物位于 `ios/.build/DerivedData/Build/Products/Debug-iphonesimulator/LanP2P.app`。`device` 只检查无签名真机构建，不能直接安装。修改 Rust 源码后要重新生成静态库。请勿把真机签名资料打入分发包。
