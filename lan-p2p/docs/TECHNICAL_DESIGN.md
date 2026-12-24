# 局域互传 · 技术设计与验收

[Android 操作指南](ANDROID_TEST.md) · [iOS 构建与签名](../ios/README.md) · [构建和测试](../README.md) · [阶段规划](../../PROJECT_PLAN.md)

## 1. 结构与边界

当前以 Android 和 iOS 发送文件到 Mac 为主流程，也支持电脑回传。Android 0.9.0 支持系统分享单个或多个文件。macOS 和共享 Rust 内核版本为 0.9.0，iOS 为 0.9.3。

| 组件 | 职责 |
| --- | --- |
| [Mac SwiftUI](../macOS/Sources/Content.swift) | 设备网格、邀请、文件选择与拖放、[菜单栏与传输列表](../macOS/Sources/Transfers.swift)、[系统通知](../macOS/Sources/Notifications.swift)与 Finder 定位 |
| [Mac 控制器](../macOS/Sources/Hub.swift) | 枚举 IPv4 网卡，管理随包启动的 Rust 进程，处理授权事件和当前会话记录 |
| [桌面服务](../crates/cli/src/desktop.rs) | 从匿名管道接收逐行 JSON 命令，最多 8 个接收线程。控制接口只在本机进程间可用 |
| [Android Activity](../android/app/src/main/java/dev/lanp2p/app/MainActivity.kt) | 管理权限申请、扫码和应用内文件选择。[TransferModel](../android/app/src/main/java/dev/lanp2p/app/TransferModel.kt) 通过 StateFlow 驱动 [Compose 设备网格](../android/app/src/main/java/dev/lanp2p/app/ComposeHome.kt)与操作面板 |
| [Android 传输管理](../android/app/src/main/java/dev/lanp2p/app/TransferCenter.java) | 在应用进程内管理各台电脑的在线状态、收发任务、前台服务和通知操作 |
| [iOS SwiftUI](../ios/Sources/Views.swift) | [主应用](../ios/Sources/Hub.swift)负责配对、前台轮询、收发和本地通知。[分享扩展](../ios/ShareExtension/ShareViewController.swift)可独立选择已配对电脑并上传 |
| [移动端公共层](../crates/mobile/src/lib.rs) | [Android JNI](../crates/android/src/lib.rs) 接管 ParcelFileDescriptor 分离出的文件描述符，[iOS C 接口](../crates/ios/src/lib.rs) 打开所选本地文件。两端共用请求处理、传输与进度回调 |
| [Rust 共享内核](../crates/core/src/node.rs) | 身份和配对、会话鉴权、在线探测、上传、待领取任务和下载 |

Mac 端默认使用 TCP 47831，只在选定地址接收。手机主动连接。两端经 TCP + TLS 1.3 直传，每条连接处理一个请求。常规连接使用有界的二进制长度前缀、JSON 控制帧和原始文件流。iOS 系统后台上传在同一监听端口通过独立的 HTTPS 连接传正文。

## 2. 配对与持久授权

- 每端独立生成密钥对和自签证书。`PeerId` 是 DER 编码公钥信息的 SHA-256。授权记录使用完整标识和证书，界面显示前 12 位便于区分同名手机。
- 首先交换 `LP01` 协议头与公开证书，接着由 [rustls](../crates/core/src/session.rs) 强制双向 TLS 1.3 并核对实际叶证书。初次握手只验证持钥，尚无文件权限。连接可暴露地址、公开证书和流量大小。
- 扫码邀请包含地址、电脑证书指纹和随机 32 字节秘密。手机先检查证书指纹，通过加密通道提交秘密。电脑只持久保存秘密的摘要。
- 手输方式需要电脑地址和 8 位数字码。采用 [SPAKE2 及双向确认](../crates/core/src/pairing.rs)，将双方证书和当前 TLS 会话绑定到握手。短码仅保留在常驻接收进程内存，每次邀请最多尝试 5 次。扫码和短码共享 120 秒单次邀请，任一成功、关闭弹窗或刷新后原邀请失效。
- [本地授权](../crates/core/src/store.rs) 在进程间通过文件锁和临时文件提交。授权从配对起固定 30 × 24 小时，不自动续期。新任务开始前双方检查身份、时钟和到期时间。已开始的任务允许自然到期，手动撤销或重新配对会使原任务的授权代号无效，传输过程中及提交前重新检查。
- Mac 状态在 `~/.lan-p2p`，Android 使用应用私有的免备份目录。iOS 主应用和扩展通过 [App Group](../ios/Sources/Native.swift) 共享身份及配对数据，未取得共享容器时仅主应用使用私有存储。密钥由本地文件权限保护，当前未接入系统硬件密钥存储。请勿分享设备目录。测试版按本地系统时间判断授权状态。

