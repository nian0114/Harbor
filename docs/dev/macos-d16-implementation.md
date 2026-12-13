# macOS ab87a43 → d16a114 增量实施

Task 18（2026-12-13）基于 `c4ffeb82`，独立 AppKit 进程读取两个剪贴板文件，复现第一项失败、第二项成功时缺少失败提示。现按批次去重统计未接收项，只发布成功文件的 URL。替换剪贴板或取消时不提示旧批次失败。20 项剪贴板测试通过，传输回执由测试模拟，真实 Windows 与 Finder 仍待联验。

Task 18（2026-12-13）基于 `165380da`，Core 文件剪贴板回环新增纯空目录树、仅含零字节文件的目录树以及建好临时目录后取消的检查。Mac 本机 64 MiB 多块文件、中文和 Unicode 名称等共七次目录比对无差异，取消未留下临时条目，已有目标未被覆盖。5 项 Meson 文件测试通过。真实 Windows 与 Finder 往返仍待联验。

Task 16（2026-12-13）基于 `65435aaa`，无效 Helper 目录会显示刷新失败并标记上次有效列表，下一次成功刷新后清除提示。切换只读模式会同步清空目录、隐藏搜索框。16 项启动器测试与翻译检查通过。使用本机目录事件，Windows DVC 实机刷新仍待验证。

Task 16（2026-12-13）基于 `c164f6be`，启动弹窗打开后收到 Helper 目录时动态添加搜索框。已打开的菜单在选择时复核应用标识、路径和别名，过期条目不能覆盖草稿。Mac 注入两份目录验证搜索框去重和旧菜单失效，16 项启动器测试及翻译检查通过。Windows 实机 DVC 刷新仍待验证。

Task 16、17（2026-12-13）基于 `bda2095c`，Helper 目录中的未发布应用可分别复制程序路径和 RDS 单应用发布命令，保留启动表单草稿。15 项启动器测试和翻译检查通过。Windows 发布后刷新目录及启动仍待联验。

Task 17（2026-12-13）基于 `e34329a4`，手动引导改为 RDS 管理端逐应用发布，取消整机白名单修改命令。追加启动被拒绝时显示对应程序，复制的固定命令不拼接程序或参数。管理员输入集合、别名和路径并确认后才调用 `New-RDRemoteApp`。未部署集合时保留 Helper 与完整桌面入口。15 项启动器测试、i18n 检查通过，Windows RDS 管理端发布仍待实测。

FR-07（2026-12-13）基于 `240c9a1c`，修复设置或 RemoteApp 引导弹窗打开时丢弃整桌回退的问题。弹窗关闭后异步复核连接代次及启动请求，已重连或取消时不执行旧回退。5 项回退、14 项启动器和 33 项窗口测试通过。弹窗时序使用受控事件，真实 Windows 回退仍待联验。

