# macOS 偶发页面切换卡顿专项评估

评估日期：2026-12-10。代码基线：`feaad00`。范围为顶部 Tab、Vault 侧栏分区、Workspace 分屏，以及同时运行的会话、同步、主题和通知回调。本次是代码审计及隔离热点测量，未修改产品实现。

## 结论

现有实现仍有多条会阻塞主线程的路径，足以解释为什么同一页面有时切换流畅、有时停顿。主要风险是隐藏会话的定时工作、查找时的全量扫描、数据通知触发的隐藏页面刷新，以及设置变更导致全体终端缓存失效。它们可能先占用主线程，使点击处理迟到，也可能在切换后的首帧前执行。

顶部 Tab 已经保留页面，标题测量和按钮也有缓存；不能再将当前问题笼统归因于“每次切 Tab 都创建终端”或“动画反复重启”。Vault 侧栏分区确实仍在每次选择时销毁重建，两条路径必须分开评估。上一轮 SFTP 修复只消除了行作用域变化触发的全应用文字刷新，未覆盖本文列出的其他路径。

尚未取得用户卡顿当时的主线程堆栈、GPU drawable 等待及输入至首帧记录，因此下列内容区分为：**代码可确认的开销路径、已测量的局部热点、仍需桌面采样的等待风险**。不能据此声称已确定某一次卡顿的唯一根因或已经消除实际掉帧。

## 切换链路

```text
鼠标 / 快捷键
  ├─ KeyboardFocusVisibility：输入方式变化时遍历整窗（包括隐藏页面）
  ├─ MainWindow.select
  │    ├─ 关闭浮层、保存焦点、更新 TabStrip
  │    ├─ 更新窗口透明属性
  │    ├─ TabSurfacePresentation.show
  │    │    ├─ 清理旧/新页动画
  │    │    ├─ 隐藏旧页、显示新页、必要时挂载
  │    │    └─ layoutSubtreeIfNeeded
  │    └─ 恢复焦点、清徽标、刷新 Tab 元数据
  └─ MainWindow.showSection → VaultTab.showSection
       └─ 先布局、销毁全部分区页引用、同步建页和读取数据、进入动画

共享同一主线程的其他工作
  ├─ Session.drain → 设置读取、状态/标题/日志/输出回调
  ├─ 隐藏终端的 AX 定时快照
  ├─ 可见终端首帧 → VT 锁、查找、CoreText、Metal nextDrawable
  ├─ SyncService 响应解析、合并、落库
  └─ Vault 通知 → NewTab / Picker / 日志 / 历史 / 设置刷新
```

## 主要发现

优先级是整改顺序建议，不代表已经测得各项在真实应用中的耗时占比。

| ID | 优先级 | 路径 | 证据与触发条件 |
| --- | --- | --- | --- |
| A1 | P1 | 隐藏终端仍周期生成 AX 文本 | 可确认；已测量文本快照。多会话持续输出时累积，且不要求 VoiceOver 正在使用 |
| A2 | P1 | 终端绘制时重新扫描全部查找历史 | 可确认；10,000 行扫描已超过一次 60 Hz 帧预算 |
| A3 | P1 | 隐藏 NewTab / WorkspacePicker 被任意 Vault 变更刷新 | 可确认；日志、历史、同步到达时间会改变卡顿出现时机 |
| A4 | P1 | 任意 settings 变更重刷全部窗口和终端 | 可确认；字体、主题相同仍失效缓存，后续切回需要重新布局文字 |
| A5 | P1 | 同步响应在主线程解析、合并和落库 | 可确认线程路径；真实批量数据耗时未测量 |
| A6 | P1 | Vault 分区同步销毁重建与全量读库 | 可确认；与对象/日志/历史规模有关，重复点击同分区也会执行 |
| A7 | P2 | 动画清理重复遍历图层树 | 已通过调用真实函数的结构探针确认重复遍历 |
| A8 | P2 | 会话事件无时间预算，逐事件同步读取设置 | 可确认；设置读取单次很小，单靠此项不足以断言是主因 |
| A9 | P2 | 键鼠焦点方式变化遍历整个窗口 | 可确认；只在方式变化时发生，符合“部分点击才慢”的条件 |
| A10 | 待采样 | Metal drawable 和 VT 锁等待 | 可确认调用位置；等待时长和实际命中率需要桌面跟踪 |

