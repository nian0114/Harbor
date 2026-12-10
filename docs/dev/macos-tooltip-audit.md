# macOS tooltip 范围与生命周期审查

2026-12-10，基线 `713c9c5`。逐项检查 `macos/Sources/Harbor` 中47个文件的129处 `toolTip` 赋值，以及分屏标题栏、分隔线两处手工区域注册。检查覆盖注册范围、当前鼠标命中、子控件优先级、隐藏/卸载、布局/滚动、模型复用、窗口状态和延迟回调；不是只搜索截图里的那一句文案。

## 共用实现

`ScopedToolTip.swift` 是自绘容器和按钮的注册入口。`ScopedToolTipView`、`ScopedToolTipControl`、`ScopedToolTipButton` 保留公开的 `toolTip` 值与辅助功能帮助，但不调用原生的整块属性注册。`FocusVisibleButton`、`FocusVisibleView` 通过这些基类共享策略；分屏标题栏与分隔线直接使用同一个 owner，不再各自实现一套回调判定。

- 区域为当前范围与 `visibleRect` 的交集；布局/跟踪区域更新时比较局部和窗口坐标，未变化的注册保持稳定。
- 回调必须匹配当前 view、窗口、tag、几何和内容，并同时验证回调位置与实时鼠标位置。根视图实际命中必须属于目标；覆盖浮层、相邻区域和鼠标已经离开的旧位置均不能返回提示。
- 容器让出有独立提示的子视图、按钮、开关、可编辑/可选中文本；装饰图标和普通无提示标签仍可继承所在目标的说明。隐藏、透明或已经退出命中的动作不能显示旧提示。
- 文案变化撤销旧注册；隐藏和卸载清理区域。失活、最小化、关闭和开始 Sheet 暂停注册，期间的布局不能把注册重新唤回；恢复激活/结束 Sheet 后再更新。
- 动态 provider 返回 `nil` 表示当前内容无效，不能回退到缓存文案。按下鼠标期间不响应提示查询。
- 没有轮询、全局鼠标监听或 `NSWindow.didUpdateNotification` 扫描。只在现有布局、生命周期与离散窗口事件上更新。

原生叶子标签、输入框、密码框、菜单项和 `NSPopUpButton` 继续使用自身的原生提示。它们的赋值及状态刷新也纳入本次审查。特别保留 `WorkspaceChoiceContent` 等穿透命中的标签提示，避免把原生叶子标签误改为要求独占根视图命中的容器提示。

## 审查范围与修复

| 区域 | 审查对象 | 结果 |
|---|---|---|
| 分屏 | Workspace、WorkspacePaneHeader、WorkspaceBroadcastPill、WorkspacePicker | 标题栏/分隔线共用校验；补分隔线实时鼠标验证及按下期间清理；广播和picker动作通过按钮基类受保护 |
| 终端 | TerminalView、FindBar、FindBarControls、AssistPanel、RecordingPlaybackTab | 链接提示按当前VT单元格复核；输出、换会话/外部VT、滚动、字体布局、按下、隐藏和卸载撤销旧hover；搜索/辅助栏/回放叶子说明随状态刷新 |
| 标签与窗口 | TabStrip、MainWindow、Sidebar、SidebarAccountChip、DockMenuController、NewTabMenu | 标签标题和动作通过按钮基类检查实际命中；重命名编辑器、被裁剪标签和退出命中的淡出按钮不再被父提示覆盖；原生菜单保持自身生命周期 |
| 主机与SSH | HostsPage、HostBrowseComponents、HostDrawer、HostForm、ConnCtl、SSHOnboardingControls、SSHOnboardingPage、SSHRecoveryBanner、SSHFlowProgress | 主机卡片及连接按钮使用共用策略；清空host时撤销旧文案；连接阶段节点更换文案撤销旧注册；字段/抽屉/恢复说明按各自控件检查 |
| SFTP与队列 | SftpHostPicker、SftpTargetPicker、SftpView、SftpFileCell、TransferQueueDock | 文件单元格复用、缩放和裁剪通过共用策略；队列动作由按钮基类保护；名称/方向/状态/校验/完成提示随数据更新 |
| Vault工具 | KnownHostComponents、KnownPage、KeychainPage、ForwardForm、ForwardPage、ForwardTableRow、SessionsPage、LogsPage、SnippetsPage、SnippetEditor | 指纹/片段卡片和所有公共动作按钮共用校验；转发失败/重连详情从整行移到状态pill；日志pill使用共用范围；文本叶子保留完整值 |
| 远程桌面 | DesktopTab | 大画布提示使用共用范围，覆盖浮层优先；远程控制按钮通过公共按钮基类处理，原生画质菜单保留原行为 |
| 外观/账号/共享/公共组件 | AccountComponents、AppearanceAppThemeButton、AppearanceThemeButton、AppearancePanel、ShareComponents、ModalAdvancedSection、ClipboardCopy、WatchDialog、VaultChrome | 换肤、折叠、复制反馈、禁用与显隐动作通过公共基类处理；共享参与者名称、状态和账号说明检查当前值；保留辅助功能文字 |

