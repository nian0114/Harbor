# Linux 与 macOS 功能一致性计划

> 2026-12-28 · Windows 与 Linux 已在集成分支汇合，基线为最新本地 `main`（`12622933`）。V7 增量 FR-22（Markdown 阅读）、FR-23（多 Agent 协作）、FR-24（会话恢复）和 FR-25（跨协议文件拖拽与路径插入）留待下一阶段跟进，本轮仅验收合流范围。

> 2026-12-09 执行更新：下文早期基线保留作历史参考；当前执行顺序见 linux-parity-matrix.md，状态与证据以 linux-parity-tracker.md 为准。6 套应用皮肤、8 套终端主题、Linux 测试底座与离线确认恢复已有实现，不重新立项。音频采用 PulseAudio，兼容 PipeWire PulseAudio 服务；不新增 RPM。


## 目标与边界

目标是让 Linux 与 macOS 在 PRD 的桌面功能、核心行为和信息架构上保持一致；Linux 的窗口控件、系统集成和渲染实现采用 GTK4/libadwaita 与 Linux 原生能力。`prototype/index.html` 中 Linux 模式是交互与视觉基线，尤其应保留其“功能与 macOS 版一致”的承诺。原型是表现参考，真实认证、安全、持久化和协议行为以 PRD/API 协议为准，不能用演示行为替代。

不要求两端共用 UI 代码，也不要求 Linux 复制 AppKit/Metal/Keychain 的实现方式。共享 core 已有能力优先复用；平台专属能力须提供语义等价实现。Android、串口 FR-14、Windows 桌面端及其他明确列为 P2/范围外的能力不纳入本计划。

## 历史基线（阶段 0）

- Linux 已有 GTK4 客户端和主要功能页面：Hosts/Vault、SSH/Local 终端、Workspace、SFTP、转发、VNC/RDP、Snippets、Known Hosts、Logs、账号/同步、共享、监控、设置和命令面板。
- `2ad556d..HEAD` 期间 macOS 原生源码约 174 个文件有改动（约 +28.6k/-7.9k 行），macOS 测试约 386 个文件有改动；Linux 源码约 28 个文件有改动（约 +350/-260 行）。共享 core 也有大量修复和增强，需逐项确认 Linux UI 是否已接入，不能重复实现或自动记为 Linux 已完成。
- 已确认的突出差异包括：macOS 新的 SSH 内联握手/TOFU 引导和远程桌面引导、Metal 终端渲染、OSC 8 链接、终端命令补全/连字/背景透明度、断线输入缓冲与恢复流程、大量 Workspace/标签/SFTP/远程桌面交互细节及对应回归测试。Linux 已有 GTK 终端与相关核心底座，但未见这些新 UI/平台行为的对应接入证据。
- PRD 当前顶注说明最近增量仅验收 macOS；许多桌面规范也明确写有“Linux 后续/独立验收”。因此当前状态应视为“功能模块大多存在、Linux parity 未验收”，不能以页面或 core 模块存在判定完成。
- 阶段 0 基准 commit：`7f83376`（追踪表锚点）。修复提交：`7513880`（gettext UTF-8 分隔符及 Local pane 中性文案）、`90285da`（VT 测试按字段比较）。
- 基线复现：`source scripts/env.sh && meson setup build && ninja -C build` 成功；`msgfmt --check -o /tmp/harbor-en.mo po/en.po` 成功；31 项测试中原先 30 通过、VT 一项因 `memcmp(hb_cell)` 比较未初始化结构体 padding 而失败。按公开字段比较后 VT 单项通过；全量 suite 的初始输出表明 server、SSH、SFTP、share-relay、web-crypto 及 `i18n-coverage` 全部通过。完整修复后全量复跑在本阶段出口再次记录。
- 平台决策：FIDO2 在 Linux 采用发行版 `libfido2-dev` 可选依赖和编译 feature gate；无依赖时 UI 明确不可用，不伪报设备/成功。RDP 音频保留 core 的协议/队列语义，Linux 后端采用 PulseAudio，兼容 PipeWire 的 PulseAudio 服务，构建依赖可选、能力未编译时不协商音频。当前包格式维持 deb + AppImage；RPM 暂不新增，待有可重复的 Fedora/RPM 构建与安装矩阵再决策。
- 阶段 0 观察到应用外观只有 `light/dark/system` 外观模式，终端主题为 harbor/ubuntu/solarized/light 四套；六套应用皮肤和八套终端主题列为明确未完成项。

## 执行规则