### A1：隐藏终端的无障碍工作未停止

定位：[TerminalView.swift](../../macos/Sources/Harbor/TerminalView.swift) `poke()`（426）、`viewDidHide()`（464）、`scheduleAccessibilityUpdate()`（1649）；[TerminalAccessibleScreen.swift](../../macos/Sources/Harbor/TerminalAccessibleScreen.swift) 初始化（21）。

`poke()` 先调度 AX 更新，再检查 `displayVisible`。调度只判断 `window != nil`，而保留挂载的隐藏 Tab 仍有 window。每 0.2 秒的回调重新生成整个可见网格文本；回调内部也不检查隐藏或遮挡状态。`viewDidHide()` 停止显示时钟，但没有取消 AX timer。

快照实现持有 VT 锁，逐 cell 读取、处理 Unicode、创建字符串和字形范围。与用于绘制的批量复制路径不同，它把字符串工作留在锁内。隐藏会话有输出时，每个会话可以约 5 次/秒独立执行；定时器相邻到期会使主线程工作集中。

**建议：**可见性生命周期管理 AX 发布；隐藏后取消待执行通知，按需查询 AX 时仍返回正确内容。将原生 cell 快照和 Swift 文本构造分离、缩短持锁区，并按 VT generation/视口缓存。不能以关闭无障碍功能代替优化。

### A2：查找扫描处于首帧和每次输出绘制路径

定位：[TerminalView.swift](../../macos/Sources/Harbor/TerminalView.swift) `snapshot()`（539）、`findRunLocked()`（604）；[vt.c](../../core/src/vt.c) `hb_vt_search()`（2255）。

查找开启、查询非空、VT generation 变化时，`snapshot()` 在锁内调用全文查找。Core 扫描整个 scrollback 和屏幕，不只扫描可见行。切走后仍保留查找状态；隐藏期间发生输出，切回后的绘制会重扫。持续输出时也可能反复重扫。

隔离测量的 10,000 行 × 160 列、无命中查询中位数约 17.94 ms，已超过 60 Hz 的 16.67 ms，更超过 120 Hz 的 8.33 ms；这尚未包含本帧字形布局、GPU 提交等工作。

**建议：**让绘制消费已发布的查找结果；对查找用独立版本号、取消/合流、增量索引或可分批处理的快照。仅把当前长锁扫描搬到后台仍可能让 UI 获取 VT 锁时等待，需要同时解决锁持有时间。

### A3：数据变更放大为隐藏页面全量刷新

定位：[NewTab.swift](../../macos/Sources/Harbor/NewTab.swift) 观察者（87）、`reload()`（93）；[WorkspacePicker.swift](../../macos/Sources/Harbor/WorkspacePicker.swift) 观察者（130）；[ConnectionLog.swift](../../macos/Sources/HarborKit/ConnectionLog.swift) `latestByHost()`（43）；[LogsPage.swift](../../macos/Sources/Harbor/LogsPage.swift) 观察者（133）；[SnippetsPage.swift](../../macos/Sources/Harbor/SnippetsPage.swift) 观察者（71）。

NewTab 和分屏选择页订阅所有 `.hbVaultChanged`，没有类型过滤、合流或隐藏检查。NewTab 每次重新读取主机、遍历全部连接日志、排序，并删除重建所有主机卡片；显示“最近连接”并未限制条数。一个隐藏的新建页也会响应不相关的历史/日志事件。WorkspacePicker 有按 ID 复用按钮，仍会每次读主机和重算全部目标。

日志页和历史页有类型过滤，但当前分区在 Vault Tab 隐藏时仍存活，通知也继续触发查询/重建。`SessionsPage` 的 0.25 秒 timer 只检查 window 是否存在；其数据相同则提前返回，通常比上述全量刷新轻，仍属于生命周期未统一的例子。

**建议：**按数据类型/版本失效，合并同轮事件；隐藏页只标记待刷新；返回时消费一次最新快照。主机列表和最近连接共享模型缓存，对大量结果采用可复用列表。隐藏期间仍应更新必要的连接状态、告警、同步模型，延迟的是视图重建。

