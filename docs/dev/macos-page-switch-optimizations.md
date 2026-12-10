# macOS 页面切换专项优化落实

2026-12-10，基于 [专项评估](macos-page-switch-audit.md) 的代码路径进行整改。此记录描述已实现的变化；整窗尾延迟和 GPU 实际呈现仍需桌面采样。

| 报告项 | 本轮实现 |
| --- | --- |
| A1 无障碍 | 隐藏/遮挡终端不再安排定时 AX 发布；已有回调也复查可见性。按需 AX 查询仍返回实时内容。按源、generation、行数、偏移缓存投影；批量复制 cell 后释放 VT 锁再生成 Unicode 与 UTF-16 范围，避免反复计算整行 UTF-16 长度 |
| A2 查找 | 新增 Core 不可变码点快照 API。超过 256 行的查询在合流 worker 扫描，绘制只读已发布结果；输出刷新按 80 ms 合并。短查询保留同步结果。丢弃过时查询/来源，过滤已淘汰绝对行；后台扫描不持有 live VT 指针 |
| A3 页面刷新 | NewTab、WorkspacePicker 按相关类型过滤通知；主机、凭据、Known Hosts、日志、片段/历史页合并失效，隐藏/分离期间仅留一个 dirty 标记；可见时按 16 ms 发布合并结果。隐藏 Sessions 页不再轮询重建 |
| A4 设置 | 字体、字号、行高、主题、光标形状的相同值不再清缓存/重绘；每窗口读取一个 settings 对象；有效皮肤未变化时跳过全局主题重应用 |
| A5 同步 | URL 响应解码和 pull JSON 树准备在 worker；对象落库维持原串行归属，每轮至多 8 个对象或约 2 ms，轮间让出 UI。整批完成才推进服务器游标；过期账号/轮次回调失效。远端合并按主键读取本地对象；push 只取 dirty 行 |
| A6 分区 | 重选当前分区不重建；保留最多 3 个分离的浏览页，加当前页。主机、凭据、片段、Known Hosts、日志参与缓存，返回时消费合并失效；Vault wipe 清缓存。账号、共享、转发及会话等动态页面仍按原生命周期构建 |
| A7 动画 | 同次取消用 visited 集合去重 backing layer、子图层和 mask，避免视图树/图层树重复遍历；快照和 owner 清理保留 |
| A8 会话事件 | 每轮 64 条或约 2 ms 后显式延迟续排，保留事件顺序；源停止时取消旧续排；只对真实剪贴板事件查询当前 OSC52 许可 |
| A9 焦点装饰 | 键鼠方式变化跳过隐藏分支；控件重新显示时恢复当前装饰 |
| A10 定位 | 增加 Instruments signpost，记录切换、布局、清动画、AX、查找捕获/扫描、事件 drain、同步批次、VT 锁获取、焦点报告、nextDrawable 与终端实际 presented 事件 |

同步 pull job 的所有权与游标语义见 [Core job API](../api/sync-core-jobs.md)；查找快照语义见 [terminal search API](../api/terminal-search.md)。没有将共享 Vault 指针直接交给任意后台队列。

## 针对性验证

- 42 项 Swift 回归通过，包括同值设置缓存保留、500 次页面失效合并、隐藏/取消生命周期、深层图层只遍历一次、查询 supersession/源释放、Unicode/隐藏文字/AX 缓存源切换，以及真实 PTY 的 500 条有序标题事件和主队列公平性。
- Core 的 vt、vt-links、vault、session、sync、backup、i18n-coverage 七组通过。VT 为 22,222 项检查，sync 为 1,232 项，Vault 为 377 项；包含未完成 pull 不推进游标、取消后幂等重放、完成 job 不重复应用、设备本地设置保留等。
- arm64 与 x86_64 的 Debug/Release Core 均构建。窗口缓存/原生焦点/真实 Tab 动画等 hosted 用例仍未取得验收：隔离测试宿主在第一项窗口测试启动时 SIGABRT 中止；此前同环境堆栈位于 `NSApplication` 的桌面注册。该组不计入上述 42 项通过。
- 临时探针与验证数据保存在 `.cache/performance-macos/page-switch-audit/`，不提交仓库；没有重启用户 Harbor 或操作真实 Vault。

## 热点对比