1. 建立 PRD × Prototype × macOS × Linux 的逐项追踪表。每项标记：共享 core、macOS UI/平台实现、Linux UI/平台实现、Linux 实测、原型符合度、回归证据；状态限定为未开始/进行中/已实现待验收/通过/不适用。
2. macOS 功能或交互新增时，同一变更要么同步实现 Linux，要么在追踪表里明确记录 Linux 后续任务及理由；不得再把 macOS-only PRD 描述当成无需 Linux 跟进的默认豁免。
3. 每项功能按行为契约优先于像素细节：真实服务器状态、错误/取消/重试、Vault 写入结果、键盘/辅助功能、X11 与 Wayland 均通过后，再完成 GTK 平台的视觉校准。
4. UI 对比基于同一 prototype 场景、相同窗口尺寸/缩放/主题/数据夹具。保留 GTK 标题栏按钮作为平台差异；其余布局、状态、文案、图标角色、交互结果按 Linux 原型形态一致。
5. 所有新增逻辑测试尽量放共享 core；GTK 行为配控制器/集成测试和自动截图回归。每项桌面功能至少包含 macOS/Linux 共用行为契约测试，平台专属实现另有平台测试。
6. 追踪表 `docs/dev/linux-parity-tracker.md` 是需求状态单一事实源，必须随新增 PRD 行为/core API 同提交更新；阶段状态不能代替各行验收证据。
7. Linux UI 字体以 Pango/fontconfig 系统栈为准，参考 Noto Sans、Noto Sans CJK SC、DejaVu Sans Mono、JetBrains Mono；使用自然行盒，不设置跨平台固定行高。`scripts/ui-verify/waivers.json` 只容许光栅与 GTK/窗口管理器差异，布局/控件/状态/安全/X11-Wayland 差异不可 waiver。
8. Linux 单元和 GTK/Xvfb 集成测试目标放在 `linux/tests/`；UI 场景沿用 `scripts/ui-verify/suite.json`。`check_linux_tokens.py` 用于六套 app skin/八套 terminal theme 的 token 校验，缺失主题时应失败，不得以当前支持数量缩小预期。

## 阶段计划

### 阶段 0：稳定基线与差异清单

- 修复 `po/en.po` 格式问题，使干净配置下 `ninja -C build` 全量成功；核查既有 VT 与 server 测试失败，记录根因并建立可重复测试环境。
- 将 FR-01~FR-13、FR-15、FR-18~FR-21（按 Linux 桌面适用范围）拆成可验收条目，与 prototype 的页面/场景及 macOS 对应实现逐项映射。
- 审计本轮共享 core 变更：主机 OS 探测、VT 网格/链接/剪贴板、SSH 凭据挑战、安全存储、SFTP、RDP/VNC、同步/共享、监控。确认 Linux 接线、持久化、错误反馈和协议行为。
- 产出 Linux UI 自动场景目录，覆盖空态、列表/卡片、创建/编辑、连接中/失败/成功、运行态、错误/取消、主题/窄窗和键盘路径。
- 追踪表固定 `7f83376` 为范围起点，并记录 `2ad556d..7f83376` 的 macOS/core 增量；后续增量每次更新 commit 锚点和新增行证据，不覆盖历史阻塞项。

**出口标准：** clean build 通过；失败测试有归属与处理结论；每个适用 PRD 条目都有 Linux owner/status/验收方法；无“仅有模块名所以算完成”的状态。

### 阶段 1：连接、Vault 与主机全生命周期（P0）

- 对齐 Hosts/New Tab/快速连接的搜索、显式 `user@host:port` 解析、保存与取消语义；补齐主机分组、批量操作、导入/导出、抽屉详情、编辑/删除撤销及凭据策略。
- 将真实 SSH 握手阶段、known-host TOFU/密钥变更阻断、认证方法切换、keyboard-interactive/OTP、重试、开始重连、真实日志和连接成功交接落实到 Linux GTK 页面；复用 core 协商与 Known Hosts API。
- 对齐密钥库：导入/生成/编辑/删除、私钥与口令保护、Secret Service 与 FR-02 私有备用密钥文件、写入失败保留草稿及真实复制反馈。
- 完成发行版探测结果的 Linux 主机卡片、列表和详情展示；刷新/失败/经跳板只探测最终目标。

**出口标准：** FR-01/02/18 的 Linux 行为验收通过；所有认证测试使用真实 sshd fixture 或明确的受控假服务；密码、私钥、known-host 变更和保存失败均有回归覆盖。

### 阶段 2：终端、Workspace 与会话可靠性（P0）

- 以共享 VT 网格契约对齐 Linux 字形定位、宽字符/组合符、SGR faint、超链接、查找、选择/复制、IME、快捷键与可访问文本；覆盖 Wayland/X11 剪贴板和输入法。
- 在 GTK 渲染后端实现与 macOS 终端功能等价的渲染路径。macOS Metal 不要求照搬；Linux 采用合适的 GL/GSK/GPU 路径，并提供可靠回退。加入性能基准，满足 PRD Linux 目标（包体积、目标机器与吞吐指标需先在追踪表明确可执行口径）。
- 补齐 FR-03/04/20/21 及终端设置：Local 默认登录 shell、主题/字体/字号/行距、背景透明度、连字策略、可选命令补全与 OSC 52 权限控制。
- 补齐 Workspace 分屏树、2×2、比例拖动、关闭回收、标签合并/拆出/重排、广播排除、pane 焦点和拖放预览；与 macOS 保持相同会话身份和状态转换。
- 实现 SSH 断线自动重连状态、每标签受限输入缓冲、目标身份变化时清空、用户确认重放/丢弃及 tmux 引导；不能自动执行缓冲输入。