### A4：设置通知导致所有终端失去热缓存

定位：[AppDelegate.swift](../../macos/Sources/Harbor/AppDelegate.swift) settings 观察者（124）、`applyTheme()`（150）；[MainWindow.swift](../../macos/Sources/Harbor/MainWindow.swift) `applySettings()`（852）；[TerminalView.swift](../../macos/Sources/Harbor/TerminalView.swift) 属性观察（45）、`rebuildFont()`（329）。

任何 settings 对象变更都执行主题重应用、遍历所有窗口 `markDirty`、对全部终端赋字体/字号/行高/主题。三个字体相关 setter 无相等值短路，每个都会重建字体并清除行布局缓存；主题 setter 也无相等值短路，并广播主题事件。新建某些会话及跨窗口转移也会调用 `applySettings()`。

因此一次无关设置或同步后的 settings 更新，能让六个终端全部失去字体布局缓存；用户随后切回时才感知重建成本。此项不意味着普通 `select()` 每次都会调用 `applySettings()`。

**建议：**取得一次设置快照，按字段差异应用；终端字体/主题 setter 幂等；只失效受影响的资源。窗口透明属性与背景 resolver 的重复赋值也可进一步收敛，但优先级低于全体字体缓存失效。

### A5：网络异步不等于响应处理异步

定位：[SyncService.swift](../../macos/Sources/Harbor/SyncService.swift) `http()`（232、253）、`pullStep()`（953）、`pushRound()`（977）；[sync.c](../../core/src/sync.c) `hb_sync_apply_pull()`（1598）。

URLSession 完成后先进入主队列，才做字符串和 JSON 解析、调用业务回调。Pull 回调直接调用 Core，逐对象解析、解密、合并并写库；Push 构建也在该控制流上。同一批写入的 Vault 通知又会进入主队列，触发 A3/A4。

登录派生密钥的 Argon2 已经使用后台 worker，不能把它误报为当前主线程热点；真正待调整的是同步批处理和刷新扇出。

**建议：**明确 Vault/sync 的串行执行归属，把数据批处理和 UI 发布分开。不能简单将共享 vault 指针丢进任意全局队列；先保证事务、回调和状态机顺序，再让 UI 只接收版本化、合并后的变更。

### A6：侧栏每次切分区都走冷构建

定位：[VaultTab.swift](../../macos/Sources/Harbor/VaultTab.swift) `showSection()`（86）；[HostsPage.swift](../../macos/Sources/Harbor/HostsPage.swift) `reload()`（1081）、`refilter()`（1152）；[LogsPage.swift](../../macos/Sources/Harbor/LogsPage.swift) `reload()`（146）。

`changing` 只控制动画，不阻止同页重建。旧页面先全部 remove/nil，再同步初始化目标页。主机页全量读对象、过滤排序，同时 reload 表格和卡片；密钥页还遍历主机计算引用数；日志页无分页地读全部日志；历史页读历史后重建内容。大数据规模或刚发生同步时，建页成本会明显增加。

**建议：**同分区选择短路；有界保留页面/查询状态，共享数据快照，较大集合异步过滤/分页；隐藏页面结合 A3 的失效机制，避免“缓存了视图却把后台工作也全留住”。

### A7：动画清理同时递归两棵对应的树

定位：[ViewEntrance.swift](../../macos/Sources/Harbor/ViewEntrance.swift) `cancel(in:)`（40）；[TabSurfacePresentation.swift](../../macos/Sources/Harbor/TabSurfacePresentation.swift) `show()`（5）；[Workspace.swift](../../macos/Sources/Harbor/Workspace.swift) `viewDidHide()`（167）。

`cancel(in:)` 先递归整个 layer.sublayers，再对子 NSView 调用自身，子视图的 backing layer 会再次遍历。深度为 d 的单链是 d(d+1)/2 次 layer 遍历；普通树的总工作与每个节点的祖先深度之和相关，不应将所有真实页面都称作 O(n²)。每次访问还尝试清除所有 managed keys。顶部切换会清旧页、新页；Workspace 隐藏回调也会清 pane 动画。

