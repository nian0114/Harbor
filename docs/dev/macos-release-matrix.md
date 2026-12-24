# macOS 发布验收矩阵

2026-12-17，审计基线 `431cb30e`。**目前不足以签收完整 Mac 版本。** 本次按 [PRD](../PRD.md) 第 5 节核对 25 个 FR，24 个涉及 Mac，FR-17 仅适用 Android。第 2 节的 7 项指标中，G2、G6 有历史达标记录，另 5 项待补证。未对当前提交重新生成发布包。

[原型增量追踪](macos-d16-implementation.md)的 30/30 覆盖 16 个提交和 6 个 FR 的选定范围。全量验收还包括其他需求、设备、网络及发布包。不同层级的条目有交集，不合并换算完成百分比。

## 功能证据

2026-12-22，用户确认 FR-03、FR-04、FR-05 的 macOS 全量复测均已通过。表中用例数沿用 2026-12-17 审计基线。

下表链接到 PRD 原文和测试源码。数字为本轮通过的用例数，查阅项仅提供入口。部分验证表示有相关回归，仍需按原文补证。增量通过只沿用已签收的增量范围。末列列出关键复核点和已知限制，未发现证据不等于功能缺失。FR-03 的两个第 8 条及 FR-07 重复编号的第 6 至 9 条均保留在链接范围内。

