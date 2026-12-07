# macOS 控件焦点显示

首次打开主机页时，AppKit会将第一个可聚焦的侧栏项设为firstResponder。此前将“成为firstResponder”等同于“用户正在用键盘导航”，因此首次显示就出现系统蓝色外圈；鼠标点击其它自定义按钮也可能留下同类装饰。

`KeyboardFocusVisibility`按窗口记录输入方式，默认不显示装饰性焦点环。应用级本地事件观察器只观察、不消费事件；主窗口和弹窗同时在`sendEvent`中提供确定的接收窗口，兼容没有绑定windowNumber的派发事件。Tab、Shift-Tab、方向/Home/End/Page导航和Enter/Space键盘操作显示指示，鼠标按下隐藏。模式只触发重绘，不提交动作或改变firstResponder。

所有自定义NSButton统一继承`FocusVisibleButton`，侧栏项继承`FocusVisibleView`，保留各控件显式设置的.none/.exterior偏好；明确自行绘制焦点的控件不会额外叠加系统环。VSwitch与WorkspacePaneAction通过`KeyboardFocusAppearance`更新自绘焦点。文本编辑器及ModalFieldBox编辑高亮不受此策略抑制。

主机搜索栏的快捷键提示显式复用搜索栏surface-2；KeycapHint自行绘制文字，避免原生按钮cell覆盖背景。通用命令面板键帽继续使用原来的独立键帽背景。

验证：27项专项测试通过，覆盖启动侧栏无环、Tab显示/鼠标隐藏、窗口隔离、明确.none的控件、自绘开关/分屏焦点、输入框编辑高亮、导航/按钮动作不重复，以及实际主机页键帽的六主题像素。同一轮Swift应用编译通过，i18n覆盖检查另行执行。

本地调试应用已更新到`.cache/macos-build/Harbor.app`并通过`codesign --verify --deep --strict`。本工具会话的iconutil仍报告Invalid Iconset，本轮沿用已有有效ICNS资源，重新生成语言资源后完成签名；未修改既有构建脚本。尝试通过LaunchServices及隔离数据目录启动GUI复核均未成功，因此不把原生缓存渲染/状态回归宣称为实际窗口截图验收。用户原有运行实例保持不动，重新打开应用后载入新版代码。