调用真实 `ViewEntrance.cancel` 的合成对应视图/图层链探针得到：4 层→10 次，8 层→36 次，16 层→136 次。探针用可计数图层替代桌面 backing layer，不是实窗耗时。

**建议：**按登记的 owner/layer 精确取消，或每次只遍历图层一次并单独处理快照/owner 清理；退出动画完成后清理登记项。保留减少动态效果和窗口关闭的语义。

### A8：主队列会话 drain 缺少公平调度边界

定位：[Session.swift](../../macos/Sources/Harbor/Session.swift) `attachFd()`（89）、`drain()`（128）；[Vault.swift](../../macos/Sources/Harbor/Vault.swift) `settingsBool()`（173）；[session.c](../../core/src/session.c) OUTPUT 合并（167）、消费（687）。

主队列 read source 一直消费到队列空，没有条数或时间预算。每个未退出事件都先读取 `osc52` 设置，即使事件根本不是剪贴板。设置读取是 SQLite prepare/step/finalize 和 JSON 对象解析，不是内存缓存；它不是 Keychain 调用，也不做 Argon2。

Core 已合并未消费 OUTPUT，不能描述为每个网络包必定堆积一个 UI 事件。但消费会清除 out_pending，持续生产仍可继续入队；标题等事件也会触发其他 UI 工作。

隔离 warm-cache 测量 1,000 次设置读取约 8.26 ms，即单次约 8.3 µs。正常低事件率下这项本身较小，主要风险是无时间预算和其他重回调叠加。数据库采用 FULLMUTEX / 5 秒 busy timeout，但本次没有复现锁竞争，不能将 5 秒配置当作已发生的停顿。

**建议：**事件类型前置过滤、版本化设置快照、每轮有界 drain 并显式重新调度；合并可合并的元数据事件。认证、结束、文件传输结果和通知不能丢弃或错误重排。

### A9：键鼠输入方式切换有全窗扫描

定位：[KeyboardFocusVisibility.swift](../../macos/Sources/Harbor/KeyboardFocusVisibility.swift) `observe()`（27）。

键盘焦点可见性由 true 变 false（或反向）时，递归所有子视图，更新 focus-ring mask、控件样式并标记重绘，包括保留的隐藏 Tab。此逻辑在鼠标事件实际执行页面选择前运行。持续用鼠标切换通常不命中；先 Tab/方向键导航，再点击 Tab 时会命中。

**建议：**只刷新受焦点方式影响的可见控件，或维护焦点装饰登记表；新增页面显示时再应用当前方式。

### A10：GPU / 锁等待仍需采样排除

定位：[TerminalMetalRenderer.swift](../../macos/Sources/Harbor/TerminalMetalRenderer.swift) `draw()` / `submit()`（166–186）；[TerminalView.swift](../../macos/Sources/Harbor/TerminalView.swift) `drawMetal()`（498）、焦点上报（235）；[vt.c](../../core/src/vt.c) `hb_vt_feed()`（1483）、`hb_vt_focus()`（2131）。

显示时钟在主 runloop 回调。提交前的 semaphore 是立即返回型，不会在该处等待；但 `nextDrawable()` 仍在主线程，GPU 命令完成后归还 semaphore 不等于 drawable 已被显示系统释放。另有焦点上报、绘制快照获取 VT 锁，可能与 feed 或查找争用。

目前缺少这两段的 wait 时长，无法确认是实际主因。`command.waitUntilCompleted()` 出现在离屏 image 测试/采集路径，不是正常 Tab 切换绘制，不能据此误报正常路径每帧阻塞等待 GPU。

## 已有保护与验证缺口

- `TabStrip` 缓存标题测量、复用 cell、相同目标 frame 不重启动画。现有 `TabSwitchingTests` 覆盖六 Tab 重复切换、按钮复用和无同步强制绘制。
- `TabSurfacePresentation` 保留终端挂载，不截图交叉淡入，也不直接 `displayIfNeeded`；隐藏终端停止显示时钟。远程桌面 damage 已合流到绘制阶段，SFTP 排序/过滤已有异步版本号保护。
- 这些测试没有覆盖真实 SSH 连续输出、隐藏 AX timer、同步批量写库、settings 广播、长历史查找、显示系统 drawable 等待与同轮事件碰撞。结构测试通过不能等同于实际切换帧预算通过。
- `MainWindow.maxRunloopStall` 使用 50 ms 默认模式 Timer、`Date` 和单个最大值；事件跟踪模式/休眠/调度延迟会影响它，也没有阶段、P95/P99 或首次呈现关联。当前不足以定位偶发问题。