本轮确认并处理的遗漏是：分隔线没有复核实时鼠标；其他自绘容器/按钮仍可直接注册整块提示；主机卡片清空模型保留旧提示；终端链接文案可越过内容/会话变更存活；转发状态提示挂在整行上。

## 验证

提示专项 **24/24 通过**：`ScopedToolTipTests` 8、`HostCardTooltipTests` 1、`ForwardTooltipTests` 1、`TerminalTooltipTests` 4、`WorkspaceHeaderTooltipTests` 5、`WorkspaceDividerTooltipTests` 5。新增15项回归；终端用真实OSC 8输出检查改写/擦除链接及更换VT，保留原有链接点击、鼠标上报、滚轮、会话输入等验证。

扩大回归最终合并43组、178项：**170通过、8失败、0跳过**。8项失败来自下列6组，共22条失败断言；全部在基线源码独立副本重新编译执行，并逐行比较错误输出一致。本轮没有将它们算作通过，也没有修改这些断言。

| 组 | 失败项数 | 已确认的原有问题 |
|---|---:|---|
| HostBrowseLayoutTests | 2 | 卡片标签布局、窄列表列宽 |
| HostDrawerMotionTests | 1 | 单/双击路由期望 |
| SftpBrowserChromeTests | 1 | 浏览头部半像素间距 |
| SftpResetTests | 1 | 固定SFTP标签未找到预期重置动作 |
| SnippetRefreshEditingTests | 1 | 隐藏搜索结果的传入刷新时机 |
| WorkspaceTabActionsTests | 2 | 测试场景未找到预期会话标签动作 |

签名debug应用使用独立临时数据目录执行30个导航/空闲场景，包含10个主页面及重访、SFTP、终端查找、通知、命令面板和分屏。每场景静置500ms后测约1秒，CPU最高1.96%、诊断回复最高1.60ms、采样期最大停顿1ms；没有新增持续刷新。i18n与签名校验通过。该运行检查未连接真实SSH/RDP，也未重启用户正在运行的实例；延迟指针场景由AppKit控制器回归验证。

本地验证产物：`.cache/tooltip-audit/final-results.json`；修改后日志在 `.cache/ui-idle-audit/tooltip-audit/` 和 `tooltip-audit-terminal-final/`；基线日志在 `.cache/tooltip-audit-baseline/before/`；空闲检查在 `.cache/ui-idle-audit/tooltip-audit-smoke/`。修复应用为 `.cache/tooltip-audit/Harbor.app`。临时脚本、数据、构建产物和日志不入库。

后续新增自绘控件应复用上述基类；具有特殊区域或动态内容的控件使用 `ScopedToolTip` 的 `region`、`enabled`、`textAt`，并在自身现有生命周期转发更新/清理，不再新增独立 `addToolTip` 回调或把局部说明挂到整行/大容器。