## 3. 设备网格与双向收件审批

三端首页都展示已配对设备，点卡片主体选文件，点「⋯」进入详情。接收方可单独为每台设备设置「点按接受」或「完全接受」。备注和接收权限保存在本机的 Peer 记录中。旧记录通过 serde 默认值迁移，不更改原到期时间，重新配对后默认点按接受。文件流、私钥和本地源路径不进入设备发现信息。

```mermaid
sequenceDiagram
    participant M as Mac
    participant A as Android 或 iOS
    A->>M: 已认证上传请求、名称、大小
    alt Mac 对该手机点按接受
        M-->>A: 等待本机用户决定，发件人可取消
    end
    M-->>A: 同意后通知开始，拒绝或超时则终止
    A->>M: 仅在同意后传文件与摘要
    M-->>A: 保存回执
    A->>M: 已配对电脑心跳
    M-->>A: 该手机专属的文件请求 ID、名称、大小
    alt 手机对该电脑点按接受
        A->>A: 在通知或传输列表中等待决定
    end
    A->>M: 接受或拒绝指定 ID
    M-->>A: 仅在接受后返回文件
    A->>M: 本地保存回执
```

- **手机发给 Mac**　「点按接受」可在系统通知或菜单栏批准、拒绝。SwiftUI 通过匿名管道按独立任务编号发送决定，最长等待 60 秒。等待期间只允许控制帧，单次批准不能用于下一份文件。「完全接受」直接开始接收。手机可在等待和传输阶段尝试取消。
- **Mac 收件位置**　Rust 处理上传请求时按电脑本地日期选择 `~/Downloads/LAN P2P/YYYY-MM-DD/`。同日不同设备共用目录。点完成通知在 Finder 中定位文件。Mac 关闭主窗口后仍可在菜单栏查看、取消各笔传输，可选「登录时启动」。退出进程会停止接收。
- **Mac 发给手机**　按设备保留一条有效请求，120 秒失效。请求 ID 绑定随机数、文件名和字节长度，确认时核对 ID，开始正文前检查元数据。手机轮询已配对电脑，按接收权限直接保存或通过本地通知、应用内传输列表等待确认。拒绝、取消、超时、替换旧请求均不得误领另一份文件。任务被消费后传输失败需重新发起。
- **兼容范围**　建议两端同时更新。独立的命令行 serve 命令保留其自动收件语义。默认启动脚本优先打开带审批的 Mac 应用。图形版接收目录、设备身份与 30 天配对沿用旧版。

[文件交付](../crates/core/src/delivery.rs) 先验证文件名和可用空间。接收端使用目标目录内的临时文件，按约定长度以最多 64 KiB 的单端缓冲流式复制，比较 SHA-256，刷新文件并无覆盖提交，重名时自动编号。成功后返回落盘回执，普通失败会回收临时文件。Android 收件回执对应私有目录提交，随后再导出至下载目录。手机资料提供方无法给出长度时会先写本地缓存。当前不支持断点续传、批量发送或额外落盘加密。

## 4. 已配对电脑的自动发现

1. Mac 图形版在 Rust 服务监听成功后，通过 [DNS-SD](../macOS/Sources/Bonjour.swift) 仅在选定网卡注册 `_lanp2p._tcp.local.`，端口 47831。实例名包含电脑公钥指纹前 16 个十六进制字符及随机后缀，TXT 只包含版本、相同公开标识和此接口的 IPv4 地址。网卡或地址变化时重新监听并换新实例。局域网可观察此公开标识，不包含邀请、密钥或文件信息。
2. Android [在线监测器](../android/app/src/main/java/dev/lanp2p/app/PresenceMonitor.java) 优先尝试上次验证的地址。连接失败时，启动限时的 [NSD 浏览](../android/app/src/main/java/dev/lanp2p/app/ComputerSearch.java)，核对实例、TXT、解析地址与端口。失败重试逐步退避。仅在界面活跃或已开启后台接收时监测。
3. 部分公司 Wi-Fi 可以跨网段直连但无法转发 mDNS。Mac 的[备用提示](../macOS/Sources/AddressHints.swift)只面向本次进程最近认证过的私网手机地址，约 10 秒未收到心跳后开始退避发送，180 秒后停止。Android 仅在离线时限时监听 UDP 47832，按消息来源 IP 和固定 TCP 47831 生成候选。数据报仅含协议版本和公开标识。服务端没有最近记录、两端地址同时改变或网络阻断 UDP 时，该路径可能不可用。
4. 两种来源的地址都只是候选。Rust 用原有证书固定和双向 TLS 1.3 完成认证，确认心跳返回成功后才写回地址。被撤销或过期的授权不能通过自动发现恢复。切网时的在途文件不会自动续传。
5. [iOS 自动发现](../ios/Sources/PeerDiscovery.swift)先验证已保存的地址。不可达时使用 Bonjour 搜索配对标识匹配的局域网服务，限制候选数量和解析时间。只有通过 Rust 双向认证后才能更新地址。组播不可用时可在设备详情修改。