## 隔离测量

M5 arm64；系统报告 macOS Version 27.0 (Build 26A428)。Swift 热点使用 `swiftc -O` 编译当前 `TerminalAccessibleScreen.swift` 并链接已有 Release Core，3 次预热。AX 每项 30 次，查找/设置每项 10 次。使用合成数据和临时 Vault；没有读取真实主机、会话内容或账号数据，也没有启动/重启 Harbor。

| 热点 | P50 ms | P95 ms | 最大 ms |
| --- | ---: | ---: | ---: |
| AX，24×80 ASCII | 0.405 | 0.531 | 0.560 |
| AX，24×80 中英/emoji | 0.484 | 0.711 | 0.912 |
| AX，50×160 ASCII | 1.707 | 1.889 | 1.945 |
| AX，50×160 中英/emoji | 3.019 | 3.108 | 3.156 |
| AX，80×240 ASCII | 4.047 | 4.326 | 4.556 |
| AX，80×240 中英/emoji | 9.400 | 14.168 | 16.110 |
| 查找，1,000 行 × 160 列，无命中 | 1.847 | 2.054 | 2.054 |
| 查找，10,000 行 × 160 列，无命中 | 17.945 | 19.363 | 19.363 |
| 连续 1,000 次设置读取 | 8.255 | 9.381 | 9.381 |

原始本机结果：`.cache/performance-macos/page-switch-audit/metrics.json`；动画遍历结构探针：同目录 `cancel-probe.log`。临时测试已删除，验证数据不提交。数字是合成数据下的局部同步函数耗时，不是整窗延迟或 GPU 帧率；本次也没有真实并发输出锁竞争。小样本 P95 仅描述这次测量，不能作为稳定产品指标。

## 建议落地顺序与验收

1. **建立分阶段观测**：记录输入时间、select 开始/结束、动画清理、布局、首帧快照、查找、nextDrawable、实际 presented，以及同期 session drain、AX、sync apply、页面 reload。用单调时钟和切换序号；只记类型、计数、版本、耗时，不记终端文本/凭据。区分“点击排队”“切换函数慢”“首帧迟到”。
2. **先处理跨页面的额外工作**：A1 隐藏 AX、A3 通知过滤/合流、A4 幂等设置；同时修 A7 清理重复遍历。保留连接与监控语义，优先控制隐藏状态下的 UI 成本。
3. **拆出长任务**：A2 查找及 A5 同步处理，建立快照/版本和执行归属；A8 加事件预算，防止新的后台实现转化成锁等待或过时结果。
4. **重整分区生命周期**：A6 页面复用、数据分页/快照，补 A9 可见控件的局部刷新。
5. **实机矩阵**：2/6/12 Tab × 1/2 窗口；空闲/多 SSH 持续输出；查找关闭/开启且 1k/10k 历史；同步空闲/批量到达；隐藏 NewTab、日志、历史、SFTP；键鼠交替；侧栏同页重复点击/跨页切换；窗口 resize、切屏、睡眠恢复；60/120 Hz。分别采集冷首次与热返回，不能用均值掩盖尾延迟。

建议以热切换 P95/P99、超过 50/100 ms 次数、首帧延迟和动画期间实际呈现间隔验收。60 Hz 每帧约 16.67 ms、120 Hz 约 8.33 ms 是预算参照，不是本轮已达到的指标。当前工具环境的 AppKit 应用注册失败，整窗与真实触控板场景仍需在桌面会话采样；不将该限制包装成已通过。

## 后续落实

上述代码路径已进行了针对性整改，变更、回归和热点对比见 [专项优化落实记录](macos-page-switch-optimizations.md)。原评估与这里的历史测量保留为基线；整窗尾延迟和 GPU 等待仍按真实桌面采样验收。