| 需求 | 优先级 | 证据状态 | 测试或实现 | 发布前复核与边界 |
|---|---|---|---|---|
| [FR-01](../PRD.md#L80-L137) 主机管理 | P0 | 部分验证 | [HostRoutes](../../macos/Tests/HarborTests/HostRoutesTests.swift) ×5、[HostGroups](../../macos/Tests/HarborTests/HostGroupsTests.swift) ×4、[HostPresentation](../../macos/Tests/HarborTests/HostPresentationTests.swift) ×3、[HostArrangement](../../macos/Tests/HarborAppTests/HostArrangementTests.swift) ×3 | 两级跳板与速连、50 条配置导入、三类失败、千台主机滚动及搜索性能、默认图标。 |
| [FR-02](../PRD.md#L138-L177) 凭据库 | P0 | 硬件待验 | [VaultDEKStore](../../macos/Tests/HarborTests/VaultDEKStoreTests.swift) ×14、[VaultKeyVerification](../../macos/Tests/HarborTests/VaultKeyVerificationTests.swift) ×6、[KeyStorage](../../macos/Tests/HarborTests/KeyStorageTests.swift) ×7、[LocalSecretStore](../../macos/Tests/HarborTests/LocalSecretStoreTests.swift) ×4、[SharedPasswordCredential](../../macos/Tests/HarborAppTests/SharedPasswordCredentialTests.swift) ×1 | OpenSSH 实登、Touch ID 每次签名、FIDO2、存储迁移和恢复、SSH Agent、三账号团队权限。仅 Linux 的第 8 条另测。 |
| [FR-03](../PRD.md#L178-L274) SSH 与工作台 | P0 | 全量复测通过 | [TerminalInputDelivery](../../macos/Tests/HarborAppTests/TerminalInputDeliveryTests.swift) ×3 | vttest ≥95%、分屏广播、拖动与宽字符、标签动画和菜单。终端吞吐见 G2，拔网 30 秒见 G7。 |
| [FR-04](../PRD.md#L275-L290) 本地终端 | P0 | 全量复测通过 | [TerminalFileDrop](../../macos/Tests/HarborAppTests/TerminalFileDropTests.swift) ×4 | 本地 shell 环境、与 SSH 混合分屏广播隔离。第 2 条只适用 Android。 |
| [FR-05](../PRD.md#L291-L321) SFTP 文件管理 | P1 | 全量复测通过 | [SftpCheckpoint](../../macos/Tests/HarborTests/SftpCheckpointTests.swift) ×2 | 1 GiB 传输、A→B 直传、权限修改、断网重试与续传、活动标签交互。普通队列重试修复见 `c8840fb9`。 |
| [FR-06](../PRD.md#L322-L338) 端口转发 | P1 | 部分验证 | [ForwardBatch](../../macos/Tests/HarborAppTests/ForwardBatchTests.swift) ×5 | 真实 Local、Dynamic SOCKS5、端口冲突和 SSH 中断清理，计时开关 ≤1 秒。 |
| [FR-07](../PRD.md#L339-L438) 远程桌面 | P1 | 增量通过 | [DesktopFileTransfer](../../macos/Tests/HarborAppTests/DesktopFileTransferTests.swift)（查阅） | 增量 8/8。补 Wi-Fi 1080p 交互、关页 5 秒内释放端口及不支持 RemoteApp 的真实主机。L3 已有受控事件。 |
| [FR-08](../PRD.md#L439-L455) 片段与历史 | P1 | 部分验证 | [SnippetWrite](../../macos/Tests/HarborAppTests/SnippetWriteTests.swift) ×3 | 模板参数、跨端 5 秒同步、密码输入排除及历史记录抽检。 |
| [FR-09](../PRD.md#L456-L477) 已知主机 | P1 | 部分验证 | [KnownHostTrust](../../macos/Tests/HarborTests/KnownHostTrustTests.swift) ×5、[KnownBrowser](../../macos/Tests/HarborAppTests/KnownBrowserTests.swift) ×13 | 首次拒绝、密钥变化、500 条导入去重、删除后重连与持久筛选。 |
| [FR-10](../PRD.md#L478-L495) 连接日志 | P1 | 增量通过 | [ConnectionLog](../../macos/Tests/HarborTests/ConnectionLogTests.swift) ×4、[LogsBrowser](../../macos/Tests/HarborAppTests/LogsBrowserTests.swift) ×3 | 增量 1/1。补 Excel 实开 CSV 和传输、本机存储脱敏抽检。 |
| [FR-11](../PRD.md#L496-L527) 账号与同步 | P0 | 部分验证 | [SyncServerConfiguration](../../macos/Tests/HarborTests/SyncServerConfigurationTests.swift) ×1、[SyncKit](../../macos/Tests/HarborTests/SyncKitTests.swift) ×16 | 双端离线合并、设备吊销、恢复码、错误口令、切换服务端及 G3。保留 Android 互通依赖。 |
| [FR-12](../PRD.md#L528-L556) 共享 Console | P0 | 部分验证 | [ShareKit](../../macos/Tests/HarborTests/ShareKitTests.swift) ×9、[ShareParticipantPermission](../../macos/Tests/HarborAppTests/ShareParticipantPermissionTests.swift) ×2 | 跨端输入、停止后 3 秒断开、五观看端 CPU、Relay 保密性与 G4。 |
| [FR-13](../PRD.md#L557-L596) 监控与提醒 | P0 | 部分验证 | [WatchNotificationDedup](../../macos/Tests/HarborAppTests/WatchNotificationDedupTests.swift) ×4 | 补 G5、远端退出 2 秒、OSC 133、前台静默、双实例路由和面板交互。第 5 条仅 Android。 |
| [FR-14](../PRD.md#L597-L603) 串口 | P2 | 硬件待验 | [SerialConfiguration](../../macos/Tests/HarborTests/SerialConfigurationTests.swift) ×3、[SerialForm](../../macos/Tests/HarborAppTests/SerialFormTests.swift) ×2 | USB-TTL 实物回环、波特率和断开重连。配置与表单测试不覆盖实体串口。 |
| [FR-15](../PRD.md#L604-L621) 外观与设置 | P1 | 部分验证 | [Theme](../../macos/Tests/HarborTests/ThemeTests.swift) ×6 | 六皮肤、三档标签、跨窗口即时更新及重启保持。已有局部截图。 |
| [FR-16](../PRD.md#L622-L626) 休眠与重连 | P0 | 设备待验 | [SleepPolicy](../../macos/Sources/Harbor/SleepPolicy.swift)（查阅） | 实机睡眠、合盖唤醒、断开重连及可选防休眠断言的建立和释放。原验收段只列移动端和 Linux，Mac 依据需求正文。 |
| [FR-17](../PRD.md#L627-L650) 移动端交互 | P0 | 不适用 | 无 | Android 专项，无独立 Mac 签收项。FR-11、12 的跨端互通仍需验证。 |
| [FR-18](../PRD.md#L651-L685) 主机生命周期 | P0 | 部分验证 | [HostStoreWrite](../../macos/Tests/HarborAppTests/HostStoreWriteTests.swift) ×5、[HostBrowserGesture](../../macos/Tests/HarborAppTests/HostBrowserGestureTests.swift) ×7、[VaultDeletion](../../macos/Tests/HarborTests/VaultDeletionTests.swift) ×10 | 详情编辑、实时排序、删除关闭关联标签与撤销、复制导出及指纹提示。第 7 条仅 Android。 |
| [FR-19](../PRD.md#L686-L714) SFTP 队列 | P0 | 部分验证 | [SftpQueue](../../macos/Tests/HarborAppTests/SftpQueueTests.swift) ×5、[SftpReset](../../macos/Tests/HarborAppTests/SftpResetTests.swift) ×3 | 补分阶段日志、实际文件操作、三任务并发、过滤焦点及运行中重置的资源清理。 |
| [FR-20](../PRD.md#L715-L734) 命令面板 | P1 | 部分验证 | [PaletteRank](../../macos/Tests/HarborTests/PaletteRankTests.swift) ×12、[PaletteRowActivation](../../macos/Tests/HarborAppTests/PaletteRowActivationTests.swift) ×6 | 逐页验证 ⌘K 搜索、跳转、Esc 返回原焦点且 PTY 无输入。 |
| [FR-21](../PRD.md#L735-L753) 终端设置 | P1 | 部分验证 | [TerminalPublicFont](../../macos/Tests/HarborAppTests/TerminalPublicFontTests.swift) ×1 | 八套终端主题、分屏联动、滑杆预览、默认值和工具条，核对中英文与系统字体。第 4 条仅 Android。 |
| [FR-22](../PRD.md#L754-L775) Markdown 阅读 | P2 | 增量通过 | [MarkdownDocument](../../macos/Tests/HarborTests/MarkdownDocumentTests.swift) ×3、[MarkdownPreview](../../macos/Tests/HarborAppTests/MarkdownPreviewTests.swift) ×15 | 增量 2/2。候选版复核命令区域、预览与 Raw、胶囊关闭和真实 SFTP。 |
| [FR-23](../PRD.md#L776-L819) 多 Agent 协作 | P2 | L1 通过，L2 暂缓 | [CollaborationBoard](../../macos/Tests/HarborTests/CollaborationBoardTests.swift)（查阅） | 增量 10/10 限 L1。L2 按约定 pending，补登录后 CLI、真实 NFS 及独立主机交接；模拟 429 单列。 |
| [FR-24](../PRD.md#L820-L856) 会话恢复 | P1 | 增量通过 | [SessionLayout](../../macos/Tests/HarborTests/SessionLayoutTests.swift) ×14、[SessionReopen](../../macos/Tests/HarborAppTests/SessionReopenTests.swift) ×11 | 增量 4/4。SIGKILL、混合 DPI 和双全屏有历史证据。移屏为模拟，实际拔插待验。 |
| [FR-25](../PRD.md#L857-L901) 文件拖放 | P1 | 增量通过 | [TerminalFileDrop](../../macos/Tests/HarborAppTests/TerminalFileDropTests.swift) ×4、[DesktopFileTransfer](../../macos/Tests/HarborAppTests/DesktopFileTransferTests.swift)（查阅） | 增量 5/5。PROMPT31 [RDP 文件往返](rdp-file-roundtrip.md#prompt31-rdp-文件往返通过)通过，首轮超时后连续 7 轮通过。Helper 落盘已测，反向用剪贴板。VNC 用独立客机调用拖入处理方法，未测物理双机鼠标手势。 |

## 发布指标

门槛取自 [PRD 第 2 节](../PRD.md#L43)。数值来自[历史验收记录](macos-prd-acceptance-2026-12-11.md)。本轮定向测试未重测性能。

| 指标 | Mac 门槛 | 证据与判定 | 签收所需操作 |
|---|---|---|---|
| G1 冷启动 | 点击图标至可输入 ≤1.5 秒 | 部分验证。5 次重复进程启动中位 861.6 ms，最慢 1274.0 ms | 从 Finder 启动候选版本，核对真实 shell 提示符和可输入时间，区分冷暖启动 |
| G2 终端吞吐 | ≥100 MB/s，120 Hz 掉帧率 <1% | 历史达标。[内建屏五轮](macos-g2-optimization.md)最低 104.51 MB/s，119.67 至 120 fps，掉帧 0 至 0.28% | 同一候选包在内建屏、低电量模式关闭时复测，记录实际呈现和吞吐 |
| G3 同步保密 | 凭据端到端加密，服务端存储及日志不可还原用户私钥、密码和会话正文 | 通过（Mac、Core 和同步服务端，模型辅助工程复审） | [复审结论、证据及范围](g3-privacy.md) |
| G4 共享延迟 | 同城跨端输入至另一端回显 P95 ≤150 ms | 待跨设备测量。本机 Relay 结果不能确认 | 在两台设备记录按键和实际回显，留网络条件、样本量及 P95 |
| G5 完成提醒 | 20 场景，准确率 ≥95%，误报率 ≤5% | 待场景测量。已有通知去重回归 | 固定 CLI、编译、下载的正负样本和预期时点，报告正确、漏报、误报及各自分母 |
| G6 体积与内存 | 安装包 ≤40 MB，空闲内存 ≤150 MB | 历史达标。Universal DMG 约 17.18 MiB，5 轮空闲峰值 97.67 MiB | 对候选包复测体积和 physical footprint，核对签名及无调试入口 |
| G7 弱网恢复 | 断网 60 秒内恢复保留滚动历史，持久模式进程连续 | 部分验证。持久直连和跳板重附着各 28 项检查通过 | 标准及持久 SSH 分别测直连、跳板、30 秒及 60 秒断网与弱网。核对历史和持久模式进程身份 |

## 复验顺序

1. 固定候选提交、构建参数、架构及安装包摘要。先跑 Core、Swift、AppKit 全套，单列跳过和失败。优先补 G1、G5、G7，在同一包重测 G2、G6。
2. 并行准备 G3 审计与 G4 双设备环境。按 [PRD 第 6 节](../PRD.md#L902)补本机输入延迟 ≤8 ms、会话崩溃率 <0.1%、超时取消、数据库迁移、默认遥测和崩溃上报脱敏证据。
3. 实机排期覆盖 macOS 13、Intel、VoiceOver、Touch ID、FIDO2、USB 串口及显示器拔插。补查图标、CJK、各主题和缩放比例。每次记录提交、设备与系统、用例、实际值、通过或失败原因和证据位置。
4. [FR-23 L2](collaboration-e2e.md)按用户决定待环境恢复再验。[Windows 视频 Agent](agent-feasibility.md)另行验收。G2 测本地终端，不能推断远程视频实际帧率。

## 本轮回归

本轮共 224 项通过，0 失败、0 跳过，两个测试进程均正常退出。下列为测试筛选条件，使用项目 macOS 构建环境及已有的 Core 链接参数。重复关联到多个 FR 的用例只计一次。

- Swift 模型层 19 类，128 项。SwiftPM 的 `--filter` 使用 `HarborTests\.(ConnectionLogTests|SyncServerConfigurationTests|ThemeTests|HostRoutesTests|HostGroupsTests|VaultDEKStoreTests|VaultKeyVerificationTests|ShareKitTests|KeyStorageTests|LocalSecretStoreTests|SftpCheckpointTests|MarkdownDocumentTests|SessionLayoutTests|HostPresentationTests|VaultDeletionTests|KnownHostTrustTests|SyncKitTests|SerialConfigurationTests|PaletteRankTests)/`。
- AppKit 19 类，96 项。使用 `scripts/test-macos-controllers.py` 的 `--filter` 参数 `HostArrangementTests|HostStoreWriteTests|SharedPasswordCredentialTests|TerminalInputDeliveryTests|TerminalFileDropTests|SftpQueueTests|SftpResetTests|ForwardBatchTests|SnippetWriteTests|KnownBrowserTests|LogsBrowserTests|ShareParticipantPermissionTests|WatchNotificationDedupTests|SerialFormTests|HostBrowserGestureTests|PaletteRowActivationTests|TerminalPublicFontTests|MarkdownPreviewTests|SessionReopenTests`。
- 增量计数由 `python3 scripts/check-d16-trace.py` 核对。该脚本只检查增量追踪表。
