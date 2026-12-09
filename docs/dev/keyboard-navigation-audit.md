# macOS 表单 Tab 导航排查（2026-12-09）

账号登录页的真实按键回归在修复前复现了三处失败：邮箱 Tab 不能到密码、下一次 Tab 不能到 TOTP、反向 Shift-Tab 漏过密码。排查范围包括 39 个 Swift 文件中的 179 处 NSTextField/NSSecureTextField 构造（含只读标签）、7 处命令代理、18 个按键方法覆写和 9 个本地事件监听。

## 根因与改动

- 原有表单遍历仅在 `ModalWindow` 私有实现。主窗口内动态构建的账号、设置、搜索及 SSH 认证页面没有共用它，原生 Alert/标题窗口也走另一条路径。
- `FormKeyboardNavigation` 根据当前挂载、可见且启用的控件重建顺序。密码框通过共享 field editor 的真实 delegate 识别所有者；不可聚焦的说明文字不进入序列。
- 主窗口、自定义弹窗和本地事件监听复用同一处理。监听消费的事件不会再次进入窗口处理；直接发给窗口的事件也支持同一路径。主窗口的内容区与根浮层分别遍历。
- 自绘 `SortSel` 不是 NSControl，过去不在枚举中；现在通过 `FormKeyboardControl` 明确加入，Tab 不触发选项修改。
- 混合高度控件先按固定行锚点分组再按横向位置排序，替代原先不满足传递性的“差八点以内按横坐标”比较器。成功交接后同步刷新焦点环并滚动至目标。

## 覆盖面

| 界面／控件 | 核对方式 |
| --- | --- |
| 登录邮箱、主密码、TOTP | 实际 AccountPage 的 Tab/Shift-Tab 事件，保留草稿与密码 |
| 注册、恢复码恢复、改密、服务器配置 | 由实际入口构建编辑器，遍历其真实普通及安全输入，不提交请求 |
| SSH/RDP/VNC 主机编辑 | 既有 ModalKeyboardTests 的协议切换及双向导航回归 |
| 设置、SFTP 未连接主机选择、New Tab、SSH 用户名引导 | 挂载真实页面，确认每个可见输入均在 Tab 循环中 |
| 原生 NSAlert 的多字段 accessory | 原生窗口经全局事件路由在普通／安全输入间双向切换 |
| 主机自绘排序选择框 | 普通输入 → 自绘选择 → 普通输入及反向；不修改选项或执行动作 |
| 隐藏项、禁用项、动态恢复 | 隐藏／禁用后跳过，再恢复后立即可达，保持输入对象和内容 |
| 输入法、组合快捷键、终端 | 组合态保留编辑器，修饰 Tab 不被表单消费；终端 Tab 到达 VT 一次 |
| 页内搜索和连接中的 SFTP 过滤框 | 检查共享 VField/formField 及事件代理路径；未做在线 SFTP 的桌面手工验收 |

独立多行编辑器保留原生缩进，自定义 Modal 沿用 Option-Tab 制表符。远程桌面画布和原生表格不是表单导航的事件源；父窗附有子 Sheet、菜单打开或输入法尚在组合时不接管 Tab。

## 验证边界

测试使用隔离 Vault 与文件 DEK，不接触真实账号、密码或会话。原始 AccountPage 测试在修复前失败，修复后通过；FormKeyboardNavigationTests、ModalKeyboardTests、AccountInputFocusTests、KeyboardFocusVisibilityTests、HostFormInputResponsivenessTests、SingleLineFieldAlignmentTests 共 **23 项通过，无失败或跳过**。

当前工具环境的通知服务不能支持完整 MainWindow 控制器初始化；原生 view-bridge 有时也拒绝 Sheet 附着。账号弹窗测试在此情形使用实际入口已构建的窗口和真实控件检验按键，不将其计作系统 Sheet 展示验收。终端使用本地 VT 输出回调，不发起网络连接。没有对每个在线服务流程逐项手工操作。