Task 30（2026-12-13）基于 `9276a1a2`，新增 [帧号探针对照工具](agent-performance.md#m10-配对窗口诊断)。合成 T60、T120 报告覆盖路径分组、缺轮、无呈现、重复记录和时间错配。10 项分析测试通过。尚无 Windows 与 Mac 实机配对报告。

Task 14、30（2026-12-13）基于 `dbca42bc`，Debug 原生 RAIL 采样已覆盖共享桌面。Mac 合成 2048×1100 桌面，在偏移 (2,1) 的 1080p 窗口局部更新，Metal 呈现回调确认重复、跳帧与遮挡计数。16 项 RemoteAppRenderingTests 通过，Windows 原生实机对照仍待采集。

Task 14、30（2026-12-13）基于 `1d4705af`，Debug 版原生 RAIL 独立窗口支持按探针标记统计有效呈现。Mac 上用合成 1080p 图面和实际 Metal 呈现回调，预热后提交 121、121、123，计入两帧和一个缺口。15 项 RemoteAppRenderingTests 通过。未使用 Windows 实机，原生帧率基线仍待采集。

Task 30（2026-12-13）基于 `4feefac4`，增加 Windows 探针手动开始的纯渲染模式，支持 60 秒及 3600 秒时长。Mac 配对诊断忽略等待标记。25 项 AgentVideoTests、保留标记读写、三个 Windows 程序交叉编译和哈希检查通过。Windows 按键、实际帧率及长时间稳定性仍待实测。

阶段 F（2026-12-13）基于 `6e816305`，分析脚本对含帧号的探针报告核对提交计数与连续帧号、采集计数与允许跳帧的范围、提交时间与 60 秒测量窗口。旧格式不含边界字段时继续按计数分析。5 项分析测试通过。

Task 30（2026-12-13）基于 `f8aa7c11`，Windows 探针与 Mac 配对报告记录预热后首尾帧号及对应时间，详见 [M10 配对窗口诊断](agent-performance.md#m10-配对窗口诊断)。可移植测试覆盖预热、重复、逆序和结束边界，三个 Windows 程序交叉编译及哈希校验通过。24 项 AgentVideoTests 通过，真实跨机样本待采集。

Task 30（2026-12-13）基于 `33a5f9cd`，配对窗口诊断新增单轮接收端问题清单，详见 [M10 配对窗口诊断](agent-performance.md#m10-配对窗口诊断)。Mac 上 24 项 AgentVideoTests 通过。合成时间戳覆盖 T60、T120 和过期时钟偏移，未取得真实跨机帧率证据。

Task 29（2026-12-13）基于 `7c7a3f54`，修复视频流终止通知先于接收回调时丢失回退的问题。收帧完成后的正常取消不触发回退。Mac 内建 120Hz 屏、低电量关闭，本地注入提前终止回调到原生画面呈现单次 22.98 ms。14 项 RemoteAppRenderingTests 和 23 项 AgentVideoTests 通过。此测试不含实际网络故障检测时间，跨机断流仍待验证。

Task 29（2026-12-13）基于 `5a471075`，补充编码输出停顿检测。已经共享画面后，如果有更新的采集帧等待输出且连续一秒没有编码进展，Windows 端停止共享并报告视频输出超时。重复刷新同一采集帧不延长期限。Mac 可移植测试覆盖首次软件预热、静止、重复刷新、持续采集无输出以及延迟后追帧。三个 Windows 程序交叉编译和哈希校验通过，真实 MF 停顿和跨机回退仍待实测。

Task 29（2026-12-13）基于 `b18235cd`，修复共享期间采集线程停顿、空队列下网络线程仍能持续回复心跳的问题。首次采集循环后，网络线程在连续 1 秒未收到循环更新时取消共享。Mac 上可移植测试覆盖配对后未共享、模拟静止窗口 60 秒、停顿 999 和 1000 ms 及迟到回调。三个 Windows 程序交叉编译与哈希校验通过。真实 Windows 停顿到 Mac 原生呈现的总耗时待跨机验证。

Task 28、29（2026-12-13）基于 `142ef5d9`，自动增强绑定后继续检查编码能力。同一配置下画面静止保留当次验证结果，切至未验证的档位时恢复原生画面。Mac 内建 120Hz 屏、低电量关闭，本地注入 60 → 30 档变化，从收到未达标报告到原生画面呈现单次 19.92 ms，窗口、焦点和原生最新帧均保留。13 项 RemoteAppRenderingTests、23 项 AgentVideoTests 和 i18n 检查通过。此测量不含跨机心跳等待，Windows 降档仍待实测。

Task 29（2026-12-13）基于 `888e0c5b`，复现 60 档曾通过、降至 30 档测量中断开、重连时 60 档未重新通过即被认可。Mac 收到不同档位、编码器或环境的有效报告即清除旧结果。摘要全零时只使用本次测量。23 项 AgentVideoTests 通过，真实 Windows 降档及重连仍待联验。

Task 26（2026-12-13）基于 `68f966c8`，修正 Windows Agent 延后提交的采集帧在软件编码预评估中漏计的问题。源帧首次满足节奏要求时计数，同一采集时间等待编码器可用期间的重试不重复计数。Mac 上 30、60、120 三档各模拟两秒，源帧率均匹配目标，持续能力判定通过。`bash scripts/build-windows-agent.sh` 完成三个程序的交叉编译和哈希校验。真实 WGC 与 MF 的输入及输出速率仍待 Windows 实测。

Task 20（2026-12-13）基于 `63284d0a`，AppKit 测试向真实 PTY 对应的 hook 注入重复 SessionStart 和迟到的 idle_prompt，复现忙碌期间提前投递、权限红锁消失。同一会话的重复启动事件现在只使旧空闲信号失效，保留忙碌和权限等待。8 项 WorkspaceBoardRuntimeTests 和 6 项 ClaudeHookTests 通过，其中真实 Claude Code 仅验证权限等待，重复事件由测试注入。

Task 22（2026-12-13）基于 `43c8872a`，`testInteractiveAutomaticHandoffAfterRateLimit` 在 Mac 隔离 PTY 运行两个交互式 Claude Code 进程，125.24 秒通过。并发上限为 1。主成员空闲后收到自动派发，本机模拟 API 返回 429，结构化事件触发冷却并释放任务。测试启动备用进程，等其空闲后，同一轮任务自动派发给备用成员。备用进程读取岗位模板并停在写文件权限确认，主进程仍在运行。测试驱动 hook 采样与通知写入，未覆盖完整界面或真实模型自主交付。

Task 21（2026-12-13）基于 `b35bb692`，在 Mac 上通过本机回环中继中断隔离 sshd 的 TCP 连接。成员离线期间消息排队，重连获得新 SSH 会话，新通道需要重新 hello。通过界面复制的新命令读取断线期间的消息并回执成功。此处验证的是 SSH Shell 与远端 Python 助手，尚未验证远端 CLI 的输入状态。

Task 19（2026-12-13）基于 `a725060a`，本机 VNC 经 SSH 隧道上传后取消主机的 SSH 关联，复现旧标签仍接受上传。拖入、打开抽屉及保存默认目录时现会核对当前主机地址、端口和 SSH 关联。拖入或打开时路由失效会释放原抽屉及传输。7 项 DesktopFileTransferTests 通过。

Task 19（2026-12-13）基于 `f031e4d0`，隔离 sshd 复现后续拖入预览改变在途上传的自动插入行为。修复前原本关闭自动插入，上传过程中开启并再次悬停后，终端输入代次由 1 变为 2。修复后上传开始和完成时均需启用自动插入，途中关闭也保留空提示符。10 项 SSHFileDropTests 通过。

Task 19（2026-12-13）基于 `7a370f73`，Windows Helper 桌面及资源管理器接收共用原生进度和分块取消。Mac 上 Go 测试覆盖第二块读取时取消、短读和临时目录清理，Windows x64 vet 及三个程序交叉编译通过。真实 Windows OLE、取消按钮与对话框不可用时的回退仍待联验。

Task 18（2026-12-13）基于 `bf2ab748`，旧剪贴板任务仍在接收时排入下一批文件，修复前取消旧任务会清空新队列。按会话和选择 ID 隔离后，旧任务取消回执到达时新批次的两个文件均继续接收。19 项 Mac 文件剪贴板测试通过，使用模拟传输回执。

Task 18（2026-12-13）基于 `94343908`，模拟接收完成回执为 4 字节、落盘只有 2 字节。修复前另一 AppKit 进程能读到截短文件。修复后校验普通文件实际大小、类型和路径，再更新进度及返回 URL。截短或类型错误均显示失败，18 项文件剪贴板测试通过。使用真实剪贴板 IPC 和模拟传输回执，Windows 至 Finder 仍待实机验收。

Task 2、14 统计更正（2026-12-13）基于 `ea2419f9`，此前 Task 13 记录中的 119.05、119.458 和 119.68 是整段回调计数率，不能据此判断预热后的 FPS 达标与否。模拟与实机 RAIL 文本输出统一使用 FramePacingStats 的预热后间隔计算 presentedFPS，整段计数率另列 callbackHz。内建屏本次模拟为 119.254 Hz 和 120.002 FPS，预热后 477 帧、长间隔 0，33 项窗口测试通过。sourceVerified=false，不能作为跨机有效源帧证据。

Task 20、22（2026-12-14）基于 `3d8be6d1`，AppKit 工作区自动派发给本机交互式 Claude Code。测试在临时目录完成 hello，回环模拟模型指示 CLI 通过助手读取 task，核对岗位随机标记、成员和票据后按票据实际轮次 post deliver。任务板进入 passed，交付消息未过期，发送者与原进程一致。单项 62.30 秒通过。仅覆盖单成员执行，真实模型自主协作及跨机联验仍待完成。

Task 24（2026-12-14）基于 `65a7be6a` 复现常驻横向滚动条占用 17 点后成员按钮从 34 点压到 29 点。底栏保留 46 点首选高度，空间不足时增高。900、1440 点宽度下往返切换常驻和浮动滚动条，按钮保持 34 点，六主题截图及 PTY 草稿回归共 3 项通过，未再出现约束冲突。

Task 20、22（2026-12-13）本机 AppKit 工作区启动交互式 Claude Code，`f356739d` 识别原生进程名 claude.exe。旧写法在实际工作区复现提示已显示、票据已生成但模型服务未收到任务。粘贴后等待 200 ms 并重新检查再提交，单项 63 秒通过，整组 9 项工作区测试再次通过，另有 5 项进程和 hook 测试通过。测试完成临时目录确认和助手 hello，正式工作区负责识别空闲、领票和投递。回环模拟服务核对任务与票据 ID，进程身份不变。未验证真实模型自主完成任务。

Task 21（2026-12-13）基于 `a0874ae9` 复现 SSH 通道首次确认前可发帖、重连确认前可提前回执。每次连接现要求先完成 hello，未确认的请求返回 unauthorized，确认后可补收原消息。43 项协作回归通过。本机隔离 sshd 与 Claude Code 打印模式另通过 1 项联验，核对两轮票据、返工意见及原 Shell 状态。模型服务为本机模拟，跨机自动调度仍待验。

Task 16、24（2026-12-13）基于 `d2def91d` 修复 Helper 目录晚到时搜索框排到工作目录下方的问题。六套主题的 680×740 窗口模拟晚到、1440×900 窗口模拟提前到达，均保留已填程序，搜索框位于收藏菜单之前。12 张 Retina 弹窗截图保存在本机 `.cache/m7-launcher/`。17 项启动器测试通过，含单独补跑的 Go 目录样本，未连接 Windows。

Task 24（2026-12-13）`ea218c12` 修复讨论卡轮数编辑框遮挡策略，缩放和适配画布后仍对准轮数。`3bde4359` 修复切换场景后残留编辑框，原场景的 3 轮改为 5 轮后直接切换再返回，编辑器和任务板均保留 5 轮。macOS AppKit 画布测试 22 项通过。

Task 24（2026-12-13）基于 `9fed4b65`，在六套主题下增加 1440×900 内容区尺寸断言，保留紧凑窗口测试。修复 VNC 文件抽屉约束把父窗口宽度推到 912 点的问题。900 和 1440 点宽度下抽屉分别为 612 和 620 点。日志、Markdown、Raw、SSH 拖放、VNC 文件抽屉和协作画布共 7 项测试通过，生成 162 张 2× 组件截图，其中 54 张来自 1440×900 内容区。抽查浅色紧凑、深色标准文件抽屉，路径居中截断、按钮均可见。截图在本机 `.cache/m7-verified-9fed4b65/`，完整原型逐页对照待验。

Task 12（2026-12-13）基于 `3187769d`，受控 LocalMoveSize 事件复现移动完成请求入队失败和对端取消后均未释放鼠标。修复后两条路径各发出一次会话级松键，重复清理不再发送。37 项 RemoteAppWindowTests 通过，实际 Windows 会话仍待验证。

Task 12（2026-12-13）基于 `53bff62e`，受控 RAIL 双窗口事件复现关闭同级窗口提前释放拖动。修复后拖动期间同级窗口移动鼠标和关闭均不改变会话按键状态，关闭持有按键的窗口只释放一次。36 项 RemoteAppWindowTests 通过，真实 Windows 联验待完成。

Task 12（2026-12-13）基于 `ba50c159` 复现拖动经过透明区时系统按钮状态先清零、AppKit 尚未派发 mouseUp，窗口提前穿透。修复后等待画布处理松键，远端收到最后有效坐标和一次释放。可见区域切换测试显式模拟松键。35 项窗口和 16 项启动器测试通过。尚不能确认该时序导致了此前的偶发失败。

Task 13（2026-12-13）基于 `7a2f088d`，缺失 SSH 跳板时启动前后各发送一批重复 URL，修复前产生三个标签，按批次去重后为两个。模拟已关联标签转移到第二窗口，再打开同一入口会选中原标签。首次组合测试中动态呈现与鼠标穿透断言失败，单独复测和完整 51 项复测均通过，首次失败原因未确定。

Task 13（2026-12-13）基于 `3c06a76f` 通过 MainWindow.openDesktop 复现缺失 SSH 跳板时 Dock 代理关联残留。主机加载前绑定代理标识，进入终止失败状态时释放，保留手动重试的应用请求。RemoteAppWindowTests 通过，携带 Go 目录样本的 16 项 RemoteAppLauncherTests 通过。真实 SSH 隧道冷启动与 ⌘Tab 待联验。

Task 13（2026-12-13）基于 `59236196`，最后一个 RAIL 窗口明确删除后等待一秒再释放 Dock 代理。受控事件覆盖旧代次删除、替代窗口、清空、追加启动成功和失败以及重复通知。该等待时间是本机策略，RAIL 窗口删除不能证明 Windows 进程已经退出，实际应用切换仍待联验。

Task 13（2026-12-13）基于 `1bac6b96`，注入主请求启动失败与 RAIL 不可用事件，修复前均残留代理标识。修复后释放代理，保留手动重试请求，追加请求失败不影响主代理。32 项窗口测试通过。内建屏模拟 RAIL 呈现 119.458 FPS，低于 119.5，未测 Windows 源帧。

Task 13（2026-12-13）基于 `fd0e05c6`，在 Dock 启动的标签页确认更换应用后原快捷方式仍指向该标签页。修复后取消保留原关联，确认更换释放旧关联。内建屏 31 项 RemoteAppWindowTests 通过。模拟 RAIL 可见窗口本轮 119.05 FPS，低于 119.5，未验证远端源帧。

Task 13（2026-12-13）基于 `ff2d8381`，通过 NSWorkspace 冷启动生成的真实代理包，临时 AppKit 接收应用收到一次可解析的快捷方式。再次打开时代理和接收应用均复用原进程，收到第二次激活请求。关闭代理后接收应用仍运行，重启代理后退出接收应用，代理随之退出。14 项启动器测试通过。未覆盖真实 Harbor 到 Windows 的 RAIL 冷启动、SSH 隧道或物理 ⌘Tab。

Task 13（2026-12-13）基于 `52e447ee`，收藏菜单可更新匹配的版本 2 代理包或将其移到废纸篓。Go Helper 生成目录样本后 13 项 RemoteAppLauncherTests 通过，覆盖移动 Harbor 后更新路径、保留高清图标、拒绝含额外文件的包、移除关联并保留收藏。测试用隔离目录模拟废纸篓。i18n 检查通过。真实 Dock 冷启动和 ⌘Tab 待验。

Task 12（2026-12-13）基于 `ed84afc8`，AppKit 窗口移动后在远端回执前移回原位，修复前首个位置重复提交三次，原位未提交。按已排队位置去重后，两个位置各提交一次，服务器状态仍由远端事件更新。指定 `HARBOR_RAIL_DISPLAY=builtin` 后 30 项 RemoteAppWindowTests 通过。内建 120 Hz、低电量关闭，本机模拟 RAIL 可见窗口约 119.68 FPS，未验证真实源帧。当前只有内建屏，跨屏与混合 DPI 联验待测。

Task 22（2026-12-13）基于 `f317ce84`，Claude Code 2.1.197 在交互空闲后收到自动领取的任务提示，通过 Bash 调用成员助手 task。回环服务核对票据 ID、成员、岗位、模板 ID、版本和随机提示词后才请求写入，真实 CLI 保持权限等待。单项 62.49 秒，52 项回归通过。测试驱动负责 hello 和 PTY 写入，工具调用由本机模拟服务指定。

Task 20、22（2026-12-13）基于 `6d0da216`，两个本机成员使用独立交互式 Claude Code 终端和同一任务板。发送方通过助手发问后退出，接收方读取、确认、重复回复。发送方以新进程重新 hello，pending 仅返回该回复，读取并确认后队列为空，接收方进程身份保持不变。52 项回归通过。本机模拟服务指定工具调用，未验证真实模型自主调度。

Task 20（2026-12-13）基于 `937f6d0c` 扩展交互式回执测试。Claude Code 依次执行 hello、read、两次 ack、两次相同 ID 的回复 post 和 pending。回环服务核对两次回复返回相同的消息对象，任务板只保留原始问题和一条发给提问成员的回复，回复关联原消息，已确认的问题未再进入待处理列表。该测试使用单个真实 CLI 和模拟发送者。

Task 20（2026-12-13）基于 `2e30b2d8`，真实交互式 Claude Code 2.1.197 在隔离 PTY 通过 Bash 调用临时成员助手 hello、read 和 ack。本机模拟服务仅在 RPC 成功且读取的消息 ID 与随机摘要一致后要求 ack。任务板确认成员已接受通信契约，指定消息的回执为 acknowledged。52 项回归通过。发送者由测试程序模拟，工具调用顺序由回环服务指定，多成员自主调度待验。

Task 20（2026-12-13）基于 `0957b7fd`，本机 Claude Code 2.1.197 在交互 PTY 一次收到完整任务提示和回车后，80 秒内没有进入第二轮权限等待。使用括号粘贴包裹正文，回车放在结束标记之后，约 62 秒通过。测试驱动运行成员助手 hello，收到真实空闲通知后调用 board 自动领票，将正式提示写入 PTY，核对模拟服务收到的任务与票据、去重及权限等待。51 项模型与 CLI 测试和 32 项 AppKit 测试通过。AppKit 投递用记录程序单独验证，真实 CLI 自主调用助手及回执仍待验。

Task 20（2026-12-13）基于 `b62de286`，交互式 Claude Code 2.1.197 在同一 PTY 连续运行两轮。第一轮由本机模拟服务返回文本，收到 Stop 和 idle_prompt 后，测试驱动才输入第二条提示并递增输入代次。空闲信号立即失效，第二轮触发真实权限等待，目标文件未写入。单项用时 62.7 秒，51 项模型与 CLI 回归通过。第二轮输入由测试驱动发送，多成员自动调度待验。

Task 20（2026-12-13）基于 `8ba2a5bb`，Claude Code 2.1.197 在交互式 PTY 启动时报告无效 Hook，移除 `Interrupt` 注册后进入正常交互。测试只确认本次新建的空项目目录，本机 HTTP 服务模拟 Write 请求，真实 CLI 通过 PermissionRequest 通知 Harbor，连续一秒保持待确认，未批准写入且目标文件不存在。50 项模型与 CLI 测试通过。交互式多成员自动派发仍待验证。

Task 20（实现中，2026-12-13）基于 `48d8162a`，复现 Claude Code 的无关通知后接迟到空闲事件导致忙碌和权限等待均被误判为空闲。修复后 49 项模型与 CLI 测试、32 项 AppKit 测试通过。真实 PTY 注入事件后保持权限锁且不投递，尚待真实交互式权限弹窗联验。

Task 21、22（实现中，2026-12-13）在 `ea022711` 的两轮 CLI 测试上，改用 [board task](../api/collaboration.md) 的当前票据查询上游交付和退回消息，覆盖非收件人隔离、无关消息过滤及回执去重。48 项模型与 CLI 回归通过，另有 1 项本机隔离 sshd 联验通过，原 SSH 终端读取第二轮返工票据并核对退回消息 ID。Claude Code 以打印模式对接模拟服务，测试程序负责人工领票和传递消息，交互式自主调度仍待验收。

Task 22（实现中，2026-12-13）`03a15cf1` 修复本地自动接替依赖成员顺序的问题。双 PTY 测试将候选成员排在原成员之前，并注入 Claude 事件。修复前，原成员报告 429 后同一次同步结束时票据为空。修复后，候选成员在权限确认期间不收提示，空闲后在同一次同步中取得同轮新票据，重复空闲不重复派发，原成员仍在冷却。32 项 AppKit 协作测试通过。`f882b426` 另以两个真实 Claude Code 进程先后运行打印模式，连接本机模拟服务验证人工接替。真实交互式 CLI 的自动接替和远端成员联验仍待完成。

Task 19（2026-12-13）基于 `91c2c116` 的 arm64 Debug 应用通过 5 项 DesktopFileTransferTests。隔离 sshd 覆盖抽屉下载、桌面上传、已打开列表刷新、Esc 关闭和端点变化拒绝。无 SSH 路由时验证提示回调，不创建上传任务或抽屉。六主题、900 和 1440 点窗口下检查目录输入框和操作按钮，采集 12 张 Retina 截图。尚未在实际 VNC 会话内联验。

Task 19（2026-12-13）基于 `738df634` 的 arm64 Debug 应用通过 4 项 Local 和 8 项 SSH 拖放测试。隔离 sshd 验证左右分区、上传重名处理、取消清理及输入行保护。右区按住 Option 时通过真实输入行验证包含空格、单引号的本地路径已转义，未提交命令或创建上传任务。设置 `HARBOR_THEME_CAPTURE_DIR` 后，六主题、900 和 1440 点宽度分别采集上传、文件名和完整路径三种状态，共 36 张 2× 浮层图。窗口内直接调用拖放控制器，未模拟 Finder 的系统拖拽手势。

Task 24（2026-12-13）修复英文协作工作区最小宽度达到 924 点的问题。顶部间距由 12 点缩至 6 点，900×640 中英文窗口打开及关闭详情时均通过控件可见性与点击检查。英文截图确认完整显示场景、投递模式和终端按钮。

Task 24（2026-12-13）在 `84214910` 上补测 900×640 中文工作区，打开和关闭工作详情两种布局下，顶部场景、投递模式、查看终端和底部六个编辑控件均完整可见，中心点命中测试通过。已检查打开详情时的截图。此项不覆盖英文布局及跨屏切换。

Task 22、24（2026-12-13）`a928b66a` 修复相向支路在同一点转弯后汇合时缺少圆点的问题。缩放低于 75% 时为连线、虚线间距和箭头设置显示尺寸下限，短线箭头受末段长度约束。arm64 回归通过 11 项路由与几何测试、15 项画布测试。使用 `HARBOR_COLLAB_CAPTURE_DIR` 复核六套主题的完整研发流程画布、共享返工示例和检查器截图。1400×900 窗口下未见返工标签与工具栏重叠。本轮未覆盖紧凑窗口、跨屏或其他页面。

Task 22（实现中，2026-12-13）`c4616f9a` 合并同一时刻的限流通知，`0f0d6288` 在同一 Claude 进程正常结束工作后重置后续退避，保留当前冷却期限。arm64 本机通过 16 项引擎、15 项 Board、4 项 Claude 事件和 9 项工作区测试。真实 Claude CLI 对接本机 HTTP 429 服务取得限流事件，在预置就绪状态的 Board 上回放并验证备用成员接替及重复事件去重。Board 测试单独验证并发 1 下备用成员接替、原成员恢复不抢回、旧票据拒收及最终交付。真实多 CLI 端到端接替、远端成员空闲确认和返工闭环待验。

Task 29（实现中，2026-12-13）已接入 QUIC 心跳、跨时钟延迟估算、呈现统计、原生回退计时与主机能力缓存。实机故障注入和环境变更验证待完成，见[Agent 实施记录](agent-feasibility.md)。

Task 28（实现中，2026-12-13）已接入主机及会话画面模式、HAW1 窗口身份、手动确认、控制流关键帧请求和同窗口 Metal 呈现。真实 Windows 会话切换及三种故障的恢复时间待验证。详见[Agent 实施记录](agent-feasibility.md)。

Task 27（实现中，2026-12-13）已接入 [PAIR v1](../api/dvc.md)、双端指纹确认、Windows 授权窗口编码输出、QUIC 分帧传输和 Mac 独立查看窗口。已完成本机分段测试，跨机视频和撤销仍待实测，过载恢复待接入。详见[会话验证记录](agent-feasibility.md)。

2026-12-13 Task 25 增加按积压时间与 H.264 依赖分类的过期策略，限速试验从五次重置减至一次。Task 26 的 [Windows Agent 本地预览](agent-feasibility.md) 已交叉编译，独立窗口确认、停止、代次检查和可选 GPU 编码计数已有实现，实机运行及硬件吞吐待验证。

2026-12-13 Task 25 已验证[本机 QUIC 回环](agent-feasibility.md)。ngtcp2 与 OpenSSL 两平台构建，Mac 与 Network.framework 双向认证、单流与独立流完整性、周期性丢包与延迟恢复通过。本机 1080p 预编码拖动样本分帧播放三轮各 60 秒，预热后 119.57 至 119.66 FPS。实时编码另测流重置、IDR 请求及 Metal 恢复。短时限速下控制流回传压力并触发降码率，高运动 116.87 FPS，未达 120 档性能要求。仍欠实际过期策略、持续拥塞和跨机验证。

基于 `eee5cac1`，增加独立检查成员。检查工作在上游交付前及返工中不可领取。首次交付后，检查成员引用交付消息驳回，原 SSH 成员在下一轮重新领取并交付，复核通过后失败计数归零。检查成员由本地 board 测试驱动，远端任务经隔离 sshd 和 Python 客户端执行提交。

2026-12-13 Task 21、22，基于 `314801ca`。隔离 sshd 的远端成员重连并重新领取工作后，旧票据提交返回 `stale_round`，新票据两次提交只记录一个结果。执行任务进入通过状态，本地确认回执在助手重启后保留。该流程使用真实 SSH PTY 和 Python board 客户端，尚未覆盖模型自主执行。

2026-12-13 Task 20、21，基于 `bfd5a32a`。本地真实 PTY 和隔离 sshd 验证成员详情生成的待收消息命令。覆盖消息 ID、重连、回执前后状态及断开禁用。

基于 `d9869169` 增加未知输入状态下的单次人工指派。本地 PTY 通过确认弹窗、私有剪贴板、重复复制及无自动输入检查。26 项 AppKit、32 项 board 与调度测试通过。基于 `fc2a4a7b` 的隔离 sshd 联验通过，远端实际执行读取命令，成员和任务票据 ID 匹配，关闭通道后撤销票据。真实多 CLI 仍待联验。

2026-12-13 Task 20、24 本机回归。真实 PTY 配合测试 CLI 和注入事件验证了自动模式下未知状态、人工确认期间收到空闲通知均不投递，工作区与协作入口 9 项通过。隔离 Claude Code 2.1.197 首次启动进入配置确认，已取消。真实交互空闲及多成员调度仍待验收。

Markdown 预览恢复默认键时可能与重新打开标签页同时占用 ⇧⌘M，已修复。快捷键默认表、单项恢复和捕获共 5 项通过，六主题日志、Markdown 和画布 3 项通过。国际化检查覆盖 Mac 2093 项与 C 1090 项。未完成全量原型像素比对。

2026-12-13 Task 14 在 RemoteAppLiveTests 通过 `HARBOR_RAIL_AVC420=1` 请求 AVC420，底层解码能力不可用时仍关闭。默认 RAIL 及 AVC444 保持关闭 AVC。联验日志分别记录是否请求、会话实际解码帧数及硬解标志。仅请求成功不能证明服务器使用了该编码。五组 Core 回归和重新构建后的 59 项 AppKit 测试通过，尚无 Windows 开关对照画面。

2026-12-13 Task 12–14 本机验证。RdSession 以单调时钟记录 Core 各连接阶段、RAIL 就绪、启动、窗口、首帧及首次失败相对创建会话的毫秒数。RemoteAppLiveTests 输出 `RAIL timing` JSON，仅含固定阶段与数字错误码。耗时包含主队列调度，未上报的阶段无对应字段。

Go 目录样本与内建屏联合首跑动态呈现失败一次，未复现。单独、联合及全套复测通过。含计时的 59 项 AppKit 回归无跳过，内建屏 ID 1、120 Hz、低电量模式关闭，1280×720 本地模拟表面预热后 120.00 FPS，长间隔 0。日志 `.cache/d16-implementation/remoteapp-timing.log`。未验证远端源帧身份，Windows 连续 30 次连接、跨屏及 AVC 对照待验收。

2026-12-13 Task 3、4 已增加[分阶段探针](agent-feasibility.md)，支持 D3D11 色彩转换、硬件和软件 MFT 输出计数、进程 CPU 及显式录制合成画面。llvm-mingw 交叉构建与 Mac 可移植测试通过。未部署到 Windows，F2、F3、GPU 占用、MF 样本和选档仍待实测。

2026-12-13 Task 22 返工路径按实际共享线段标记提前合流，独立十字交叉留白，圆点与来源标签在连线后绘制。汇合点随路由缓存。9 项几何及路由测试和 16 项 AppKit 画布交互测试通过。六主题截图及真实多成员流程待验收。

2026-12-13 Task 21 已实现 [SSH Board 通道](../api/collaboration.md) 的 Core 传输、Python 3 远端助手与 Mac 成员身份绑定。隔离 sshd 同一连接上验证助手缺失、两次开关、hello、256 KiB 响应、原 PTY 输出和 SSH 主会话关闭。AppKit 工作区测试从成员详情显式开启通道，本地 Board 成员与真实 SSH 终端中的助手完成 hello、双向消息与回执、断开，原 PTY 身份不变。权限测试另覆盖重连及旧通道撤销。跨机联验、远端 CLI 进程与空闲状态验证待完成。

2026-12-13 基于 `b8c66427` 验证 Task 22 的任务上下文。43 项 Board 和调度测试通过，覆盖上游交付摘要、接收人隔离与显式回执。隔离 sshd 下的 Claude Code 两轮测试通过，模拟 API 在第二轮请求中同时核对返工票据、反馈 ID 和检查意见摘要。

2026-12-13 基于 `e807b5e5` 在本机隔离 sshd 运行 `HARBOR_TEST_SSH_CLAUDE=$(which claude) python3 scripts/test-macos-controllers.py --build-dir .cache/prd-macos-audit --filter CollaborationCanvasTests/testAdoptingRenamedSSH` 通过。手动指派后，测试驱动把两轮 Board 任务交给同一 Claude Code 进程，回环模拟 API 核对首轮票据、返工票据与检查反馈 ID。助手提交 CLI 输出，本地检查先退回再通过，原 Shell PID 和含空格工作目录保持。未设置环境变量时沿用脚本交付。此测试未验证跨机、真实模型、前台进程识别或自动派发。

2026-12-13 Task 20 已增加 [Board 未确认消息分页](../api/collaboration.md) 与幂等回执。成员重连后可用 `board pending` 主动拉取，按 UUID 去重。Board 本机测试覆盖已确认游标、接收人范围、撤销和重复确认。Claude Code 2.1.197 在隔离目录使用本机 HTTP 429 服务，真实 CLI 已回传工作中与限流信号。工作区支持手动和自动投递。真实 PTY 加测试 CLI、合成状态事件验证了忙碌保护、空闲带入、真实 hello、任务票据及重复通知抑制。真实 Claude 交互空闲和完整任务闭环、SSH 远端通道待完成。

2026-12-13 Task 19 已加入 [Helper 桌面与资源管理器目录接收入口](windows-helper.md)。Windows OLE 和 Shell 接口已交叉编译，文件树校验、分块读取后的完整性、冲突清理、目录 URL 与歧义拒绝已做本机测试。反向传输保留文件剪贴板。Windows 实机落盘与鼠标目标、其他协议的 UI 补验仍在进行。

2026-12-13 Task 18 已完成[生产 Core 文件目录回环](rdp-file-roundtrip.md)，包括超过 2 GiB 的文件、空目录、冲突和中断清理。真实 Windows 目录双向往返及 Finder 粘贴待验证。

2026-12-13 Task 17 实现中。Helper 已接入事务式逐项发布、归属记录与确认撤销。Go 归属判定、Windows x64 交叉编译、Helper 和 Probe 的 SHA-256 与临时证书签名验签已通过。参见[交付与卸载记录](windows-helper.md)。真实注册表事务、正式 Agent 可选发布和正式证书待验。

2026-12-13 Task 16 实现中。基于 `35d7592a` 加 Windows 目录发送端，Helper 优先读取已发布项，再读取当前用户与公共开始菜单的本机 exe 快捷方式及 32/64 位 App Paths。上限 256 项，图标请求 256 像素，超出 8 MiB 目录预算时省略图标。只在 Windows 用户同意后共享。Mac 端在当前 RDP 连接中重新授权即可接收更新，未发布项仅供查看。Go 单测、Windows x64 交叉构建与 vet 通过。Swift 读取 Go 生成的 PNG 目录样本，启动器和窗口回归 40 项通过、1 项跳过。Windows 原生图标、快捷方式解析、真实通道和搜索画图后启动仍需实机验证。

2026-12-13 增强路径进度见[四场景及长测实测](agent-performance.md)。本机 1080p120 的 12 轮 H.264 测试及连续 60 分钟验收通过，长测实际呈现 119.9999 FPS。跨机档位仍待 Windows 实测。

Task 3.5、15 已接入[协议及测试向量](../api/dvc.md)、Windows Helper 发送端、Mac 双通道监听、一次性目录接收和剪贴板回退。基于 `0e737eb5` 加 Mac 菜单改动，FreeRDP 3.32.2 双架构静态库已构建。arm64 Core 的 10 项 RDP 测试通过，含模拟监听器、分片、回执和重连。RemoteApp 启动器与窗口测试 38 项通过、1 项跳过。Agent 只完成握手。真实 Windows 桌面与 RemoteApp 环境中的 WTS 交付、断线重连、配对仍待验证。

源项目：`/Users/nian/Documents/Qoder/2026-11-17/adf6368b`。
原型终点：`d16a114b48748339dafc88415e3a7b28bdc4d6bf`；逐项基线：`a7015f5ccdcdd63359cd494d877f5c749fc9bdf9` 中的 `docs/dev/ui-baseline.md`。

本轮实现 macOS 及所需共享 Core/协议。原型的浏览器演练状态不能代替真实 PTY、网络、文件传输或恢复验收；保留现有认证、加密凭据、原生窗口与协议协商边界。

| 批次 | 来源提交 | 内容 | 状态 |
|---|---|---|---|
| 基线 | a7015f5 | 同步三个原型文件、完整 UI 基线，合并 PRD 并保留已有原生约束 | 已同步；不代表功能已实现 |
| 日志 | ab87a43 | FR-10 日志六列、移除 Saved | [六主题与原型对照](logs-no-saved.md)通过 |
| Markdown | 2882ba5 | FR-22 结束检测、预览胶囊、渲染/原文、置顶、路径及 SFTP 读取 | 原生实现及真实PTY/SSH读取验收已完成；完整主题截图矩阵随最终整体验收 |
| 协作模型与画布 | 2882ba5、2bffc4b、24abaa7、3ec6c3d | FR-23 工作依赖、讨论/检查/返工、主题画布、成员池/抽屉、Prompt、撤销与拖移 | 四场景、圆桌/卡片、行内策略/leader/数字、缩放/拖移/连线/双端改接/撤销、成员池拖入、返工动效、抽屉、个人模板和真实Tab绑定已接入；正交避障及返工共享主干/入口/主干汇合标记已接入；密集交叉与运行态继续实施 |
| 协作运行 | 同上、aff152c | 原 PTY/SSH 成员绑定、board 身份/消息、空闲投递、429 冷却、环境/模型与协作入口 | 纯调度规则/冷却/结果裁决、本机board/socket、原生Local通道/契约与真实hello回执、未知本地工具的进程绑定手动确认、Local入口/启动及可复用命名配置已实现；本机API模型列表测试/候选导入、原生人工判定/退回/邀请及独立暂停控制已接入；安全自动带入/派发及远端通道继续实施 |
| 远程桌面 | 7510300、2353640、d830d5e、869bce8、8cef388、0503f04 | FR-07 分组工具栏、协议能力、独立窗口、HiDPI/透传、RAIL 与降级 | 分组工具栏、协议能力、独立窗口/单桌面顶栏、快捷键透传和RDP HiDPI请求已实现；Core RAIL与macOS GFX独立图面及传统GDI共享画面/原生窗口/显式启动入口、窗口模式命令、尺寸限制/拖动状态机、owner弹窗关系、基础应用图标/缓存与窗口列表、同连接显式追加应用、按主机本地收藏启动入口/独立代理、白名单复制引导和就绪失败L3降级已接入；系统事件键鼠闭环及600秒观察通过。GFX增量上传/AVC、人工窗口切换及L1/L2/L3其余分支继续实施/联验 |
| 会话恢复 | 7a0cec6、ab18778 | FR-24 最近关闭栈、多窗布局快照、退出策略、崩溃横幅和惰性连接 | 快照、20项栈、关闭重开、500ms保存、恢复/崩溃横幅、退出策略、持久SSH身份重用、安全焦点/批量Local、SSH与RDP/VNC恢复及标准SSH/tmux提示已接入；隔离真实进程SIGKILL/恢复/忽略及窗口尺寸验收已通过；跨屏/全屏最终矩阵继续实施 |
| 文件拖放 | 21b0622、d16a114 | FR-25 Local 路径、SSH 双区/SFTP、RDP 文件协议与 VNC 文件抽屉 | Local、SSH双区/上传、VNC借道SFTP/抽屉、RDP文件及有界目录双向通道/原生胶囊及Mac按需文件和文件夹URL/选目录接收已接入；默认Desktop、drive和Helper继续实施；Mac Core 与 Windows 桌面已完成单文件双向粘贴及 SHA-256 校验，Windows→Finder 粘贴与目录实机往返待联验 |

每批按独立逻辑提交，并在本表记录实现与验证。临时脚本、测试账户、截图和运行日志保存在 `.cache/d16-implementation/`，不随功能提交。既有 G2 内建120Hz验收结果不因同步原型而改写。

## 逐提交验收追踪

运行 `python3 scripts/check-d16-trace.py --source <原型仓库>`。按下列独立条目等权统计，分母包含阻塞项。实现覆盖只计入已实现待验证及验证通过。表中测试列标明关联用例或待补项，通过证据见下文相应批次。这里不统计另行规划的 Agent 视频与全量 Mac PRD。

2026-12-13 Task 20、22，基于 `9dd83450`，arm64 Claude Code 2.1.197。设置 `HARBOR_TEST_CLAUDE`、`HARBOR_TEST_EXECUTABLE` 为 CLI 与 Harbor 可执行文件的绝对路径后，ClaudeHookTests 和 AgentConnectionProbeTests 共 11 项通过。隔离 HOME，打印模式禁用工具，使用测试密钥和本机 HTTP 回环响应。测试程序用真实进程身份办理 hello 和人工指派，经 stdin 传递 board 任务并代为提交结果。请求中模型为 claude-sonnet-4-6，包含岗位模板与票据 ID，不含 board 凭据。Stop 记录完成时间，不视为空闲。独立的 429 用例验证限流信号。此轮不证明真实模型推理、CLI 自主领取或交互式空闲。

<!-- d16-trace -->
| 提交 | 验收项 | 需求 | 原生实现 | 原型演练 | 自动测试 | 真实设备验收 | 状态 |
|---|---|---|---|---|---|---|---|
| ab87a43 | 日志六列与详情 | FR-10 | [日志浏览器](logs-no-saved.md) | 场景 45 日期升序、101 协议过滤，无 Saved | LogsBrowserTests | arm64 Retina 六主题双语宽窄布局 | 验证通过 |
| 2882ba5 | Markdown 胶囊和阅读抽屉 | FR-22 | 预览、Raw、置顶 | Markdown 抽屉 | MarkdownPreviewTests | 真实 PTY 通过 | 验证通过 |
| 2882ba5 | Markdown 路径读取 | FR-22 | 本地与 SFTP | 路径直达 | MarkdownDocumentTests | 真实 SSH 读取通过 | 验证通过 |
| 2882ba5 | 多成员工作画布 | FR-23 | 依赖图和检查节点 | 四场景 | CollaborationCanvasTests | 两档缩放下交叉线选择、删除与撤销通过。8 节点反向依赖图 2× 截图复核通过，4 条纵线独立可选，同排水平段无重叠 | 验证通过 |
| 2882ba5 | 多 PTY 任务运行 | FR-23 | 本地任务通知与 SSH Board 通道 | 模拟调度 | WorkspaceBoardRuntimeTests、CollaborationCanvasTests | 隔离 sshd 双向消息及真实 Claude Code 手动指派、返工通过，远端 CLI 自动派发待验 | 实现中 |
| 2bffc4b | 岗位与 Prompt | FR-23 | 成员配置和预览 | 岗位模板 | CollaborationGraphTests、ClaudeHookTests | Claude Code 2.1.197 打印模式及交互模式均收到岗位模板，交互式 task 返回当前票据和对应提示词，真实模型自主运行待验 | 已实现待验证 |
| 2bffc4b | CLI 输出契约 | FR-23 | board 回执和 Claude hooks | Q8 | CollaborationBoardTests、ClaudeHookTests | 真实 CLI 的 Stop 与 429 通过回环验证，交互式空闲、输入失效、权限等待、双成员收发和离线补收通过，模型自主调度待验 | 已实现待验证 |
| 24abaa7 | 服务条款与人工确认 | FR-23 | 未知输入状态保护、成员栏权限提醒 | Q9 | AgentCollaborationEntryTests、WorkspaceBoardRuntimeTests、ClaudeHookTests | 真实 PTY 注入权限事件，红锁、无障碍提示、迟到空闲不投递通过。真实交互 Claude Code 权限等待通过，完整界面联验待验 | 已实现待验证 |
| 24abaa7 | 按需成员与调度 | FR-23 | 备用成员、冷却 | Q10 | CollaborationEngineTests、ClaudeHookTests | 两个真实 Claude Code 进程同一 board 人工指派和交互式自动接替通过，完整界面与自主交付待验 | 已实现待验证 |
| 3ec6c3d | 画布主题和停靠设置 | FR-23 | 协作画布抽屉 | 主题切换 | CollaborationCanvasTests | 6 套主题 × 900/1440 点窗口的 12 张 Retina 截图复核通过。画布与设置窗不重叠，滚动后关闭按钮位置保持 | 验证通过 |
| 3ec6c3d | 缩放与成员拖移删除 | FR-23 | 画布交互 | 滚轮与拖动 | CollaborationCanvasTests、CollaborationViewportTests | Mac AppKit 窗口滚轮锚点、按需成员拖移与 Option 复制、同成员跨工作悬停删除及撤销通过 | 验证通过 |
| aff152c | 隐藏运行中监控文字 | FR-23 | 终端底栏 | 状态栏降噪 | terminal-monitor-noise.log | AppKit 退出状态回归通过 | 验证通过 |
| aff152c | 活跃 CLI 协作入口 | FR-23 | 本机前台进程判断 | 条件入口 | AgentCollaborationEntryTests、CollaborationCanvasTests | 隔离 sshd 主动断开 board、助手异常退出后原 PTY 重连、离线补收、重复回执与重投去重通过。仅助手重启时 Shell PID 和含空格工作目录保持。TCP 中断后新会话重新 hello 和补收通过。模拟轮询前替换存活会话，旧 hello 命令未覆盖剪贴板。SSH CLI 身份待验 | 实现中 |
| 7510300 | 独立桌面与 RAIL | FR-07 | RemoteAppWindows | 规格 | RemoteAppLiveTests | 三应用、600 秒通过 | 验证通过 |
| 7510300 | L1 至 L3 降级 | FR-07 | 发布引导与桌面回退 | 规格 | RemoteAppFallbackTests | Helper 目录待 Windows 联验 | 实现中 |
| 2353640 | 键鼠透传与激活 | FR-07 | RemoteAppCanvasView | 键盘透传 | RemoteAppLiveTests | 计算器键鼠通过 | 验证通过 |
| 2353640 | 无缝窗口管理 | FR-07 | 窗口关系与移动 | 多窗口 | RemoteAppWindowTests | 跨屏及 Dock 待验 | 实现中 |
| d830d5e | 紧凑工具栏布局 | FR-07 | 分组控件 | 紧凑规格 | RemoteDesktopControlsTests、DesktopFileTransferTests | 560 点长路由与四按钮间距通过，VNC 连接后六主题 900/1440 点 2× 截图通过 | 验证通过 |
| 869bce8 | 显示转发视图菜单 | FR-07 | 分组下拉菜单 | 工具栏 | RemoteDesktopControlsTests、DesktopFileTransferTests | VNC 六主题、两宽度、三菜单共 36 组定位、勾选与再次点击收起通过 | 验证通过 |
| 8cef388 | 协议能力边界 | FR-07 | RDP 与 VNC 设置 | 协议规格 | RemoteDesktopSettingsTests | 待实机矩阵 | 已实现待验证 |
| 0503f04 | VNC 菜单与表单 | FR-07 | RFB 能力过滤 | 菜单显隐 | RemoteDesktopControlsTests、DesktopFileTransferTests | 本机直连与隧道首帧后核对实际尺寸、色深、剪贴板方向及 RDP 专属入口过滤，19 项通过 | 验证通过 |
| 7a0cec6 | 最近关闭和退出策略 | FR-24 | 20 项栈及快照 | 恢复规格 | SessionRecoveryTests | 跨屏待验 | 已实现待验证 |
| 7a0cec6 | 崩溃恢复和忽略 | FR-24 | 崩溃横幅 | 恢复规格 | SessionRecoveryTests | 隔离进程 SIGKILL 通过 | 验证通过 |
| ab18778 | 快捷键重开与多窗布局 | FR-24 | 工作区恢复 | 重开标签 | SessionReopenTests、test-macos-crash-recovery.py | 10 项重开测试、双窗口 SIGKILL 恢复、原生全屏进出与模拟拔屏通过 | 验证通过 |
| ab18778 | 惰性重连 | FR-24 | 恢复请求路由 | 恢复横幅 | SafeDesktopRestorationTests、DesktopFileTransferTests | 本机 VNC 直连与隧道后台首帧通过，缺指纹 RDP 保持待连接，Local PTY 焦点不变。Windows 成功恢复待验 | 已实现待验证 |
| 21b0622 | Local 路径插入 | FR-25 | 终端文件拖放 | 路径规格 | TerminalFileDropTests | 真实 PTY 通过 | 验证通过 |
| 21b0622 | RDP 文件剪贴板 | FR-25 | Core 双向文件通道 | L1 规格 | rd-rdp-files、rd-rdp-receive | 单文件通过，目录待验 | 已实现待验证 |
| d16a114 | SSH 双区与路径 | FR-25 | SFTP 上传与插入 | 双区拖放 | SSHFileDropTests | arm64 六主题、隔离 sshd 与真实输入行 | 验证通过 |
| d16a114 | RDP Helper 落盘和拖出 | FR-25 | [桌面和资源管理器接收](windows-helper.md) | L2 拖放 | Go 文件树及目录解析测试，模拟第二项发布时取消、冲突和管道关闭，核对首项内容、保留数量与临时树清理 | Windows 落盘待验，拖出使用文件剪贴板 | 实现中 |
| d16a114 | VNC 文件抽屉 | FR-25 | 借道 SFTP | 文件抽屉 | DesktopFileTransferTests | 本机 VNC 直连、SSH 隧道首帧与六主题通过，跨机拖放待验 | 已实现待验证 |
<!-- /d16-trace -->

2026-12-13 Task 22，基于 `9846a2de`。arm64、Claude Code 2.1.197，`testTwoClaudeProcessesHandOffOneManualTaskAfterRateLimit` 在同一 board 上依次运行两个独立打印模式进程。首个进程收到本机 HTTP 429 后触发结构化冷却、释放票据。第二个进程使用同一工作 ID 和轮次，收到自己的岗位提示，未收到前一成员的提示。用模拟时间检查冷却到期后不能抢回已有票据。测试驱动人工指派、stdin 传递与结果提交，回环服务合成响应。共 46 项测试通过，尚未证明交互式 CLI 的自主接替。

## FR-25 Local 文件路径

Local 文件拖入使用原有 bracketed-paste 输入通道，不提交命令；按住 Option 时只插入文件名，否则插入本地绝对路径。多文件保留空格分隔和 Shell 引号，拒绝普通文字、网络 URL 与控制字符，结束/离线/共享视图不接收。4项原生回归通过，包括真实 Shell 的文件名特殊字符往返及真实 PTY 粘贴封装；日志：`local-drop-tests.log`。

## FR-07 VNC 表单能力

主机与会话设置的VNC音频行完全隐藏并回收布局空间，不再展示禁用的音频开关；VNC仅提供32/16/8-bit，RDP保留24-bit。切换协议保留原RDP音频/色深偏好及当前尺寸草稿，不触发保存或连接更新。23项相关原生回归通过，覆盖中英文折行、父弹窗尺寸与输入选区；日志：`vnc-settings-tests.log`。真实服务器像素格式协商另由协议验收覆盖。

## FR-07 分组工具栏

Tab及全屏工具栏收敛为“画面 / 转发 / 视图 / 结束动作”。画面菜单合并真实尺寸、分辨率及色深，保存默认仍以Vault写入成功为准；转发合并RDP声音、剪贴板方向和键盘透传。VNC菜单不显示声音、排除24-bit，并明确剪贴板仅支持文本。21项回归通过，包含560px窄窗、原控件菜单切换、全屏返回画布及保存失败反馈；日志：`remote-groups-tests.log`。

## FR-07 独立桌面窗口

视图菜单提供内嵌、独立窗口和独立全屏；Tab右键可移至独立窗口/收回。普通独立窗口复用已有通用Tab窗口转移，不另建桌面会话；单桌面时隐藏标签栏，控制条与系统窗口按钮共用顶栏，加入其它Tab后恢复原标签栏。路由显示短名，完整映射保留tooltip。独立窗口末尾显示“收回”，全屏显示“退出全屏”；从全屏返回保留系统窗口按钮的避让空间。原窗口仍在时回到原位置，原窗口已关闭时建立正常窗口接收。

24项原生回归通过，覆盖视图/Tab身份、完整分屏转移、辅助窗口生命周期、增加/移除第二Tab及独立窗口→全屏→收回的几何；日志：`remote-window-tests.log`。该回归不代替真实RDP/RAIL服务端验收。

## FR-07 快捷键透传修复

补齐AppKit的menu-equivalent阶段：仅当前焦点在远程画布且透传开启时消费快捷键，避免Cmd-T/Cmd-K先执行本机工作台动作；表单/认证sheet继续使用本机快捷键。切换透传时释放远端已按下的Super和字母，避免按键卡住。回归修前4条断言失败，修后6项焦点/输入测试通过；相关菜单和独立窗口11项合并回归也通过。日志：`passthrough-before.log`、`passthrough-after.log`、`passthrough-final.log`。

## M7 阅读与恢复验收矩阵

2026-12-13，版本 `d00ce5b8`，macOS arm64 Debug，隔离数据目录与本机 sshd。HarborKit 17 项通过；AppKit 20 项中 17 项通过，3 项 Windows RDP 用例因未配置实机环境跳过。

| 范围 | 本轮证据 | 仍需核对 |
|---|---|---|
| FR-10 | `db7c1108` 的 LogsBrowserTests 三项通过，中英文六主题、600 和 1200 点两档验证六列、旧记录、日期双向排序、主机到结果的连续搜索及失败原因提示。24 张 Retina 截图中复核窄窗时间及英文标签。长原因放不下时显示简短结果，完整原因保留在提示及搜索中 | [原型对照已完成](logs-no-saved.md) |
| FR-22 | MarkdownDocumentTests、MarkdownPreviewTests 覆盖真实 PTY、Raw、置顶、退出及经校验的 SFTP 文件读取。AppKit 回归通过 12 项，含默认菜单 ⌘⇧M 打开、置顶 Raw 后 Esc 关闭与焦点恢复、改绑和冲突解绑。对照原型 mdDrawerInnerHTML 补齐固定底栏，验证两种模式原文复制、混合换行计数及置顶状态。六主题两档宽度生成 24 张截图，抽查亮色 800 点布局 | 完整原型截图对照 |
| FR-24 状态 | SessionLayoutTests 13 项通过，覆盖栈上限、原子替换、非法字段、符号链接、分屏比例、全屏标志兼容与跨屏定位 | 实际多屏拔插与不同 DPI |
| FR-24 原生全屏 | 2026-12-13 基于 `4dcd70bc` 的 arm64 Debug 实例在内建 Retina 屏上两次复现第二个全屏空间未恢复。按 AppKit 回调串行恢复后，`scripts/test-macos-crash-recovery.py --multiple-fullscreen` 连续三轮通过双窗口 SIGKILL、确认恢复、同时全屏及退出后的普通窗口几何、分屏和焦点核对。单窗口全屏和模拟拔屏也通过 | 真实跨屏与混合 DPI 待验 |
| FR-24 异常退出 | 2026-12-13 基于 `7c8729a2` 的 arm64 Debug 独立实例通过双窗口 SIGKILL 恢复。确认前原窗口和标签均未打开，确认后两个窗口的左右及上下分屏、标签顺序和选择、窗格 ID 与焦点保持一致。终端输出的随机标记未写入快照 | 本轮使用本地终端，跨屏与远程连接另验 |
| FR-24 延迟连接 | SafeSSHRestorationTests、SafeDesktopRestorationTests 的本机用例通过 | Windows 远程连接的三项恢复用例 |

2026-12-13，版本 `e16f489b`。六主题各在 1200 和 600 点宽度检查日志六列，在 1200 和 800 点宽度检查 Markdown 预览与 Raw，生成 36 张 2× 图片。另有六张协作画布与一张详情截图。抽查暗色主题时发现短文档贴底，已修复并验证两种模式首行顶部间距为 18 点。导出目录由 `HARBOR_THEME_CAPTURE_DIR` 与 `HARBOR_COLLAB_CAPTURE_DIR` 指定。完整原型视觉对照仍待完成。

2026-12-13，基于 `e0289890` 的 arm64 Debug 应用在内建 2× 屏上通过普通、原生全屏与模拟拔屏三种双窗口恢复。模拟拔屏在 SIGKILL 后改写隔离快照，分别放置完全离屏和标题栏离屏的超大窗口。确认恢复后 AppKit 检查两个窗口均完整落在可见区域。真实显示器拔插和混合 DPI 待验。

进程测试只对脚本启动的独立实例发信号。使用带开发接口的 Debug 应用复现。

```sh
python3 scripts/test-macos-crash-recovery.py --app .cache/prd-macos-audit/Harbor.app
python3 scripts/test-macos-crash-recovery.py --app .cache/prd-macos-audit/Harbor.app --fullscreen
python3 scripts/test-macos-crash-recovery.py --app .cache/prd-macos-audit/Harbor.app --removed-display
```

## FR-24 快照与模型基础

`SessionLayout`只表示窗口几何、Tab/分屏身份与标题、主机引用、当前目录、SFTP路径及桌面配置；没有终端输出、密码或私钥字段。`SessionLayoutStore`读写设备本地`session-state.json`，以0600临时文件、fsync及原子rename替换；读取拒绝符号链接、超过2MiB、未知版本及无效树。启动标记使用`clean_exit`，保留上次布局再置为false。最近关闭栈仅在内存中保存20项，成功安装恢复视图后才消费记录。

分屏模型可重建嵌套方向、比例、焦点及父节点引用。18项模型/文件回归通过，包括原子写失败保留旧快照、未知敏感字段不再写回、符号链接目标不变、重复叶拒绝和关闭栈LIFO。日志：`session-layout-tests.log`。此阶段尚未注册应用退出/启动处理，不能据此声称崩溃恢复UI已完成。

## FR-24 最近关闭重开与待连接布局

关闭成功时记录元数据；连接中页面、固定页及共享查看页不入栈。Cmd-Shift-T、文件菜单、标签栏空白右键和命令面板共用同一恢复路径，优先回到仍存在的原窗口和原位置。新增快捷键保留全部旧存储槽位。恢复沿用Tab/pane ID、自定义标题、嵌套比例与焦点；初次挂载期间不把NSSplitView的临时50%布局写回保存比例。

恢复先安装所有视图和“已恢复·待连接”门禁，不启动SSH或后台终端。用户显式重开时可启动当前Workspace的Local进程，SSH仅激活焦点pane，其余保持待连接；已删除/变更主机返回错误并保留栈记录。Local尝试上次目录，目录不可用时回到用户Home；OSC7只更新目录元数据。桌面显示偏好先恢复而不提前认证，独立/全屏呈现随后续生命周期接入。

相关16项原生回归与最新6项重开专项通过，覆盖真实新PTY、旧输出不恢复、空白picker、SSH无自动连接、桌面偏好、原位置及标题。28项模型/快捷键回归通过。日志：`session-reopen-tests.log`、`session-reopen-final.log`、`reopen-model-tests.log`。


## FR-24 应用生命周期与退出策略

App接入设备本地快照协调器：窗口/Tab/分屏元数据及SFTP目录变化后500ms防抖，在主线程捕获布局、串行队列原子写入；启动先置脏，正常退出在销毁会话前按FIFO完成最后一份`clean_exit=true`快照。性能验收进程不管理真实用户恢复文件。正常恢复保留各窗口几何、固定页选择及完整Tab树，只有当前可见Local自动启动；SSH/桌面/SFTP先显示待连接视图，切入Tab或显式点击后才连接。SFTP两栏目录保留，连接前不会打开远程认证。

异常启动只进入干净工作台并显示顶部恢复/忽略横幅，横幅占独立空间不覆盖终端首行。旧布局作为`pending_recovery_windows`与新工作分开保存，未选择前即使新增会话、再次异常退出或正常退出，仍可恢复原记录；缺失主机继续保留为待恢复项，成功项不会重复安装。

macOS红灯真正关闭单窗口；关闭最后一个带活跃会话的窗口转入退出流程。无活跃会话的窗口关闭不退出App，Dock重开创建新窗口。设置以“每次询问 / 始终恢复 / 干净工作台”替换Mac的关闭到托盘开关；退出确认显示SSH/Workspace/桌面摘要，恢复及不再询问选项仅在确认后保存，取消不改偏好。

19项原生回归通过，含真实Local PTY、后台待连接、崩溃/干净启动分支、几何、未决记录跨运行保留、500ms写入及设置。日志：`recovery-tests.log`；i18n检查通过。仍需完成免交互SSH的安全自动重连/全部连接、持久会话身份重用、恢复桌面独立/全屏模式和进程级SIGKILL验收。


## FR-22 原生 Markdown 阅读

OSC133事件保留标记发生时的滚动累计/行列位置，成功D后从现有VT有界读取C…D；无OSC时只在显式Return后、识别到空闲Shell提示符时做延迟检查。`cat/head/less/more/bat`的Markdown路径或明显结构产生右下角可关闭胶囊，普通`ls/pwd`不会重用旧文档内容。胶囊不抢焦点，预览不改VT、不改变网格尺寸/输出选择，也不把文档写入会话快照。

Cmd-Shift-M与胶囊共用AppKit右侧抽屉，保留窗口顶部与标签栏，原生展示标题、列表、引用、表格、带基础语法着色和一键复制的代码块；Raw保留完整接受原文。默认点击左侧收起，置顶后保持，Esc/关闭恢复终端焦点；切换/关闭Tab清理阅读表面。快捷键新增存储槽位，既有自定义键位不漂移。

本地与SSH路径读取均限制UTF-8普通文件及256KiB。SSH通过独立SFTP认证通道在内存读取，先核对来源终端的verified endpoint链，拒绝路径转到变更主机；相对路径无CWD时明确反馈，不猜远端Home。新增`hb_sftp_read`复用现有请求/取消/句柄清理管线，不使用Shell读取、不下载临时文件。HTML/图片保持惰性文本；大表格/过多渲染块提示使用完整Raw。公开契约见`docs/api/terminal-preview.md`。

12项首轮原生回归通过；最新8项含完整真实SSH→SFTP→原生阅读抽屉、PTY同批OSC标记、普通ls无胶囊、真实AppKit事件队列点击/置顶/Esc、Raw与代码复制、原VT不变及原OSC8链接不回归。SFTP新读取接口24条真实sshd断言通过，覆盖精确边界/超限/空文件/目录与后续LIST可用；Core session顺序回归通过。日志：`markdown-tests.log`、`markdown-final.log`、`markdown-sftp-tests.log`、`markdown-core-tests.log`；最新渲染有界优化复测见`markdown-verified.log`。


FR-24补充修复：将Dock的`applicationShouldHandleReopen`真正接到`showMainWindow`；不再仅验证内部重开函数，末个空闲窗口关闭后点击Dock会建立新工作台。专项生命周期测试同时验证delegate入口。


FR-24桌面模式修复：待连接页保留保存的独立/全屏呈现偏好，不再在下一份快照中降为embedded。显式连接时复用已恢复的独立窗口；全屏只在实际桌面连接成功且页面可见后呈现，后台连接不抢前台。重开测试覆盖待连接快照、复用独立窗口及连接前不弹全屏。真实全屏恢复仍需最终RDP服务器验收。


FR-25前置Core修复：普通无OSC Shell的空`$ `/`# `/`% `提示符，其末尾空格会被VT文本提取裁剪，旧`hb_session_input_prefix`因此返回NULL。现在额外核对光标前的实际标记和空白cell，将可识别空提示符返回为空字符串；无空白的裸标记、敏感输入及忙碌状态仍拒绝。Core输入上下文回归覆盖空提示符、裸标记和Password门禁；该修复不修改终端内容或命令历史。


## FR-25 SSH 双区与真实上传

SSH终端/Workspace叶只接收外部file URLs；悬停按62%/38%显示上传到实际OSC7目录（未知显示~）或仅插文件名，右区Option改本地完整路径。设置提供双区、始终上传、始终文件名及自动插入开关，Option在后两种模式临时反转；Local既有路径规则保持。悬停不建连接，落入上传区才启动原生SFTP，未知CWD通过远端REALPATH `.`解析Home。

上传连接先核对来源终端的verified endpoint链，复用Core的原子上传、取消和共享目标占用；默认同名自动改名，回执使用服务器实际路径。底部进度可取消，成功后可手动插路径；自动插入仅原会话、原端点、空输入行，不抢焦点、不广播，也不发Return。用户已编辑输入/忙碌/认证中保留按钮。关闭SSH叶会终止并join独立上传会话后释放占用；Markdown胶囊避让上传进度。

20项原生合并回归通过，含5项真实sshd上传专项（多文件、含空格/引号名称、OSC7目标、冲突改名回执、取消后无残件、自动插入与已有输入保留、右区不上传），以及Local路径、设置和Markdown不回归。纯策略矩阵测试及i18n通过。日志：`ssh-drop-verified.log`、`ssh-drop-model-tests.log`；公开字段/接口边界见`docs/api/session-file-drop.md`。RDP原生文件协议、VNC借道/文件抽屉及最终UI主题矩阵继续实施。


FR-22边界修复：VT文本提取的末列是exclusive；预览现在使用D标记的原末列，保留无末尾换行输出的最后字符，同时排除同批后续提示符。无OSC兜底止于当前提示符之前，不扫描光标下方残留屏幕。真实PTY回归修前稳定丢失最后`!`，修后精确保留完整区间。


SFTP跨窗口缓存修复：每个原生SFTP页面使用独立随机目录保存“打开文件”缓存，清理/销毁只移除自身文件；新建或关闭第二个窗口不再删除仍由第一个窗口的外部编辑器使用的内容。跨页面回归修前两条断言失败，修后保留其他页面缓存并清理自身缓存。日志：`sftp-cache-before.log`、`sftp-cache-after.log`。


## FR-25 VNC 借道与桌面文件抽屉

2026-12-13，基于 `597f7803` 修复密码认证 VNC 空用户名恢复和重试。arm64 Mac 上 7 项文件传输测试通过。LibVNCServer 仅监听回环，直连和隔离 sshd 隧道均收到首帧，随后调用桌面拖放处理方法，验证直连提示、隧道上传字节及已打开抽屉的列表刷新。六主题各覆盖 900 和 1440 点。跨机 Finder 鼠标拖放仍待验。

```sh
mkdir -p .cache/vnc-review
clang -I.cache/macos-sysroot/arm64/include scripts/test-macos-vnc-server.c .cache/macos-sysroot/arm64/lib/libvncserver.a .cache/macos-sysroot/arm64/lib/libjpeg.a -lz -o .cache/vnc-review/server
HARBOR_VNC_FIXTURE=$PWD/.cache/vnc-review/server HARBOR_THEME_CAPTURE_DIR=$PWD/.cache/vnc-review python3 scripts/test-macos-controllers.py --build-dir .cache/prd-macos-audit --filter DesktopFileTransferTests
```

VNC画布接收外部file URLs，借关联桌面主机的SSH认证通道上传到默认`~/Desktop`，内嵌/独立/全屏共用同一canvas回调与可取消进度表面。目录保存到host的`vnc_file_directory`，支持绝对路径及明确的`~`展开，不调用Shell或猜本机目录。目标若只是另一台跳板机则阻止把桌面文件送错主机，提示将桌面SSH主机自身配置ProxyJump；纯直连VNC提供协议说明及编辑主机入口。

“转发 → 远端桌面文件”打开原生单远端栏SFTP抽屉，复用真实列表、Finder文件promise与原传输队列；下载选中项到本地Downloads，可通过原生目录面板换目标。默认目录可显式保存，失败不声称成功。Esc/关闭收起并归还画布焦点，切换Tab移除表面，桌面重连/关闭清理关联连接。瞬态抽屉不接管其他SFTP页的续传记录；所有远端列表请求前校验来源通道verified endpoint。

首轮16项原生回归及最终20项合并回归通过：3项真实sshd桌面文件控制器/抽屉测试覆盖1MiB下载、原子上传/进度、全宽单栏、实际Esc事件与端点变化拒绝，另含SSH 5项、远程桌面菜单10项和SFTP几何2项。路径解析模型与i18n通过。日志：`vnc-files-tests.log`、`vnc-files-final.log`、`vnc-files-model-tests.log`。这些测试验证原生文件表面与SFTP链路，最终仍需实际VNC串流窗口中的拖放联验及六主题截图矩阵；不替代RDP文件协议或Helper验收。


## FR-07 RDP HiDPI 协商

RDP初始连接及动态Display Control按所在Mac窗口backing factor传递DesktopScaleFactor和合法DeviceScaleFactor；Retina自动分辨率请求物理像素（2×），固定/自定义分辨率仍是明确像素数。跨屏时即使固定分辨率不变，也重发DPI；VNC维持原有尺寸协商，不发送RDP因子。原始大小模式RDP按物理像素呈现，鼠标仍映射到真实帧缓冲坐标。

Display Control保留最新请求等待实际通道与caps，不再丢失早到resize；超出服务端能力时保留GPU缩放。通道回调/worker的状态有锁保护，仅发送请求，实际尺寸仍取服务器帧缓冲事件。菜单明确标“缩放请求”，不声称远端已经应用。视图挂载/跨窗回调在下一主队列合并布局，避免同步重排打断原有全屏控件悬停动效。

3组Core回归通过（新增Display Control生产设置/队列/能力回调测试，及原剪贴板/帧缓冲）；22项模型测试、24项原生输入/几何/桌面菜单/独立窗口回归通过，覆盖物理像素指针、固定尺寸跨屏DPI变化、VNC边界及无效输入。日志：`hidpi-core-final.log`、`hidpi-model-tests.log`、`hidpi-native-final.log`。Windows实际应用DPI与跨屏动态图像清晰度仍随最终真实RDP验收；测试并未把客户端发出请求当作服务端应用回执。


FR-24桌面快照修复：只读、原始大小现作为可选显示元数据保存，并在恢复连接前设置输入门禁；旧文件缺少字段时保持默认兼容。画面/音频/剪贴板/置顶、键盘透传及全屏进出主动发出布局变更，500ms后保存，不再依赖下一次Tab/窗口操作。22项原生回归及7项布局模型回归通过，包含没有额外Tab/窗口变化的真实防抖落盘和旧字段兼容。日志：`desktop-checkpoint-tests.log`、`desktop-checkpoint-model-tests.log`。


## FR-24 持久 SSH 身份恢复

布局和关闭栈保存原持久会话ID、完整配置目标链SHA256与Core验证端点摘要，待连接状态再次保存也不会丢失；不保存controller令牌、凭据或回放内容。恢复只使用create=false/takeover=false，目标、用户、跳板链或持久模式变更时本地拒绝；认证后Core再次核对包含实际主机公钥的端点链，在OS探测、命令提示、安装和附着前拒绝不匹配。原会话不存在/占用时保留错误，不静默新建；明确新会话、选会话或标准SSH才清除旧引用。

18项原生恢复/生命周期回归及11项模型回归通过；真实加密SSH直连和ProxyJump各36条断言通过，包含匹配端点恢复远端原PTY与完整16MiB输出、不匹配时没有ENDPOINT事件且未创建远端.harbor目录。i18n通过。日志：persistent-restore-native-final.log、persistent-restore-model.log、persistent-restore-ssh.log、persistent-restore-jump.log；契约见docs/api/persistent-sessions.md。安全免交互自动重连、标准SSH的tmux提示、进程级SIGKILL与真实桌面恢复验收仍待完成。


FR-24损坏快照修复：启动读取遇到截断JSON、缺失/无效字段、未知版本或超限文件时，原文件以0600权限原位改名保留为session-state-rejected-<UUID>.json，展示提示后启动干净布局并继续注册500ms checkpoint/退出持久化。权限和IO故障不伪装成格式损坏；符号链接、目录等不移动或跟随，读取增加NONBLOCK避免特殊文件阻塞。10项原生生命周期与10项布局模型回归通过，覆盖保留原字节及权限、后续写入/正常退出仍有效和拒绝链接/目录；i18n通过。日志：recovery-corrupt-native.log、recovery-corrupt-model.log。


FR-07尺寸回执修复：画面菜单顶部与tooltip对固定/自定义尺寸同时显示真实framebuffer与请求值，未收到首帧尺寸前明确“待服务器确认”；服务端拒绝/延迟resize时不再把请求冒充实际尺寸。11项原生桌面控件回归与i18n通过，覆盖预设、自定义、不匹配、确认后收敛和auto模式；契约同步docs/api/remote-desktop.md。日志：desktop-actual-size-native.log。

## FR-23 共享工作关系与编辑模型

新增CollaborationGraph/Editor：四种场景使用同一工作、成员、职责及通过DAG/返工模型；完整流程有五条研发分支汇入可变人数检查，预置成员仅为未绑定计划。成员保存真实Tab/pane/SSH引用，同pane不能重复成员化；同名合法，多项工作复用同ID。移动/复制成员、检查/按需职责切换、移出leader、删除工作清引用、改名保留Prompt、按当前依赖整理和已连接节点自动插入均作原子编辑，失败不改变原图；100步撤销/重做不回放PTY。

启动配置只含参数向量和环境元数据，支持继承→profile→成员覆盖/显式删除；敏感键必须Vault引用，启动才解析，显式模型与实际生效模型变量冲突时报错。7项模型回归与i18n通过，覆盖成环回滚、返工自环、连线重接/一步撤销、职责移动去重、真实绑定引用保留、四场景拓扑与环境优先级/敏感值边界。日志：collaboration-graph-model.log。公开契约：docs/api/collaboration.md。该阶段尚未连接原生画布/消息服务/真实Agent，不作为运行验收。

## FR-23 可验证调度与裁决规则

CollaborationEngine的工作票据绑定work/轮次/member/进程身份，单成员同一时刻只占一项工作；未知输入、权限确认、未核实Agent或未确认通信契约不能接单。检查按并发分批但收齐全部指定结果，混合结论收齐所有按需裁决意见再按多数/一致/人工规则处理；全失败直接返工，受阻协助不能代替原检查者重新提交。讨论有独立有限轮次，leader不替人投票，高危阻塞/平票/轮次耗尽进入不可自动清除的人工门禁。

返工按当前真实下游失效，按实际执行者记录连续失败，达到本工作上限后换人，全员耗尽交人工；仍有冷却候选时等待，不误算失败。429观察保留最新时间、恢复依据和事件去重，显式多窗口取最晚，缺失时按配置或60秒起/1小时封顶退避；暂停/离线/权限与冷却独立，重启休眠按绝对时间判断，到期不抢回已换人的任务。11项规则测试及原7项关系模型合计18项通过，覆盖5位分批检查/3位裁决、2人平票、受阻重查、6轮失败换人/升级、429替换及迟到票据拒绝、分支失效和接受修复后才清计数。日志：collaboration-engine-model.log。该批仅验证引擎规则；实际429输出识别、持久board和安全PTY投递仍继续实施。

## FR-23 持久类型消息与身份 API

CollaborationBoard以设备本地0700目录、0600/fsync/rename快照原子提交消息、回执、冷却与引擎状态。正文超过摘要时放入独立256KiB上限UTF-8文件，读取校验长度/SHA256；state16MiB/5000消息上限，超限明确失败，不丢弃旧记录。服务绑定成员/真实进程的随机能力身份，消息发送者不从正文取得；未绑定预置成员不能领身份，跨频道、非工作成员、非收件人、不可见消息证据均拒绝。能力不写入图/消息，重启或重绑撤销；hello不能伪造Agent存活/空闲。

摘要200字，reject/失败/受阻必须附代码行、文档章节或可见消息的类型证据；完成需当前进程精确票据。消息UUID+规范请求摘要去重，旧轮次保留但不推进新轮，queued/delivered/acknowledged回执不倒退。写入失败时任务、消息和新正文文件同时回滚，确保先持久化再通知。8项board文件/身份回归及原18项模型规则合计26项通过；最终消息格式补验见collaboration-board-final.log。测试覆盖真实文件权限/正文读取、篡改拒绝、落盘失败不放行、旧轮迟到、不可信sender字段、重启冷却保留和进程身份撤销。CLI/socket及原生终端尚未接入，该批不作为实际PTY投递证明。

FR-23并发写入修复：board owner持有设备本地私有锁文件的非阻塞排他flock，阻止第二个控制器/进程打开同一工作区覆盖状态。close撤销能力并释放锁，迟到写入拒绝；原子只读检查不需争锁。新增回归修前稳定失败，修后9项board回归通过，同时验证释放后可重开且消息不丢。日志：collaboration-owner-before.log、collaboration-owner-after.log。

## FR-23 本机 board CLI 与 Socket

新增同用户/私有目录Unix Socket、2MiB单帧上限/5秒非阻塞IO/8客户端并发，以及hello/status/task/list/read/ack/post协议v1。实际Harbor可执行文件的board命令在NSApplication、Vault和askpass分支之前返回，能力只从0600私有文件读取，不放命令参数或输出；长正文由--detail-file读取普通UTF-8文件。CLI和服务双重校验类型/权限，分页10条，时间为Unix秒；task只返回当前成员的岗位草稿。契约完整记录在docs/api/collaboration.md。

4项真实Socket/CLI回归与9项board回归共13项通过，包含独立Harbor子进程hello→post长正文→另一成员read/ack、能力不输出且不创建Vault、实际peer PID、错误/超限帧后的listener可用、第二次bind失败不删除原socket、11消息分页、私有文件与符号链接拒绝。最终日志：board-socket-verified.log。该阶段尚未将CLI准备到原生Agent会话或建立远端反向转发，也未完成安全PTY投递；不能把本机RPC回归当作真实Agent协作联验。

FR-23普通终端降噪修复：运行中SSH/Local底栏不再常驻监控规则说明，监控配置/信号和原入口保持有效；结束时仍显示退出摘要/退出码并跟随终端主题。8项原生监控默认值、终端主题与退出状态回归通过，覆盖全部信号配置隐藏及退出码/换主题不回归。日志：terminal-monitor-noise.log。

## FR-23 AppKit 关系画布与配置

新增原生编辑器入口（新建Tab菜单Agent协作），四场景共享已验证模型和board持久化；切换场景保留本次打开期间各自编辑/撤销，当前场景落盘。设计表面覆盖现有Workspace而不替换PTY或改变网格；查看终端/底栏/Tab上下文可返回。只有已开启协作的Tab显示返回入口，普通终端不增加工作流噪音。默认成员仅为明确标注的未绑定计划，不伪装成运行中Agent。

圆桌成员/leader与工作卡片、当前依赖连线、按返工目标分色的R编号/通道、端口点选及拖连、节点拖移、指针中心0.22～1.8缩放、空白平移、适配居中、按当前DAG整理、命中通过线后的原子插入/整理，以及成员跨节点移动/Option复制/悬停移出均接入统一撤销。Delete/Undo只在画布焦点处理，表单/输入法保留原生编辑；无变化的结束编辑不重建表面，避免AppKit重新选中文本时丢失field editor。圆桌端口避开席位，两个席位不遮挡规则卡。画布语义色继承六套应用主题，终端主题独立。

320pt右侧抽屉以1:1编辑工作类型、名称、目标、交付/验收、并发/轮数/换人上限、策略/leader、参与与检查/按需职责、返工目标、岗位模板及每成员自定义Prompt/任务预览；模板切换缓存当前编辑版本。表单不使用stepper，细滚动条随主题取色；关闭按钮固定，首次从名称开始，修改时保留滚动位置。关闭/空白点击/Esc取消选择，拖动空白不误关，待连线优先取消。

成员可绑定当前真实Local/SSH叶，采用原Tab/pane身份并保留目录/进程。单终端完整Tab名（含自定义标题）与成员名称双向同步，多分屏使用pane标题，重复身份由模型拒绝；绑定普通Shell仍不标为Agent就绪。布局保存协作标记，最近关闭可重开未绑定工作流并保留原图；恢复默认设计态，不自动启动隐藏PTY，显式查看终端才激活。

29项原生回归通过，包含真实SSH→已重命名Tab加入→双向改名全过程原Session ID不变、真实Local设计/终端切换网格不变、缩放后节点插入及成员移动/复制的一步撤销、真实field editor编辑/Delete/Undo、跨场景编辑保留、配置重开无进程、隐藏PTY恢复门禁、六主题渲染/抽屉几何和原FR-24/监控不回归。43项关系/引擎/board/socket/布局/视口模型回归及i18n通过。日志：collaboration-native-gates.log、collaboration-ui-model-tests.log、collaboration-ui-verified-i18n.log；六主题和抽屉截图保存在canvas-captures/，已人工检查亮色、午夜和森林暗色及抽屉首屏。该批未启动真实Agent、未把board准备到原进程、未建立远端通道或自动投递；行内策略/leader、返工方向动效、个人模板、完整运行态和启动配置继续实施。

FR-23职责切换修复：leader移入同一工作的按需组时，原子清除失效leader指定；不再因悬空leader导致整次职责切换被模型拒绝，Undo同时还原职责与leader。新增回归修前3条断言失败，修后21项关系/调度/视口回归通过。日志：collaboration-leader-before.log、collaboration-leader-after.log。

## FR-23 Local 进程观察与协作入口

Core只对存活Local PTY读取OS前台进程的实际executable basename、PID和启动时间，不读argv/env；Session与进程身份共同区分重用PID/新实例。可见key窗口以0.75秒采样，隐藏/失焦停止。已知Claude/Codex/Kiro/agy/Gemini可执行文件提供“开启 Agent 协作”，退出后隐藏；仅打开时采用原Tab/pane/完整名称/目录，不重启、不发送契约或命令，不将board标为Agent/契约就绪。shell与终端标题/输出中的CLI名称不能触发；Node包装和SSH进程识别仍待适配。名称本身不是官方CLI认证或安全输入证明。

Core session真实PTY回归通过；17项原生入口/画布/底栏回归及23项身份/关系/引擎/视口模型回归通过，i18n通过。入口fixture为本机ad-hoc签名并改名的cat，仅验证OS元数据和会话生命周期，不作官方Agent或模型服务联验。打开前后VT快照完全一致、原Session/进程身份不变，普通shell和伪造title不显示入口。日志：agent-process-core-final.log、agent-entry-final.log、agent-observation-model.log、agent-entry-i18n.log。

FR-23任务快照修复：修改岗位role/Prompt/templateVersion不再撤销正在执行的票据。每次claim冻结工作区目标、工作字段及该成员自己的岗位/版本，board task在票据有效时返回原始快照，无票据时返回当前预览；不包含其他人的岗位草稿或任何启动配置/凭据。Run及历史轮保留实际派发记录；工作输入、策略、成员职责/参与关系、依赖及绑定变化仍使真实下游失效，成员启动配置下次启动才应用。

新增回归修前5条断言失败，修后34项引擎/board/CLI/socket/关系回归通过，含落盘快照、历史保留、下一轮新稿、隐私隔离与无新字段的schema-1兼容。日志：prompt-dispatch-before.log、prompt-dispatch-final.log。该修复保护规则层任务说明，不作为真实Agent自动派发验收。

FR-23本地启动前置：Core PTY支持绝对可执行文件+独立argv直接exec，以及完整环境替换后再应用终端默认/env_extra；不经Shell解释，不改变父进程环境，显式移除继承变量有实际语义。新API与command互斥，直接启动目录不可用退出126而不偷偷回Home；输入观察不会将直接启动进程当登录Shell空闲。旧Shell调用保持兼容。Core pty/session两组真实PTY测试通过，覆盖空格/引号/换行/命令替换的逐字传递、环境移除/覆盖与父环境不变、零参数启动、目录失败和冲突参数拒绝。日志：direct-launch-core.log。原生成员启动入口在下一层接入。

## FR-23 显式本地成员启动与环境配置

成员抽屉提供启动本地成员、目录、自定义模型、自定义可执行文件与逐项参数编辑、环境覆盖/禁用/显式移除/保险库凭据引用。Claude/Codex/Gemini以独立--model参数传自定义ID，Kiro用kiro-cli chat，agy用agy-cli；未知工具模型映射和思考能力保持默认，不补认证或绕过确认参数。使用合并后的PATH解析；未安装、无效目录、缺少配置/凭据和模型冲突明确失败，不先创建空Tab或改绑定。远端配置拒绝用本地替身；已有绑定只跳转原终端。

新AgentTermTab实际运行独立PTY；修改配置仅更新下次启动元数据，当前进程身份保持不变，重复启动已绑定成员拒绝。每次显式重启重新解析Vault存活cred/password，删除或错误类型不回退；明文敏感变量拒绝落盘，临时C环境字节使用后清零。实例不参与休眠自动重启，不将进程启动成功当作Agent空闲或board就绪。布局仅保存channel/member UUID，关闭重开读取私有board并核对原Tab/pane；选择/恢复Local/查看终端/Cmd-Shift-T均不自动启动，只有“启动成员”按钮可启动。旧布局保持兼容。

40项原生回归、45项模型回归和1847项Swift文案覆盖通过，包含真实PTY参数与环境往返、密钥不入argv/布局、真实Vault引用/删除拒绝、错误前无副作用、下次配置与原实例不变、Agent待启动恢复，以及原普通终端/画布/FR-24/监控不回归。日志：agent-launch-native-final.log、agent-launch-model-final.log、agent-launch-i18n-final.log。官方已安装Codex/Claude仅检查--help的模型参数，没有发送模型请求；真实Agent自动通信、命名profile/候选发现/连接测试、远端环境和最终UI主题矩阵仍待完成。

FR-23环境合并修复：先确定继承→连接配置→成员覆盖后的实际键/删除，再检查模型冲突，最后仅解析实际生效的Vault引用。被覆盖或移除的旧凭据不再被无谓读取，删除旧profile凭据不会阻断已明确移除该变量的成员；冲突也在读取密钥前拒绝。新增回归修前因读取deleted-credential失败，修后关系/启动计划回归通过；日志：environment-merge-before.log、environment-merge-after.log。

## FR-23 命名连接配置与模型候选

新增设备本地AgentLibrary：配置UUID、名称、工具、环境元数据、用户维护的模型显示名/实际ID和可选估计冷却。0700目录/0600文件，2MiB上限、非跟随读取、事务flock、读取最新数据再fsync/rename；损坏/链接/权限故障不覆盖旧文件。编辑同一profile比对原稿，别窗已修改则保留当前草稿并要求重开。

原生成员配置可选择复用、编辑、将有效profile+成员覆盖另存并移除重复覆盖、显式删除；禁用覆盖/显式移除语义保留，Vault只存引用。下一次启动读取最新profile并核对工具，删除/错误工具不回退继承凭据，当前实例保持运行。模型候选可配置显示名和ID且明确未经当前连接验证；仍可输入自定义ID。环境预览列出继承/连接配置/成员覆盖来源与删除，敏感和非公开继承值遮罩，不查Vault或请求模型。

16项原生配置/画布回归、38项配置库/启动/环境/规则/board模型回归及1868项Swift文案覆盖通过。真实原生选择器→共用环境→成员覆盖→修改profile→原进程不变→删除后启动失败全过程通过；真实sheet的过期编辑保留草稿/拒绝覆盖、重开后成功保存验证通过。配置库测试包含双owner更新、私有权限、损坏/链接保留、移除密钥不读取。截图connection-profile.png已检查并修正模型ID输入被挤窄、按钮高度和环境区空白，表单初始从顶部开始。日志：agent-profile-native-final.log、agent-profile-model-final.log、agent-profile-i18n-final.log。未发模型请求，不作为连接实测/动态模型发现或真实429恢复验收。

FR-23最终环境修复：新直接启动API的完整environment不再被Core再次写入TERM/COLORTERM/TERM_PROGRAM；原生计划在profile/成员合并前加入Harbor终端默认值，用户的覆盖与删除之后保持到实际exec。普通登录Shell的nil environment保留原行为。预览同时采用相同终端默认和实际SSH Agent socket来源。真实PTY回归修前明确覆盖/移除断言失败，修后Core pty/session两组与19项原生启动/重开/监控回归通过；模型补验默认→覆盖/移除顺序。日志：terminal-env-before.log、terminal-env-core.log、terminal-env-native-final.log、terminal-env-model-final.log。

## FR-23 个人岗位 Prompt 模板

私有AgentLibrary增加可选prompts数组，兼容旧profile-only文件。模板保存UUID、名称、岗位、版本及有界非空正文；保存/复用/更新版本/删除均接原生抽屉与事务存储，更新比对原稿避免覆盖别窗修改，不复制任何成员启动环境或解析凭据。工作Assignment保存自己的正文、模板UUID/名称/版本副本；删除库中模板仍保留工作正文并标明已删除，更新库中模板不自动改写其他工作。

岗位/个人模板切换按工作/成员/模板分别缓存自定义草稿；恢复个人原稿明确重载当前保存版本。修改模板来源与版本仍只对下一次派发生效，当前票据和历史任务原稿不变。17项原生回归、40项模型回归及1880项Swift文案覆盖通过。真实AppKit操作覆盖另存→编辑→切岗位→切回独立草稿→恢复原稿→更新到v2→删除→关闭重开保留完整副本，且不启动PTY；模型验证旧配置兼容、正文版本持久化、空正文失败保留旧字节和当前任务不被模板元数据改写。日志：personal-prompt-native.log、personal-prompt-model-final.log、personal-prompt-i18n-final.log。实际Agent派发继续在运行层实施。

## FR-24 免交互 SSH 尝试前置

Core新增noninteractive选项：未知/变更主机密钥直接拒绝，不发出HOSTKEY/PROMPT或等待UI，不调用外部SSH Agent或FIDO签名；已有软件密钥及已保存口令仍可认证，再次挑战立即退出本次尝试。持久SSH仅允许create=false/takeover=false附着，拒绝管理操作；只检查已安装组件版本，不安装或升级，原配置/verified endpoint门禁仍在准备前执行。该API自身不启用App启动连接，原生焦点/待认证策略继续接入。

完整Core SSH回归通过，新增真实sshd矩阵覆盖已知指纹成功、未知/变更无裁决事件、加密密钥无口令无PROMPT、有保存口令成功、身份选择不弹出。真实持久直连与ProxyJump各46条断言通过：无人值守新建不产生.harbor目录、接管拒绝，原PTY正常免交互附着并保留16MiB回放/退出状态，交互管理路径不回归。i18n通过；日志：silent-ssh-core.log、silent-persistent-direct.log、silent-persistent-jump.log、silent-ssh-i18n.log。

## FR-24 原生焦点 SSH 与全部连接

正常恢复先安装全部窗口，再仅对最终前台窗口的焦点SSH尝试免交互连接；完整跳板链要求有效用户名、已存密码/普通软件密钥/明确identity file且没有确认/FIDO/外部Agent门禁。ConnCtl自身再阻止用户名及确认弹窗，Core采用noninteractive；意外认证/指纹挑战回到原布局门禁并显示待认证原因，网络错误保留待连接，显式重试才进入原inline握手。自动尝试不运行启动代码片段。异常启动与点击恢复只安装视图，均不自动直连SSH。

顶部待连接状态栏提供“全部连接”，显式为后台普通Local与符合条件的SSH启动相同免交互尝试，不切Tab；其余保留单独认证/启动。状态栏只在待连接身份集合变化时重建，避免重复metadata通知打断控件；设计表面隐藏PTY和已恢复Agent仍要求自己的明确启动操作。RDP/VNC及SFTP继续单独连接，桌面免交互批量还未实现。

40项原生回归和1885项Swift文案覆盖通过，含真实sshd：干净启动仅焦点连接、后台无session；真实顶部按钮连接后台并保留选中Tab、不重放snippet；未知指纹静默降回待认证、显式点击后出现真实inline信任挑战；确认密钥不建会话/不触发生物验证；崩溃恢复只装视图，用户选中后才握手。原有恢复、关闭重开、个人模板、Agent显式启动及设计态门禁不回归。日志：safe-ssh-native-final.log、safe-ssh-i18n-final.log；公开契约：docs/api/session-restoration.md。

FR-24后台SSH焦点修复：连接成功的终端交接仅对可见且未被协作设计态覆盖的表面申请键盘焦点，后台Tab不因其内部pane仍为focused而抢走前台输入。新增真实sshd“全部连接后继续输入前台终端”断言修前稳定失败，修后12项SSH恢复/画布回归通过；选中Tab与firstResponder均保留。日志：background-focus-before.log、background-focus-after.log。

FR-23行内编辑焦点修复：名称行内输入仅通过selectText开始一次编辑，不再先makeFirstResponder再selectText触发AppKit提前结束编辑并移除输入框。独立真实NSWindow双击名称回归修前无法取得输入框，修后可输入完整新名称并一次Undo恢复原图。日志：inline-focus-before.log、inline-focus-after.log。

## FR-23 行内规则、成员池拖入与返工方向

圆桌规则卡提供原生多数/一致/人工菜单、参与者Leader选择/取消和单击轮数输入；普通工作单击并发数字，输入使用主题单像素边框。Leader独立一行，模型排布/适配采用同一新增卡片高度。底部成员池为原生NSDraggingSource，私有拖拽类型只含当前工作区/成员UUID；按当前缩放坐标命中工作，同成员重复落入不增加关系或撤销项。首次参与采用目标工作岗位默认稿，保留原成员/会话身份和其他工作草稿，不创建进程。拖入、岗位赋值作为一次编辑撤销。成员芯片继承统一HBtn外观，横向溢出右侧渐隐，新增/选择后滚入视野；顶栏主操作和悬浮/抽屉按钮补齐正常点击高度。

返工R标签继承目标色，虚线显示方向，仅在画布可见且未遮挡/最小化时以24Hz重绘；切终端、隐藏/移除、系统减少动态效果时停止并保留静态箭头，不模拟任务状态。30项原生回归、48项模型回归及1885项Swift文案覆盖通过，含缩放后的真实菜单选择/数字输入/独立撤销、成员身份与目标岗位/去重/跨频道拒绝、减少动态效果和隐藏/移除停止动效，以及原SSH恢复/焦点、Agent启动、模板和底栏不回归。六主题与抽屉截图在canvas-inline-captures/，已检查亮色、午夜暗色和控件尺寸。日志：canvas-inline-native-final.log、canvas-inline-model-final.log、canvas-inline-i18n.log。端点直接改接、更完整避障和实际运行调度仍继续实施。

## FR-23 原生 Local 对讲机生命周期

工作区现在托管实际BoardRPC/socket，为绑定的真实Local非Shell进程创建独立私有契约、helper与0600能力文件；实际Harbor CLI处理helper请求。短路径本次随机run避免Unix Socket路径超限，不覆盖/清理其他owner。契约和复制的初始化说明只有路径/协议规则，不包含令牌、启动环境或他人成员岗位正文。0.75秒观察发现进程/Session/绑定变化即撤销旧身份并清理其文件；磁盘故障也先撤销内存能力。关闭工作区停listener、清理本次run并释放board，保留采用的终端进程。

原生成员详情可查看版本1契约、复制初始化说明，实际hello回执只更新状态文字，不重建正在编辑的抽屉。明确显示“契约已确认，输入状态待验证”；helper准备好、可执行文件名匹配、hello均不标Agent就绪。Shell和SSH绑定不领取本机能力，准备通道不会发送PTY输入，也不调用模型。当前仍需手动向CLI提供初始化说明；安全自动带入、真实输入态适配和实际派发继续实施。

22项原生回归通过，含真实PTY+实际Harbor helper hello→原生状态更新、field editor身份保持、终端原文无注入、进程退出清理及关闭设计不杀原PTY；31项board/runtime/socket/engine回归通过，覆盖真实子进程task读取、权限/令牌边界、PID重用、重新绑定、断线撤权、落盘失败也拒绝旧能力和不清理其他run。i18n：1894条Swift/1090条C通过。日志：local-runtime-native-final.log、local-runtime-model.log、local-runtime-i18n.log。

Windows RDP联验资源已由用户提供；凭据不写入本文、代码或验证日志。FIDO2/USB串口硬件仍未提供，不能标记实物验收通过。

## FR-23 前台包装进程与真实子实例

Core增加最大64项的本地PTY前台进程组只读快照，返回真实可执行文件basename/PID/启动时间，不读取argv/env，不纳入其他/后台进程组；前台变更、不可用或超限返回空快照，不把截断内容当唯一候选。macOS使用libproc前台组枚举，Linux使用/proc元数据。原单进程API保留兼容。

原生协作入口与本地board选择唯一已识别CLI子进程身份，覆盖Node/Shell包装并另起Codex等独立二进制的情况；多个可识别CLI同时存在时不猜测。自定义程序仅准备实际前台组leader的通信且输入状态仍未验证。始终为Node且没有可识别子二进制的CLI、官方运行态适配与SSH身份观察仍待实施。

13项原生及34项模型回归通过；真实PTY包装→命名CLI子进程→成员化→board能力身份与子实例一致、双CLI歧义拒绝、原有hello/生命周期/启动不回归。Core session组通过，新增Shell+两个实际子进程、前台组边界、容量不足不返回部分身份及结束后失效。命名fixture仅验证OS元数据管线，不冒充官方模型请求。日志：wrapper-process-native-final.log、wrapper-process-model.log、wrapper-process-core-final.log。

FR-23配置弹窗生命周期修复：添加模型与校验失败回调改为弱引用modal，避免弹窗通过自身回调形成保留环。真实sheet新增候选→校验失败→取消→释放AppKit表面后的weak引用回归修前失败，修后通过；9项原生启动/配置回归通过，草稿仍在拒绝保存时保留，关闭时可释放。日志：profile-lifetime-before.log、profile-lifetime-after.log。

FR-07首次DPI漏传修复：`hb__rd_opts_copy`补齐desktop/device缩放因子，防止`hb_rd_new`深拷贝后首次握手退回100%，以及无显式DPI的后续resize遗失原设置。生产opts copy→FreeRDP设置的回归修前4条断言失败，修后35条检查通过；日志：display-copy-before.log、display-copy-after.log。此前只验证直接生产设置/动态队列的回归不足以证明参数穿过公开构造函数；实际Windows界面DPI仍需重新联验。

## FR-24 RDP/VNC 安全焦点恢复与批量连接

Core新增`hb_rd_opts.noninteractive`并完整深拷贝：RDP只接受匹配已存指纹，未知/变更证书直接失败、不发布CERT；无保存凭据或同一连接再次要求凭据时拒绝，不发布PROMPT或等待答复。原有受信服务器低色深→32-bit的有界新连接仍保持独立认证次数与同端点锁定。VNC无保存密码时直接结束挑战；普通手动连接保留原有认证/证书流程。

原生正常启动最终前台焦点桌面及顶部“全部连接”纳入同一门禁：有效已存密码、非每次询问，RDP另需有效SHA256证书指纹及用户名，SSH隧道链须独立通过原无确认门禁策略。启动前重新核对主机/隧道与凭据可用性，意外交互防御性拒绝；网络失败回待连接，认证/证书失败回待认证，显式重试才进入原流程。后台连接完成不抢键盘、不进入隐藏桌面的全屏；已进入全屏的无人值守连接若后续失败，先无激活收回再挂起并保留重试全屏偏好。异常恢复仍不自动连接远端，设计态/Agent/固定SFTP入口保持专门门禁。

19项原生恢复/SSH/重开回归通过（无跳过），其中用户提供的真实Windows主机验证保存凭据+证书恢复收到实际FRAME且前台Local仍为firstResponder，以及错误指纹回待认证且没有sheet；资源只进入隔离测试Vault并在结束后清理，不写项目/用户配置。Core真实RDP/TLS与VNC组通过，新增无指纹/匹配/错误指纹无挑战、VNC缺密码拒绝/保存密码成功、实际RDP credential callback拒绝追加挑战。最后补验4项本地挂起门禁通过。i18n为1894条Swift/1090条C通过。日志：unattended-desktop-core.log、unattended-desktop-core-final.log、unattended-desktop-native-final.log、unattended-desktop-gates-final.log、unattended-desktop-i18n.log。

本批Windows验证不等于RAIL、RemoteApp、FileContents、Helper、实际Windows应用DPI或跨屏/全屏几何的最终验收；这些仍列为未完成。

## FR-23 通过与返工连线双端改接

选中实际连线后显示固定屏幕尺寸的端点手柄，可在缩放/平移后拖动起点或终点；拖动保留旧图，松手命中工作才执行单次原子模型编辑及持久化。通过线自环/成环/重复边、失效原线与返工起点已有其他返工路线均拒绝且保留原图；返工自环合法。Esc或空白落点取消，Undo/Redo或外部图变更清理失效连线手柄，切换场景清拖动状态，不修改任何PTY。

16项原生与34项图/引擎/board/视口模型回归通过，覆盖真实AppKit鼠标事件在缩放后改通过起点/终点、返工起点/终点与自环、一次Undo、拖动期间不落图、成环/冲突回滚、Esc取消和失效手柄清理。i18n为1895条Swift/1090条C通过。日志：endpoint-reconnect-native-final.log、endpoint-reconnect-model.log、endpoint-reconnect-i18n.log。更完整避障与真实运行调度仍继续实施。

## FR-25 RDP 文件描述与分块读取基础

新增内部`rd_file_offer`：显式选择1…64个本地普通文件后持有只读FD快照；不追随末级链接、不读FIFO/目录、不在后续请求中重开路径。仅编码basename与明确64位大小的标准FileGroupDescriptorW，不编码本地路径/业务内容；支持Unicode与空格，拒绝Windows非法字符、设备保留名（含扩展名/空格和上标设备别名）、末尾空格/句点及ASCII大小写冲突。每文件至多1TiB，单次read至多1MiB，支持4GiB以上偏移、EOF与空文件；每次查询/读取前核对inode/device/size/mtime/ctime，读取后再次核对，源内容变化拒绝该请求。调用方须串行化并独立实施会话/只读/剪贴板方向门禁。

119条Core检查通过：实际标准编解码Unicode名称/精确大小、实际普通文件字节往返、空文件、1MiB边界、稀疏4GiB文件高位偏移、相同大小内容修改拒绝、路径被替换也不能重定向读取、设备/链接/FIFO/目录拒绝、部分失败FD清理和关闭释放。日志：rdp-file-offer-core-final.log。这是后续MS-RDPECLIP生产通道的长期基础，尚未接通RDP剪贴板回调/拖放UI或Windows粘贴，不作为端到端传输验收。

FR-07输入缓冲清理修复：远程桌面输入队列扩容失败、RDP发送时上下文已不可用两条放弃分支显式释放已转交的text缓冲，避免剪贴板输入在失败路径泄漏。原真实RFB输入队列/剪贴板与生产RDP剪贴板两组回归通过；日志：rd-input-cleanup-core.log。未宣称已做内存分配器故障注入验收。

## FR-25 RDP 生产文件剪贴板发送通道

共享Core新增按会话operation ID排队/取消文件offer与FILE_CLIPBOARD事件。真实生产cliprdr回调协商FileGroupDescriptorW/FileContents、Huge File与锁能力；按大小/范围请求提供已持有FD的数据，单次至多1MiB。四个peer锁保留旧剪贴板实例，文本/新文件选择不把旧锁映射到新内容；解除/取消/断线释放相应引用。未知锁、坏索引/flags/offset/超限直接返回失败；源变化在描述符及内容阶段均撤销实例并反馈失败。

只读/关闭发送方向先原子阻断请求，再按已签发ID上界撤销旧offer与锁，重新开启不复活旧句柄；排队后策略变化同样拒绝。进度合并每个ID的待处理事件，按实际提供的连续前缀计算，乱序末尾请求不冒充100%。全部字节提供只发SENT，明确没有远端文件写入确认；不自动键入粘贴或声称已落盘Desktop。新接口/事件记录在docs/api/session-file-drop.md。

五组Core文件基础/生产文件与文本剪贴板/免交互凭据/真实RFB管线通过；最终发送专项154条检查通过，包括真实2MiB+17字节分块往返、空文件、锁住旧offer后换新/文本、解除锁与取消、锁上限、无效初始offer保留旧选择、只读及排队后撤销、缺能力、源文件改变及描述符失败、进度合并/乱序不误报完成。日志：rdp-files-core-final.log、rdp-files-callbacks-final.log。该批尚未接原生拖入/胶囊和实际Windows Explorer粘贴，不作为完整FR-25验收；反向文件通道、桌面落盘、drive与Helper继续实施。

## FR-25 原生 RDP 拖入与真实 offer 回执

RDP画布接收严格外部file URLs，经实际RdSession排队文件offer；内嵌、独立窗口和全屏共用desktopView上的主题进度胶囊。区分准备、等待远端Ctrl+V、实际提供字节、已提供、取消中、取消及失败；准备超过15秒取消，取消期间迟到的ready/sent不覆盖状态，旧session/ID不能更新新任务。关闭完成回执只隐藏胶囊，保留可再次粘贴的剪贴板；摘除/关闭会话才清理对应offer。普通文件限制、能力缺失、源变化及门禁拒绝以原生文案反馈，不把提供字节称为已落盘Desktop。

文件拖入不改Mac剪贴板、不移动输入焦点；同一changeCount的旧文本不能因鼠标移动覆盖文件offer，新的本地复制（包括内容相同）或显式发送剪贴板可替换，远端文本回流不回弹。胶囊使用实际宽度测高的VWrappingLabel，300pt窄表面保留完整两行说明和取消按钮；六主题截图已检查亮色/午夜暗色。

16项本机桌面控件/SFTP/文件胶囊/恢复门禁回归，以及Windows真实帧、指纹拒绝和文件offer→取消三项联验已通过；UI状态/身份测试明确使用建模回执，真实offer与取消走实际Windows会话及生产Core。最新i18n为1908条Swift/1090条C。记录一次连续Windows重连时的连接建立失败（未进入文件发送），单独复测实际offer/取消通过；DEBUG rd状态增加无凭据的错误分类便于定位。日志：rdp-files-native-verified.log（含该次建立失败）、rdp-files-native-ui-final.log、rdp-files-windows-offer-final.log、rdp-files-native-i18n.log；截图rdp-files-captures/。此批仍未证明Explorer实际粘贴、远端落盘或反向文件传输。

FR-25空文件完成状态修复：FileGroupDescriptorW已明确携带0字节大小，Windows消费者可直接创建空文件而不再请求FileContents。现在成功发送描述符后计入空文件，不再使全空文件或混合批次永久停留在等待；只代表0字节/元数据已提供，不冒充远端文件创建回执。新增“不请求任何SIZE/RANGE”的生产回归修前失败，修后发送专项160条检查及原文本剪贴板组通过。日志：rdp-empty-file-before.log、rdp-empty-file-after.log。

FR-07绘制脏区修复：BeginPaint重置本帧脏区，EndPaint消费后将计数归零并清除union，不再使用负数哨兵。FreeRDP的下一次GDI失效会直接使用该计数作为数组下标，负值既不合法也不能代表已呈现。真实GDI失效函数→生产EndPaint→公开帧缓冲的回归修前9条断言失败，修后44条检查与原帧缓冲、Display Control、文件/文本剪贴板五组通过；覆盖连续不同局部帧、像素及damage精度、重复/空EndPaint和BeginPaint清理。日志：rdp-paint-before.log、rdp-paint-after.log、rdp-paint-final.log。Windows实际粘贴探针仍停在黑色桌面及初始化无回执，未因此宣称联验通过。

FR-25大文件描述符修复：内部快照序列化改用显式Huge File支持的FreeRDP接口；生产通道在对端未协商该能力时从2GiB（含）起拒绝，而不是只拦截超过4GiB。此前仅测试了高位offset读取，没有验证大文件描述符穿过实际生产回调，漏掉默认序列化器的2GiB限制。新增稀疏4GiB+17字节描述符精确往返、生产回调及2GiB上下界回归，修前两个测试组共4条断言失败，修后文件基础/生产发送/文本剪贴板通过。日志：rdp-huge-before.log、rdp-huge-after.log。

## FR-25 反向文件接收存储基础

内部rd_file_receive只接受1…64个精确长度的普通文件描述符，验证UTF-16/名称/属性/大小及Huge File能力；拒绝路径、目录、设备/重解析点、保留名和ASCII大小写重名。解析只产生内存元数据，不下载也不写盘。接收sink只写用户明确指定的本地绝对目标：持有父目录FD、0600独占临时文件、至多1MiB顺序写入，核对精确总字节/fsync后以排他link发布，不覆盖目标或链接；取消/失败清理未完成文件。父目录路径被改名/替换不重定向已开始的接收，目录fsync在发布后尽力执行。

161条存储专项检查及原文件offer/生产发送三组通过；覆盖Unicode/空文件、4GiB高位/2GiB能力边界、坏编码/长度/路径/属性、真实2MiB+17字节一致、0600、未完成不可见、取消/超长/短写清理、目标竞争保留及父路径替换。日志：rdp-receive-storage-final.log。该层尚未接收生产FileContents回调/Finder，不作为反向端到端传输通过。

Windows实际粘贴环境复核：1600×1000/200%与1024×768/100%均完成认证并收到黑帧，初始化没有回执；用户确认常用RDP客户端也同样黑屏/不可操作。因此实际Explorer文件哈希、默认桌面落盘、反向实际文件及RAIL/Helper验收仍阻塞，不自动重启、注销或修改Windows策略。

## FR-25 Core 反向按需文件剪贴板

生产cliprdr新增远端选择元数据事件与显式单文件接收/取消API。动态查找描述符format ID，只拿元数据；明确接收目标后才发FileContents，单次至多1MiB、实际短分块续取、15秒超时。完成事件只在精确字节/fsync/排他原子发布后给出本地路径。唯一stream ID拒绝迟到串包；空文件无需内容请求，并发第二任务明确busy，不影响首项。

描述符与文本请求串行，代次不匹配/无请求回包不应用；无ID的元数据响应超时后保留占位，必须先排掉旧回包或重连才开始新请求。协商锁时保留当前选择和正在接收的旧实例，收到新复制不把旧ID映射到新内容；无锁时更换复制明确终止旧任务。接收方向撤销增加epoch，立即重开也不复活旧选择/排队任务/迟到包；只读仍允许接收，断线/取消释放锁与未完成文件。API及JSON字段见docs/api/session-file-drop.md。

226条生产绑定/公开队列/回调专项通过，涵盖实际2MiB+17字节落盘一致、空文件、短分块、旧锁/新选择并存、busy、取消与旧stream、部分写入后方向反转/排队撤销、只读接收、错误/超限/空回包、坏索引、内容/元数据超时、无锁换复制和断线清理；另外10组Core相关回归、实际TLS/RDP回环及26项原生桌面/焦点/文件胶囊回归通过。日志：rdp-receiver-core-final.log、rdp-receiver-tls.log、rdp-receiver-native.log。专项对端是进程内协议fixture；未声称Windows实机或Finder端到端通过。原生Finder懒取/文件表面继续实施。

## FR-25 Mac 按需剪贴板与共享接收胶囊

活动桌面将远端文件元数据发布为原生public.file-url懒数据提供者，其他App实际取URL时才调用RdSession/Core接收，精确本地完成回执后才交付URL；不再把仅适用于真实拖放的NSFilePromiseReceiver用于普通粘贴。同步数据提供回调中继续服务AppKit真实事件/主队列，并主动drain原会话以覆盖主队列重入；网络/内容写入仍由Core worker完成，不在UI线程读取文件。元数据、session/选择/operation身份和每个消费者的一次性completion共同阻止过期写回；关闭/重连/方向撤销解除等待，只在仍拥有原changeCount时清理剪贴板。

缓存仅懒取时创建，0700根/内容目录、独立0600租约锁；payload放files子目录，合法的远端`.lease`文件不与内部元数据冲突。活跃租约不被跨进程清理；释放后保留一天供本地消费者复制，后续懒取回收超期无租约的UUID目录，进程中断残留同样处理。转发菜单提供显式选本地目录接收，复用同一个原生底部胶囊与主题进度；多文件串行、取消终止剩余批次且不自动重试，明确新复制或显式接收可重试。已原子发布的接收在取消竞态下允许以实际完成收尾，避免永久取消中；显式批次反馈真实失败数。

32项原生合并回归通过，随后11项最新文件专项通过，新增覆盖独立AppKit进程经真实pasteboard IPC取两个文件URL/精确内容、取类型不下载、等待期间主队列与实际键盘事件、焦点保留、取消/换主解除外部读取、显式排队/错session与迟到回执、六主题300pt错误胶囊、已发布完成与取消竞态、过期/活跃租约清理、`.lease`同名payload及全批取消/显式重试。i18n为1919条Swift/1090条C全部通过。日志：rdp-receiver-ui-final.log、rdp-receiver-ui-verified.log、rdp-receiver-ui-i18n.log。UI传输回执为明确注入的模型，协议/Core已另作真实生产回调测试；未冒称Windows→Finder实际端到端通过，Windows黑屏仍阻塞该验收。

## FR-24 标准 SSH 与 tmux 恢复提示

标准SSH的待连接门禁说明重连将创建新的Shell，前台恢复连接成功后补一次手动tmux attach提示；Local、Agent及保存原持久会话引用的门禁不显示该提示，实际持久连接也不显示新Shell提示。提示不声称已探测到远端tmux，不发送附着命令、不替用户确认，也不改变终端输出/网格或后台连接的焦点规则。

23项关闭重开/恢复/真实sshd安全自动恢复回归通过，覆盖标准SSH与Local待连接文本、前台成功后提示存在、真实VT没有注入tmux attach、后台连接焦点保留及持久引用/恢复门禁不回归。i18n为1921条Swift/1090条C通过。日志：restoration-tmux-native.log、restoration-tmux-i18n.log。


## FR-23 API 连接测试与模型候选导入

连接配置草稿与成员详情新增显式API模型列表测试，与启动共用最终环境合并和Vault凭据解析；OpenAI兼容、Anthropic、Gemini分别采用对应地址/headers/版本与模型ID语义。不读CLI登录文件、不启动Agent、不发对话；远端SSH成员明确要求远端适配，不能用本机替代。仅接受HTTPS或本机HTTP，拒绝地址内凭据/查询参数、控制字符headers、重定向及隐式HTTP认证重试；ephemeral session不使用cookies/缓存凭据，默认8秒、响应最多256KiB、候选最多128项且明确首分页限制。

认证/权限/额度/429与Retry-After/接口不支持/HTTP/网络/TLS/超时/取消/超限/坏格式分别反馈，不显示原始错误体。返回列表只验证metadata接口，不能据此声称推理或CLI OAuth可用；不支持列表也不能判定对话不可用。候选需手动加入未保存草稿，再由原Save原子持久化；配置变化拒绝迟到结果/旧导入，关闭取消、不保存、不建PTY、不影响已运行成员/调度冷却。

6项Foundation真实loopback HTTP测试和3项最新AppKit测试通过；此前合并9项Agent启动/生命周期回归通过。覆盖三厂商GET/headers/模型、最终凭据来源、Basic challenge仅一次请求、拒绝转发重定向、无Content-Length超限、取消/超时、候选截断、真实HTTP→未保存导入→Save、变化失效和待响应关闭释放。i18n为1949条Swift/1090条C通过。日志：agent-api-probe-model-final.log、agent-api-probe-native-final.log；付费模型推理、CLI登录状态、真实运行态429识别/派发与远端环境仍待实现/联验。

FR-24补充进程级验收：隔离签名App/Vault，真实最新Harbor窗口与Local PTY，五次启动及两次仅对自有进程的SIGKILL，共26检查通过。验证脏标记、异常启动无自动终端/认证sheet、显式恢复保留Tab/pane UUID/方向/比例和真实1100×760窗口尺寸、正常退出clean=true、正常重启无crash banner、忽略后后续启动不复活旧布局。日志：recovery-process/result.json、recovery-process/run.log；跨屏/全屏和完整主题矩阵仍保留最终验收。


## FR-23 世界坐标连线避障

通过/返工连线使用有界正交A*，以各工作边界组成网格、Manhattan距离与转弯代价选路。卡片和完整圆桌/规则区作为障碍，端点短引线只穿过自身表面；先保留12pt空隙，再按4pt/0pt尝试狭窄布局，返工保留目标底部通道/入口。合并冗余同向共线点，保留真正折返和端点锚定。节点重叠覆盖端口等不可满足几何保留可选关系线，不声称能完全避让。

绘制/命中/端点改接/适应/自动插入共用路径；按图与拖动排除身份缓存，缩放/平移/悬停及24Hz虚线动画不重新寻路。工作拖动只预览，对无关连线暂不把拖动节点作为障碍，防止候选线不断避让指针而无法插入；落点提交一次，撤销恢复原图和原路径。移除旧有按固定点下标绘制的方点，避免新折线拐点被误画成真实汇合。

5项路由模型与15项原生画布/行内编辑回归通过，另补圆桌入/出端点专项。覆盖错列障碍、逆向/垂直/狭缝、障碍并集/端口被覆盖、64工作上限、平移不变性、实际缩放鼠标拖动→路径预览但图不变→提交→Undo、绕行路径点击、改接及原自动插入。自动插入回归曾发现拖动节点会把候选线赶走，修正排除边界后全组通过。六主题截图已生成并检查亮色/午夜暗色；原真实SSH成员绑定、PTY/设计切换、恢复及焦点不回归。日志：canvas-routing-model.log、canvas-routing-native-final.log、canvas-routing-endpoints.log；截图canvas-routing-captures/。共享返工主干/真正汇合和完整交叉标记仍待实施。


## FR-23 同目标返工主干与可操作标签

返工按目标分组，共用一条实际绘制的底部主干和单一避障入口；短跨度使用内侧通道、长跨度使用外侧通道，目标颜色保持按稳定ID分配。来源分支与目标入口独立选择12/4/0pt避障空隙，单个狭窄来源不产生第二个入口。支路在首次到达主干处汇合，共享路径不因每个来源重复描边/虚线相位而闪叠；主干内部的真实接点用圆点，普通端部折弯不伪装成汇合。

来源保留R编号/UUID，可点击标签或真实路径单独选择、改接/删除；目标标签显示名称/返工数量，点击只定位目标工作。两类标签都有原生辅助功能按钮及随缩放计算的屏幕边界，过期来源/已经消失的目标分组不执行旧动作；适应画布纳入目标标签。交叉处继续用底色halo留白，不据几何交叉增添依赖。密集交叉及主干上方支路重叠的完整标记仍保留后续验收。

8项路由/分组模型与16项原生画布/行内编辑回归通过，随后标签过期动作专项通过。覆盖多个来源共享入口/精确端点/各自身份、源下方障碍绕行、真实主干接点而非端部弯角、自返工、坏引用、短/长通道顺序、输入顺序不变性、缩放下点击目标/R标签、单支删除与一次Undo、辅助功能选择及过期动作不生效；既有真实SSH/PTY、插入/改接和减弱动效保持通过。i18n为1951条Swift/1090条C。六主题截图已生成并检查亮色/午夜暗色，另有双来源共享主干截图。日志：canvas-returns-model.log、canvas-returns-native.log、canvas-returns-labels-final.log；截图canvas-returns-captures/。


## FR-23 未知本地 CLI 的明确工具确认

对已绑定的纯Node等未知可执行进程增加“手动指定当前工具”：显示真实basename/PID和所选CLI，确认提交重新核对成员/绑定/工具以及Session、PID、启动时间与可执行文件。只接受唯一未知非Shell候选；远端、普通Shell、多个候选和已识别CLI不走猜测确认。不读argv/env/OAuth，也不根据Node标题或终端文字推断工具。

声明只在当前工作区内存有效；发现原进程/Session/绑定/工具变更、前台消失或成员删除即撤销，工作区关闭清空；改回原配置不复活。单独的未知helper出现不替换原实例，已识别CLI子进程出现则按原唯一候选策略选真实子进程。撤销清理能力文件/契约，旧凭据不能hello；界面按钮按当前声明状态刷新，不重建正在编辑的字段。

真实Node通过原生确认→实际Harbor helper hello已验证，仍保持agentVerified=false、input=unknown、canReceive=false；原PTY/会话未重启，VT无注入内容。7项原生入口/运行通道回归通过；之后4项最新运行通道复测通过，3项声明模型覆盖绑定/工具、同PID新birth、新Session/可执行文件、Shell/SSH/歧义和已识别子进程边界。i18n为1958条Swift/1090条C。日志：manual-process-native.log、manual-process-native-final.log、manual-process-model.log。官方输入态适配、自动初始化与PTY派发仍继续实施。


FR-23按需邀请并发修复：claim按当前候选职责统计活动票据，不再用工作内全部票据扣减容量。原先两个检查者运行时，人工邀请的三名按需成员会被错误削减到一人，暂停成员恢复后也无法补齐。新增4检查/3按需的回归，覆盖日常两人检查保持、两位可用按需立即参与、第三位暂停恢复补入、不重复发票据及按需完成后检查仍按两人上限接续；修前5条断言失败，修后通过，并保留全局一人一票据。日志：review-invite-before.log、owner-actions-model.log。该修复验证共享引擎规则，不声称已有真实CLI自动派发。


FR-23旧协助意见失效修复：检查成员提交新结果时清空旧按需意见、撤销在途裁决票据，并移除对应旧人工邀请状态；按照新检查集合重新判断自动邀请/人工门禁。此前协助处理blocked时的两票“通过”会在后续形成pass/fail混合检查后直接放行，专项修前3条断言失败。修后旧协助不能通过新混合结论，需重新收齐裁决，旧在途票据拒绝；新增挂起票据与新ID专项，并保留原消息/dispatch历史。日志：review-context-before.log、review-context-after.log、review-context-final.log。该批验证实际生产共享引擎，不冒称真实CLI输入态已接入。


## FR-23 人工运行控制、审计与独立暂停

工作详情接入真实board阶段/轮次、人工门禁原因，提供人工通过、退回指定工作、邀请配置的按需成员与只读人工记录。操作必须填写有界原因，比较打开时工作配置与整个Run，稳定请求UUID重试返回原回执、不重放状态迁移；写盘失败或旧状态保留同一弹窗/原因。schema1增加可缺省ownerActions，最多2000条，记录工作/目标的历史ID与名称、轮次、原因及前后阶段；与引擎迁移同一次原子提交，删工作不删审计。原生记录查看最近50条，完整记录设备本地保留，不进入成员RPC/CLI权限。

成员详情增加暂停/恢复与实际可用性说明：离线、权限确认、未验证输入态、手动暂停及已记录429分别展示，包含最近时间、来源、剩余秒数及明确/估算依据。暂停原子保存并撤销预留票据，跨重启保留，进程观察不能误解除；恢复不清冷却或其他门禁、不自动claim/发输入，也不累计修复失败。定时状态更新不重建活动字段，人工操作与设计Undo分开，不生成成员投票/交付/hello，不启动或重启原PTY。

已完成模型中的人工通过/独立分支返工/邀请/旧状态与坏原因/原子写入失败重试/稳定ID/保留审计/暂停与冷却门禁验证，原生判定、原因校验、指定退回、只读记录、过期弹窗和邀请不伪造票据通过；既有画布/实际Node与helper/PTY回归保持。37项模型/board/协议/引擎回归及24项原生回归通过，随后10项最新人工控制/真实PTY运行通道复测通过；截图owner-actions-captures/owner-decision.png已检查。日志见owner-actions-model-final.log、owner-actions-native.log、owner-actions-native-final.log；i18n为2012条Swift/1090条C。实际CLI输入态、自动初始化与派发、真实429输出识别及远端通道仍未据此宣称完成。


Core测试夹具符号修复：test_sftp_channels/test_sftp_resume直接包含生产sftp.c，但漏掉后来新增hb_sftp_read的私有符号映射，导致全目标链接与正式archive重复定义。补齐两组夹具的同名映射，保持实际SFTP实现与公开API不变；两组测试重新编译、链接和执行通过。日志：sftp-fixture-symbols.log。


## FR-07 Core RAIL 连接、窗口生命周期与代次控制

后续区域修正：窗口快照增加rects_known/visibility_known，区分尚未收到区域与服务器明确清空区域，标题/几何更新不丢失该状态，避免原生呈现将空可见区域误判为全可见。657条Core RAIL检查通过，日志rail-regions-core.log。

## FR-07 macOS共享画面源与窗口裁剪基础

首帧等待修正：尚无framebuffer时不请求drawable，等待真实FRAME/RESIZE；上传/呈现背压改为主队列延迟重试，避免在同一次AppKit事务里立即循环申请drawable阻塞UI。新增无像素等待回归；27项像素/窗口/菜单/桌面兼容组合全过，日志rail-native-windows-verified-final.log。此前可见窗口测试暴露该循环，已采样定位并结束该测试进程；不将该次失败计为验收通过。

图像协商修正：RemoteApp显式关闭GFX/AVC并不加载rdpgfx，走当前已支持的传统GDI窗口画面；普通桌面仍保留GFX/H264。原因是现代GFX可能将应用放在独立window-mapped surface中，整桌画面并非应用内容，未导出surface前不能按整桌坐标虚报绘制成功。Core RAIL与真实TLS/RDP回归通过，日志rail-legacy-graphics.log、rail-legacy-graphics-final.log；现代窗口surface/AVC性能仍待实现。

增加RemoteAppWindowState完整快照校验与区域变换、RemoteAppFramebuffer每会话共享Metal纹理、RemoteAppCanvasView局部采样和绝对物理像素输入映射。上传采用最多两个在途staging buffer与GPU blit，和全部窗口绘制共用命令队列；不在GPU读取期间CPU覆盖纹理。尺寸变化换新纹理，旧提交保留原资源。多窗口不分别复制整桌，脏区合并后只上传一次；缩放采样限制在区域边缘像素中心，避免混入相邻窗口。未知/空可见区域不画，不映射指针。

该基础仅针对传统GDI路径；FreeRDP现代GFX窗口surface可能不在整桌framebuffer中，尚不能套用该图像源，原生窗口管理/启动入口后续接入。18项相关像素/画布/Metal回归中17过、1项显式屏幕性能采集跳过；最新新增窗口输入映射后5项RemoteApp专项全过。日志rail-shared-rendering-final.log、rail-canvas-rendering.log。不代表Windows RemoteApp像素或120Hz实测通过。

显式remote_app/program、arguments、directory参数深拷贝，普通桌面不加载RAIL；拒绝VNC、初始只读、控制字符、超限或无program的附带参数。初始化校验失败直接释放已复制选项，不走尚未初始化的worker/FD销毁。macOS加载已有静态rail插件并保留FreeRDP默认Handshake；仅在通道与ARC_COMPLETED均到达后发送一次ClientInformation/系统参数/Execute，实际ExecuteResult才报告启动，缺通道/ARC/回执15秒超时不自动重放。

窗口创建/更新按flags合并并发布完整拥有的JSON：标题/样式/owner/显示/几何/client区域/偏移/遮罩和可见区域；256窗口、每类256区域、有界UTF-16/坐标/尺寸，坏包不发布半状态。活动窗口/Z-order同样合并，活动变化不丢Z序。窗口代次跨ID复用和同一Core重试递增；更新事件合并不穿过delete/clear。显式激活、移动/缩放、关闭经原输入队列，worker按id+代次再次核对；旧窗口关闭请求不能落到新复用窗口，只读入队/发送双重门禁，关闭只开放SC_CLOSE。

全Core目标编译通过；638条RAIL生产设置/回调/worker检查通过，9组相关Core回归（含真实TLS/RDP）通过，34项现有原生菜单/焦点/文件/独立窗口兼容回归通过，i18n保持2012条Swift/1090条C。日志：rail-core-build-final.log、rail-core-verified.log、rail-negotiated-core.log、rail-native-compatibility.log。协议公开在docs/api/remote-app.md。

使用此前已确认的证书与用户提供的测试主机做真实RemoteApp协商，计划请求自退出测试进程，仅收到登录成功和基础协商（remote_app_mode=true、rail_support=1、window_support=2），没有ARC完成，因此没有发送启动请求；一次15秒desktop_not_ready，补诊断复测则在无窗口/执行回执前提前断开。未写注册表/策略、未发送初始化或粘贴命令，未启动测试进程。日志：rail-windows-probe.log、rail-windows-negotiation.log（不含凭据/窗口标题）。这不等于原生融合窗口或Windows端到端通过；图像到窗口映射、遮罩/图标/启动器/Dock、全套窗口行为与L1/L2/L3/Helper继续实施。


## FR-07 macOS原生RemoteApp窗口与显式启动入口

后续几何修正：新增client_offset_known，区分可选client-area offset尚未到达与显式(0,0)。前者按window origin变换visibility，后者保留真实client origin，避免非零窗口位置被错误二次偏移；标题等后续增量保留presence。Core RAIL回归及13项原生画面/窗口回归通过，日志rail-client-origin-core.log、rail-client-origin-native.log。

新增每会话RemoteAppWindows管理器：完整快照更新同一个无边框NSWindow，ID复用按递增代次换实例；删除/清空/不可用/退出/Tab销毁清理本地窗口与回调，旧菜单/旧窗口回调不能操作新实例。收到的几何不回发MOVE，用户移动/缩放/激活仅入队，不伪造服务端回执；关闭（含聚焦RemoteApp时的Harbor关闭菜单路由）等待实际删除。只读前释放已按键，焦点丢失释放，输入/文本剪贴板/文件拖入复用所属连接门禁。同步show/hide与兄弟窗口Z序，避免改变无关应用窗口级别或主动抢其键盘焦点。窗口列表捕获准确代次。

RDP视图/Tab右键增加融合入口，VNC隐藏；路径/别名、参数、工作目录独立校验，错误保留表单。显式连接并启动沿用证书/认证/隧道流程；进入/退出当前会重建连接。融合模式断线不会backoff自动重启应用，色深不能触发隐式重复启动；请求仅当前Tab内存，默认值保存与恢复不保存启动信息。状态分开说明协商、桌面就绪、启动回执与收到窗口信息。白名单错误提供复制提权PowerShell命令的引导，明确其整机策略影响，仅用户点击复制，不自动执行/SSH修改。退出融合回整桌，不批量关闭远端应用。

27项像素/窗口/菜单/桌面兼容组合通过；补充合法表单提交/默认值保存/退出路径后6项原生窗口专项全过。i18n2045条Swift/1090条C通过。日志rail-native-windows-verified-final.log、rail-launch-ui-final.log、rail-i18n-final.log。窗口事件为受控Core事件，像素为真实公共framebuffer注入；关闭菜单测试覆盖实际路由函数，不代替物理键盘/真实Windows联验。测试会话未获得系统key-window时的屏幕焦点断言未计为通过。

完整形状鼠标穿透、owner/modal窗口、localMoveSize/min-max、现代GFX窗口surface/AVC、多应用启动器与图标/Dock代理、自动L3降级及L1 SSH修复/L2 Helper仍未完成。Windows仍缺ARC/窗口回执，本批未重试或修改该主机，不将原生受控事件测试计为L1端到端/120Hz通过。


## FR-07 最小化、最大化与还原请求

Core窗口控制增加固定MINIMIZE/MAXIMIZE/RESTORE枚举，仅映射SC_MINIMIZE/SC_MAXIMIZE/SC_RESTORE，不暴露任意系统命令；延续enqueue/dispatch只读与实例代次复核。macOS原生miniaturize/zoom/deminiaturize与活动窗口视图菜单接入，依据当前style能力/状态启用并在点击时重新核验。只入队请求，不伪造窗口show/几何回执；最小化服务器常见的1×1尺寸不缩小本地恢复窗口，应用列表选择已最小化窗口会请求还原。旧菜单/旧窗口回调、只读及无对应style的对话框拒绝模式操作。

718条Core检查、25项像素/窗口/桌面控件组合通过，最终状态再核验后7项窗口专项通过；i18n2047条Swift/1090条C通过。日志rail-window-modes-core.log、rail-window-modes-native-final.log、rail-window-modes-native-checked.log、rail-window-modes-i18n.log。仍未实现ServerLocalMoveSize与ServerMinMaxInfo跟踪边界，也未完成真实Windows最小化/最大化/还原或Dock行为验收。


## FR-07 就绪失败的L3整桌降级

仅HB_RD_RAIL_UNAVAILABLE的channel_unavailable、desktop_not_ready、window_callbacks_unavailable、desktop_not_monitored选择L3分支：事件消费返回后延迟执行一次，复核同一个RdSession、连接代次、请求、Tab存活与无正在编辑表单，旧/关闭/新配置不会被迟到回调切换。撤销RemoteApp请求并按普通RDP流程重连，待Tab激活且连接就绪后请求独立整桌窗口；不重复执行应用，不绕过证书/认证。降级原因保留在连接日志、会话详情与已连接工具栏。白名单拒绝在前台自动打开复制引导，后台保留入口，仍不执行任何Windows策略修改。

启动拒绝、执行回执超时（结果未知）、认证/证书问题、通道中断及非法窗口订单不套用上述就绪降级策略。正在编辑时撤销自动切换，仍可手动退出；其它L3兼容分支继续实施。29项相关原生策略/像素/窗口/控件/转移组合通过，前台引导接线后10项降级/窗口专项通过，i18n2053条Swift/1090条C通过。日志rail-fallback-native.log、rail-fallback-final.log、rail-fallback-i18n.log。调度/代次取消为受控事件与可控队列回归，不替代Windows/xrdp实际降级、真实键盘或屏幕联验。

## FR-07 服务器窗口尺寸限制

接入ServerMinMaxInfo并写入完整窗口快照的可选minmax字段，包含最大化位置/尺寸与最小/最大跟踪尺寸。拒绝负尺寸和相互矛盾的非零上下限；0最大跟踪尺寸视为未指定，不误当成零大小。标题等后续增量保留限制，删除/ID复用后重新开始；未知窗口的迟到限制不创建窗口。macOS按物理像素/point比例应用原生minSize/maxSize，尺寸提案超出最新限制则回到服务端几何。Core发送前也检查当前边界，撤销入队后才失效的提案；最大化几何仅保存，仍等待远端show/geometry回执。

938条Core RAIL检查与15项原生窗口/像素回归通过，日志rail-minmax-core.log、rail-minmax-native.log。这些是受控协议回调与AppKit验证；ServerLocalMoveSize拖动状态机和真实Windows拖动/缩放仍待后续接入/联验。

## FR-07 ServerLocalMoveSize原生拖动与缩放

接入ServerLocalMoveSize开始/结束事件，绑定window ID、窗口代次与独立interaction编号；支持8个缩放边/角、鼠标移动、键盘移动和键盘缩放。移动锚点按窗口相对坐标、缩放按桌面绝对坐标处理；键盘首个方向选择边，正交方向增加角，Shift按10像素步进，Enter确认、Esc取消。0类型等无效开始包拒绝，结束包忽略仅对开始有效的type/位置。Window快照合并不再跨过拖动事件倒排几何。

macOS局部预览不修改最后的远端窗口快照，最新尺寸限制与signed16坐标约束所有提案；仅目标活动窗口的本地NSEvent monitor消费拖动/导航，无全局键盘监听或event tap。Cmd快捷键取消后继续走原生菜单；无关keyup仍透传，避免菜单启动按键卡住。窗口替换、只读、服务端取消/换活动窗口、隐藏/退出等撤销捕获；失去焦点或松鼠标后迟到的开始事件取消，不挪动后台窗口。记录AppKit实际取整后的程序设置几何，避免半点坐标/异步delegate回调回发MOVE；鼠标结束清本地按钮掩码，避免下一次移动重新按下左键或把光标跳到(0,0)。

新增hb_rd_rail_move_finish排队完成；worker复核实例/interaction/可写策略代次及最新尺寸边界，鼠标发送最终几何后补协议要求的left-up，键盘只发几何，同一完成不重放。只读开关即使在worker消费前又关闭也撤销旧操作。限制在结束包入队后变化时拒绝越界尺寸并结束相应跟踪，重新发布最后已知的peer快照回退预览，不伪造远端移动回执。纯移动保留现有尺寸，不因新resize边界强行放大窗口。

Core全部目标编译通过；1705条RAIL检查与真实TLS/RDP、display、paint、framebuffer共5组回归通过。61项原生拖动几何/事件处理/窗口/焦点/菜单/画面/降级兼容回归通过，i18n2053条Swift/1090条C通过。日志rail-local-move-all-core-build.log、rail-local-move-core-verified.log、rail-local-move-native-verified.log、rail-local-move-i18n.log。RAIL输出字段/先后次序由显式peer回调检查，pointer sender在该fixture中接至受控peer；它不等于真实Windows RAIL网络报文或物理鼠标/键盘端到端验收。Windows环境仍未提供可用窗口，本批未重连或修改其策略；跨屏/DPI/120Hz、现代surface、形状穿透、owner、图标/Dock/Helper等继续待验收/实现。

## FR-07 跟踪尺寸变化后仍允许移动及单轴缩放

修复原生普通几何提案将整组新尺寸限制套用到未改变维度的问题：例如窗口当前400×200，应用随后提高最小值至500×300，仍应允许只移动位置，或保持宽400而将高度放大至400；只有实际改变的轴需要满足新边界。Core结束/移动控制已按该规则复核，原生提案现与之保持一致，越界的实际尺寸变化仍拒绝并回退到peer几何，不隐式扩大另一轴。

回归修复前两个断言失败，修复后26项原生几何/窗口/画面回归通过，日志rail-track-axis-before.log、rail-track-axis-after.log。

## FR-07 owner实例身份基础

Core完整窗口快照新增owner_generation十进制字符串，精确保留uint64代次，避免JSON double在2^53以上丢精度。OWNER字段到达时绑定当前owner实例；先于owner创建的弹窗等待首次实例并更新快照。owner删除后保留已绑定旧代次，不因ID复用自动改挂新窗口，只有新的显式OWNER字段才重新绑定。macOS模型兼容缺字段的旧快照为未绑定，拒绝非法/溢出/非规范或numeric代次，并区分WS_DISABLED与WS_EX_NOACTIVATE。

1771条Core RAIL检查和22项原生模型/窗口/画面回归通过，日志rail-owner-generation-core.log、rail-owner-generation-native.log。该阶段提供身份元数据，原生owner关系、模态焦点/输入门禁和循环处理在后续阶段接入，不将其计为已完成的Windows弹窗联验。

## FR-07 原生owner弹窗、显示与输入关系

增加有界RemoteAppWindowRelations，按同会话ID/代次构建森林，先排除自环和循环链，再调用AppKit父子窗口API。未绑定owner的窗口暂作独立窗口；已知owner删除或换代后隐藏旧子树，不挂新实例，等待新的OWNER或detach字段。隐藏/最小化owner抑制子树，恢复只恢复子窗口本身仍声明显示的部分；不擅自制造show状态。关闭本地父窗口前先拆子关系，远端子窗口仍分别等待自己的删除回执；跨会话相同ID不关联。

明确区分ownership与模态：仅WS_DISABLED禁用该窗口输入/拖放/关闭与模式控制并释放已按键，取消在途本地拖动；焦点选择其可用活动子孙，再参考服务端Z序。modeless owner仍可独立聚焦。NOACTIVATE弹窗保留鼠标与active-app hover，不抢键盘焦点；不建立阻塞整个Harbor的AppKit modal loop。工作线程也按最新disabled/noactivate状态撤销入队旧控制，允许必要deactivation，重新启用不复活旧拖动。普通RDP键盘/指针仍是同一session输入，由远端OS决定焦点。

AppKit自动跟随owner移动的子窗口被恢复到各自peer/预览几何，避免回发假的子窗口MOVE。全树按owner先、子窗口后的几何与反向堆叠更新；父子拆挂期间抑制控制回声，取整后的几何记录继续生效。窗口列表/模式菜单按有效显示与可写状态启用，还原操作按原实例等待show回执，不将新窗口误当还原目标。

1842条RAIL检查与真实TLS/RDP、display、paint、framebuffer共5组Core回归通过，73项关系模型/原生窗口/输入/菜单/焦点/像素兼容回归通过，i18n2053条Swift/1090条C通过。日志rail-owner-core-verified.log、rail-owner-native-verified.log、rail-owner-i18n.log。测试使用真实AppKit父子关系与受控协议事件，不代替Windows模态窗口、真实键鼠、跨屏和120Hz联验；现代GFX、形状穿透、图标/Dock/Helper等仍继续实施。

## FR-07 本地移动能力声明修复

修复已实现LocalMoveSize消费端但握手仍声明flags=0的问题。Core新增remote_app_local_move显式选择，macOS融合连接启用；FreeRDP设置与ARC完成后的ClientInformation共用同一能力计算，仅声明ALLOWLOCALMOVESIZE=1。其他Core消费端默认仍为0，没有remote_app的孤立选项拒绝；不顺带声明未实现的Z序同步、resize margin、appbar等能力。启动顺序仍为ARC完成后发送ClientInformation、工作区与Execute，不提前执行应用。

1874条RAIL检查与TLS/RDP、display、paint、framebuffer共5组Core回归通过，37项原生窗口/关系/画面/拖动回归通过。日志rail-local-move-capability-core.log、rail-local-move-capability-native.log。验证覆盖能力开关深拷贝、设置/状态包一致、ARC前不发送及重复ARC不重发；未重新连接不可操作的Windows环境，不视为其黑屏问题已解决或真实拖动验收完成。

## FR-07 焦点释放不再跳转光标

修复焦点切换/模态禁用时releaseAll固定发送(0,0,0)，导致远端光标跳到桌面左上角的问题。RdSession保留最后排队坐标与低三位按钮，仅有待释放按钮才在原位置发送mask=0；hover/滚轮及重复释放不制造额外移动。鼠标拖动完成请求接受后保存结束坐标，键盘完成/拒绝请求不改变；排队接受不等于发送回执，因此仍保留待释放按钮，确保完成请求随后被撤销也可清键。peer取消清canvas状态不丢Session层的释放记录。

48项原生窗口/输入/焦点/画面/桌面控件回归通过，日志rail-pointer-release-native-final.log。新增5项回归在loopback worker实际退出后读取真实Core输入队列，覆盖全部常规按钮、滚轮、重复释放、peer取消、键盘完成、拒绝请求与鼠标完成坐标；不新增生产注入API，不代替Windows物理输入联验。

## FR-07 基础应用图标与原生窗口列表

Core接入WindowIcon/WindowCachedIcon，支持FreeRDP的8-bit调色板、RGB555、24-bit及32-bit图标，最大256×256；输入长度、mask/palette指针与尺寸先校验，单图失败不关闭桌面。补充非32-bit的AND遮罩，覆盖FreeRDP调色板路径可能忽略透明度的问题；32-bit保留真实alpha。缓存请求及本地边界为3组各12项，同时服从更小的协商值；0xff不入缓存，未知窗口仅缓存不造窗口，损坏替换使旧缓存失效。channel替换/断开清缓存，普通窗口删除保留缓存供后续显式引用，overlay数据可缓存但不当主图标展示。

WINDOW_ICON复制独立像素，以window ID/代次/大小类别合并待消费事件，不越过删除/清空。macOS复制为不可变CGImage，大小图分别保留，窗口列表与miniwindow优先大图，不给远端彩色图标套主题色。标题更新保留图标，删除/ID复用/跨Session/清空/迟到事件不串图；旧菜单仍按准确代次拒绝失效焦点操作。普通无图/符号菜单布局和点击生命周期保持回归。

2060条RAIL检查、TLS/RDP、display、paint、framebuffer共5组Core回归通过；92项原生窗口/拖动/关系/输入/像素/菜单组合回归通过；i18n2053条Swift/1090条C通过。日志rail-icons-core-verified.log、rail-icons-native.log、rail-icons-i18n.log。验证包含真实解码后的颜色/alpha/方向、缓存替换与独立事件内存、大小类合并和channel隔离，原生图像原色与清理。此阶段仍不包含1/4-bit、通知/覆盖图标、Dock代理包或多应用启动器，也不代替真实Windows高清图标/任务切换验收。

## FR-07 同一连接显式追加应用

新增hb_rd_rail_can_launch/hb_rd_rail_launch：首次启动回执后接受用户明确的program/arguments/directory请求，沿用4096/8192/4096字节与控制字符校验，三个字段独立复制。全连接只允许一个待确认请求；初始请求id=0，追加请求返回精确uint64本地ID并在APP_STARTED/EXEC_FAILED中携带。RAIL线路自身没有请求ID，因此串行发送，并要求追加回执的合法UTF-16程序名准确匹配原请求；缺失/不匹配的回执不冒认成功。仅追加Execute，不重发ClientInformation/工作区，不重连或关闭现有窗口。

worker按当前可写/ready及策略代次复核；只读开关（即使消费前恢复）、ARC重建、channel替换和backend新实例撤销未发请求。已知发送前拒绝释放占用并反馈独立错误；服务端白名单/文件/锁定拒绝保留真实结果码。追加请求15秒超时或写入失败保留未知结果及占用，既有窗口继续工作，不自动重试；相符的迟到回执仍使用同一请求ID并释放占用。重复tick/ARC不重复启动，不复用旧请求派发。

macOS融合面板及画面/视图菜单增加“打开应用…”；表单校验/队列拒绝保留草稿，取消不发送。RemoteAppLauncher绑定准确RdSession和连接代次，状态与初始启动分离；只读、未就绪、等待回执时禁用，关闭/退出/换连接撤销sheet和迟到回调。新增请求不改初始启动配置，不写主机默认/恢复列表，也不因单个应用拒绝/结果未知触发L3或关闭其它窗口。

2264条RAIL检查及真实VNC/RDP、VNC更新、display、paint、framebuffer共7组Core回归通过；86项原生启动器/窗口/像素/关系/拖动/焦点/菜单/桌面兼容回归通过；i18n2064条Swift/1090条C通过。日志rail-multiple-launches-core-verified.log、rail-multiple-launches-native-final.log、rail-multiple-launches-i18n-final.log。覆盖逐字参数/目录、深拷贝、串行门禁、回执匹配、拒绝与迟到回执、未知结果不重放、只读/ARC撤销及真实AppKit表单保留/取消/失效。Core启动输出是受控peer回调，未在仍不可操作的Windows上执行应用；不把它计为Windows多应用/跨屏/120Hz验收。应用目录、收藏/发布应用枚举、Dock冷启动代理及现代GFX等继续待实现。

## FR-25 Unicode文件名重名检查修复

修复文件剪贴板双向清单只用strcasecmp检查重复的问题；该函数按主机C locale处理UTF-8字节，可能同时接受Windows视作同名的非ASCII大小写名称。统一改用WinPR Unicode UTF-16大小写映射进行比较，转换/分配失败保守拒绝，不依赖本机区域设置，也不修改实际名称。回归使用不同本地源目录，避免Mac大小写不敏感文件系统掩盖问题；覆盖拉丁变音、希腊和西里尔字母，双向共6条断言在修前失败。

修后rd-file-offer 153条、rd-file-receive 179条检查通过，发送/接收生产回调和剪贴板共5组Core回归通过，日志rdp-unicode-names-before.log、rdp-unicode-names-after.log。此修复不改变目录支持或Windows端到端验收状态。

## FR-25 本地文件夹经RDP文件剪贴板发送

扩展原发送快照为文件/目录树，worker枚举选中根目录并输出父项在先、子项确定排序的FileGroupDescriptorW。相对Windows路径保留选中目录名称、层级及空目录，不暴露本机绝对路径；目录仅标记DIRECTORY，不冒充普通空文件数据。总计最多64项（含根、目录及文件）、16个路径层级、完整相对路径最多259个UTF-16单元，超限、Windows命名冲突、不可读项、符号链接与特殊文件拒绝整份新选择并保留此前选择。每层用固定目录fd加openat/O_NOFOLLOW打开子项，保留身份及时间快照；目录成员变化或父路径被替换后拒绝读取，不重开源路径或改读替代文件。

生产发送按展开后的全部子项计算总字节和Huge File能力，修正原先仅遍历拖入URL数量的循环；>=2GiB子文件也必须通过能力检查后才替换旧剪贴板。目录大小为0，成功描述符回执即可提供空目录/空文件，不等待冗余FileContents；目录range请求返回失败且不读取目录内容。文件数据沿用1MiB分块、64位offset、锁定旧offer、取消及只读/方向门禁。原生仅提交根URL，不在主线程递归；准备提示改为项目数，总进度采用Core子文件字节数，失败说明64项/16层和链接限制，继续区分远端Ctrl+V准备好、字节提供与实际落盘。

rd-file-offer 471条、rd-rdp-files 244条检查与接收/剪贴板/RAIL/framebuffer共7组Core回归通过；46项原生文件胶囊/接收/窗口/桌面控件回归及i18n2064条Swift/1090条C通过。日志rdp-folder-send-core-final.log、rdp-folder-send-native.log、rdp-folder-send-i18n.log。覆盖空目录、Unicode相对路径、目录变更/替换、链接与FIFO、64项/16层/259单元边界、子文件Huge能力、真实生产描述符/内容回调、锁定及取消；新增目录错误在六主题窄窗下验证可读。生产协议测试使用受控peer，未在仍不可操作的Windows上粘贴目录，不视为默认Desktop落盘或Windows↔Finder端到端通过。反向文件夹接收、Helper/drive及默认桌面落盘继续待实现。

## FR-25 反向目录解析与原子存储基础

新增显式目录树解析器，保留线路索引并验证64项/16层/259个UTF-16单元边界，要求完整、大小写一致的显式父目录；支持先子后父的描述符顺序，拒绝路径穿越、绝对路径、缺父/文件父项、Unicode重名、reparse/device与非零目录size。目录总字节累加实际子文件，解析不创建文件或请求内容。原平面解析器保留普通文件契约，生产接收在后续阶段选择接入。

新增目录sink：选中根目录在目标父fd下创建私有0700临时目录，子目录与文件通过相对fd和no-follow建立，普通文件沿用0600精确长度/fsync存储；空文件和空目录无需协议内容请求。全部完成后以Mac RENAME_EXCL/Linux RENAME_NOREPLACE整体发布，目标存在或中途出现即失败，不覆盖；取消/失败只按持有inode清理已创建节点及句柄，不跟随或删除意外替代项。新实现重用单文件存储，但不改变原普通文件网络行为。

rd-file-receive 372条检查及文件发送/接收生产回调、剪贴板共5组Core回归通过，日志rdp-tree-receive-foundation.log。验证乱序父子、根/子树选择、空目录/空文件、逐段写入、整体发布前目标缺席、完成权限、取消/超量写清理、晚到目标冲突、符号链接拒绝、跨根隔离与fd无泄漏。该阶段提供内部基础，不单独宣称反向目录网络/Finder路径或Windows端到端已完成。

## FR-25 反向目录生产接收与原生按需URL

生产接收器接入目录解析/sink。AVAILABLE仅发布选择根项，增加原始线路index与directory字段，目录size为子文件总和，避免把根数组下标误当协议索引。接收一个目录沿用单个operation ID、整份offer锁和累计进度；各子文件按自身原始index/offset分块请求，跨子文件也使用不重用的stream ID，上一子文件的迟到响应不能写入下一文件。目录/空文件在本地准备，只有完整临时树原子发布后才COMPLETE。取消、超时、非法内容、断线和接收方向撤销清理整树；已锁定旧offer可在远端新复制后继续完成，保留完整元数据到tree释放之后。

Mac按需剪贴板与显式选目录接收均支持目录根。原生解码并验证index唯一性/范围，兼容旧平面元数据缺字段时按数组位置/普通文件处理；目录总量允许跨越单文件1TiB上限，但仍服从64项总界限。仅在COMPLETE路径、累计大小和真实文件/目录类型吻合后提供URL，拒绝symlink或错误种类；文件夹URL指向已完整发布的单个目录，保留Unicode子项及空目录。队列仍按根串行，取消丢弃剩余根，旧Session/operation不能完成当前请求。

rd-file-receive 372条、rd-rdp-receive 427条检查与发送/剪贴板、真实TLS/RDP、RAIL共7组Core回归通过；50项原生文件胶囊/接收/窗口/桌面控件回归通过；Unicode测试夹具改为等价转义后11项接收专项和i18n2064条Swift/1090条C通过。日志rdp-tree-receive-core-final.log、rdp-tree-receive-native-final.log、rdp-tree-receive-native-fixtures-final.log、rdp-tree-receive-i18n-final.log。生产回调验证乱序索引、跨文件短读/迟到包、累计进度、旧锁跨选择、取消/超时/非法内容/方向撤销/断线、晚到目标冲突与空目录零内容请求。本机独立AppKit进程真实取得目录URL、Unicode文件内容和空目录，并验证错误种类不会发布URL；该原生测试使用受控完成回执，不能代替Windows→Finder实际粘贴。Windows桌面仍黑屏，未修改该环境或标记其端到端通过；默认Desktop、Helper/drive及其它PRD项继续实施。

### FR-07 本机收藏应用

首次连接和同连接追加启动共用收藏菜单。用户主动收藏时按主机 ID 的 SHA-256 分文件写入本机数据目录下的 `remote-app-favorites/`，每台主机最多 64 条。JSON 仅保存程序字段，参数和工作目录不会写入。取消启动不撤销已完成的收藏操作。选择收藏后清空旧参数和目录，仍需用户确认启动。读取失败时保留原文件。

AppKit 菜单回归覆盖主机隔离、选择、取消收藏、显式提交和损坏文件保护。远端应用枚举、Dock 代理与 Windows 实机启动仍待完成。

### FR-07 实机窗口呈现

在可显示窗口的 Mac 桌面使用已发布 Harbor.Paint、Harbor.Calculator、Harbor.Notepad 的中英文 Windows 测试账号。设置 `HARBOR_RDP_TEST_HOST`、`HARBOR_RDP_TEST_USER`、`HARBOR_RDP_TEST_PIN`（已确认的 SHA256 证书指纹），密码在终端交互输入。构建调试版后运行

```sh
HARBOR_RAIL_LIVE=1 HARBOR_RAIL_HOLD_SECONDS=60 python3 scripts/test-macos-controllers.py --build-dir .cache/prd-macos-audit --filter RemoteAppLiveTests
```

原生事件模式最终实测通过，共运行约 641 秒，其中 600 秒为输入、最小化及还原之后的持续观察。三个应用均完成原生激活与真实 Metal 呈现，键盘结果为 15，系统鼠标清除后的显示框与清零基准逐字节一致。系统鼠标事件仅在目标窗口位于点击处顶层时投递，AppKit 监视器及 RDP 转发均确认收到按下和松开。测试完成后退出连接，临时显示器唤醒保护随进程结束自动释放。屏幕为内建 Retina 120Hz，尚未验证 120fps、人工 Command-Tab 或小时级压力测试。

原生事件模式可同时设置 `HARBOR_RAIL_NATIVE_FOCUS=1` 和 `HARBOR_RAIL_INPUT=1`。此模式会完成 AppKit 启动，并在有时限的等待期间运行 `NSApplication.run()`，逐个激活三个应用后核对 `NSApp.keyWindow`、窗口键状态、远端活动窗口和 Metal 呈现。系统未授予事件投递权限时跳过，不主动请求授权。

原生模式通过 CoreGraphics 将键盘事件发送到测试进程。鼠标点击前临时移动光标，检查点击处实际顶层窗口编号是否为目标计算器，再通过系统事件通道发送按下和松开。局部事件监视器和 RDP 指针事件计数均需收到两条事件，同时验证远端显示框已清零。结束后恢复原光标位置。这验证系统事件注入及响应链，人工物理设备和 Command-Tab 操作仍需独立验收。

本轮连续连接对照共 8 次（6 次计算器 RemoteApp、2 次普通桌面）全部通过。RemoteApp 从开始连接到启动回执约 2.7–3.6 秒。此前两次启动前连接失败未在此组对照复现，原因仍未定位。

新发现的窗口图面问题分开修复。删除旧 GFX 图面时按窗口编号和图面编号共同核对，不能撤销同窗口的新绑定。Mac 保留同代窗口最后有效图像，直到替换或删除窗口。会话拥有键盘焦点时，远端活动窗口通过 `makeKeyAndOrderFront` 同步置前。键窗口或可见性变化触发重绘，呈现回调被跳过时仅在窗口可见期间最多追加 8 次重绘重试，新图面或可见性变化会重置次数。

原生事件模式的示例运行如下，主机环境变量同上

```sh
HARBOR_RAIL_LIVE=1 HARBOR_RAIL_INPUT=1 HARBOR_RAIL_REUSE=1 HARBOR_RAIL_NATIVE_FOCUS=1 HARBOR_RAIL_HOLD_SECONDS=600 python3 scripts/test-macos-controllers.py --build-dir .cache/prd-macos-audit --filter RemoteAppLiveTests
```

2026-12-12 实测输入及复用模式通过。键盘结果经回传图面识别为 15，鼠标清除后显示框像素与清零基准一致，画图最小化、还原及随后 300 秒每秒检查通过。测试屏幕核对为内建 Retina、系统上限 120Hz。此前两次尝试在启动前收到连接错误，后续重连成功，尚未定位原因，不能据本次观察判定启动可靠性问题已解决。动态帧率及更长时间压力测试仍待完成。

默认跳过。测试发起真实连接，可能断开同账号桌面。按标题匹配可见窗口、检查独立纹理和 Metal 呈现，最小化并还原一个匹配的画图窗口。断开连接时不关闭远端应用，建议使用独立测试账号。观察时长可设 0 至 3600 秒，每秒检查三个应用是否仍有已呈现的可见窗口。实测 60 秒通过；屏幕标称 120Hz，未测动态帧率。

设置 `HARBOR_RAIL_INPUT=1` 可额外验证计算器输入。测试选择代次最新的可见计算器，通过生产窗口的激活回调等待远端活动窗口确认，再调用画布的 AppKit 按键事件适配器输入 `7+8=`。Vision 从回传图面读取 `15`，鼠标事件经同一画布映射到远端清除键后，显示框像素必须与按键清零后的基准完全一致。输入测试限定到 214×316/317 像素的经典计算器布局，界面改变时拒绝点击。它会清除计算器现有计算，不适用于含有需要保留计算结果的账号。

默认输入模式显式调用生产窗口激活回调，覆盖远端激活、键鼠事件适配、网络输入和回传图面。下文的原生事件模式进一步验证系统前台激活及 AppKit 响应链。人工物理设备和 Command-Tab 操作仍待验收。测试不保存图面或密码。

设置 `HARBOR_RAIL_REUSE=1` 会首先请求计算器，随后复用已存在的可见画图和记事本窗口，仅对缺少的应用发起追加启动，减少重复运行时的窗口累积。一次示例运行如下，主机环境变量与上文相同

```sh
HARBOR_RAIL_LIVE=1 HARBOR_RAIL_INPUT=1 HARBOR_RAIL_REUSE=1 HARBOR_RAIL_HOLD_SECONDS=300 python3 scripts/test-macos-controllers.py --build-dir .cache/prd-macos-audit --filter RemoteAppLiveTests
```

### RemoteApp 窗口帧统计

同时启用 `HARBOR_RAIL_NATIVE_FOCUS=1` 和 `HARBOR_RAIL_BENCHMARK=1` 可在内建屏上采样经典计算器。对同一代独立窗口，测试检查采样期内的等式：

`收到的窗口帧 = Metal 提交次数 − 重复绘制次数 + 提交前合并次数 + 待绘制状态变化量`

2026-12-12 实机采样约 5 秒，收到 94 帧，提交 79 次，合并 15 次，无重复绘制，待绘制状态变化量为 0。2 次延迟上传可能与合并重叠，不单独相加。呈现回调异步到达，本轮计入 80 次成功呈现，不能逐次对应同一时间段内的提交。统计从 Core 队列出队后开始，不计入服务端及 Core 内部合帧。

前台独立窗口在上传完成、没有待处理重绘且距上次提交至少一个屏幕刷新周期时立即绘制。同一周期内的突发更新仍走 AppKit 合并。优化后计算器 5.01 秒采样记录到 93 次 GFX 更新、93 次出队和 93 次提交，重复绘制与合并均为 0。94 个异步呈现回调包含跨采样边界的影响。内建屏本地移动方块测得 119.46 fps。以上均不能证明远端连续动画达到 120 fps。