## 5. 移动端文件入口与后台行为

### Android

Android 界面使用 Kotlin、Jetpack Compose 和 Material 3。[MainActivity](../android/app/src/main/java/dev/lanp2p/app/MainActivity.kt) 处理系统入口、权限和文件选择。[TransferModel](../android/app/src/main/java/dev/lanp2p/app/TransferModel.kt) 通过 StateFlow 提供设备、弹窗和传输状态。[TransferCenter](../android/app/src/main/java/dev/lanp2p/app/TransferCenter.java) 在应用进程内管理传输，页面关闭或切入后台时已开始的发送仍可继续。确认发送后清除待发送文件，失败时保留重试入口。扫码页通过 Compose 的 AndroidExternalSurface 提供 Camera2 预览。

[系统匹配规则](../android/app/src/main/AndroidManifest.xml)为独立的 [SharePopupActivity](../android/app/src/main/java/dev/lanp2p/app/SharePopupActivity.kt) 注册 ACTION_SEND、ACTION_SEND_MULTIPLE、ACTION_VIEW。带 MIME 的 content URI 匹配单文件打开请求。缺少 MIME 时限定系统下载、媒体和文档提供方。应用不接管网页或原始文件路径，不申请全盘存储权限。参见 [Android Intent 匹配](https://developer.android.com/guide/components/intents-filters)和[数据匹配规则](https://developer.android.com/guide/topics/manifest/data-element)。

[分享小窗](../android/app/src/main/java/dev/lanp2p/app/SharePopup.kt) 通过透明 Activity 和 Compose ModalBottomSheet 显示在来源应用上方。它有单独的任务归属，不列入最近任务，无需悬浮窗权限。VIEW 读取 Intent.data，分享读取 EXTRA_STREAM，缺失时回退到 ClipData。仅接受 content URI，对相同 URI 去重，用 ContentResolver 读取文件名和大小。

[小窗状态](../android/app/src/main/java/dev/lanp2p/app/SharePopupModel.kt)只订阅配对设备的在线状态。设备在 LazyRow 中横向排列。点设备时再次校验设备 ID、授权有效期和在线状态，拦截重复点击，直接开始发送并关闭小窗。关闭或滑动均不会发起传输。小窗不启动主界面，也不会自行开启反向收件。应用内的文件选择器仍保留发送确认。

系统分享场景仅提供已验证在线的目标。收发与权限操作使用完整设备 ID，发送时再次核对证书，不会因连接失败回退到其他电脑。[设备详情](../android/app/src/main/java/dev/lanp2p/app/ComposeSheets.kt)支持备注、接收权限、更改地址与解除配对。

- 分享小窗将所选 URI 通过 ClipData 和临时只读授权交给应用内部的 [SendService](../android/app/src/main/java/dev/lanp2p/app/SendService.java)。前台服务启动后，按原顺序一次发送一份文件，每份使用独立任务 ID。中途取消、失败或遭拒绝时停止后续文件。服务随本批结束而停止。若无法启动服务，小窗提示重试。
- 需要后台收件时，在[传输列表](../android/app/src/main/java/dev/lanp2p/app/ComposeTasks.kt)打开「后台接收」并允许通知。[ReceiveService](../android/app/src/main/java/dev/lanp2p/app/ReceiveService.java) 持续显示通知，用户可随时停止。两个服务均使用 `START_NOT_STICKY`，系统终止后不会主动重启。
- Android 10 及以上导出成功后，点完成通知尝试打开[下载目录](../android/app/src/main/java/dev/lanp2p/app/DownloadLocation.java)中的 `LAN P2P`，不支持目录跳转时尝试打开系统下载列表。Android 8 和 9 使用应用私有目录，支持另存。

### iOS

iOS 0.9.1 起仅通过系统分享扩展接收外部文件。已移除主应用的通用文档打开声明及相关路由，避免在系统分享面板出现会启动主界面的重复目标。主应用可扫码、输入地址和 8 位码或粘贴邀请。主应用和分享扩展共用 App Group。最近 30 条记录采用独立文件原子写入。系统「分享」支持多选，横滑找电脑，点按直接发送。小文件和多选走原加密通道，按顺序准备文件并传输。每收到一份回执就清理当前副本，失败时可重试剩余文件。

主应用仅在前台轮询新收件请求。收到的文件保存在 `Documents/已接收`。完成通知可定位文件。直连任务可申请有限后台时间，系统要求结束时请求取消。后台上传不提供常驻收件服务。

### 单个大文件的系统后台上传

单个文件达到 32 MiB 时，iOS 分享扩展和主应用默认使用此通道。该阈值是当前产品选择。苹果的[后台传输说明](https://developer.apple.com/documentation/foundation/downloading-files-in-the-background)限制了可用协议与上传来源，系统只能接管文件型的 HTTP/HTTPS 上传，无法接管已有的 Rust TCP 会话。[分享扩展与容器](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/ExtensionScenarios.html)说明了独立会话与 App Group 的要求。

1. 共享目录暂存文件并排除备份，按 1 MiB 分块计算 SHA-256。主程序不需常驻。准备和等待审批期间分享面板仍在前台。
2. 在现有双向认证连接上使用 `reserve_upload` 提交元数据。电脑按设备权限自动批准或等待用户决策。审批通过后下发单文件凭证、已配对电脑的证书与端口。Mac 用 `reserved` 事件关闭原审批行，实际接收时显示进度。
3. [接收端](../crates/core/src/upload.rs)仅在进程内保留凭证摘要，绑定配对身份、文件名、长度和内容摘要。每份凭证只能领取一次，在 20 分钟或授权到期时失效，以先到者为准。接收进程重启会清空待用凭证。
4. [iOS 后台会话](../ios/Sources/BackgroundUpload.swift)使用独立标识、App Group、TLS 1.3、文件型 PUT 和临时 Bearer 授权。挑战处理按目标地址、端口和配对证书 DER 精确匹配，不关闭全局信任验证。客户端任务记录不写凭证。系统任务提交后小窗自动收起。
5. 电脑只接受 `PUT /v1/upload`，核对长度和凭证，限制首部大小，不接受分块和冲突的长度。流式写入期间和提交前检查授权，摘要一致后原子保存，返回 201 及 `X-LanP2P-SHA256`。iOS 核对响应及摘要才写入送达记录，清理暂存文件。主应用通过后台会话回调接收扩展结束后的结果。
6. 旧电脑不支持或未批准时不会自动改走直连。可在主应用关闭系统后台上传。网络中断或回执丢失时先查收件文件夹，避免重复发送。系统调度可能推迟，强制退出可能取消上传。参见 [Apple 后台会话生命周期](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/background(withidentifier:))。

## 6. 已验证范围

- Rust 工作区测试覆盖独立进程重启、地址改变、错误证书、两种邀请互斥、错误码及限次、授权到期与撤销、回执、同名文件、越界文件名、断流清理和 JNI 描述符释放。
- Android 15 ARM64 模拟器已验证数字配对、前台心跳、等待领取提示、文件落盘及 SHA-256、重启免配对和撤销。早期 0.2.0 另验证过系统分享回传、回环 1 GiB 文件和 3 个并发客户端。
- Mac 图形版采用本地签名。界面稿位于 [design/v2](../design/v2/index.html)，含示例设备。运行版只显示真实授权记录。物理相机和多台测试机的吞吐仍需实测。
- 0.4.0 在 REDMI Note 17 Pro 上通过 [DiscoveryProbe](../android/app/src/androidTest/java/dev/lanp2p/app/DiscoveryProbe.java) 将内存初始地址设为不可用的回环端口。Mac 侧 DNS-SD 浏览及解析成功。手机跨网段仅用 mDNS 未能找到 Mac，加入备用提示后真机自动重连成功，身份和授权到期时间保持不变。测试未改变真实网卡地址。
- Android 0.4.1 在 REDMI Note 17 Pro（Android 16）上通过 [打开方式查询](../android/test-open-with.sh)。另用 Download 中的两份测试文件验证了冷启动与 singleTop 复用，均停留在待发送状态。
- 0.5.0 的[双目标测试](../scripts/test-target-picker.py)使用独立只读 Android 模拟器和两台临时接收端。已验证配对第二台时保留文件、取消时两端均无文件、确认后仅非默认目标收到一份内容一致的文件、离线后从列表移除。
- 0.6.0 已在隔离模拟器与两台临时 Mac 接收进程之间验证单设备授权、批准前无文件落盘、双向手动收件、拒绝、自动接受持久化和另一台设备不受影响。另有 [Rust 桥接测试](../crates/cli/tests/desktop_permissions.rs)及 [Swift 状态测试](../macOS/Tests/HubTests.swift)。
- 0.7.0 的 Android 模拟器回归覆盖等待批准时切到后台、前台服务随上传结束停止、Mac 日期目录和文件一致性。Mac 端已验证关闭主窗口后仍在监听。回环大文件与多客户端测试分别使用 1 GiB 文件、3 份同名的 16 MiB 文件。
- Android 0.8.0 的 Compose 版在 Android 15 ARM64 模拟器上验证了数字配对、设备网格筛选、打开方式、系统分享传入文件、后台发送后回到设备页、传输列表、记录、逐设备接收权限和后台接收服务启停。另从设备卡片进入系统文件选择器，确认发送后在目标电脑逐字节验证文件。扫码页验证到相机预览启动和返回，真机二维码识别仍待验证。
- REDMI Note 17 Pro（Android 16）已从 0.6.0 覆盖升级至 0.8.0。应用冷启动后原有设备仍显示在线，设备详情和传输列表入口可见，系统打开与分享的 14 项匹配检查通过。该版本的完整收发测试使用模拟器。
- Android 0.9.0 在同一台 REDMI 上从 0.8.0 覆盖升级，15 项系统入口匹配检查通过，包括单文件分享、多文件分享和下载文件打开。新版保留主应用内的文件选择流程。
- [单文件小窗测试](../scripts/test-target-picker.py)在只读模拟器上先打开系统「文件」，再使用 ACTION_VIEW 传入下载文件。局域互传冷启动时只出现小窗。点关闭回到文件页，点目标则在电脑审批前回到文件页。后台传输完成后，只有选中的电脑收到一份原样文件。
- [多文件分享测试](../scripts/test-popup-batch.py)在只读 Android 15 模拟器上配对五台临时电脑。一个独立的测试应用通过临时读取授权分享两份私有文件。滑动设备行没有触发发送，点按原来不可见的第五台电脑后立即返回测试应用，电脑随后批准接收。两份文件内容和顺序均正确，其他四台电脑没有收到请求。
- Android 15 ARM64 模拟器的[大文件测试](../scripts/test-popup-large.py)使用 256 MiB 私有文件。小窗收起、返回桌面、熄屏和延迟批准后完成发送。等待与传输中检查前台服务，收件 SHA-256 一致，完成后服务停止。
- iOS 18.3.1 模拟器已验证主应用数字配对、设备筛选、权限切换、发送页、系统分享扩展双文件直发，以及五台临时电脑的在线探测。单独测试了 Mac 回传并校验收件内容。
- [iOS 256 MiB 测试](../scripts/test-ios-background.py)从真实系统分享面板调用扩展。测试端批准后暂停接收进程，等小窗收起且来源应用退回桌面再恢复接收。文件 SHA-256 与生成样本一致。结果仅反映模拟器与本机回环，真机 Wi-Fi、长时间锁屏和相机扫码仍待验证。


### iOS 0.9.3 分享界面

iPhone 13 Pro（iOS 27.2.1）实机截图显示，系统分配给分享扩展的区域接近全屏。此前 SwiftUI 用固定高度的滚动视图贴底，剩余区域露出不透明的系统背景。0.9.2 按文件、设备与传输状态的实际高度排版，透明处理扩展自身与内容区域同尺寸的背景层，底部背景延伸到安全区。0.9.3 将单台和多台电脑统一成同一横向列表，图标和设备名称共用点按区域。手指横向拖动时只滚动列表，点按设备才发送。

已在 iPhone 13 Pro（iOS 27.0 模拟器）通过系统分享面板实测，主应用保持退出、点按长名称设备、校验送达内容、收起后返回来源应用。每次升级系统应验证透明背景、底部安全区、长名称、等待授权及取消操作。
