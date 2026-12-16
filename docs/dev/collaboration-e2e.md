# Mac 多 Agent 协作

## 2026-12-17 剩余验收 pending

L1 保持 10/10 通过。L2 已验证 12/18 个本地与 SSH 组合。以下项目暂停，条件具备后逐项恢复。

| pending 项目 | 恢复条件 |
|---|---|
| Kiro、AGY 本地 | 可交互的本机登录环境 |
| Qoder、Qoder CN 本地及 SSH | 两端可用的登录环境与模型 |
| 真实限流与恢复 | 可复现供应商限流的测试环境，已有模拟 429 证据保留 |
| 跨机工作现场交接 | 真实共享挂载与独立主机的差异传输测试环境 |

## AGY 远端 SSH 补验

在真实 Linux 主机的空临时目录运行用户提供的交互式 Bash 别名。直接 SSH 探针和 Harbor 经本机隔离 sshd 转接远端均收到指定编号的 pass。模型为 Gemini 4 Neon，沿用 accept-edits 模式，测试内容仅要求文本回复。Harbor 首次遇到模型未加载时停止，等状态栏完整后投递成功，输入计数增加 2。离线回放覆盖未就绪、同文草稿、生成中与一次回执。未验证本地或其他模式。

## CodeBuddy 2.191.3 登录环境复测

此前登录页来自临时 HOME。本机正常 HOME 已登录，CLI 在首次探针期间提示更新到 2.191.3。仅信任本轮的空临时目录。直接 PTY、Harbor 本地预设、本机隔离 SSH 分别发送一条简短的编号回执测试，使用真实 deepseek-v4.1-flash。两条 Harbor 路径均核对多行正文、输入计数增量 2 和 pass 回执。未验证独立远端账号。日常回归使用终端回放，不调用订阅。

## MiMoCode 及登录条件补验

MiMoCode 0.1.18 中文 Build 首页，108 × 36。经用户授权在隔离目录确认工作区和服务协议，真实 CLI 在本地与隔离 SSH 连接回环模型，通过五行正文、单次提交及 pass 回执。主请求中第一个用户文本块与预览相同，其余三个块由 CLI 添加。常规回归回放终端画面，不代为确认协议。AppKit 入口回归 14 项全部通过。