**出口标准：** FR-03/04/20/21 适用项通过；VT 单元格和像素级夹具在 Linux 本机渲染器下通过；X11 与 Wayland 至少各有一次端到端会话验收；性能记录有基准机、分辨率、刷新率和命令夹具。

### 阶段 3：SFTP、转发与远程桌面（P1）

- 对齐 SFTP 双栏目标选择、Local/远端互传、导航/搜索/过滤、排序/隐藏文件、重命名/删除/chmod、传输队列、冲突处理、取消清理/重试和重置生命周期。
- 对齐 Local/Remote/Dynamic 转发的创建/编辑/开关、冲突检测、状态/计数、自动启动、重连恢复以及 RDP/VNC 配套隧道。
- 对齐 VNC/RDP 协商及显示状态：真实协商色深/分辨率、画面更新、缩放/全屏/弹出窗口、剪贴板策略、声音能力、键鼠透传、只读模式即时切换和断线重连。复用 core/协议实现，补 Linux GDK 输入与 GTK 渲染边界。
- 所有异步连接/传输操作补迟到回调、关闭窗口、切换 Tab、重置和重试的生命周期测试。

**出口标准：** FR-05/06/07/19 适用验收通过；传输校验和、SSH 转发连通性、真实 RDP/VNC 服务端互操作及中断场景均有可重复证据。

### 阶段 4：账号、同步、共享与监控（P0/P1）

- 核对账号注册/登录/恢复码/设备列表/撤销/二步验证与 sync server 配置是否一致；Linux Secret Service 缺失时安全回退及登出擦除需覆盖。
- 对齐同步冲突、离线/恢复、设备范围、密文备份/导入导出和服务端错误呈现。
- 对齐共享会话创建、加入码/链接、权限变更、观众/控制者身份、断线/结束和剪贴板；用 relay e2e 验证跨端互通与延迟指标。
- 对齐监控信号/规则编辑、测试器、shell 集成安装/卸载、通知去抖、专注模式、通知跳转及后台会话行为；桌面通知遵循 Linux 桌面环境接口。
- 对齐片段 CRUD、变量替换、连接后发送身份固定、History 展示/清理和命令面板动作。

**出口标准：** FR-08~13、15 适用项通过；真实 Linux↔macOS 同步/共享互通通过；同步密文安全、撤销、分享生命周期和监控 20 场景集具备自动或可复核测试证据。

### 阶段 5：原型一致性、桌面细节与发布验收

- 逐个复刻 Linux 原型形态：GTK 窗控、信息架构、6 套皮肤、图标/OS 图标、标题栏和 Tab、主机/凭据页、终端、SFTP、Workspace、弹窗/抽屉、通知、命令面板、空态和窄窗行为。
- 将 PRD 中标记“Linux 后续/独立验收”的规格归零，重点包括弹窗尺寸与滚动边界、抽屉层级、主题 token 与切换状态、开关/按钮交互、Hover/Focus/reduced-motion、字体回退/自然行盒、剪贴板结果、工具栏列宽与操作可达性。
- 对每个 prototype 场景建立 GTK 自动截图或可脚本化 UI 状态验证；以语义对比为主、像素差异为辅，给字体光栅等合理平台差异设明确容差，不能掩盖错位、裁切、缺控件或状态错误。
- 构建 deb/rpm/AppImage（按实际支持发布格式），验证包大小、干净安装/升级、Secret Service 缺失、X11、Wayland、HiDPI/分数缩放、减少动态效果和辅助功能。

**出口标准：** prototype Linux 场景全覆盖；PRD Linux 后续验收项关闭或有产品批准的不适用说明；发布包满足 G6；Linux 与 macOS 功能矩阵没有未解释差项。

## 持续验收门禁

- 每个阶段运行：`source scripts/env.sh && ninja -C build`、`meson test -C build --print-errorlogs`、`check-i18n`；UI 改动增加对应 GTK 场景回归。
- 每个新 PRD 功能需具备共享行为测试和 macOS/Linux 两端验收记录。仅平台 API 不同的测试允许各平台单独实现，但必须覆盖相同状态、错误与安全边界。
- 发布前在 GTK4/libadwaita 支持范围内选定并记录发行版版本；至少覆盖一个 GNOME/Wayland 环境与一个 X11 环境。桌面主题、缩放和输入法矩阵作为发布记录附件。
- 追踪表的“功能一致”判定只看用户可观察行为、持久化、安全及错误路径，不要求内部实现或像素栅格完全相同。

## 建议的第一批工作顺序

1. 已修复英文目录构建阻塞和 VT 测试误报；持续保持全量测试绿灯，任何新失败先复现归因。
2. 先完成阶段 0 的 PRD/prototype/macOS/Linux 追踪表，避免实现时遗漏和重复。
3. 先补 FR-01/02/03 的连接、凭据和终端核心差异，再依序完成 Workspace/恢复、SFTP/转发/远程桌面、云端/监控，最后集中收敛视觉验收。