同一 M5 arm64、`swiftc -O`、当前 Release Core、合成数据，3 次预热。AX 30 样本，完整查找 10 样本，独立快照捕获 30 样本。最终空闲构建环境结果：`final-optimized-quiet.json`。

| 局部函数 | 评估时 P50 | 优化后 P50 / P95 |
| --- | ---: | ---: |
| AX 50×160，中英/emoji | 3.019 ms | 0.488 / 0.544 ms |
| AX 80×240，中英/emoji | 9.400 ms | 1.095 / 1.105 ms |
| 同步完整查找，10k 行×160 列，无命中 | 17.945 ms | 3.343 / 3.381 ms |
| 新查找快照捕获，10k 行×160 列 | — | 1.390 / 1.434 ms |

macOS 长查询的完整扫描已离开主线程；主线程捕获仍是一次与历史规模相关的复制，表中数值不是硬实时上界。首次在并行编译期间测量的捕获 P95 为 12.848 ms，原始结果保留在 `final-optimized-metrics.json`；停止编译后独立重测用于区分竞争影响。不能用小样本局部耗时推导整窗 FPS 或承诺已消除所有偶发尖峰。

## 采样与剩余边界

在 Instruments 中加入 Points of Interest / os_signpost 与 Time Profiler，过滤 subsystem `dev.harbor.Harbor`、category `PageSwitch`。重点事件/区间：

- `SwitchRequested`、`TabSwitch`、`VaultSectionSwitch`、`SwitchLayout`、`AnimationCleanup`。
- `AXProjection`、`SearchCapture`、`SearchScan`、`SessionDrain`、`PageReload`、`SyncPullSlice`。
- `VTLockWait`、`FocusReport`、`NextDrawable`、`TerminalPresented`。

切换序号关联新提交终端 drawable 的实际呈现时间；静态缓存表面的重新显示未必产生新 drawable，因此还需结合 Core Animation/屏幕呈现采集，不能将此事件当作所有页面的首帧。`currentEventAge_ms` 是当前 AppKit 事件的年龄，程序化切换可能带旧事件；不直接当作所有切换的输入延迟。未连接采样时 signpost 路径提前返回，仅保留低成本的禁用检查和序号。日志只包含阶段名、数字序号和时间，不记录终端文本、主机名称或账号信息。

仍需单独评估：首次/淘汰后建页的全量数据读取，单个同步对象或初次 activity 准备的不可分工作，最多 200 个 dirty 对象的 push 封装，以及非常大历史的快照复制。A5/A8 的预算均为协作式预算，不能中断某一次 C 调用。A10 的 GPU/VT 等待仅增加观测，尚未根据真实命中率改动线程架构。

整窗验收继续使用原报告的 2/6/12 Tab、1/2 窗口、持续 SSH 输出、长历史查找、批量同步、键鼠交替、60/120 Hz 矩阵，分别记录冷首次与热返回的 P95/P99、50/100 ms 超时次数和实际帧间隔。


## 标题与状态事件补充修复

现场采样指出的 `TITLE → title.setter → leafMeta` 放大路径现已补齐：同值 title/statusDot/shareOn/iconName 不发布变化；自定义名称遮盖的自动标题变化也不触发界面更新。同一 session 重复赋值不再刷新共享/录制服务，工作区同步在一次模型事务结束时发布一致状态。徽标同色重复命中仍递增 revision，只省去重复图形通知，旧定时器不能清掉新命中。

模型与输入身份保持同步。工作区头部/状态/共享绘制和窗口标签条刷新按 16 ms 合并；隐藏工作区只保留 dirty 叶 ID，显示后刷新最新值。显式切换分屏焦点可以立即 flush。共享蓝点按所有分屏聚合，不能被未共享的焦点会话覆盖。

本次 23 项互异定向回归通过：真实 PTY 的 500 条相同 TITLE 只发布一次标题变化；500 个不同标题同轮合并成一次工作区呈现与一次标签条发布，模型立即保留最后值；隐藏页不呈现、返回一次补齐；覆盖同 session 无副作用、徽标 revision、自定义命名、输入目标身份/取消、监控配置、共享/重连路由。此处计数是当前定向集合，不与上文历史 42 项简单相加。实际多标签持续输出下的主线程占比和屏幕帧率仍需桌面采样。