CodeBuddy 选择仅信任临时文件夹后进入站点登录。Qoder 和 Qoder CN 首屏要求登录。[官方 BYOK 文档](https://docs.qoder.com/cli/custom-models.md)要求通过 /model 的 Custom 向导配置，供应商受账户与套餐限制，尚未证实支持任意回环地址。AGY 留待后续实测。下方历史表保留首次观察。

## Kiro 3.10.2 SSH 实测

在已登录 Linux 主机的空临时目录确认信任。直接 PTY 探针和 Harbor 经隔离 sshd 转接远端的多行投递均获得指定编号的 pass，分别消耗 0.07 和 0.04 credits。目录已删除。常规回归仅用隔离 SSH 回放。未验证本地 Kiro。

## 2026-12-17 七款 CLI 的 L2 复测

macOS AppKit，36 × 108 PTY，临时 HOME 和空工作目录。隔离 sshd 在本机运行。七款 CLI 各跑本地和 SSH 一次，首次观察均未发生自动输入。Kiro 额外等到 12 秒确认登录提示。以下六款仍缺交互验收证据。

| CLI | 本地和 SSH 观察 | 多行投递与回执 |
|---|---|---|
| Kiro | 登录询问，无括号粘贴 | 外部条件阻塞 |
| CodeBuddy | 工作区信任，无括号粘贴 | 外部条件阻塞 |
| AGY | Google OAuth 或云项目选择 | 外部条件阻塞 |
| Qoder CN | 登录选择 | 外部条件阻塞 |
| Qoder | 登录选择 | 外部条件阻塞 |
| MiMoCode | 目录信任。临时空目录另测可见折叠粘贴，本地复测出现服务协议和隐私政策，未代为接受 | 外部条件阻塞 |
| OpenCode 1.19.3 | Build 首页，临时 OpenAI 兼容回环模型 | 本地和 SSH 均通过 |

OpenCode 整段粘贴五行会折叠，单独粘贴换行曾引入系统剪贴板内容并进入本机模拟服务。正式实现拒绝空白片段。回归用例核验主请求与预览正文完全一致，一次入队、一次回车、一次 pass。仅覆盖初始 Build 输入框，未验证后续轮次、真实订阅或物理跨机。

## Codex CLI 0.163.0 本地与隔离 SSH

真实 Codex 使用临时 HOME、CODEX_HOME、空工作区和本机 Responses 模拟服务。AppKit 用例 `testCodexLoopbackDelivery` 和 `testCodexSSHLoopbackDelivery` 均验证五行正文、一次粘贴、一次回车和一次 pass 回执。Codex 还会发送标题请求，统计主请求时仅排除工具列表为空且结构化输出只要求 title 的请求。测试不使用真实订阅，不涉及物理跨机或长期运行。

## Claude Code 隔离 SSH 交互

真实 Claude Code 2.1.197 经本机隔离 sshd 的交互 PTY 连接回环模拟模型。修复前粘贴后停在折叠标记，模型未收到任务。修复后验证一次展开、完整任务正文、一次提交和 pass 回执。AppKit 宿主 63 项通过，0 跳过。测试临时脚本仅在隔离环境启动 CLI，产品不安装脚本或助手。未使用真实订阅或物理跨机环境。

## Claude Code 本地交互

真实 Claude Code 2.1.197 连接本机模拟模型服务，临时 HOME 和空白工作区，工具调用关闭。测试驱动仅在确认临时项目路径后模拟用户确认信任，先验证 Harbor 在该页面拒绝投递。五行任务经过折叠、展开、逐行核验和一次提交，主请求包含完整正文一次，正确识别带标记的 pass 回执。未使用真实订阅。尚未验证其他八款 CLI 的完整交互、SSH 下真实 Claude 的折叠输入或一小时连续运行。

AppKit 62 项通过，前移展开前的状态检查后另复跑 4 项投递回归。Core 会话测试 14676 次检查无失败，系统 Bash 版本过旧，跳过 OSC 133 历史检查。

## 真实 CLI 首屏与授权期限

后续复测补齐下表中的三个未确认项。Harbor 从本地预设直接启动 Qoder 和 Qoder CN（均为两个 Node 进程）、CodeBuddy（单个 Node 进程），8 秒时分别识别为对应工具，输入计数均为零。两款 Qoder 停在登录页，CodeBuddy 停在信任确认页。测试不涉及登录后交互。普通 Node、自定义命令、非会话首进程和混合 CLI 候选由单元测试覆盖。

Mac 本地 AppKit 宿主，隔离 HOME，100 × 30 PTY。九款真实交互程序逐一启动，分别观察 5 秒和 8 秒，输入计数均保持为零。修复 `83e6831d` 后第二轮结果如下。

| CLI | 前台识别 | 首屏观察 |
|---|---|---|
| Codex | codex | 登录。第一轮短暂有两个同名进程，拒绝自动选择 |
| Claude Code | claude.exe | 主题选择 |
| Kiro CLI | kiro-cli | 登录，未启用括号粘贴 |
| AGY | agy | 登录选择 |
| MiMoCode | .mimocode | 未启用括号粘贴 |
| OpenCode | opencode.exe | 连接和输入提示 |
| Qoder、Qoder CN | 未确认 | 登录选择，只有通用 Node 进程 |
| CodeBuddy | 未确认 | 信任提示，只有通用 Node 进程 |

没有登录、代选信任或向真实 CLI 提交任务。前台名称无法证明程序来源。上述结果不覆盖九款 CLI 的实际多行回显和工作回执。

`390dc4c8` 回归共 93 项模型测试和 61 项 AppKit 测试通过。可控时钟覆盖排队到期以及到期前一秒完成粘贴、到期禁止发送回车。尚未实跑一小时或验证真实系统睡眠唤醒。

## L2 单次返工与限流接替

Mac `3fc083e2`、`82e04f9c`，AppKit 宿主 60 项通过。隔离 sshd 用例验证第一次检查退回后原成员收到新编号，第二次退回没有新增输入。双 sshd 用例由测试程序输出模拟 429，备用终端完成提交并登记回执，原终端保持连接。确认后向备用终端输入一个字符，验证不再派发且原分工保持。测试未使用真实订阅或跨物理机环境。

## L2 可选屏幕回执

Mac 模型与启动测试 92 项、AppKit 宿主 57 项通过。隔离 sshd 测试用临时接收程序验证默认关闭时原文不变，开启后从实际收到的任务取出编号，回复 pass，核对 Board 的成员、结果和编号。受控 VT 覆盖错误编号、重复回执、权限提示和人工输入。Board 单独覆盖双成员汇合、退回、旧轮次拒收及阻塞转人工。

测试接收程序仅用于隔离测试。未验证九款真实 CLI 的最终回复排版或真实订阅限流。

## 2026-12-16 L2 单次授权派发

AppKit 宿主 55 项通过。新增三项覆盖本地命名替身进程与可控 VT 页面、用户输入和回显变化、隔离 sshd 接收程序。SSH 用例从默认人工模式切到自动，确认多行任务，上游未通过时输入计数保持不变。人工通过上游后，接收端逐字节核对括号粘贴和一次回车。权限与 429 提示下方有空行时也禁止粘贴。

尚未逐款验证真实 CLI 的输入框、折叠粘贴和回显。此轮未验证自动接替或自主返工。L1 验收数据单列如下。

## 2026-12-16 L1 验收

按 PRD `e78f67aa` 核验。Mac 本机，两个独立的回环 sshd，无真实订阅。代码截至 `5c017271`。FR-23 的 10 个追踪项采用 L1 人工协作口径。旧版 Hook 和自动派发结果不计入。

| 命令 | 版本 | 本机 PTY | SSH PTY |
|---|---|---|---|
| kiro-cli | 3.11.0 | 通过 | 通过 |
| codebuddy | 2.191.1 | 通过 | 通过 |
| agy | 1.5.17 | 通过 | 通过 |
| codex | 0.163.0 | 通过 | 通过 |
| claude | 2.1.197 | 通过 | 通过 |
| qodercn | 1.1.114 | 通过 | 通过 |
| qoder | 1.1.114 | 通过 | 通过 |
| opencode | 1.19.3 | 通过 | 通过 |
| mimo | 0.1.14 | 通过 | 通过 |

版本矩阵在 `d6a9dd37` 上由临时探针执行。绑定两个 shell，各自以空环境、临时 HOME 和指定 PATH 运行九款真实程序的 `--version`，从 Harbor VT 读取结果。两侧输入计数在测试命令写入后保持不变，未产生自动票据。本地入口判断另用受控进程验证，覆盖包装进程、歧义和标题误报。矩阵仅证明命令在已绑定终端可运行。未逐款验证登录后交互页面、真实模型响应或供应商限流。

最终回归共 143 项通过，0 跳过。模型和 UI 的工作流分层验证，未将模拟结果当作 CLI 自主交付。

- Swift 单元测试 91 项，筛选 AgentLaunchPlanTests、AgentProcessObservationTests 和 Collaboration 系列。覆盖命令别名、依赖、检查、退回、返工、人工判定与历史保留。
- AppKit 宿主 52 项，运行 `python3 scripts/test-macos-controllers.py --build-dir .cache/prd-macos-audit --filter 'SnapshotHandoffTests|Collaboration|WorkspaceBoardRuntimeTests|SftpFs'`。覆盖预览与复制一致性、暂停和恢复屏幕观察、权限提示、原终端保留、取消、失效确认、转交与文件恢复。
- 429 由测试终端打印，SSH 交接走真实 SFTP。共享目录以同一目录验证取消和确认均不创建快照。未联验物理跨机、真实 NFS 挂载或真实 429。

2026-12-16，Mac 接收端独立恢复。SnapshotHandoffTests、Collaboration、WorkspaceBoardRuntimeTests、SftpFs 共 49 项通过，0 跳过。双隔离 sshd 模拟 429 交接后关闭发送端网络转发，等源会话释放，从接收成员选择加密记录并确认恢复。两次写入均撤销，任务归属和无关文件保持不变。另验证源目录删除、重开快照库、错误目标、排除规则变化、目标后续编辑和记录失效。未使用真实订阅或物理跨机环境。

2026-12-16，Mac `f4bda256`。多文件交接重试原先会丢失中断前的回滚记录。修复前本地回归预期恢复三条路径，实际仅恢复最后一条。修复后重新打开加密快照库，确认重试只写剩余文件，回滚恢复最初删除的文件、撤销两次新增并保留期间的无关修改。双隔离 sshd 联验先写入小文件，再中断 2 MiB 文件上传，重试后经原生弹窗回滚，两个文件均撤销，任务仍归接替人。协作与快照回归 48 项通过，0 跳过。

2026-12-16，Mac `389c487a`、`af3d7460`。双 SSH 转交测试增加真实 SFTP 断连。两个本机回环转发器分别在源端下载和目标端上传 2 MiB 随机文件期间切断一次连接。断连时原任务、剪贴板和两端 PTY 保持不变，目标没有出现完成文件。重新发起交接后，Core 报告的复用长度分别与解密后的本地下载断点和远端上传断点一致，最终内容逐字节相符，断点已清除。

最初按 TCP 转发字节数断开时，曾在下载断点落盘前断开。改为确认临时文件非空后再断开。完整回归 47 项通过，双向断连用例另连续复测两次通过。三次下载均复用 480,000 字节，上传均复用 502,144 字节。长度受缓冲和时序影响，不是网络流量节省值。未覆盖整机断网或两台物理机的广域网故障。

2026-12-16，Mac `60acff4e`。SnapshotHandoffTests、Collaboration、WorkspaceBoardRuntimeTests、SftpFs 共 47 项通过，0 跳过。新增 `testLimitedSSHMemberTransfersWorkspaceToSeparateSSHHost` 在同一台 Mac 启动两个独立 sshd，使用不同端口、主机记录、主目录和 SSH 终端，耗时 11.145 秒。

源终端模拟 429 后从成员面板选择独立目录转交。预览后修改目标文件，首次应用被拒绝，任务、剪贴板和待写文件均未变化。重新预览并确认后，目标收到带空格文件名的二进制文件，目标端新增修改保留，源文件未变，`.env` 未复制。任务归属和隔离剪贴板内容正确，两个终端保持连接且输入计数不变。未覆盖两台物理服务器、真实订阅限流或广域网故障。

2026-12-16，Mac 9f4b4572、ed9b23c1。SnapshotHandoffTests、Collaboration、WorkspaceBoardRuntimeTests、SftpFs 共 46 项通过。在本机隔离 sshd 上建立第二个独立 SSH 终端，原 Shell 的 PID、工作目录和输入计数保持不变。两个本地 PTY 模拟 429，确认前修改工作导致旧确认失效，重新确认后仅选中工作的成员发生变化，任务文本进入隔离剪贴板，两个 PTY 都未被写入。未测试真实订阅限流和两台独立物理服务器。

2026-12-16，Mac f64799c2、18780e3e。SnapshotHandoffTests、Collaboration、WorkspaceBoardRuntimeTests、SftpFs 共 45 项通过。覆盖插入和删除、CRLF、末行无换行、Unicode 字节保真、多段冲突及切换文件。AppKit 交接窗测试在两个本机临时目录中选取第一段来源、保留第二段目标，校验写入与回滚。隔离 sshd 文件交接回归通过，未在两台独立主机间演练逐段合并。

2026-12-16，Mac 651fd724、3a50e3e5。选择 SnapshotHandoffTests、Collaboration、WorkspaceBoardRuntimeTests、SftpFs，共 41 项通过。本机隔离 sshd 预置 64 KiB 加密下载断点，验证前缀复用、错误前缀重读及清理。320 KiB 同尺寸文件改动一个字节，分块下载返回 32 KiB 文件内容，反向上传补丁为 1 字节。该次 SSH 命令与应用数据合计下载 46,038 字节，上传含校验 9,089 字节，包含命令、JSON、Base64 和摘要，未计 SSH 封装、SFTP 元数据及其他会话流量。未测真实跨机断网续传。

2026-12-16，Mac 6e573d59。控制器筛选 Collaboration 和 WorkspaceBoardRuntimeTests 共 36 项通过，包括隔离 sshd、权限提示、模拟 429、复制任务和 PTY 输入计数。另有 68 项 Swift 回归通过。未逐款联验真实订阅。

以下涉及自动化的内容均为已下线的历史方案，不作为当前接口或验收要求。

# 多 Agent 协作端到端验收

## 第三阶段双端验收矩阵（未通过）

### 003-R6 交互状态观察（进行中）

`c7c3a6f2`、`d8dadc2e` 在 Harbor 新启动的本地 CodeBuddy 2.191.1 会话验证只读 Hook。设置 `HARBOR_TEST_CODEBUDDY_PATH="$PATH"` 和下文的 Harbor 测试程序路径后运行 `testCodeBuddyWorkspaceObservesWorkWithoutAutomaticInput`。真实 PTY 和本机回环响应下，工作状态可见，自动调度开启后输入代次不变且未领票，耗时 8.751 秒。关联回归 141 项通过。真实权限弹窗、可靠空闲和 SSH 交互 Hook 仍待验。

OpenCode 1.19.3 加载最小插件时在隔离环境下等待 65 秒仍未启动，未保留插件注入。Codex 0.163.0 的临时配置没有产生可用的生命周期回调，[官方说明](https://developers.openai.com/codex/hooks/)要求用户审阅并信任非托管 Hook。两者保留现有批处理路径。

### 003-R5 工具适配与事件模型

`48877f02` 集中维护命令、别名、模型参数、连接测试、Hook 与批处理操作映射。新增预设时在 `AgentCLIAdapter.swift` 声明能力，验证别名唯一、存储标识稳定及远端输入限制。新批处理协议还需要同步更新两个 Python 助手、Board 操作和测试向量。

`e6478e6a` 先复现并修复权限等待期间迟到的 completed 事件导致后续 idle 被错误接受的问题。`1fd14bac` 统一本地与 SSH 生命周期事件，保留各自身份与时序检查。139 项关联回归、4 项隔离 SSH 测试、2 项四成员工作流相关测试通过。四成员交付耗时 49.510 秒，使用回环模型和受控 idle。此阶段没有新增厂商交互式 Hook，也未开启 SSH 自动输入。

### 跨厂商接替验证

2026-12-16，`e8ebfc8b` 和 `302ce059`。同一 Board 内主成员收到回环服务的临时 429，测试模拟用户确认本地 OpenCode 接替。新票据保持原任务 ID 与轮次。真实 OpenCode 通过工具调用读取新票据、写入 `arithmetic.py`、检查负数输入，再向 Board 提交结果。SSH 场景通过原 shell 检查正数输入、读取消息并确认。原 shell 的 PID 和工作目录保持不变。

| 主成员 | 本地主成员用例 | 隔离 SSH 主成员用例 |
|---|---:|---:|
| Codex 0.163.0 | 4.355 秒 | 9.727 秒 |
| CodeBuddy 2.191.1 | 6.649 秒 | 12.488 秒 |

本地关联测试 135 项通过，远端专项 4 项通过。复现时同时设置下文的三个 CLI PATH 环境变量及 Harbor 可执行文件路径。本地筛选 `HandoffToOpenCode`，SSH 筛选 `CollaborationCanvasTests/testRemote`。缺少 `HARBOR_TEST_OPENCODE_PATH` 时 SSH 用例仅覆盖主成员限流。

测试使用真实 CLI、回环模拟模型、测试创建的本地 Board 连接和共享临时目录。尚未覆盖跨物理机文件同步、无人确认自动接替、真实模型自主决策和生产订阅的额度恢复。

2026-12-16 补充 `e26a5e3a`、`4fa9388f`。启用 `HARBOR_TEST_CODEBUDDY_PATH="$PATH"`，与下文的回环测试共用隔离环境。133 项 Swift 回归、11 项 Python Board 测试通过。CodeBuddy 2.191.1 返回 401、503、未分类 429 或额度耗尽时保留原票据，明确临时限流后候补手动接替同一轮。最终错误事件即使退出码为 0 仍可生效。

SSH 回归从成员面板复制三个工具的批处理命令，测试时注入回环服务参数。复制没有写入终端，限流后不能再次复制旧票。CodeBuddy 8.176 秒、Codex 5.883 秒、OpenCode 13.384 秒，另有 Claude Hook 11.074 秒，四项全部通过。AGY 尚未确认可用的本地模拟模型端点。

2026-12-16 限流专项（`02678d1c`、`a2812b88`）。仅用本机回环模型服务和隔离 sshd，未使用订阅。132 项单元与协议测试、15 项远端控制器测试通过。运行前设置 `HARBOR_TEST_CODEX_PATH="$PATH"`、`HARBOR_TEST_OPENCODE_PATH="$PATH"` 和下文的 Harbor、Claude 环境变量。未设置时相关用例会跳过。

| 用例 | 实际结果 |
|---|---|
| BoardSocketTests.testCodexQuotaAndTransportErrorsDoNotTransferTheTicket | 真实 Codex 0.163.0 经过本地 Board。401、503、429 insufficient_quota 保留票据。临时 429 触发估算冷却，候补经手动确认接替同一轮，重复上报被拒绝 |
| testRemoteCodexBatchLimitReleasesManualTicket | 5.613 秒。SSH 释放手动票据，shell 和目录保持不变 |
| testRemoteOpenCodeRetryAfter | 13.194 秒。真实 OpenCode 1.19.3 在 SSH 中按 Retry-After 记录一秒冷却，验证到期判断 |
| testRemoteClaudeHooksSyncLifecycleWithoutAutomaticInput | 10.748 秒。Claude Hook 事件和远端输入限制回归通过 |

Codex 与 OpenCode 仅覆盖[显式批处理入口](../api/collaboration.md#batch-limit-reporting)，未验证交互式 TUI 自动接替、真实供应商配额恢复或不同厂商自主完成同一项目。

2026-12-16 增补验证（`9eef850e` 至 `0f0f698f`）。131 项单元回归通过。11 组轮换配对在各自的 Board 上完成本地开发、远端审核、双向回执与终验。这组测试使用工具标识与 Board API，未运行模型。真实本地 PTY 验证提示词随票据和进程失效，耗时 4.279 秒。四成员 Claude 工作流复跑 45.569 秒通过。

隔离 sshd 回归耗时 32.739 秒。九个非 Claude 预设及自定义入口通过真实成员菜单复制命令，远端用临时同名脚本检查参数和工作目录，原 shell PID 保持不变。另在本地与隔离 SSH 中运行五个真实程序的 `--version`。复跑时给下方 SSH 控制器测试设置 `HARBOR_TEST_SSH_CLI_PATH="$PATH"`，其中应包含这五个工具。版本检查仅确认程序能启动和退出。

2026-12-16 在 macOS arm64 验证 `322f2a3e`、`fe18b47e` 和 `464ff4c2`。122 项单元测试通过。启动预设用临时可执行文件验证命令、参数和 PATH 查找。SSH 单元测试在同一会话标识下依次更换全部工具，每次重新 hello、手动领票并读取任务，检查旧票失效、旧通道撤销及延迟注册被拒绝。仅 Claude 另有真实 CLI 与隔离 sshd 的联验，本次复跑 25.430 秒通过。

| CLI | 本地证据 | SSH 证据 |
|---|---|---|
| kiro-cli chat | 启动预设 | Board 单测 |
| codebuddy | 2.191.1，批处理错误分类与接替 | 批处理限流 |
| agy-cli | 备用命令 agy 1.5.17 | agy 版本检查、Board 单测 |
| codex | 0.163.0，批处理错误分类与接替 | 批处理限流 |
| claude | 真实交互，空闲超时见下文 | 隔离 sshd 真实交互，逐轮确认 |
| qoder-cn | 独立启动预设 | Board 单测 |
| qoder | 独立启动预设 | Board 单测 |
| opencode | 1.19.3，核对 --model | 批处理限流及恢复时间 |
| mimocode | 启动预设 | Board 单测 |
| gemini | 启动预设 | Board 单测 |
| 自定义 CLI | 字面参数与环境单测 | Board 单测 |

每个工具待补真实本地及 SSH 运行，分别记录版本、实际命令、加入已有终端、启动新会话、领票交付、回执、权限等待和重连。SSH 端单独核对远端 PATH、工作目录及工具身份。Claude 保留专用 Hook 命令。其余工具可复制 POSIX Shell 启动命令，按远端 PATH 和当前目录执行。自定义参数会进入剪贴板，不应包含密钥。远端自动输入保持关闭。新增 CLI 可先用自定义命令，工具名和可执行文件存在均不能证明空闲。最终需在同一工程组合不同 CLI 和本地、SSH 成员，复验退回、接替、裁决与恢复。

## 边界

本轮使用真实 Claude Code 可执行文件、真实 PTY、真实 board 状态机与本机隔离 sshd。模型响应由测试内置的 `127.0.0.1` 模拟 Anthropic SSE 服务产生，任务领取、消息读取、工具调用和提交均由测试驱动。因此本轮证明的是 Harbor 的进程、调度、投递、恢复与人工门控链路，不证明真实外部模型能够自主规划或自主决策。

远端自动输入保持关闭。隔离 sshd 运行在本机 `127.0.0.1`，只能证明同机隔离环境，不等同跨物理机网络验收。Claude 登录凭据、用户工程、收费外部 API 和真实终端正文均不进入测试。

## 环境

- macOS arm64，已登录的窗口会话。
- Claude Code 2.1.197。
- 调试构建目录 `.cache/macos-dev`。
- `HARBOR_TEST_CLAUDE` 指向真实 `claude` 可执行文件。
- `HARBOR_TEST_EXECUTABLE` 指向同次构建的 `Harbor`。
- `HARBOR_TEST_SSH_CLAUDE` 指向真实 `claude`，用于隔离 sshd 远端成员。
- 隔离 HOME、`CLAUDE_CONFIG_DIR`、board 文件与 sshd 目录均为本次运行创建并清理。

## 复现命令

```sh
source scripts/env-macos.sh
python3 scripts/build-macos-dev.py --build-dir .cache/macos-dev

export HARBOR_TEST_CLAUDE="$(command -v claude)"
export HARBOR_TEST_SSH_CLAUDE="$HARBOR_TEST_CLAUDE"
export HARBOR_TEST_EXECUTABLE="$PWD/.cache/macos-dev/swift/out/Products/Debug/Harbor"

python3 scripts/test-macos-controllers.py --build-dir .cache/macos-dev \
  --filter 'WorkspaceBoardRuntimeTests/testInteractiveWorkspace'

python3 scripts/test-macos-controllers.py --build-dir .cache/macos-dev \
  --filter 'CollaborationCanvasTests/testAdoptingRenamedSSH'
```

Claude Hook 的 14 项使用普通 XCTest target；同样设置上述三个环境变量后，以 `--filter 'HarborTests\.ClaudeHookTests/'` 运行。控制器用例必须使用 `scripts/test-macos-controllers.py`，普通 `swift test` 会跳过其 AppKit 宿主。

## 覆盖场景

| 层级 | 场景 | 关键断言 |
|---|---|---|
| 本地工作区 | 真实 Claude PTY 收到人工确认票据并完成一轮交付；权限等待阻止自动投递；429 后同轮交给备用成员 | 原进程/票据身份、输入代次、无越权输入、备用成员只交付一次 |
| Claude Hook | 启动、Stop、工具活动、权限、空闲、通知、限流、结束、board 消息读取与回执、人工审查返工 | Hook 只同步事实，不代替人工批准；旧进程迟到事件不能改变当前票据 |
| 隔离 SSH | 本地执行成员 + 本机远端交付成员 + 本地检查成员 | 三轮真实 CLI 交付、检查 fail、返工证据、人工退回原因共享、最终 pass、失败计数归零 |
| 断线与恢复 | board 助手退出、主动断开、TCP 中继中断、新 SSH 会话重建 | 原 PTY/CWD 保持，离线消息排队，重连重新 hello，按 ID 去重补收，旧凭据失效 |

## 2026-12-15 分组回归

以下三轮分别运行各组测试，每组独立建工程。四成员同工程的验收另列。

日志：`.cache/d16-implementation/collaboration-e2e-2026-12-15.log`。

| 轮次 | 本地交互 | Claude Hook | 隔离 SSH | 结果 |
|---:|---:|---:|---:|---|
| 1 | 3/3 | 14/14 | 1/1 | 约 263.1 秒、204.9 秒、24.5 秒，全部通过 |
| 2 | 3/3 | 14/14 | 1/1 | 约 260.5 秒、205.2 秒、约 25 秒，全部通过 |
| 3 | 3/3 | 14/14 | 1/1 | 约 260.5 秒、204.9 秒、约 25 秒，全部通过 |

每轮均从本地交互、隔离 SSH、Claude Hook 顺序执行；任一步失败会终止该轮。三轮分别覆盖同一组交互、返工、限流、断线与恢复路径。完整日志仅保存在本地缓存，未记录凭据、用户工程或终端正文。

## 2026-12-16 四成员同工程交付

使用 Claude Code 2.1.197、macOS arm64 Debug 和 `.cache/prd-macos-audit`。在仓库根目录执行以下命令三次，每次新建独立临时目录和 Board。每次应有两个通过的用例，包含通知轮次隔离测试。跳过不算通过。

```sh
env -u CODEBUDDY_CURRENT_MODEL_ID -u CLAUDE_PROJECT_DIR -u CLAUDE_SESSION_ID \
  HARBOR_TEST_CLAUDE="$(command -v claude)" HARBOR_TEST_SSH_CLAUDE="$(command -v claude)" \
  HARBOR_TEST_EXECUTABLE="$PWD/.cache/prd-macos-audit/swift/out/Products/Debug/Harbor" \
  python3 scripts/test-macos-controllers.py --build-dir .cache/prd-macos-audit \
  --filter CollaborationWorkflowE2ETests
```

下表用票据 UUID 前八位区分角色，耗时仅统计四成员用例。

| 次数 | Board 频道 | A 首版 | B 接替 | C 终验 | 秒 | 独立测试 |
|---:|---|---|---|---|---:|---:|
| 1 | `6dafa186-0e28-4896-bb04-ad5207cd7a82` | 564b673b | 63dcf2f5 | 565e8e0a | 49.667 | 4/4 |
| 2 | `4ea47534-b6e4-4bf6-9ce2-836ef89bb668` | 55880e31 | d959f871 | 1596cdc2 | 46.621 | 4/4 |
| 3 | `e431a202-3a5c-48b9-836b-8bd3ea1b5a1e` | d656cc33 | e24f4174 | 1857709e | 46.598 | 4/4 |

同一工程内三版 `normalize_path.py` 的 SHA-256 前十二位在三次运行中一致。

1. A 写入 `7b28e1cc55b4`，真实 unittest 退出码为 1。C、D 退回，失败证据随返工票据交给 A。
2. 本机服务返回结构化 429，A 进入冷却，B 同轮接替并交付 `3d2a390dc4c1`。C 的测试通过，D 检出缺少类型检查，流程等待裁决。
3. 测试模拟用户要求对无效输入抛出 TypeError。B 交付 `ead8b436377b` 和测试文件 `824282a34665`。C 的 Board 通道断开时消息排队，重连确认后补收，重复 ack 去重。C、D 均通过，最终交付与检查都在第三轮完成，人工操作记录恰好一条。

A、B、D 的三个本地 PTY 保持存活。C 在同一隔离 SSH 会话中按轮确认并启动新的 CLI。模拟服务根据真实工具结果推进脚本。测试使用真实 SessionStart 身份向 Debug Hook 补发受控 idle，等待粘贴提交时不补发。自然 idle 和权限等待由独立交互测试覆盖。上述三次耗时不能用于推算真实模型执行时间。

独立回归中，`WorkspaceBoardRuntimeTests` 首次运行 24 项，23 项通过。真实派发用例 `testInteractiveWorkspaceDispatchesTicketToClaude` 已确认原进程与 hello，输入一直为 unknown，未领票，等待超时。未修改代码和超时，单独重跑 127.907 秒通过。首次未观察到 idle 的原因仍未确定。

Board、Socket、远端状态和调度引擎共 102 项通过。进程观测、本地运行时和 Claude Hook 共 24 项通过，其中 Hook 14 项。隔离 SSH 会话复用用例通过，耗时 24.770 秒。Core 的 board-stdio、persistent-artifact-format、persistent-host 均通过。

## 未关闭项

- 真实模型是否会根据任务自主选择工具和交付内容。
- 两台不同物理机之间的 SSH 协作、网络延迟与重连。
- 远端 CLI 输入是否真正空闲及输入归属；当前只允许用户确认 `task` 命令。
- 长时间高并发稳定性、真实服务端额度恢复和多模型供应商矩阵。
