# Linux × macOS 桌面一致性追踪表

## 2026-12-28 Linux 合流检查点

本次以冻结 Core f32a8ce9 为基线。下方历史记录中的版本、测试总数及环境差异仅用于追溯。当前合流状态以本节为准。

- FR-02 遵循 D1。Secret Service 优先，仅无服务的新库可创建 0700 私有目录中的 0600 vault.key。已有库经 hb_vault_verify_key 验证，查询出错时停止。无本地主密码流程。设置页和密钥链保留文件保护边界提示。
- 密钥链保留托管 SSH Agent，使用 Core 事务管理共享密码凭据。主机通过 cred_id 引用凭据。linux-keychain-gtk、linux-host-startup-gtk、linux-conn、linux-desktop-settings-gtk 覆盖回滚、重试、陈旧引用、凭据选择和桌面保存边界。
- Sessions 聚合显示重连和安全输入。加测迟到按钮回调。SSH 区分恢复持久会话与标准重连，启动片段的真实 SSH 测试在对话框显示后再模拟输入。远程桌面音频按协议和平台能力启用。
- 同步与共享遵循 D2。主机准入、重定向和 SPKI 校验分别调用 hb_client_host_allowed、hb_client_redirect_allowed、hb_tls_pin_check。Linux 负责 libsoup 接线、证书取值和本机 pin 文件。
- 六套应用皮肤和八套终端配色通过 check_linux_tokens.py。X11 使用独立 D-Bus 和 Xvfb 做导航、截图与 GTK 警告检查。原型逐场景验收、真实 Wayland、桌面密钥环、硬件 FIDO2 与端到端远程桌面音频仍需实机证据。英文词条统一交由 Wave 3 合并。

### 本轮验证

冻结基线的 Meson 回归完成 113 个目标，112 个通过。52 个 Core 和 50 个 Linux 目标均通过，含本地 SSH、私有 PulseAudio 服务、TLS/共享和 GTK 测试。唯一失败项为 i18n-coverage，81 条 Linux msgid 等待 Wave 3 英译，CJK 包裹检查通过。使用隔离的 FreeRDP Shadow 补跑可选 RDP 子例，桌面测试共 228 项检查通过，服务端未报告动态分辨率变化。

## 需求与历史证据
本表是 FR-01~13、FR-15~16（仅 Linux 托盘/自启回归保护）、FR-18~21 与近期桌面增量的唯一状态源。仅页面/core 符号存在不构成完成证据；`通过` 必须同时具备行为、安全/错误路径测试、Linux 运行证据和原型场景比对证据。`已实现待验收` 表示代码接线存在但缺少完整平台/原型验收。Prototype 是视觉/交互参考，真实协议与安全行为仍以 PRD、`docs/api/` 为准。

- **追踪锚点**：`7f83376`（阶段 0 起点，2026-12-08）。基线修复：`7513880`、`90285da`。
- **增量审计区间**：`2ad556d..7f83376`；此后新增 PRD 行为或 core API 必须在同一变更更新本表，或登记 Linux 跟进阻塞。
- 历史检查点记录各自测试环境。截图工具将冒烟与场景验收分开，单独产出 PNG 不构成场景验收。
- **状态枚举**：未开始 / 进行中 / 已实现待验收 / 通过 / 不适用。
- **Evidence 约定**：`src` 是实现定位，不是通过证据；测试列记录实际 test 名称/命令，原型列记录待绑定的场景/页面及 capture 报告路径。

| ID / PRD | Prototype 参考 | Shared core 接线（测试证据） | macOS 实现 | Linux 实现 | Linux 测试 / 原型比对证据 | 状态 / Linux 跟进 |
|---|---|---|---|---|---|---|
| FR-01 Hosts / 快速连接 / OS 探测 | prototype/index.html Hosts、New Tab；docs/dev/ui-baseline.md Hosts 场景 | core/src/hostio.c、SSH 探测；core/tests/test_ssh_os | macOS Hosts / SSH onboarding / StartupSnippet | hb-hosts-view.c、hb-host-form.c、hb-conn.c；启动片段标题/稳定 ID/旧字段、单次触发及删除后迟到元数据保护已接入 | 真实 SSH startup 20 场景、host-startup GTK 11 场景及认证表单通过；主机表单宽度/标题截图见文末 | 进行中；LIN-HOST-01：完整显式 URI、OS 缓存刷新/跳板边界、快速连接与全主机生命周期仍待验收 |
| FR-02 凭据库 / 安全存储 | Keychain / 导入、生成、失败保留 | vault.c、keys.c | Keychain Services | 托管 Agent、密码凭据、密钥与证书。Secret Service 和私有文件边界见 D1 | Linux DEK、平台、Agent、密钥链与主机编辑器测试 | 进行中，待真实桌面密钥环、硬件及原型验收 |
| FR-03 SSH / Workspace / 终端 | SSH stepper、TOFU、终端、分屏/广播、恢复；Linux 模式原型 | `ssh.c`, `session.c`, `vt.c`; `test_ssh`, `test_session`, `test_vt`, `test_vt_links` | AppKit SSH onboarding、Metal 终端、Workspace；最近增量见 `macos-p1.md` | `hb-ssh-page.c`, `hb-connect-view.c`, `hb-terminal.c`, `hb-workspace.c`; 连接 stepper 使用 5 个真实 stage 节点和失败态；认证切换、重试/关闭确认及完整日志仍待验收 | `meson test -C build ssh` passed including ask-auth prompt/cancel fixture; Linux/Xvfb smoke and `i18n-coverage` passed; a full suite run had intermittent unrelated share snapshot and server-account TOTP timing failures | 进行中；LIN-SSH-01：真实 TOFU/auth/retry/cancel/late callback 状态机；LIN-TERM-01：渲染、IME、焦点与链接 |
| FR-04 Local terminal | Local 标签、默认 shell、混合分屏 | `core/src/pty.c`, `session.c`; `test_pty`, `test_session` | `$SHELL` PTY / AppKit terminal | `hb-term-page.c`, `hb-terminal.c`, shared PTY | core tests 通过；缺 Xvfb resize/SIGWINCH/IME/copy 集成证据 | 已实现待验收；LIN-LOCAL-01：X11 与 Wayland PTY 生命周期及输入法 |
| FR-05 SFTP 文件管理 | 双栏、目标选择、过滤、队列、重置/失败状态 | `core/src/sftp.c`; `test_sftp` | 原生 SFTP tab 与传输队列 | `hb-sftp-view.c`, `hb-fs.c`; 双栏与任务接线 | core `sftp` 通过；未覆盖 GTK reset/late callback/两栏独立；prototype captures 待建 | 进行中；LIN-SFTP-01：取消清理、重置/迟到回调、过滤保留 |
| FR-06 Port Forwarding | Local/Remote/Dynamic forms、运行状态 | `core/src/pf.c`; `test_pf` | Forwarding manager/native forms | `hb-forward-mgr.c`, `hb-forward-form.c`, `hb-forward-view.c` | core `pf` 通过；Linux host 生命周期 UI 测试与原型比较缺失 | 已实现待验收；LIN-PF-01：端到端冲突/重连/关闭验证 |
| FR-07 VNC/RDP | 连接、显示、输入、剪贴板、音频/画质设置 | RD/FreeRDP 共用 PCM RDPSND 解析；rd-rdp、rd-audio-unavailable、rd-audio-playback | AppKit/Metal、VideoToolbox AVC、AudioToolbox | GTK 远程桌面接线及会话音频开关；Linux PulseAudio 异步输出、静音/恢复、格式切换和资源清理 | 三项定向回归通过；隔离 PulseAudio monitor 验证实际 PCM、静音及恢复。截断格式表不发布部分协商状态 | 进行中；LIN-RD-01：真实 RDP 声音端到端、PipeWire、AVC、色深 UI 与原型验收仍开放；私有 PulseAudio 服务重启恢复已通过定向测试 |
| FR-08 Snippets / History | Snippet CRUD、变量、历史 | snippet.c、vault.c、session.c；受保护粘贴保留历史链路 | Snippets / History / StartupSnippet | hb-snippets-view.c、hb-snippet-send.c；编辑器/原目标保护/启动片段、History、JSON、可见范围搜索、删除撤销和有效卡片激活已补齐 | 发送 29、真实 SSH startup 20、主机表单 11、编辑器 11、History 13、JSON 11、列表/删除 15、真实 X11 激活 12、提示 6 场景；完整工作区 90/90 与独立提交 7/7 见文末 | 进行中；LIN-SNIP-01：范围筛选发送全矩阵、导入逐条警告、真实文件选择器/辅助技术客户端、Wayland/IME 和跨端原型验收仍开放 |
| FR-09 Known Hosts | 指纹、添加/删除/变更阻断 | `core/src/knownhosts.c`; `test_knownhosts`, SSH fixture tests | Known Hosts page + TOFU | `hb-known-view.c`, `hb-connect-view.c` | core test 通过；复制结果、TOFU 保存失败 fail-closed 欠 UI 测试和截图 | 已实现待验收；LIN-KH-01：覆盖新增/变更/写入失败及局部复制反馈 |
| FR-10 Logs | 列表、搜索、日志详情/清理/导出 | `core/src/vault.c`, `session.c`; vault/session tests | Logs page | `hb-logs-view.c` | Linux 页面存在；筛选/导出、云同步 opt-in 语义无 UI test/capture | 进行中；LIN-LOG-01：数据边界、导出错误、主题状态 |
| FR-11 Account / Sync / TLS pinning | 登录/恢复/同步/设备、分离 server config | core sync/backup 与 server e2e | macOS Account/Sync; TLS 1.3 + public-key pin | hb-sync.c、hb-account-view.c、hb-transport.c；本机加密凭据、退出重试、独立配置与证书锁定已接入 | sync-server、account-server-gtk、sync-credentials、sync-http、transport-tls、sync-tls 回归通过；跨端及原型验收缺失 | 进行中；LIN-SYNC-01：真实跨端、原型与平台验收；设备列表及历史/日志开关已有回归 |
| FR-12 Share Console | 分享创建/加入/权限/断开 | `core/src/share.c`; `test_share`, `share-relay` | Share owner/join UI | `hb-share*.c` 系列 | share/relay tests passed；缺 Linux↔macOS real GUI + relay capture | 已实现待验收；LIN-SHARE-01：角色切换、撤销、断线与剪贴板权限 |
| FR-13 Watch / notifications | 监控规则/脚本/通知/去抖 | `core/src/watch.c`, session; `test_watch` | Watch manager + native notifications | `hb-watch-ui.c`, `hb-notify.c` | core watch、watch-dialog GTK 九场景、form-editor 三类字段及 switch 六皮肤通过；规则错误/持久化、编辑器与远端安装代次保护见文末；当前完整工作区 79/79 通过，通知 daemon 与20场景 UI 验收仍缺失 | 已实现待验收；LIN-WATCH-01：通知跳转、去抖、后台终端 |
| FR-15 Settings / appearance | 6 app skins、terminal settings | `core/src/vault.c` settings; `test_vault` | 6 themes / native settings | `hb-settings-view.c`; six paired skin providers + mode selection (`app_theme` / `ui_theme`); eight prototype terminal themes + legacy Ubuntu are available | `check_linux_tokens.py` compares prototype RGB/RGBA and passes all 6 app skins/8 terminal IDs; Xvfb capture produced 11 scene + 6 skin PNGs with JSON/HTML report at the suite 1400×900 window request (1390×890 client area under GTK decorations); semantic visual comparison still pending | 进行中；LIN-THEME-01：six app skin providers, paired setting persistence and live theme refresh; prototype token values checked exactly; 8 terminal themes plus Ubuntu compatibility |
| FR-16 Linux tray/autostart subset | Linux tray/menu/background behavior | shared session lifecycle; no dedicated test | macOS menu-bar behavior is not Linux contract | `hb-tray.c`, `hb-application.c`; systemd user service/autostart lifecycle needs verification | No Linux tray/X11/Wayland integration test or screenshot evidence | 已实现待验收；LIN-TRAY-01：StatusNotifierItem/X11/Wayland/systemd user service regression matrix |
| FR-18 Host lifecycle | drawer/edit/delete undo/batch/import/export | `core/src/hostio.c`, vault; `test_hostio`, `test_vault` | Host drawer, lifecycle, undo | `hb-host-drawer.c`, `hb-host-actions.c`, `hb-host-form.c` | core tests passed; stale edit/delete/undo error paths need Linux tests | 进行中；LIN-HOST-18：写入失败保留表单/同 ID，异步操作按 ID |
| FR-19 SFTP transfer queue | queue/progress/atomic cancel cleanup | `core/src/sftp.c`; `test_sftp` | native transfer queue + actual byte progress | `hb-sftp-view.c` + core queue | core `sftp` passed; progress/cancel partial cleanup/reset not GTK verified | 进行中；LIN-XFER-19：checksum, cancellation cleanup, conflict retry and resize progress |
| FR-20 Command palette | ⌘K routes/search/keyboard | core actions/session/vault APIs; no standalone palette core test | AppKit palette | `hb-palette.c`, `hb-shortcuts.c` | No GTK focus/accessibility/empty-state suite or prototype capture | 已实现待验收；LIN-PALETTE-20：focus restore, keyboard wrap, overlay z-order |
| FR-21 Terminal settings | 字体/行距/主题/透明度/连字/补全/OSC | VT 批量读取、OSC8/52、共享终端状态 | CoreText/Metal 与终端设置 | GTK 批量视口、Pango 有界缓存、逻辑像素字体/小数行距、本机字体回退、OSC8 点击与 BEL 边缘提示 | 生产 GTK 测试覆盖缓存/像素、宽字符、1×/2×、字体偏好、链接列坐标及历史滚动；完整环境验收待补 | 进行中；LIN-TERM-21：补全、连字与完整混排验收，真实 IME/Wayland/分数缩放及吞吐基准仍开放 |
| Recent: SSH user certificates | prototype New Host authentication variants | `core/src/keys.c`, `ssh.c`; `test_certificate`, `test_ssh` | OpenSSH user cert support (`0b092c2`) | Keychain imports a bounded certificate file, lists matching keys and displays principals/expiry/CA; shared atomic attachment revalidates on save. Host editor accepts attached valid certificates or CertificateFile and passes auth to core; absent cert fails closed | `certificate`, `hostio`, `ssh`, Linux build and i18n pass; real CA-signed sshd accepts valid cert and rejects expired/mismatched cert; Xvfb certificate save failure/retry/deleted-key tests pass; full chooser/controller and visual tests pending | 进行中；LIN-CERT-01：verify principal failure and full import-to-auth path through Linux controller; chooser/window-close and prototype capture pending |
| Recent: FIDO2 security keys | prototype FIDO2 entry is descriptive only; PRD increment is actual auth | `core/src/fido.c`; `test_fido`; Linux optional `libfido2` feature | libfido2 integration (`019cc39`) | Linux build/bootstrap has optional dependency and keychain UI exposes device/PIN/touch generation; failure keeps dialog open | Linux stub `fido` test and build pass; this sysroot lacks libfido2 so device/hardware path and permissions are unverified | 进行中；LIN-FIDO-01：optional `libfido2-dev`, feature macro, USB security-key fixture/hardware validation; no silent fallback |
| Recent: TLS 1.3 + server certificate pinning | account/sync server config screens | core sync 使用平台传输策略；协议报文不变 | macOS config UI and saved server pin | hb-transport.c 在 HTTP/WSS 发送前检查 TLS 1.3、系统信任及 SPKI；按数据目录和 origin 保存，账号页可显式重置信任 | transport-tls、sync-tls、share-tls：真实 TLS 服务、错误证书/公钥变化/存储故障/旧连接与 TLS 1.2 拒绝；account-server-gtk：查看/取消/过期确认/失败重试 | 已实现待验收；LIN-PIN-01：真实部署与完整跨端、原型和 Wayland 验收仍开放 |
| Recent: separate server config | account sync settings | core account/server URL persistence | macOS Account view | 独立 GTK 配置对话框与本机 sync-server.json；认证统一使用已保存地址，登录期间拒绝修改；同入口提供证书管理 | linux-sync-server：真实持久化/迁移/失败/三条认证请求；linux-account-server-gtk：地址与证书管理、取消、重试、只读与生命周期通过 | 已实现待验收；LIN-SERVERCFG-01：原型视觉与 Wayland 验收仍开放 |
| Recent: optional history/log cloud sync | Logs/Sync scope controls | vault activity/sync encrypted payload; `test_sync`, `test_vault` | opt-in scope + encrypted transport | hb-sync.c / hb-account-view.c 独立开关与历史页入口；默认关闭、失败回退、合并询问 | linux-account-scope-gtk：真实 GTK、写入故障、重开与双 Vault 密文恢复；跨端及视觉验收缺失 | 已实现待验收；LIN-ACTIVITYSYNC-01：真实跨端删除/冲突与原型验收 |
| Recent: OSC 8/52 | 终端链接 / 剪贴板权限 | VT 链接与 OSC52 事件 | 原生链接动作与权限控制 | GTK 支持 HTTP/HTTPS/mailto 的 Ctrl 点击、拖动取消及 tooltip；共享观看端禁 OSC52 | terminal-input 测试覆盖链接目标、宽字符/组合符列坐标、剪贴板生命周期；share-settings 验证观看页禁剪贴板 | 进行中；LIN-OSC-01：真实桌面 URL 启动和 X11/Wayland 剪贴板端到端验收 |
| Recent: completion/ligatures/opacity | terminal settings popover | VT/session data where shared; renderer feature mostly platform-specific | macOS native renderer features (`83fd333`) | GTK render/settings not evidenced | No GTK rendering tests | 进行中；LIN-RENDER-01：Pango shaping policy, conservative completion, opacity support/unsupported feedback |
| Recent: G7 offline input buffer/recovery | SSH disconnected banner / replay confirmation | offline_input.c, hb_ssh_input_identity, typed VT encoding and guarded session batch enqueue; offline-input, session-net tests | adapter now uses shared locked queue, ordered route identity and atomic guarded typed replay; Mac build/runtime pending | Linux captures typed key/modifier/unichar/paste/raw events in shared 16 KiB queue; explicit confirmation and all-or-none enqueue using new shell VT modes; no automatic replay or broadcast | shared queue/transport and Linux replay tests pass; Xvfb covers clipboard lifetime, typed keys and IME commit dispatch; real sshd reconnect, native IME/Wayland, Mac execution and prototype capture pending | 进行中；LIN-G7-01 / MAC-G7-ATOMIC-01：real reconnect and platform acceptance remain open |
| Recent: Sessions sidebar | Vault Sessions | 统一会话状态与 Workspace 聚合 | macOS Sessions | hb-sessions-view 提供侧栏和命令面板入口、实时卡片、跳转与关闭确认；稳定 ID/弱引用隔离迟到操作 | linux-sessions-gtk 四个场景覆盖真实 Local 会话、过期关闭、卡片几何、Workspace 状态及窄窗空态；定向通过 | 已实现待验收；LIN-SESS-01：真实 SSH/RD/共享组合、原型场景与桌面环境验收 |
| Recent: 6 app skins + 8 terminal themes | `prototype/styles.css` theme tokens | Settings objects in vault; `test_vault` | 6 app + 9 terminal (macOS parity gate) | 6 application providers paired with light/dark mode, 8 terminal themes plus legacy Ubuntu; Xvfb smoke tests pass; full visual acceptance pending | token checker passes exactly against prototype; Xvfb suite and six-skin capture produced reports; manually inspect interaction/state differences before acceptance | 进行中；LIN-THEME-02：exact requested 6/8 IDs and CSS values |
| Governance: GTK test layer | 共享场景与确定性夹具 | core 覆盖协议与状态规则 | AppKit 独立测试 | linux/tests 覆盖主题、凭据/解锁、终端输入与渲染、共享设置、Sessions；capture 门禁拒绝虚假通过 | Xvfb 组件测试与 capture 门禁回归已建立；旧 PNG 不视为场景验收 | 进行中；LIN-TEST-01：补齐真实场景夹具、行为断言、视觉比较及 Wayland 覆盖 |
| Governance: package formats | release artifact scenarios | n/a | macOS packages | `scripts/package-deb.sh`, `package-appimage.sh`; no RPM package script | Existing release checks cover dev strings; install/upgrade tests absent | 已实现待验收；decision: deb + AppImage now, RPM deferred pending Fedora build/install CI |

## 门禁定义

1. 新 macOS/core PRD 行为/API 的同一 commit 必须更新本表的 Linux 接线和 Linux 验收列；若不能同批完成，添加 `LIN-*` 跟进 ID、owner、具体阻塞及解除条件。
2. 本表状态只能按证据提升：实现定位不能将未开始改成通过；core test 不能替代 GTK 行为测试；原型截图不能替代协议/安全测试。
3. `通过` 至少需要：真实/受控服务端状态机测试；失败、取消、重试、迟到回调与持久化安全测试；键盘焦点/辅助功能测试；X11 与 Wayland 运行记录；同场景 prototype 对比报告。
4. `scripts/ui-verify/waivers.json` 只允许 GTK/Pango 光栅、系统窗控和 compositor 外框差异。不得豁免错位、裁切、缺控件、状态、焦点、命中区或协议行为。
5. 本表以 FR 行为组覆盖全部目标范围；增量功能各自单行，禁止用 FR 总体状态掩盖增量差异。FR-14 串口、FR-17 Android、Windows 桌面、团队 Vault 与录制回放属于不适用范围，本文不纳入验收。


## 阶段 1 基础设施增量（2026-12-09）

- `46f1541`：六套 app skin、八套 terminal theme、prototype 颜色校验及 Xvfb suite capture runner；token gate PASS。
- 公共开关已统一由 `hb_switch_new()` 创建并覆盖设置、主机、密钥、共享、监控、转发、片段与 Workspace。
- 普通 toast 时限调整为 6 秒，带操作 toast 上限 9 秒；AdwToastOverlay 原生调度仍在用，固定到期/按下松手边界和自定义非抢焦点 toast stack 仍待实现。
- `HbModal` 现有 fixed header/body scroll/footer 骨架复用中；统一 z-order、上下文菜单互斥、组件单测仍待补。
- `HARBOR_CAPTURE_THEME` / `HARBOR_CAPTURE_SIZE` 只在 debug + 显式 dev gate 下启用；capture 报告位于 runner 指定输出目录。

- `901a327`：全局 `HbSwitch` 与 Toast 时限已落地。
- 本轮公共模态补充 AdwDialog 自动呈现；`GtkSettings.gtk-enable-animations` 变更会覆盖 transition/animation duration。固定 14px 圆角、overlay border、完整 Tab/Esc/Enter 策略尚未逐项验收。
- 统一 overlay scrollbar 尚未全局接入；GTK 当前受系统设置影响，LIN-TEST-01 增补 scrollbar/no-width-jump 测试后迁移各 ScrolledWindow。


## 阶段 2 P0 增量（进行中，2026-12-09）

- 真实服务端证据：`test_ssh` 新增 ask/AUTO 在隔离 HOME（无默认身份文件）下触发密码 prompt、取消后返回 `HB_SSH_ERR_CANCELLED`；命令 `meson test -C build ssh --print-errorlogs` 通过。此测试验证无历史凭据的协议行为。
- `HbConnCtl` 对 `auth=ask` 不读取主机旧 password/passphrase，并禁用本次 prompt 的“记住”；New Host 默认认证选择调整为 ask。已记录 master selection 的密钥和现有 IdentityFile 校验仍需完善。
- TOFU 弹窗分为“本次信任”与“添加到 Known Hosts 并继续”；只有后者持久化，写入错误 fail-closed。hostkey changed flow 强制到 Known Hosts 页面核实更新后重连。
- SSH 连接页 stepper 改成五节点、真实 core stage 驱动，失败显示红态；阶段文案/日志图标、用户名预步骤、失败重试和关闭确认尚未全部完成。
- Hosts quick-connect 支持 `ssh ` 前缀、解析 IPv6，显式 user/port/IP URI 路径不以模糊名称优先；未覆盖 New Tab 空查询策略和 HostForm 的原型 New Tab。
- HostForm 保存检查 host put 与 SSH password secret 写入结果，ask 清除旧密码并在失败时留在表单；host+secret 仍是分开提交（secret 失败会提示主机字段已保存），需 core 提供既有 host atomic update API 才能实现完全事务回滚。
- FIDO2 阶段 0 决策纳入可选 Linux `libfido2`，可选编译、设备/PIN/触碰生成 UI 已接入；当前 sysroot 无 libfido2，设备/权限硬件验收仍阻塞。SSH 证书认证选择器和 `CertificateFile` 连接接线及真实 sshd 有效/过期证书测试已完成；证书导入到 Vault、GTK controller/form 测试和 Secret Service 缺失安全迁移测试仍待完成。

- 阶段 2 安全块提交 `f80b3ef`；新增 `test_ask_auth_prompts_without_saved_secret` 使用隔离 HOME 和真实 password sshd fixture，断言一次交互 prompt 后取消，不创建或持久化秘密。
- `share` 完整回归曾在快照重同步处失败（vt cells/scrollback/cursor 不一致）；单项重跑仍失败，属于需后续 core 归因的现有问题，不由本轮 UI 变化覆盖。`server-accounts` 完整 suite 中偶发 TOTP 重放结果 200，单项重跑通过。

- Linux FIDO2 可选编译已接入：`core/meson.build` 在 Linux 查找 libfido2，`scripts/bootstrap-sysroot.sh` 增加 `libfido2-dev`；缺库时按钮禁用并说明编译及 udev/hidraw 权限，提供真实设备选择、PIN-only、本机 worker 触碰签名生成及原子 vault create-key 路径。当前 sysroot `pkg-config libfido2` 缺失，真实硬件验收阻塞；`meson test -C build fido` stub 单测通过。

- FR-02 import lifetime: `linux-keychain-gtk` under Xvfb closes with a pending chooser, checks source/passphrase clearing and disconnected signals, then delivers a cancelled chooser result; no Store access is allowed after close. Import state and Store remain owned until completion. Build and i18n checks pass; import write-failure GTK coverage is recorded below.
- FIDO2 UI audit: correct the button callback to obtain the Store from its view; retain Store/dialog during worker execution, guard duplicate starts, and use the supported PasswordEntry placeholder property. Optional UI branch passes a forced HAVE_FIDO2 syntax check; hardware validation remains open.
- FIDO2 cancellation evidence: `linux-keychain-gtk` always compiles the optional UI branch, even with the core stub backend. Under Xvfb it delivers a successful worker result after close, rejects any Vault access and verifies dialog finalization. This verifies callback isolation, not device generation/signing.
- Import late-success evidence: Xvfb delivers both cancellation and successful file-list results after close. Both paths discard the result before file loading or Store access; `linux-keychain-gtk` passes.
- FR-02 import write-failure evidence: Xvfb invokes the actual import save handler against a temporary Vault with SQLite triggers rejecting metadata, private or passphrase writes. Each failure retains source/name/selection/passphrase and shows an error without success Toast; the Vault remains empty. Removing the trigger and retrying creates exactly one complete key. `linux-keychain-gtk` passes all six cases. Earlier notes that import write-failure GTK coverage is absent are superseded by this evidence.
- FR-02 key details: Linux uses `hb_vault_update_key_details` to update name/comment/confirm on the current live record atomically, preserving newer certificate fields and secrets and rejecting deleted keys. The existing macOS `hb_vault_update_key_metadata` call remains compatible and preserves comments; macOS comment editing is unchanged. Core tests cover rollback, certificate/secret retention, legacy API compatibility and tombstone rejection. Linux build, Keychain GTK and i18n pass; detail-editor GTK failure/deletion coverage is recorded below.

- FR-02 clear-passphrase evidence: Xvfb injects a SQLite secret-update failure through the Linux handler, verifies no success Toast, retains the button and saved passphrase, then verifies retry hides the button and preserves the private key. Build, Vault, Keychain GTK (seven cases) and i18n pass.
- Detail-editor GTK evidence: injected metadata write failure retains name/comment/confirm and selection, emits no success Toast and preserves stored fields. Deleting the key before another save rejects the edit and leaves its tombstone intact. `linux-keychain-gtk` passes eight cases. Historical full suite: 33/34 due to the share fixture issue attributed below; see the latest checkpoint for current results.
- Share baseline attribution: concurrent repetition reproduced four failures with a dropped DELTA but zero SNAP_REQ or snapshots. PTY combined the final echo/output into one frame, so no later dseq revealed the gap (share protocol section 5). The fixture observes the drop before producing a later frame, then requires a request, snapshot and full VT equality within the existing 3.5s limit. No production protocol change; 20 concurrent repetitions passed.

- CertificateFile coverage correction: the parser test was not called from main. It is now executed and verifies imported auth=cert, IdentityFile and CertificateFile in the Vault; hostio passes.
- Previous checkpoint regression: Linux build succeeded; full Meson suite passed 34/34 including i18n and Xvfb Keychain integration (eight cases). Subsequently, CertificateFile test activation and import assertions passed hostio separately. Share passed 20 concurrent repetitions before the full run. At that checkpoint, certificate Vault import UI and generated-key failure coverage were open; subsequent entries record their implementation and GTK evidence. Secret Service fallback/migration, FIDO2 hardware and full SSH controller acceptance remain open.
- Generated-key GTK evidence: metadata/private write failures retain form values, selection and confirmation, restore controls and leave zero Vault records; retry creates one complete key. A successful late worker result after close is discarded without Vault access and releases the dialog. Store and worker-dialog ownership are explicit. Build, Vault, i18n and Keychain GTK (11 cases) pass.
- Shared certificate attachment: hb_vault_attach_key_certificate validates signature, current validity and the current live key public value inside one transaction; rollback preserves metadata/secrets and tombstones cannot be restored. Certificate tests cover failed write, retry, mismatch and deleted key. Bounded regular-file certificate reading is shared by SSH and Linux import. macOS CertificateStorage uses the same attachment API; macOS build/tests require a Mac and are unverified here.

- Linux certificate UI: enabled native file import rooted at ~/.ssh, matching-key selector and principals/UTC expiry/CA details. Closing the owning window discards late chooser results. Save failures retain selection/certificate; GTK tests use real Vault SQLite failure injection, successful retry and deletion rejection. HostForm accepts a valid attached Vault certificate without requiring a duplicate file path. Build, certificate, Vault, i18n and Keychain GTK (13 cases) pass; native chooser end-to-end, host form/controller and screenshot acceptance remain open.
- TOTP baseline attribution: the account test regenerated its replay code after setup and password derivation; crossing a 30-second boundary submitted a fresh code while expecting rejection. The test now resends the exact accepted enable code. Two server-accounts repetitions pass; production TOTP behavior is unchanged. Token check also passes.

- Latest certificate-import checkpoint: full Meson regression passed 34/34 (zero skips), including certificate/Vault/SSH, i18n, server-accounts and Xvfb Keychain (13 cases). Token verification passed. Commits: generated-key ownership 6c990ba, shared atomic certificate attachment 410ee41, Linux import 60094bc, exact-code TOTP fixture a459ee7. Native chooser-to-SSH controller acceptance, prototype captures, macOS build/runtime and FIDO2 hardware remain unverified; phase 2 stays in progress.
- Linux connection adapter: `linux-conn` uses a real temporary Vault to cover live key/certificate mapping, delete/undo, missing-key refusal, certificate-file ownership and missing-certificate fail-closed. Tombstones and non-key records are refused before reading undo-retained secrets; targets and jumps share this adapter. Build and three adapter cases pass; full controller/sshd acceptance remains open.
- Real sshd CertificateFile evidence: valid certificate plus identity file succeeds; expired, wrong-principal, untrusted-CA and missing certificate files fail with AUTH and no secret prompt. The raw key is separately authorized, verifying no fallback to raw-key auth. ssh, certificate and linux-conn pass. Full Linux chooser/controller integration remains open.
- Host editor current-key validation: pre-save validation checks live Vault key type/existence for key and certificate auth. Xvfb covers missing identity/certificate, valid attached certificate without duplicate path, deletion rejection even with a file path, undo, missing IDs and ask mode. Linux build, linux-host-form-gtk, linux-conn and i18n pass; full save/connection and native chooser acceptance remain open.

- Latest host/certificate checkpoint: build succeeds; full Meson suite passes 36/36 with zero skips, including linux-conn, linux-host-form-gtk, Keychain GTK, SSH, certificate and i18n. Design token verification passes. Commits: 6d0f62f, 78fa8e0, a3a35dc. Adapter and pre-save validation coverage do not establish full native chooser/controller-to-sshd acceptance; phase 2 remains in progress.
- Certificate pre-use confirmation: auth=cert honors key.confirm on target and jump hosts before reading secrets, alongside auth=key. Deleted keys/hosts are excluded. linux-conn covers target/jump, key compatibility, deletion and disabled confirmation; build, host-form GTK and i18n pass.
- SSH callback isolation: TOFU, changed-key, password and pre-use confirmation replies carry attempt, dialog and session identity. Restart/cancel/session transfer invalidates them before closing UI and wipes pending password/passphrase/hostkey data. Old callbacks cannot mutate a later prompt; remembering is enforced at the sink. Headless tests cover stale identities, remember policy and secret cleanup. Build, linux-conn (nine cases), GTK suites and i18n pass; full animated-dialog/controller integration remains open.
- Connected credential persistence: Linux checks current owner existence/type/tombstone and ask policy before saving remembered credentials; failed writes show feedback and always erase temporary secrets. linux-conn injects password/passphrase write failures, checks retained original secrets, retry, deletion and missing owners. Metadata fill skips deleted/non-key records. Linux build, linux-conn (11 cases), GTK suites and i18n pass.
- Regression caveat: the post-callback-isolation full run was 35/36, failing ProxyJump bulk output at its 30s deadline with missing END/EXIT. Three concurrent SSH reruns passed; cause is unresolved and this is not recorded as a fixed baseline.

- Latest authentication checkpoint: Linux build and full Meson regression passed 36/36 with zero skips after 177eb46, including linux-conn (11 cases), GTK suites, SSH and i18n. Design token verification passed. Commits dd9046f, 1d616d5 and 177eb46 cover certificate confirmation, stale-reply isolation and credential-write failure handling. The earlier ProxyJump bulk timeout remains unrooted despite this passing run; full controller acceptance remain open.

- Buffered-session checkpoint (e48cfd5, 9a417a6): optional transport readiness reports buffered plaintext/EOF without consuming bytes before polling; SSH preserves outbound ownership and counts actual socket readiness for keepalive activity. A silent-socket fixture reproduces the former hang and verifies exact output, VT tail and exit status for empty, partial, full and multiple 64 KiB batches. Build and full Meson regression pass 42/42 with zero skips; design tokens and whitespace checks pass. Earlier ProxyJump/OS-probe intermittent timeouts are not conclusively attributed to this defect; isolated OS-probe mode and unchanged-deadline timeout counters remain available. macOS runtime, real Secret Service/Wayland, FIDO2 hardware and full chooser/controller acceptance remain open; phase 2 stays in progress.

- Secret Service 与私有文件的优先级、错误处理以及已有库密钥验证由当前 Linux DEK 和 linux-store-keyring 用例覆盖。

- Reconnect cancellation: the Linux reconnect strip now stops an active attempt as well as its timer, invalidates dialog replies, clears temporary credentials/input and suppresses queued controller events. Session/VT ownership is retained for history; an immediate retry waits for worker exit before stealing the VT. The real-thread linux-conn fixture verifies cancellation of a blocked host-key reply, stale password-reply rejection and retained ANSI history, including the pre-session retained-VT case. Build and Linux/lint suites pass 10/10. This does not establish full reconnect GTK/Wayland acceptance or G7 replay semantics; the existing offline buffer still needs the explicit replay/identity contract. The previous Secret Service checkpoint full regression passed 43/43 with zero skips.

- G7 shared foundation: added a memory-only, locked 16 KiB offline-input queue with revision/route validation, overflow feedback and once-only consumption; ordered actual SSH jumps/target host+port+user have a shared SHA-256 identity API. Build and `offline-input` tests pass. Linux replay UI is still pending in this checkpoint; macOS retains its existing Swift queue and must migrate or verify semantic equivalence when this API changes. No G7 end-to-end acceptance is claimed.

- Linux G7 recovery checkpoint: replaces automatic reconnect flush with explicit confirmation/discard and shared locked 16 KiB queue. A changed actual ordered SSH route clears input; queue/context revisions and current session invalidate stale approval. Replay bypasses broadcast, and terminals with pending input reject incoming broadcast. Ten live-transport cases cover no automatic flush, once-only delivery, discard, connecting/ended/replaced session, route/queue/context changes, sensitive input and closed transport. Xvfb production-terminal tests cover current versus stale clipboard delivery, permission/mode/session changes, disposal and finalization. Queue currently retains committed text/basic control bytes; extended keys, bracketed-paste behavior, real sshd reconnection, IME/Wayland and prototype acceptance remain open, as does macOS shared-queue adoption or semantic equivalence. G7 and phase 2 remain in progress.
- G7 validation result: build and full Meson regression pass 46/46 with zero skips after Linux recovery and clipboard lifetime changes. Design-token verification passes all six app skins and nine terminal themes (eight current plus legacy compatibility); git diff whitespace checks pass. These automated results do not close the outstanding platform and real reconnect acceptance above.

- G7 guarded enqueue: shared `hb_session_write_guarded` now samples input context and appends under the same VT/session locks. Stale, sensitive, connecting and ended approvals queue nothing; successful enqueue invalidates approval and bypasses heuristic history. Ordinary queued input also invalidates old approvals. Linux uses a locked copy and clears its original buffer only after acceptance. `offline-input`, `session-net`, `session` and `linux-offline-replay` pass 4/4; the Linux fixture includes a deterministic sensitive transition after the last page check and verifies retained bytes/no delivery (11 cases total). Acceptance means local enqueue, not remote delivery, and cannot freeze remote application state.
- MAC-G7-ATOMIC-01 (进行中): `macos/Sources/Harbor/OfflineInputBuffer.swift` still replays typed key/unichar/paste/raw events through individual session APIs after a UI context check. It must adopt the guarded enqueue contract with encoding that preserves current VT key/bracketed-paste semantics, or gain an equivalent atomic batch API and tests. Blockers: typed-event encoding is not exposed as a shared batch operation; AppKit execution/build validation requires macOS. Linux is wired in this API change; no dual-platform G7 acceptance is claimed.
- G7 atomic-enqueue validation (`c048820`): Linux build and full Meson regression pass 46/46 with zero skips. `scripts/ui-verify/check_tokens.py` passes six app themes and nine terminal themes (eight current plus legacy compatibility); whitespace checks pass. This confirms automated regression only; MAC-G7-ATOMIC-01, extended-key/bracketed-paste encoding, real SSH reconnect, IME/Wayland and prototype comparison remain open.

- G7 typed replay checkpoint: shared hb_vt_encode_input and hb_session_write_events_guarded validate the complete key/unichar/paste/raw batch, encode with current VT modes and enqueue under the same context locks. Invalid events, stale approval or allocation failure send no prefix; the locked original queue clears only after local acceptance. Linux captures arrows, function/control/modifier keys, paste boundaries and IME commits without broadcast. Shared queue validation/overflow tests, live-transport batch tests, twelve Linux replay cases and two Xvfb production-terminal dispatch cases pass with i18n (5/5 registered tests).
- MAC-G7-ATOMIC-01 source follow-up: macOS now binds the shared ordered-route identity and retains only descriptors/counts in Swift; input payloads and typed key values live in the shared locked queue. Replay passes the originally confirmed core snapshot to the guarded batch API; stale/failed batches remain available. Added Swift invalid-input, route-change and stale-context tests. The earlier missing typed API blocker is resolved in source; this Linux machine has no Swift/AppKit toolchain, so Mac compilation and runtime tests remain required and the item stays 进行中. Linux real SSH disconnect/reconnect, native IME composition, Wayland and prototype acceptance are still pending; phase 2 is not complete.
- G7 typed replay final validation: Linux build and full Meson regression pass 46/46 with zero skips. Token verification passes six application skins and nine terminal themes (eight current plus legacy compatibility); git diff whitespace checks pass. These results cover shared/Linux automation only; Mac build/runtime, real SSH recovery and native IME/Wayland/prototype acceptance remain pending.

## 2026-12-09 计划实施：验收工具校正

- 本轮检查锚点：2ea1c4cdfa68e9ab0c7a9003c6ae4aba39a4d264，工作区另有 core/Windows 未提交修改；未将其纳入本轮变更。
- 沿用本表，不建立第二份状态数据库；新计划入口为 linux-parity-matrix.md。旧的 11 场景截图记录仅能证明图片产出，不能证明对应场景已建立。
- 已修正截图导航 keys/known_hosts/share/appearance；列表、Sessions 和 New Tab 缺少驱动，明确保留 blocked，不再回退拍摄 Hosts。有效导航也仅属 smoke，数据夹具、真实状态断言和视觉比较仍待实现。
- 报告使用实际提交、工作区状态和 diff 统计；默认 acceptance 模式不会将未验证 PNG 当作通过。显式 --smoke-only 只检查全部请求的截图产出；任一失败/blocked/皮肤失败均非零退出，旧 PNG 不可掩盖未产出。
- LIN-TEST-01 保持进行中：下一步接入隔离 Vault 解锁和场景状态确认，然后为每个场景绑定夹具/行为/视觉断言。Sessions 仍缺侧栏实现；hb-session-page 是终端页接口，不是 Sessions 列表。

- LIN-TERM-01 批量视口读取：Linux 渲染改用现有 hb_vt_copy_cells（macOS 也使用该接口），复用 cell 缓冲，并在处理选区/查找与 Pango 绘制之前释放 VT 锁。未新增 core ABI；计划里的 hb_vt_snapshot 名称应理解为批量快照能力。Xvfb 生产终端测试覆盖历史宽字符/组合字符、备用屏幕、resize 与缓冲复用；vt / linux-terminal-input-gtk / linux-capture-gates 定向 3/3 通过。行级布局缓存、像素一致性、性能和 Wayland 验收仍待完成。

- 本轮验证：构建通过；完整 Meson 回归 47/47 通过，零失败、零跳过；Linux CSS token parity 通过（6 app skins / 8 terminal themes）；git diff --check 通过。新增 linux-capture-gates 覆盖部分失败、皮肤失败、空任务、旧图残留和 capture/acceptance 区分。终端测试验证批量视口数据，不构成 GPU 性能或完整像素验收。全计划仍在进行中。

- LIN-TERM-01 布局缓存：Linux 复用按文本/字形属性索引的 PangoLayout LRU；最多 512 项、256 KiB 文本，单条超过 4096 字节不缓存。颜色和位置在绘制时传入，字体、Pango context serial、会话替换和 dispose 清理缓存。这里的字节上限是文本预算，不是 Pango 总内存指标。新增真实 GTK/GSK/Cairo 回归覆盖上下文/字体失效、LRU 淘汰、容量限制、会话清理，以及颜色/透明度/粗斜体/下划线/删除线下缓存与新建布局的像素一致性。构建和 Linux suite 12/12 通过、主题令牌与 whitespace 检查通过。当前是文本 run 布局缓存；整行 RenderNode 缓存、实际吞吐/内存基准、完整终端像素与 Wayland 验收仍待完成。

- LIN-TERM-01 可复现微基准：source scripts/env.sh 后运行 GDK_BACKEND=x11 GTK_A11Y=none xvfb-run -a build/linux/tests/test-linux-terminal-input --benchmark-layout。环境 x86_64 Xeon E5-2690 v3、GTK 4.14.5、Pango 1.52.1、Xvfb（无 DRI3）；每样本 10000 次文本排版并读取像素尺寸。预热后重复24行：cold 418824 us / cached 6522 us；唯一输出：cold 401072 us / cached 403494 us，缓存最终512项/36352文本字节。cold 是当前代码每次清理缓存，不是旧版本二进制；上述单轮数据不构成完整吞吐、GPU帧率或总内存达标证据。

- LIN-TERM-21 逻辑像素与行高修正：Pango 字号改为 absolute size（逻辑 px），默认初始化同路径；行高为 font_px × line_height，保留小数。10/13/20px × 1.2/1.5/2.0 与 96/192 DPI 的布局测试通过，非有限参数回到默认。宽字符只在 ink 越过两列/行高时等比缩小，不放大或横向拉伸；中日韩正常/紧缩单元格 GSK 边界测试通过。URL 下划线定位到实际行内。构建、Linux 12/12、令牌/whitespace 检查通过；GDK_SCALE=2 的5项渲染单测通过并注册为 linux-terminal-render-2x。该测试覆盖 GTK/GSK 组件，不等于真实显示器2×/Wayland/分数缩放端到端验收；混排逐列定位与完整 CJK/emoji 像素验收仍待完成。

- LIN-TERM-21 字体偏好：新增 hb-font.h 供终端/设置预览复用，system/ui-monospace/Monospace 解析为本机等宽；SF Mono、Menlo、Fira Code 保留声明回退链，未知名称交给 Pango。设置页回填保留本机未安装字体，避免随后修改其它设置时覆盖同步名称；system 显示本地化标签但模型保存稳定标识。真实 GTK 下拉控件和生产终端测试覆盖别名、重复回填、缺失名称、字号/行距保持、显示标签与模型分离；1×/2× 和 i18n 定向3/3通过。未证明跨发行版字体匹配顺序或主题卡完整一致性，FR-21保持进行中。
- LIN-SHARE-01 / LIN-TERM-21：共享观看页监听 settings 变更，原位更新字体、行距、光标与主题，释放 settings 对象，替换旧主题CSS类并重新计算 letterbox 尺寸（小数向上取整）。观看页始终禁 OSC52；dispose 断开设置/终端/服务信号，取消提示计时并只释放 peer 一次。linux-share-settings-gtk 使用真实 Vault、GTK 与 VT，替代 store 信号源和 peer 服务；覆盖无关变更忽略、原终端/内容/远端网格保留、禁剪贴板、取整、重复dispose及保留子控件的迟到信号。该测试不等于真实 relay 跨端验收。
- 本轮最终验证：构建通过；加入共享设置测试前全套48/48通过；最终 Linux suite 14/14通过，Linux token parity（6皮肤/8终端主题）通过，git diff --check通过。全计划仍未完成；Sessions、真实场景验收、同步增量与远程桌面等原有缺口保持开放。


## 2026-12-09 最新实现检查点（工作区，未提交）

以下记录更新上方当前状态；此前按时间追加的检查点保留为历史证据，旧的“Sessions 未实现”和“音频仅 Apple”描述已被本检查点取代。

- **Sessions**：已实现专用列表与侧栏/命令面板入口，复用卡片保留焦点；通过真实会话状态聚合 Workspace。关闭前复核稳定 ID 与页面，运行会话确认，迟到确认不能关闭替换对象。linux-sessions-gtk 的四个场景覆盖真实本地 shell、确认/取消、过期关闭、布局、Workspace 与空态；与 rd-rdp 的定向回归 2/2 通过。混合远端会话及原型验收仍开放。
- **终端**：批量 VT 视口、有界 Pango 缓存、字体/行距和 1×/2× 组件测试已落地；补齐 OSC8 Ctrl 点击、拖动取消、URL 与宽字符/组合符的列映射，修正最旧历史可达性。BEL 改为 180ms 边缘提示，保留正文；测试覆盖像素、重复提示及释放。微基准仅衡量排版缓存，不等于 G2 吞吐达标。
- **共享观看页**：设置变化原位更新字体、行距、主题与光标，保留终端/网格，始终禁 OSC52；已有 GTK 生命周期测试，真实 relay 跨端验收仍开放。
- **Linux 音频**：新增 PulseAudio 异步 PCM sink，复用 RDPSND 有界格式解析；支持单/双声道 8/16-bit、8–192kHz。会话工具条可静音/恢复，VNC 明示不可用。无服务不阻塞；格式列表必须完整校验后一次性发布，截断及扩展长度越界不会留下部分有效列表。
- **音频证据**：rd-audio-unavailable / rd-rdp / rd-audio-playback 最近一次 3/3 通过，零跳过。隔离 PulseAudio null-sink monitor 检查播放与恢复的不同 PCM 标记，中间至少 400ms 全零静音；此前一次采样为 67584 播放、58607 静音、75840 恢复帧。测试只连接私有空输出设备；不证明物理扬声器、真实 RDP 音频链路或 PipeWire 已验收。
- **明确差距**：PulseAudio 服务重启恢复已补齐并通过私有服务测试；真实 RDP 音频链路、物理输出与 PipeWire 仍待验收。同步 TLS/Pinning 与历史/日志增量、FIDO2 硬件、完整 SSH/Workspace/SFTP/RD 交互、跨端共享/通知、原型视觉、Wayland/IME/缩放、性能及发布包验收继续保持开放。各阶段均未整体验收完成。

- **历史回归失败（已由下方记录更新）**：当时工作区构建通过，完整 Meson 回归为 51/52 通过、1 项失败；SFTP 单独复测再次失败。失败位于 `core/tests/test_sftp.c:1177`，并发传输及校验后最后一次 `realpath` 请求未满足成功断言；根因尚未确认。当前基线不得标为全绿，FR-05/FR-19 保持进行中，优先定位修复后重新验证。上述音频与 Sessions 定向通过结果仍有效，但不替代完整回归。


## 最新验证与目标预期（2026-12-09，工作区）

- **历史完整基线**：构建通过；最近完整 Meson 回归为 **52/53 通过、1 项 server 失败，零跳过、零超时**。失败在 `server/tests/test_server.c:1278` 附近：五次错误认证后恢复码轮换请求返回 200，预期 429，并引发 error/retry_after 两项关联断言失败。根因未确认，不将当前基线标记为全绿。结果见 `/tmp/harbor-linux-final-regression.txt`。
- **SFTP 修复**：Unix 会话唤醒使用管道，改用 read 排空，Windows 保留 socket recv；关闭 keepalive 时负等待值转为有限等待，避免违反 hb_net_wait 契约。新增空闲唤醒回归修复前 23 项检查中 8 项失败，修复后 23/23；原并发传输回归 22/22。修复后曾完整通过 52/52，最近 53 项回归中的 SFTP 也通过。GTK 双栏、重置及迟到回调仍待独立验收。
- **音频恢复**：同一个 PulseAudio 输出对象在服务重启后定时重新连接，保留静音状态，丢弃断线期间 PCM，关闭时停止事件循环并释放重试计时器。私有服务重启测试修复前无法恢复写入，修复后通过；monitor 验证静音与恢复后的实际 PCM。测试先等待录音器产生数据再计时，未放宽静音断言。最新完整回归的 rd-audio-playback 通过。
- **完成度口径**：Linux 已具备主要业务模块，主题、安全存储、认证接线、终端、Sessions、离线输入恢复及音频等已有实现和分层测试；完整行为、视觉及环境验收仍未收口。不以测试用例通过率代替 PRD 功能完成率，也不提供缺少逐项权重依据的总体百分比。
- **后续目标顺序**：先查清当前失败并建立稳定测试基线；完成主机/认证/Workspace/SFTP/RD 的真实交互闭环；补齐同步 TLS/Pinning、独立服务器配置及历史/日志增量；完成跨端同步/共享/通知；最后完成原型场景、X11/Wayland、中文 IME、缩放、性能、deb/AppImage 安装升级验收。各项仍按本表证据升级状态。
- **交付标准**：适用 PRD 行为逐项有实现和验收证据；真实错误/取消/重试及持久化安全通过；视觉差异有明确依据；平台环境矩阵和发布门禁通过。当前尚不能宣称 Linux 已与 macOS 全面对齐。


## 2026-12-09 同步 HTTP 凭据边界修复

- LIN-SYNC-01：与 macOS 一致，仅认证请求和登出请求携带 Bearer token；登录、注册、恢复等未认证请求不发送已有账号 token。HTTP 请求完成、取消和失败时释放消息与错误对象；缺失服务器地址回调失败。
- linux-sync-http 使用实际 loopback HTTP 服务验证五类未认证路径、认证请求、登出、缺失地址及预取消请求，定向 1/1 通过；构建与 diff 检查通过。TLS 1.3、SPKI Pinning、重定向边界与配置界面仍未完成，本项不据此升级为通过。
- 修复前最新完整回归为 54/55：server 与 SFTP 通过，share-relay 在背压场景的普通观看端收到 30/41 帧（test_server_share.c:1533），原因待定位。该记录更新之前的 52/53 基线，不能宣称完整回归全绿。


## 2026-12-09 Relay 背压测试基线修正

- 原夹具在每个 256 KiB DELTA 后只 pump 5ms，未保证对照观看端及时消费；并行负载下对照端也会积压，其 DELTA 被丢符合有界队列协议。改为逐帧确认对照端收到后继续发送，慢端仍不读取；保留慢端丢 DELTA、完整收到 SNAPSHOT 和对照端收到全部 41 帧的断言，增加 40 次逐帧断言。未改变服务端队列阈值或丢帧策略。
- 构建及完整 Meson 回归 **56/56 通过，零跳过、零超时**；share-relay 34.52s，server、SFTP、Linux GTK 与 i18n 同时通过。日志为 build/meson-logs/testlog.txt。此记录取代上方历史失败基线；功能、原型及环境验收缺口仍按表保持开放。


## 2026-12-09 同步服务器地址规范化修复

- LIN-SERVERCFG-01 / LIN-SYNC-01：修复省略端口的 HTTPS 地址被拼为 :-1、IPv6 方括号丢失；通过 GUri 重建地址，保留编码路径并移除尾随斜杠。拒绝用户信息、查询串、fragment、超长地址及非回环 HTTP，与 macOS 地址安全边界对齐。
- 新增地址回归在修复前复现 :-1 错误，修复后通过；实际 loopback HTTP 请求使用规范化结果，覆盖凭据发送与取消。构建通过，linux-sync-http 和 i18n-coverage 定向 2/2 通过，diff 检查通过。本轮未重跑全套；上一轮完整回归为 56/56。TLS 1.3、Pinning、重定向及独立服务器配置仍待完成。


## 2026-12-09 同步与共享重定向边界

- LIN-SYNC-01 / LIN-SHARE-01：同步 HTTP、账号 WebSocket、共享 REST 与 owner/member/guest WebSocket 请求统一检查重定向目标。按初始 scheme/host/有效端口限制同源，阻断跨主机、端口变化、TLS 降级和带用户信息的跳转；每一跳重新检查。
- linux-sync-http 的真实双服务夹具覆盖 301/302/303/307/308、GET/POST、同源后跨源跳转链，确认跨源目标零请求；WebSocket 握手覆盖五种跨源状态码，确认目标零请求。默认端口、主机大小写、TLS 降级及用户信息边界有策略测试。libsoup 保留自身对 POST 307/308 不自动重放的行为，未声称与 macOS 全部重定向行为一致。
- 构建通过；linux-sync-http、linux-share-settings-gtk、i18n-coverage 定向 3/3 通过；补充 WebSocket 夹具后 linux-sync-http 再次通过。TLS 1.3、SPKI Pinning、信任管理 UI 与完整跨端验收继续开放。本轮未重跑全套。


## 2026-12-09 同步凭据本机加密存储

- LIN-SYNC-01 / LIN-KEY-01：移除 Secret Service 不可用时新建明文 sync.key 的回退。同步凭据使用已解锁 Vault 的 DEK 和 XChaCha20-Poly1305 加密，按本机 secret 名称绑定关联数据，保存于不参与对象同步或备份导出的本机元数据；Secret Service 可用时仍保存副本。加密保存失败阻止登录成功交接并报告保存失败。
- 旧 sync.key 仅接受当前用户所有、私有权限、普通文件，限制 64 KiB 且不跟随符号链接；验证负载并成功写入密文后才删除旧文件。密文损坏或数据库读取失败不回退明文。登出清理本机密文，完整 Vault wipe 同时移除；文件删除失败及密文删除失败仍报告日志，故障下清理的完整 UI 闭环仍待补齐。
- core Vault 测试覆盖重开、关联数据隔离、写入故障保持旧值、删除、完整擦除和真实备份导入不携带本机凭据；Linux 使用真实临时 Vault 和受控不可用 Secret Service，覆盖保存/恢复、迁移故障/重试、损坏拒绝回退、权限/符号链接/超大旧文件。真实桌面 Secret Service 验收仍开放。
- 构建通过；完整 Meson 回归 **57/57 通过，零跳过、零超时**，包括新增 linux-sync-credentials、Vault、备份、同步 HTTP、GTK、share-relay 和国际化检查。TLS 1.3、SPKI Pinning、跨端与环境验收未因此关闭。


## 2026-12-09 退出后阻止旧凭据回退

- LIN-SYNC-01：退出时以加密空值替换本机凭据，作为持久化退出标记，阻止 Secret Service 清理失败后的旧副本或遗留文件回退。成功重新登录才覆盖该标记。完整 Vault wipe 仍清除本机元数据。
- 新增回归修复前复现旧 keyring token 被恢复，修复后验证重开 Vault 仍拒绝旧副本、重新登录可替换标记。构建及 linux-sync-credentials、linux-sync-http、vault、i18n-coverage 定向 4/4 通过。标记写入失败时目前仅日志告警，该错误 UI 与恢复闭环仍开放；本轮未重跑全套。


## 2026-12-09 退出清理失败反馈与重试

- LIN-SYNC-01：core 退出不再忽略账号元数据删除错误；Linux 无论普通退出或擦除退出都清除账号关联。持久化失败仍停止当前同步、取消请求并擦除内存 token/VK，同时在账号页显示错误与重试入口。擦除失败在当前进程中保留待擦除状态，重试继续原擦除操作，通知不再错误声称擦除成功。该待擦除状态尚未跨重启持久化。
- 修复首次未登录账号页因默认 built_for 状态而跳过构建；错误标签支持换行，状态更新保留表单输入，重试成功隐藏错误及按钮。
- 真实 SQLite 故障测试覆盖元数据/退出标记写入失败、取消请求、清除内存凭据、恢复权限后重试，以及普通退出保留主机和擦除重试删除主机。Xvfb GTK 测试覆盖首次表单、错误显示、输入保留及重试按钮。构建及 linux-sync-credentials、linux-account-errors-gtk、linux-sync-http、sync、i18n-coverage 定向 5/5 通过；本轮未重跑全套。磁盘持续不可写时的跨重启恢复、真实 Secret Service、TLS/Pinning 及完整平台验收继续开放。


## 2026-12-09 同步 WebSocket 迟到握手隔离

- LIN-SYNC-01：握手请求持有服务引用并绑定账号 generation 与连接 attempt；退出或替换连接后，迟到成功只关闭旧连接，迟到失败不恢复重试计时器，也不覆盖新连接的 connecting 状态。
- 真实 loopback WebSocket 夹具覆盖成功/失败与退出/替换四种组合，等待生产回调完成而非固定延迟。构建、linux-sync-http 与 i18n-coverage 定向 2/2 通过；完整跨端同步及 TLS/Pinning 验收仍开放。


## 2026-12-09 Linux 独立同步服务器配置

- LIN-SERVERCFG-01：账号页将服务器编辑移入独立对话框；保存仅原子写入当前数据目录的 sync-server.json（0600），不认证、不修改 Vault 同步对象；取消、非法地址与写入失败保留原地址及草稿，普通退出和擦除退出均保留配置。
- 登录、注册和恢复均使用已保存的规范化地址；服务层拒绝已登录、账号操作进行中或过期弹窗地址，避免切换服务器期间提交错误身份。旧安装在读取凭据前迁移账号地址，Secret Service 暂不可用时仍保留原服务器。
- linux-sync-server 使用临时真实文件/Vault 和 loopback HTTP 覆盖持久化、隔离数据目录、迁移、异常文件、写入失败及三条认证路由；linux-account-server-gtk 覆盖实际 GTK 对话框取消、保存/重试、输入保留、只读状态和关闭页面生命周期。libadwaita 1.5 的测试等待实际呈现帧后点击。
- 构建及完整回归 61/61 通过，零跳过、零超时；最后统一认证请求的规范化地址后，linux-sync-server、linux-account-server-gtk、i18n-coverage 定向 3/3 通过。主题 token 与 whitespace 检查通过。证书管理/TLS Pinning、原型视觉和 Wayland 验收仍开放，未将整个 FR-11 标为通过。


## 2026-12-09 同步 HTTP 账号代次隔离

- LIN-SYNC-01：HTTP 请求绑定发起时的账号代次，旧响应在解析与执行 unauthorized/device_revoked 前被拒绝；迟到设备/TOTP 响应不影响新账号，pull/push 仅释放旧上下文。当前登录失效也完成取消回调与操作计数清理，避免配置和重新登录被卡住。
- 简单账号操作在回调结束后释放设备列表/TOTP 数据并持有服务引用；失败操作不向调用方交出恢复码。真实 loopback 测试先复现旧响应被接受，修复后覆盖旧成功、旧 unauthorized、旧 wipe 吊销、旧 TOTP 与当前 unauthorized。
- 构建及 linux-sync-server、linux-sync-http、linux-sync-credentials、linux-account-server-gtk、linux-account-errors-gtk、i18n-coverage 定向 6/6 通过。本轮未重跑全套；设备列表 UI 状态与页面生命周期仍待修复。


## 2026-12-09 Linux 设备列表与吊销生命周期

- LIN-SYNC-01：设备列表区分首次加载、空列表、已有设备和失败；空列表不循环请求，失败保留旧列表并提供重试。切换账号、服务器或同账号的新登录代次时清空旧列表，丢弃旧请求；关闭页面后迟到回调不再触碰控件。整批校验服务器响应，异常数据不冒充空列表。
- 吊销确认固定原账号与设备，拒绝当前设备及过期控件；等待真实吊销结果后刷新。失败保留远程擦除选项并允许重试，重复点击不重复发送。修复原确认回调释放上下文后继续读取页面的内存错误。
- linux-account-devices-gtk 使用真实 GTK/Vault 与可延迟回复的 loopback HTTP，覆盖加载/空态/重试、异常响应、账号切换、乱序回复、吊销失败重试、关闭弹窗和页面销毁。构建与完整 Meson 回归 62/62 通过，零跳过、零超时；日志 build/meson-logs/testlog.txt。真实跨端吊销、原型视觉与 Wayland 验收仍开放。


## 2026-12-09 同步范围原子保存

- LIN-SYNC-01：同步范围偏好、历史/日志回填和重新开启时的游标重置放入同一 Vault 事务；任一步失败回滚数据库及内存设备计数器，保留旧选择和待处理记录。关闭前封存已选择同步的修改也纳入该事务，避免失败后留下半写入状态。
- SQLite 故障回归在修复前产生 34 项失败；修复后覆盖历史/日志开启及关闭时的偏好写入、第二条回填、游标写入失败，核对旧状态、重开数据库和重试后唯一记录。构建及 sync、vault、backup、linux-sync-credentials、linux-sync-server、i18n-coverage 定向 6/6 通过。Linux 历史/日志开关接线和跨端平台验收仍开放，本轮未重跑全套。


## 2026-12-09 同步范围变更的轮次隔离

- LIN-SYNC-01：同步 HTTP 请求绑定发起轮次的取消句柄；范围保存成功后取消旧轮次并重新拉取，迟到 pull/push 只清理上下文，不再覆盖重置后的游标或影响新轮次状态。保存失败及选择未变时保留正在进行的同步。
- 真实 loopback 延迟响应测试在修复前复现开启历史同步后从错误游标 43 拉取；修复后从 0 开始，并覆盖 SQLite 写入失败、未改变选择、取消与新轮次正常完成。
- 构建及 linux-sync-server、linux-sync-http、linux-sync-credentials、linux-account-devices-gtk、sync、i18n-coverage 定向 6/6 通过，零跳过、零超时。本轮未重跑全套；历史/日志界面开关、跨端与环境验收继续开放。


## 2026-12-09 Linux 历史与日志同步开关

- LIN-ACTIVITYSYNC-01 / LIN-SYNC-01：账号页提供独立且默认关闭的 history / logs 开关，复用共享 core 的加密回填、删除墓碑和范围持久化。保存失败恢复原选择并显示错误，重试成功清除错误；失效控件不能修改新页面或退出后的账号状态。仅启用范围内的本地活动触发登录合并询问。Shell 历史页提供账号与同步入口，移除不可用占位。
- linux-account-scope-gtk 覆盖默认关闭、独立切换、SQLite 写入故障、重开数据库、保留旧控件及合并条件；由真实界面开启后生成的密文在另一 DEK 的 Vault 中用同一 VK 解密恢复，上传正文不含历史或日志标记明文。该证据是 Linux GTK 与共享协议集成，不代表真实 macOS↔Linux 网络互通验收。
- 构建和完整 Meson 回归 **63/63 通过，零跳过、零超时**；Linux token parity（6 套应用皮肤 / 8 套终端主题）及 diff 检查通过。日志为 build/meson-logs/testlog.txt。TLS/Pinning、跨端、原型与 Wayland 验收仍开放。

## 2026-12-09 Linux 同步与共享 TLS 证书锁定

- LIN-PIN-01 / LIN-SYNC-01 / LIN-SHARE-01：同步和共享 HTTP/WSS 在发送应用数据前要求已协商 TLS 1.3，并验证系统证书信任、主机名及 SHA-256(DER SPKI)。TLS 1.2 可完成握手但不会发送认证头或请求正文；回环 HTTP/WS 保持可用，外部明文地址及跨源重定向被阻断。
- 首次可信连接将公钥指纹写入当前数据目录的私有 tls-pins；按 origin 隔离，HTTPS/WSS 共用，路径不影响身份。同公钥续签保持信任；公钥变化、损坏记录、权限/读写失败均拒绝发送。pin 不进入 Vault、同步或备份，退出及擦除 Vault 不改变信任。重置信任比较用户已查看的指纹；排队请求不能用已重置的旧连接重新建立信任，下一次新请求重新握手。
- 账号配置页新增证书查看和显式重新信任入口，始终绑定已保存服务器，不使用未提交地址草稿；取消为默认动作。失败保留对话框和错误，旧确认不能删除替换后的 pin。重置不绕过系统证书验证。
- transport-tls 使用私有 CA 与独立 OpenSSL SPKI 预期值，验证 HTTP/WSS、公钥续签/变更、错误主机名、自签名、存储失败、旧连接及 TLS 1.2 拒绝；sync-tls / share-tls 通过生产服务入口验证登录、设备、同步请求与 owner/member/guest 握手的错误传递，服务端确认被拒请求未到达。account-server-gtk 覆盖证书对话框取消、过期确认、失败重试与生命周期。服务夹具不替代真实 relay/PAKE 或跨端验收。
- 构建及完整 Meson 回归 **66/66 通过，零跳过、零超时**（本批实现验证）；后续单项运行可能覆盖 build/meson-logs/testlog.txt。真实部署、跨端同步/共享、原型视觉及 Wayland 验收仍待完成，未将整体 FR-11/12 标为通过。


## 2026-12-09 共享启动失败的状态清理

- LIN-SHARE-01：创建请求或 owner WebSocket 握手失败时，先移除会话与共享索引，再通知界面及完成回调；失败回调可立即关闭会话或重试。停止共享复制借用的 ID，避免删除索引后继续使用已释放字符串；旧共享清理不会移除替换共享的会话映射。
- linux-share-tls 修复前复现 TLS 拒绝后仍标记为已共享；修复后覆盖 POST/WSS 失败、失败回调内关闭、同一真实本地终端重试成功及停止通知 ID。构建与该集成测试通过，国际化检查在一次 SIGTERM 中断后单独复测通过。本轮未重跑全套；启动中取消、迟到回调及完整 relay/跨端验收继续开放。


## 2026-12-09 共享启动取消与迟到响应隔离

- LIN-SHARE-01：owner 创建与握手请求持有服务和稳定共享 ID，取消后立即移除索引、解除终端引用并完成一次取消回调；迟到成功连接被关闭。已提交的 POST 等待结果，若取消后才创建成功，向原服务器发送删除请求，使用原账号身份，不触碰替换共享或新账号。远端删除仍受网络与服务器可用性限制。
- 新增 linux-share-lifecycle 的 8 个真实 loopback HTTP/WebSocket 与本地 PTY 场景，覆盖 POST 成功/失败后的取消清理、取消后立即重试、重复启动拒绝、握手中/完成时取消、账号切换，以及成功回调/状态信号内立即停止。终端释放后无迟到接管，服务最终释放，旧服务器验证删除目标和认证头，新服务器零请求。
- 构建及 linux-share-lifecycle、linux-share-tls、i18n-coverage 定向 **3/3 通过，零跳过、零超时**。本轮未重跑全套；共享表单、peer 取消、真实 relay/跨端与平台验收继续开放。


## 2026-12-09 共享加入取消与结束生命周期

- LIN-SHARE-01：member/guest 加入支持取消握手，回调仅完成一次；请求持有服务与 peer 生命周期，成员加入绑定原账号代次。取消或账号切换后的迟到连接立即关闭，不交付观看页；回调与事件中关闭观看页可安全释放 peer。
- 修复结束事件在清空后才判断类型导致连接未关闭：收到结束后撤销 fd/定时器并关闭 WebSocket，保留引擎最后画面直至观看页释放；访客配对码在发请求前校验为六位 ASCII 数字。
- linux-share-lifecycle 现有 19 个 loopback/PTY 场景通过，其中新增 11 个覆盖取消前/中/交接、账号切换、回调和事件内释放、结束后连接关闭、非法配对码。构建及 linux-share-lifecycle、linux-share-tls、i18n-coverage 定向 **3/3 通过，零跳过、零超时**。表单原位重试、共享输入/快照、真实 relay 跨端及平台验收仍开放；本轮未重跑全套。


## 2026-12-09 共享加入表单保留草稿与取消

- LIN-SHARE-01：替换提前关闭的配对码表单，按 PRD/macOS 在原表单校验完整链接与六位 ASCII 数字码；允许粘贴带空白的数字码。连接中禁用重复提交并保留输入，内联/异步失败显示原因并恢复原位重试；真实握手成功后才交付观看页。
- 取消或关闭所属窗口立即撤销请求，迟到成功必须释放未交付 peer；成功/关闭清空链接与配对码，保留子控件的迟到信号不会访问已释放表单。
- 构建及 linux-share-join-gtk、linux-share-lifecycle、i18n-coverage 定向 **3/3 通过，零跳过、零超时**。新增五个 GTK 场景验证非法草稿、两类失败重试、关闭表单和窗口；网络边界为受控异步夹具，真实 WebSocket 由单独 lifecycle 测试覆盖。首个快照等待状态、跨端 relay 与视觉/Wayland 验收仍开放；本轮未重跑全套。


## 2026-12-09 共享观看页等待首个快照

- LIN-SHARE-01：握手成功后先显示连接中与等待提示；首个真实 SNAPSHOT 到达后才显示正在观看与权限，并按当前协作授权开放输入。Resize、PAKE 完成、权限更新及其它 peer 的事件不能冒充首帧。结束时停止等待指示、禁用输入并保留最后画面，迟到事件不能重新启用输入。
- 新增 linux-share-viewer-gtk 两个生产 GTK/终端场景，验证首帧前拒绝键盘输入、快照后协作输入、撤权、结束及首帧前结束；受控 peer 事件不替代真实网络快照与加密 INPUT 接线验收。
- 构建及 linux-share-viewer-gtk、linux-share-settings-gtk、linux-share-join-gtk、i18n-coverage 定向 4/4 通过；修正测试类型警告后重新构建与 viewer 单项通过。未重跑全套；真实共享输入、relay 跨端与视觉/Wayland 验收仍开放。


## 2026-12-10 Linux 共享终端加密输入

- LIN-SHARE-01：补齐 viewer VT 输出到 core INPUT 的生产接线，字符、方向键和粘贴使用当前协作密钥加密后经 WebSocket 发给所有者。首个快照前、撤权、访客及结束后拒绝发送；关闭时解除 VT 回调。远端快照/增量应用期间抑制终端查询应答，避免回送输入和 peer 锁重入死锁。
- 新增 linux-share-input-gtk，以真实 GTK 终端、loopback WebSocket 转发、core owner 与本地 PTY 验证输入解密落地、线上无粘贴明文、撤权/恢复、访客与结束限制以及远端查询。修复前 member 超时，修复后两条场景通过；此夹具不替代部署 Relay 或 Linux↔macOS 验收。
- 当前工作区构建及完整 Meson 回归 **70/70 通过，零跳过、零超时**，包括共享生命周期、TLS、viewer/join、core share、share-relay 和 i18n。工作区还有其它尚未提交的功能，本提交只收录输入接线、对应测试与此记录。跨端、视觉及 Wayland 验收保持开放。另发现 core 访客 PAKE1 早于 hello 发送，待独立修复。


## 2026-12-10 共享访客等待 Relay 身份后配对

- LIN-SHARE-01：core 访客不再在构造时发送 from=0 的 PAKE1；与 member JOIN 一样，收到有效 hello 后才以 Relay 分配的身份排队首帧。忽略无效、重复/更换身份及结束后的 hello，保持帧头与协议 §4.1 一致。
- core share 新增 member/guest 的首帧顺序、帧头/序号、无效身份、重复身份与结束边界回归，修复前复现 26 条失败，修复后通过。Linux GTK 输入夹具也要求 PAKE1 使用正确 from，不再豁免。
- 构建及 share、真实 share-relay、linux-share-input-gtk、linux-share-lifecycle、linux-share-tls、linux-share-join-gtk、i18n-coverage 定向 **7/7 通过，零跳过、零超时**。使用共用 core 的其它平台继承此修复，未在 Mac 上运行；跨端及平台验收继续开放。


## 2026-12-10 Linux 共享引擎定时器对齐

- LIN-SHARE-01：按 PRD/macOS 把 core 返回的绝对 hb_now_ms 截止时刻换算为 GLib 剩余延迟，保留 50ms 下限并限制 guint 范围。参与者消息及引擎 fd 更新后重新安排任务；原先启动时无参与者、后续加入也未设定时器的问题已修正。已有更早任务不被持续消息推迟，停止共享取消待执行任务。
- 新增 linux-share-timers：真实 core 引擎和 GLib source，受控 core 时钟与手动到期调度验证 10 秒周期、30 秒 PAKE 超时、超过 32 位的时钟、逾期下限、重复调度不延后、停止清理和超时事件内释放。修复前复现加入后未启动 timer；修复后三条场景通过。此测试不代表真实网络延迟或跨端性能验收。
- 构建及当前工作区完整 Meson 回归 **71/71 通过，零跳过、零超时**。仅提交本项定时器改动、回归与记录；后续共享列表/卡片加入的异步生命周期、原型视觉、Linux↔macOS 和 Wayland 验收仍开放。


## 2026-12-10 共享列表响应与账号隔离

- LIN-SHARE-01：列表请求持有服务引用并绑定发起时的账号代次、服务器与 token；账号改变后拒绝旧结果。解析前校验响应结构、数组元素、共享 UUID、密文/设备字段及时间类型；错误响应返回失败，不发布部分列表，也不把错误误作空列表。
- linux-share-lifecycle 扩展至 22 个场景：新增真实 loopback HTTP 验证外部释放服务后的请求完成、账号切换拒绝、15 类非法响应（含部分合法列表）、成功重试和合法空列表。服务端夹具明确替换响应体并断言线上正文，避免混入 WebSocket fallback 错误页。
- 构建及 linux-share-lifecycle、linux-share-tls、linux-share-input-gtk、linux-share-timers、i18n-coverage 定向 **5/5 通过，零跳过、零超时**；前一项定时器提交的完整回归为 71/71。本项未重跑全套；列表 GTK 页面关闭/乱序响应、卡片加入取消与迟到交付、原型视觉和跨端验收仍开放。


## 2026-12-10 共享列表页面异步生命周期

- LIN-SHARE-01：GTK 列表请求弱引用页面并绑定账号代次与请求序号，乱序或销毁后的结果不再更新控件。账号改变立即清空旧卡片；隐藏页面使在途列表失效，本机共享状态变更不再反复发起远端 HTTP 请求。
- 同账号卡片加入绑定原窗口与页面代次，连接中禁止重复提交，失败恢复重试；页面隐藏、窗口关闭、账号改变时取消请求，迟到成功释放未交付 peer。旧请求不能清除后来重试的状态；释放页面可重复执行，保留的旧卡片不访问已销毁页面。
- 新增 linux-share-view-gtk 七个真实 GTK 场景覆盖列表乱序/账号切换、页面关闭/重复释放、同步和异步失败重试、离开后返回重试、窗口关闭与账号改变后的迟到成功。服务完成由受控回调驱动，真实网络取消由 linux-share-lifecycle 覆盖。
- 构建及 linux-share-view-gtk、linux-share-viewer-gtk、linux-share-join-gtk、linux-share-lifecycle、i18n-coverage 定向 **5/5 通过，零跳过、零超时**。列表错误/加载展示、设备身份过滤、原型与跨端平台验收仍开放，本轮未重跑全套。


## 2026-12-10 共享列表本机设备识别

- LIN-SHARE-01：按服务端 owner_device 的设备 ID 过滤本机共享，不能与可重复、可改名的设备名称比较。本机共享仍在本机区域显示，同名其它设备继续出现在远端区域。
- 新增 GTK 场景以真实加密 meta 验证本机 ID 排除、同名远端保留及过滤后的空态。构建、linux-share-view-gtk（现八个场景）和 i18n-coverage 定向 2/2 通过；原型视觉及完整跨端验收仍开放。


## 2026-12-10 共享列表加载、重试与加入反馈

- LIN-SHARE-01：共享列表显式展示加载中、服务错误与原位重试；手动刷新失败保留已有卡片，只有成功的空结果显示“暂无可用共享”。账号切换和页面隐藏清理旧状态，旧响应不能覆盖新的反馈。配对码入口按原型置于左侧，刷新位于右侧。
- 同账号卡片加入显示等待指示及取消按钮；取消立即恢复操作，迟到成功释放连接，旧完成不能干扰新一次重试。文案新增英文目录；GTK 十个场景覆盖以上行为及已有生命周期/身份边界。
- 构建及当前工作区完整 Meson 回归 **72/72 通过，零跳过、零超时**。临时 GTK/Cairo 夹具渲染 error/joining 两种 700×500 状态并检查文案/按钮可见，文件在 /tmp/harbor-share-feedback-_h3x4x02；夹具未加载产品皮肤，不作为原型主题或完整窗口验收。
- 仍需对齐真实共享入口（当前 Linux SSH/Local 仍使用终端工具栏，Workspace compact 隐藏该栏）、对应本机空态引导、卡片表面及所有者弹窗；跨端、Wayland 和性能验收继续开放。


## 2026-12-10 共享所有者绑定释放保护

- LIN-SHARE-01：重新绑定会话时移除旧页面销毁回调，由页面对象数据统一持有和释放绑定；销毁后清空数据，避免重连/重复 attach 后再次释放旧绑定。服务事件与通知随绑定一起断开。
- 新增 linux-share-owner-gtk，修复前复现同一页面残留两个销毁回调，修复后验证仅新会话更新按钮/通知、重复 dispose 与销毁后服务事件安全。构建及 owner、sessions、share-lifecycle、i18n 定向 4/4 通过，零跳过、零超时；本轮未重跑全套。


## 2026-12-10 桌面共享入口与状态对齐

- LIN-SHARE-01：SSH/Local 复用页面拥有的共享按钮，在单终端活动标签和 Workspace 对应 pane header 之间移动；移除终端工具栏旧入口，Workspace 标签不显示共享操作。按钮默认隐藏，hover/键盘聚焦显示；断开或连接中不可开启，重连、分屏和合并保留正确会话目标。
- 仅真实活跃共享显示 share-on 和状态栏“共享中”，启动中不冒充成功；非活动标签按所有分屏汇总蓝点，未共享 pane 不再清除其它 pane 的提示，同时保留原有监控/连接角标。共享列表本机空态加入对应真实入口及键盘引导。
- linux-share-entry-gtk 使用真实窗口、Workspace、本地 PTY 与受控共享服务/弹窗交付，验证目标路由、Tab 导航聚焦、hover/focus 渲染节点、状态汇总、分屏/合并、结束/重连和销毁后动作隔离；owner 回归增加 starting/active 区分，列表回归检查空态文案。
- 构建及当前工作区完整 Meson 回归 **74/74 通过，零跳过、零超时**。X11/Cairo 实际窗口截图位于 /tmp/harbor-share-entry-images，已检查活动标签共享态与分屏共享/未共享焦点状态；两种分屏状态栏均验证映射/尺寸，共享栏还验证位于窗口内。截图使用受控共享状态，不代替真实 Relay 或 Linux↔macOS 验收。
- 所有者弹窗生命周期/真实状态、参与者布局、共享卡片主题表面、Wayland 与跨端性能验收继续开放。


## 2026-12-10 所有者弹窗异步生命周期

- LIN-SHARE-01：启动回调改用弹窗弱引用；关闭弹窗解除共享服务订阅，迟到成功/失败不再触碰销毁的控件。子控件信号随弹窗释放，重复 dispose 安全；关闭表单本身不撤销已请求的共享，与 macOS 行为一致。
- 开始操作前确认原页面仍存在、仍绑定同一存活会话；页面销毁使弹窗失效，避免重连/结束后用旧会话指针开启共享。启动中禁用重复操作，失败允许原位重试。
- 新增 linux-share-dialog-gtk 五个场景，覆盖销毁后的成功/失败、仍被引用的已关闭表单/控件、重复释放、会话替换/结束/页面关闭和重试。修复前真实复现 SIGSEGV，GDB 定位 started_cb 对已释放 GtkSwitch 的访问；修复后构建及 dialog、owner、share-lifecycle、i18n 定向 **4/4 通过，零跳过、零超时**。
- 之前入口提交的全套回归为 74/74；本项未重跑全套。所有者弹窗真实状态/失败文案、参与者布局与卡片主题仍待对齐。


## 2026-12-10 所有者弹窗真实状态与失败反馈

- LIN-SHARE-01：标题对齐“共享 Console”；每次刷新按服务的原会话共享 ID 与 starting 状态决定开关/详情/绿色“共享中”标签，打开已有启动中共享不会冒充成功或重复发起操作。启动/停止显示进度，失败原位显示原因并保留权限草稿，成功/停止沿用同一组控件；停止或外部结束清除旧链接、配对码及参与者。
- 保留常驻的共享说明；新增两条进度文案的英文翻译。停止状态仅覆盖平台服务的实际本地停止过程，不伪造服务端 DELETE 确认。
- dialog GTK 回归扩至十个场景，新增真实状态切换、草稿/控件身份保留、同步失败、外部变化以及直接打开 starting/active 共享；构建及 dialog、owner、share-lifecycle、i18n 定向 **4/4 通过**，补充打开已有共享和截图后 dialog/i18n **2/2 通过**，均零跳过、零超时。
- X11/Cairo + 产品 CSS 截图位于 /tmp/harbor-share-owner-images，已检查 starting/active/error；服务边界为受控夹具，非真实 Relay 验收。参与者真实权限与布局、共享卡片主题、跨端/Wayland/性能仍开放；本项未重跑全套。


## 2026-12-10 参与者身份与权限显示

- LIN-SHARE-01：Linux 共享服务以 Core JOINED/PAKE_OK 事件区分 member/guest，不再按可空的设备名推断；快照记录 JOINED 的有效权限，模式切换后同步 Core 已应用的 member 授权，guest 永远保留只读。
- 所有者弹窗在事件、重新打开和模式变化时统一读取服务快照，不再把会话协作模式套给所有参与者，也不在服务拒绝/未应用改权后乐观显示“可输入”。本项修正身份/权限呈现，Core 既有的访客输入密钥限制保持有效。
- 服务与 GTK 回归先复现身份误判、协作模式访客误标，再验证空设备名成员、带设备字段的 PAKE 访客、模式往返、离开、事件刷新和服务不接受改权。构建及 share、linux-share-input-gtk、linux-share-lifecycle（23 场景）、linux-share-dialog-gtk（11 场景）、i18n 定向 **5/5 通过，零跳过、零超时**；服务身份测试控制 Core 事件，真实加密输入限制由原 input/core 回归覆盖。
- 参与者行布局/焦点保持、共享卡片主题和跨端平台验收仍开放。本项未重跑全套。


## 2026-12-10 参与者行布局与焦点保留

- LIN-SHARE-01：参与者行按图标 → 名称 → 权限 Pill → 可伸缩空白 → 移除排列，间隔 10px；短名称使用自然宽度，长名称尾部截断并保留完整 tooltip，权限与移除保持完整。设备图标映射对齐 macOS，数量标题、9px 纵向内边距与末行分隔线对齐原型。
- 按参与者 ID 原位更新控件，并稳定排序；输出/权限/名称刷新不再重建行或丢失移除按钮键盘焦点。移除行或切换共享 ID 后旧按钮不能踢人，同一个 peer ID 在新共享中使用新控件。
- GTK 新增焦点与布局场景（现 13 个）：修复前复现刷新重建行；修复后验证短/长名称、480px 窄窗边界、10px 间隔、不压缩权限/移除、逆序快照、焦点保留、实际移除目标与迟到旧按钮。X11/Cairo 产品 CSS 截图位于 /tmp/harbor-share-participant-images，已检查短名与窄窗长名。
- 构建及 dialog、owner、share-lifecycle、i18n 定向 **4/4 通过，零跳过、零超时**；服务边界仍为受控夹具，未重跑全套。共享卡片主题、真实跨端与平台验收保持开放。


## 2026-12-10 共享卡片六套主题表面

- LIN-SHARE-01：本机与其它设备共享卡片复用主机卡片表面，采用 10px 圆角、1px card-border 与 shadow-card；悬停使用 line-strong 与 shadow-hover。六套主题分别提供原型的阴影颜色和几何参数，切换主题立即应用，无需触发 hover。
- linux-share-view-gtk 增加真实 GTK 样式快照回归：沿用同一批本机/远端/主机卡片切换全部六套主题再返回浅色主题，逐项验证背景、四边边框/圆角及普通/悬停阴影。改动前已复现共享卡片使用 hb_line 的错误边框。
- 构建和当前工作区完整 Meson 回归 **75/75 通过，零跳过、零超时**；Linux token 检查通过（6 套应用皮肤、8 套终端主题）。X11/Cairo 产品样式截图位于 /tmp/harbor-share-card-images，已检查 harbor-light 与 midnight-slate。服务数据为受控夹具；真实跨端、Wayland 与性能验收保持开放。


## 2026-12-10 本机共享列表启动状态

- LIN-SHARE-01：本机卡片读取服务 starting 状态，启动中显示“正在开启共享…”，只有实际建立后显示“共享中”；停止、失败或取消后恢复本机空态，继续复用所有者弹窗的已翻译状态文案。
- GTK 回归先复现启动卡片误报活跃，再覆盖启动→成功→停止与启动→失败/取消，确认本机状态事件不增加远端 HTTP 列表请求。构建及 linux-share-view-gtk（12 场景）、linux-share-lifecycle、i18n 定向 **3/3 通过**；本项未重跑全套，真实跨端及平台验收仍开放。


## 2026-12-10 共享加入通知有效权限

- LIN-SHARE-01：加入通知以对应参与者快照中的有效授权区分“协作/观看”，不再把会话协作模式套给访客；PAKE 访客始终显示观看，缺失参与者快照不宣称获得输入权限。保留原始会话标签路由与加入/离开身份文案。
- owner GTK 回归先复现匿名访客误报“正在协作”，再覆盖 member 授权与模式不一致、guest 约束、无匹配 ID、其它参与者/共享隔离及离开通知。构建及 owner、entry、lifecycle、i18n 定向 **4/4 通过，零跳过、零超时**；本项未重跑全套，真实桌面通知 daemon 验收仍开放。


## 2026-12-10 监控入口随会话迁移

- LIN-WATCH-01：SSH/Local 监控操作改为页面拥有的图标按钮，在活动单终端 Tab 与对应 Workspace pane header 之间移动；移除工具栏和分屏常驻重复入口，Workspace Tab 不显示监控操作。按钮在对应 Tab/pane 悬停或标题操作区键盘聚焦时显示，实际开启状态、tooltip 与无障碍名称随会话变化。
- 同一个监控按钮、图标及会话开关状态跨分屏/合并/重连保留；点击绑定原页面，关闭页面后保留的旧按钮无法再打开监控设置。扩展真实窗口/PTY 的 entry 回归，验证 Local 与 SSH 引导页入口、模式与焦点保留、独立 pane 悬停渲染，以及过期按钮隔离。
- 新断言先复现页面未暴露监控入口，再验证修正。构建通过；entry（2 场景）及 sessions/dialog/owner/i18n 定向 **5/5 通过，零跳过、零超时**。X11/Cairo 产品样式截图位于 /tmp/harbor-watch-entry-images，已检查活动 Tab、分屏开启/关闭状态；监控弹窗交付为受控边界，真实通知 daemon、完整监控场景、Wayland 与原型验收仍开放。


## 2026-12-10 拒绝已删除或类型错误的连接主机

- LIN-HOST-18 / LIN-CONN-01：连接控制器组装目标和跳板时检查对象类型与 tombstone；用于撤销的已删除记录不能再被旧页面重试使用，类型错误的对象也不能充当主机。无效跳板沿用现有连接失败路径，不降级为直连；已删除目标不再触发其跳板的密钥使用确认。
- 新增真实临时 Vault 回归先复现删除后仍生成连接参数，再覆盖目标/跳板删除、缺失、类型错误及撤销恢复；无效对象的保留密码不进入连接参数。linux-conn **13 场景通过**。本项为监控标题验证中发现的独立连接缺陷，未以界面标题测试替代真实 SSH 验收。


## 2026-12-10 SSH 重试失败解除旧终端绑定

- LIN-CONN-01 / LIN-G7-01：所有重新开始连接路径均在控制器释放旧会话之前解绑终端，清除旧事件源及借用指针；新参数无效或会话创建失败时，不再等待永远不会到达的替代 session 信号。正常成功后仍由控制器绑定新会话，已有显式重放/历史恢复流程保持原语义。
- entry GTK 先复现“控制器 session 已为空、终端仍指向旧 session”；修正后覆盖删除主机重试失败、撤销后成功、构造失败及再次成功。真实窗口和控制器使用 PTY 替代 SSH 工作者；entry（3 场景）、offline-replay、watch-dialog 定向 **3/3 通过**。此前监控标题测试在同一路径超时，解绑后通过；真实 sshd/Wayland 验收仍开放。


## 2026-12-10 长主机名与终端标题布局

- LIN-HOST-18 / LIN-CONN-01：连接引导的主机名、地址和 SSH 终端工具栏标题采用单行尾部省略，完整文本保留于 tooltip；长名称不再撑宽整个应用窗口或挤出操作。
- entry GTK 使用 800 字符名称/地址和远端标题事件验证实际省略、完整提示及窗口边界。构建通过；上轮全套 76 项中 69 项通过、7 项因 SIGTERM 中断，本轮补跑这 7 项全部通过（parity-resumed），无跳过、失败或超时；不是一次不中断的全套记录。


## 2026-12-10 监控弹窗目标标题

- LIN-WATCH-01：SSH 监控标题使用本次真实连接参数中的主机别名（无别名时用地址），不随远端 OSC 标题或连接后的 Vault 改名漂移；重试后读取新目标，参数尚未构造时使用引导名称。Local 保持“本地”。通用弹窗同步无障碍标题，长标题尾部省略并保留完整 tooltip。
- 新增 watch-dialog GTK 三个场景，使用真实 Vault、页面与控制器，SSH 工作者由本地 PTY 替代；覆盖连接参数与旧页面名称不同、OSC/改名隔离、重试/删除失败、Local 默认关闭、当前会话开关及长名称边界。构建通过，补跑中断的 7 项全通过后，截图及 i18n 定向 2/2 再次通过。
- X11/Cairo 产品 CSS 截图位于 /tmp/harbor-watch-title-verified，已检查长标题省略和窗口边界。监控弹窗的高级区、免打扰时段、编辑器及生命周期仍需对齐；本项不代表真实 SSH、通知 daemon、Wayland 或完整原型验收。


## 2026-12-10 监控弹窗关闭后的回调隔离

- LIN-WATCH-01：主监控、规则测试器和 shell 安装器的控件回调同时绑定弹窗关闭与对象释放；关闭后保留的开关、输入缓冲和动作按钮不再访问旧状态或执行操作。状态由弹窗对象统一拥有，子弹窗/确认仍持有必要引用，重复 dispose 安全；主监控关闭后的 SSH 安装确认不再发送。
- GTK 新增两场景，修复前复现关闭后“规则测试器”按钮仍有产品回调；修复后验证已关闭但仍被引用的弹窗、单独保留的控件、主开关不再改会话、旧输入/按钮无动作、测试器/安装器与重复释放。watch-dialog 现五场景，构建及 watch-dialog/share-dialog/i18n 定向 3/3 通过，零跳过、零超时。
- 本项未验证远端安装的会话替换保护，也未完成 shell 安装/卸载与真实通知平台验收，继续保持开放。


## 2026-12-10 监控高级设置与免打扰时段

- LIN-WATCH-01：监控表单按 PRD §770 与原型将启用、聚焦免打扰置顶；信号按 EOF → AI CLI → OSC 133 → 空闲 → 终端通知排列。高级区默认折叠，收纳规则、默认策略说明、隐私、免打扰时段和安装器；测试器/完成固定在页脚两端。展开/折叠保留原输入控件、非法草稿与光标；对话框保持声明宽度并随展开重算高度。
- 补齐 watch_dnd 编辑，输入时校验、Enter/失焦/关闭时保存有效值；空值关闭，非法时段保留原设置。真实 Vault 写入失败显示错误并保留草稿，可按 Enter 重试；避免替换文本的中间清空事件误删已保存时段。复用已有通知路由的跨零点时段逻辑。
- watch-dialog GTK 现六场景，覆盖布局次序、真实会话信号开关、展开草稿/光标、时段持久化、范围/格式错误、SQLite 拒写、重试、失焦/关闭保存及页脚窗口边界。构建及 watch-dialog/i18n 定向 2/2 通过；截图 /tmp/harbor-watch-advanced 已检查折叠态和滚动后的高级表单。
- 本项不代表完整原型或通知 daemon 验收；公共开关开启时宽度不一致、规则编辑器两行/撤销、远端安装身份与通知标准场景仍待补齐。


## 2026-12-10 公共开关固定几何与监控检查点

- LIN-THEME-01 / LIN-WATCH-01：移除开启态额外滑块边距，由 GtkSwitch 原生分配和移动滑块。可见轨道保持 38×20、滑块 16×16，距轨道左沿为 2/20px；切换不再改变最小宽度或挤动同排文字。保留原生开关角色、聚焦与激活动作。移除 GTK 4.14 不支持的 CSS media 规则，减少动态效果继续使用已有 GtkSettings 接线。
- 新增 linux-switch-gtk：真实 GTK 样式/分配先复现关闭态最小宽度 46px，再验证全部六皮肤及切回浅色、开关往返、LTR/RTL、hover/focus、行宽稳定和原生激活仅发一次状态变更。
- 构建及当前工作区完整 Meson 回归 **77/77 通过，零跳过、零超时**（build/meson-logs/linux-monitor-checkpoint.txt）；Linux token 校验通过，6 套应用皮肤、8 套终端主题。X11/Cairo 截图 /tmp/harbor-monitor-checkpoint 已检查监控折叠表单及开启/关闭开关。此结果不替代 Wayland、真实通知 daemon 或全部原型场景验收。


## 2026-12-10 监控规则错误与空列表

- LIN-WATCH-01：规则解析失败时只释放一次 GArray 数据，消除合法前缀后出现非法行/正则导致的 double free；失败输出数量清零。空白和仅注释文本返回可释放的合法零项结果，允许删除全部自定义规则，不再报“第 0 行”错误。
- 原生替换/粘贴中的删除与插入按 GtkTextBuffer user-action 组合，在编辑完成后统一校验保存；非法新草稿保留旧规则，不能先用中间空缓冲覆盖它。
- 新增 linux-watch-rules 三个无显示单元场景，修复前实际复现 glibc double free 中止；GTK rule-edits 验证真实 Vault 中非法第二行、注释和清空结果。构建及 rules、watch-dialog（现七场景）、core watch、i18n 定向 4/4 通过，零跳过、零超时。上一检查点全套为 77/77，本项未重跑全套。


## 2026-12-10 监控规则保存失败与原位重试

- LIN-WATCH-01：合法规则写入 Vault 失败时显示错误和重试按钮，保留旧规则、当前草稿及选区；仅实际保存成功后调用会话配置应用回调。格式错误与持久化错误分别处理，修正/重试成功后清理对应反馈，不重建编辑器。
- 新增 GTK 场景使用 SQLite 触发器拒写，修复前复现保存失败仍隐藏错误；修复后验证旧数据不变、应用回调零次、草稿完整、重试成功仅应用一次、选区保留，以及后续非法草稿不覆盖旧规则。构建及 watch-rules/watch-dialog（现八场景）/i18n 定向 3/3 通过，无跳过、超时；本项未重跑全套。


## 2026-12-10 多行表单编辑器

- LIN-WATCH-01 / LIN-SNIP-01：代码片段命令、监控规则及测试样例共用 13px 常规 UI 无衬线 GtkTextView，启用原生撤销/重做，保留中文、首尾空格、连续换行和变量占位符。Tab 按本机空格 advance 的八倍重复停靠，超过 12 档继续生效；不替换实际字符。
- 规则按本机 Pango 两行自然度量显示，样例外框独立保持 140px；内容增加和缩窄只在内部滚动。修正 Adwaita 滚动条最小高度撑高规则框，初始化时提供编辑器尺寸，避免弹窗在 map 前按空内容测高。命令/规则标签下距 5px，控件外保留本机 Chromium 测得的 3px 基线尾距；聚焦环使用当前皮肤 accent-ring。代码片段和测试器保留声明弹窗宽度。
- 新增 linux-form-editor-gtk 三种字段场景，覆盖 16 档 Tab、中文/空白原生 undo/redo、长文缩窄恢复、六皮肤切换及选区/焦点保留。watch-dialog 的 rule-edits 扩展验证真实 140px/宽度分配、运行测试器、关闭后原规则对象/非法草稿/选区/焦点保留。构建通过；完整 watch-dialog 八场景与 editor/i18n 定向 3/3 通过；修正初始尺寸后又通过 rule-edits 定向及 editor/i18n 2/2。六皮肤/八终端主题 token 校验通过。
- X11/Cairo 截图 /tmp/harbor-form-editors 已检查规则与测试器。参考 Chromium 的 Ubuntu 两行外框为 48px，GTK 本机自然行盒为 16px、两行外框 52px；字体后端差异仍待配对验收，不宣称像素完全对齐。组合输入实机、Ctrl+Enter 保存/测试、Wayland 与整套原型验收继续开放。


## 2026-12-10 远端安装确认绑定会话与输入状态

- LIN-WATCH-01：监控弹窗记录连接控制器代次，远端安装确认额外绑定原会话地址与输入状态快照；重连、停止、取消及转移会话都会使旧授权失效，即便地址复用也不能发送。已打开的旧监控/安装器不能通过重试把命令改投新连接，需重新打开监控。
- 安装器关闭/释放、主监控关闭或更新的确认取代旧确认时均撤销旧动作。使用 core 的 guarded write 原子校验输入状态后入队；输入变化或拒绝入队显示错误，只有入队成功才提示发送。不支持延迟会话代次的调用方禁用远端安装。
- GTK 先复现重连后旧确认仍发送一次；修复后验证重连零发送、旧表单重试不打开确认、取消、输入变化、停止但保留相同 session 指针、关闭安装器/主监控、正常确认以及较新确认取代旧确认。使用真实 Vault/页面/控制器与 PTY，安装命令在测试边界换成无害注释，再进入真实 guarded 队列，不修改开发者 shell 文件。
- 构建及 watch-dialog（九场景）/conn/offline-replay/i18n 定向 4/4 通过；最终弱引用与取代确认覆盖再次定向通过（watch-install-final）。真实 SSH shell 安装执行、卸载和通知平台验收仍开放。


## 2026-12-10 安装器 shell 列表与表单检查点

- LIN-WATCH-01：为传入 GtkStringList 的 bash/zsh/fish 数组添加 NULL 终止项，避免 GTK 按 strv 读取时越过数组边界。GTK 子弹窗场景断言恰好三个项目、名称与次序一致，并逐项选择后正常关闭，保留关闭后的动作隔离。
- 当前工作区构建成功，完整 Meson 回归 **79/79 通过，零跳过、零超时**（build/meson-logs/linux-form-install-checkpoint.txt），包含九场景 watch-dialog、三类多行字段、连接/离线恢复、共享、服务端及 i18n。该记录覆盖本轮编辑器、远端安装确认与列表修复；不能替代真实 SSH 安装/卸载、通知 daemon、Wayland 或完整原型验收。


## 2026-12-10 规则测试器键盘执行

- LIN-WATCH-01：测试器初始聚焦样例编辑器，Ctrl+Enter / Ctrl+小键盘 Enter 复用测试按钮的真实引擎动作，按钮显示快捷键提示。普通 Enter 不被拦截，继续交给 GtkTextView 原生换行；执行不改变样例文本。
- 快捷键回调绑定测试器关闭及释放，关闭后保留的控制器不再调用旧状态。GTK rule-edits 覆盖初始焦点、普通 Enter 不运行、两种 Ctrl+Enter 的命中/未命中结果、样例内容不变及关闭后控制器失效，父规则草稿/选区/焦点仍保留。
- 构建通过；完整 watch-dialog 九场景及 i18n 定向 2/2 通过（watch-shortcut），补充初始焦点后 rule-edits 再次通过（watch-shortcut-focus）。上轮全套 79/79 为此前检查点，本项未重跑全部；实体键盘/输入法/Wayland 验收与代码片段 Ctrl+Enter 保存仍开放。


## 2026-12-10 代码片段保存失败保留草稿

- LIN-SNIP-01：新建及编辑代码片段检查真实 Vault 写入结果；失败显示内联错误并保留表单、输入内容及选区，只有保存成功才关闭。错误提示复用共享英文目录中的现有文案。
- 新增 snippet-editor GTK 两场景，使用临时 Vault 与 SQLite INSERT/UPDATE 拒写触发器。修复前复现新建保存失败仍关闭；修复后验证标题、中文/Tab/连续换行/首尾空格及选区保留，更新失败保留原记录，解除拒写后重试只保存一条草稿并维持原 ID。
- 构建及 snippet-editor/form-editor/i18n 定向 3/3 通过（snippet-save）。本项未重跑全套，编辑器关闭后的旧动作及 Ctrl+Enter 保存继续跟进。


## 2026-12-10 代码片段编辑器回调生命周期

- LIN-SNIP-01：编辑状态改由弹窗对象拥有，对所属片段页面保留弱引用；保存/范围回调的 closure 绑定弹窗释放。关闭时断开保存和范围动作，取消按钮绑定对话框对象，保留的旧控件不能访问已释放的编辑上下文。
- snippet-editor GTK 新增关闭场景，验证关闭后保存处理器已断开、旧保存/范围控件无写入、重复 dispose 安全；原有 INSERT/UPDATE 拒写与重试仍通过。构建及三场景 snippet-editor 通过（snippet-lifetime），此前同批 i18n 已通过。


## 2026-12-10 代码片段键盘保存

- LIN-SNIP-01：命令编辑器支持 Ctrl+Enter / Ctrl+小键盘 Enter 保存，普通 Enter 继续交给原生多行输入；保存按钮提供快捷键提示。快捷键复用真实保存和错误反馈，关闭时断开，与弹窗释放绑定。
- GTK 新建拒写场景通过 Ctrl+Enter 触发失败，验证草稿/选区保留，再以 Ctrl+小键盘 Enter 重试成功；编辑场景保留按钮路径。保留的旧键盘控制器在成功关闭后无处理器、不能再次保存；原关闭控件回归仍通过。
- 构建及 snippet-editor（三场景）/form-editor/i18n 定向 3/3 通过（snippet-shortcut），无跳过、超时。本项不替代实体键盘/输入法/Wayland 验收；片段删除竞态、表单次序与完整原型验收继续开放。


## 2026-12-10 代码片段编辑的记录身份与原子更新

- LIN-SNIP-01：新增共享 hb_vault_update_snippet，在同一事务中读取当前记录、验证 live snippet 类型、仅更新标题/命令/范围/执行字段。已删除、缺失和类型错误的 ID 拒绝更新，不创建替代记录、不修改 tombstone；其它元数据保留，失败回滚计数器且不发变更通知。
- Linux 编辑现有片段使用该接口，读取失败不再退回新建路径；错误继续保留表单及草稿。新建仍使用独立创建路径。
- GTK 先复现编辑期间删除后旧保存仍关闭；修复后六场景包含删除、数据库物理移除及类型替换，验证旧表单保留、原数据/删除标记不变且没有新建片段。core Vault 新增成功/无变化、未知元数据保留、拒写回滚及通知、错误类型/缺失/删除断言。
- 构建及 vault/snippet-editor/i18n 定向 3/3 通过（snippet-stale），无跳过、超时。该共享接口已由 Linux 使用，未据此声明 macOS 构建或全套 Linux 原型验收完成。


## 2026-12-10 保留代码片段的原作用范围

- LIN-SNIP-01：对齐 macOS SnippetEditor 的缺失主机处理，已绑定但不在当前主机列表中的 ID 作为保留选项显示，不再默认改绑列表第一项。编辑命令不会改变原作用范围；用户仍可明确选择其它主机。
- 作用范围解析不再使用 64/128 字节临时数组，保留完整主机 ID 和长分组名；GTK 输入控件与选项拥有所需文本副本。
- GTK 新场景先复现仅修改命令后 scope 从 missing-host-id 变成另一台真实主机；修复后验证缺失主机与 240 字符分组范围保存不变。构建及 snippet-editor（八场景）/i18n 定向 2/2 通过（snippet-scope）。字段次序、1.6:1 首行宽度和完整原型验收仍开放。


## 2026-12-10 代码片段表单次序与比例

- LIN-SNIP-01：按原型与 macOS SnippetEditor 将标题/范围置于首行，1.6:1 权重、12px 列间距；随后是条件显示的主机/分组字段、三行命令及低频执行选项。字段标签 12px/600、下距 5px，组间 13px；范围切换重新测量弹窗高度，复用原输入对象。补齐四个原生字段的无障碍名称。
- 新增共用 GTK 比例行控件，各列按实际宽度独立测高并顶对齐，保留原生 Tab 导航。GTK 整数子控件宽度按共享边界就近取整，再由剩余宽度分配另一列；不随每次布局累积误差。
- snippet-editor GTK 现九场景：布局覆盖 520/430/521/520 宽度、三种范围、首行比例及两级间距、标签字体角色、长标题标签折行、原命令对象/草稿/选区/焦点保留及标题到范围的 Tab 导航。构建与 snippet-editor/form-editor/i18n 定向 3/3 通过；新增长标签/焦点断言后布局场景再次通过（snippet-layout-focus）。
- X11/Cairo 截图 /tmp/harbor-snippet-layout 已检查全局及分组表单，未见裁切。完整皮肤/缩放/Wayland 和空正文占位/回退等原型要求仍未整体验收。


## 2026-12-10 代码片段空值保存回退

- LIN-SNIP-01：按 PRD FR-08、原型 saveSnippet 和 macOS SnippetWrite，空正文仅在保存时采用 echo hello；空标题继续使用本地化“未命名”。新建与编辑共用该规则，不向正在编辑的缓冲写入回退内容，不 trim 纯空白命令。
- GTK 先复现空正文保存为空字符串；新增场景覆盖新建/编辑与空值/纯空白四种组合，检查保存前真实草稿、保存后的标题与正文、原 ID、group:ops 范围及执行开关保留。
- 构建及 snippet-editor（十场景）/i18n 定向 2/2 通过（snippet-empty）。正文示例占位和输入法组合期间的显示隐藏仍待接入，本项不代表完整片段原型验收。


## 2026-12-10 片段命令示例占位与回归检查点

- LIN-SNIP-01：空命令显示 sudo systemctl restart {{service}}，使用 13px 常规 UI 字体与当前皮肤 text-3。占位为不可点击、不可聚焦的显示层，不进入 GtkTextBuffer、撤销或保存数据；编辑器通过辅助说明提供示例。非空输入及 IME preedit 期间隐藏，取消组合或清空后恢复。
- 保留原生 GtkTextView/滚动与编辑行为，仅分配占位层到实际正文宽度。首次截图发现 GTK 将 wrapping overlay 按最小宽度压成逐字折行，增加宽度分配及强断言后修正，不能用“未越界”代替正确宽度验收。
- form-editor 新增第四场景，覆盖真实空缓冲、预编辑信号、中文/Tab/变量输入、原生 undo/redo、180px 窄窗换行与边界、字体角色，以及编辑器释放后保留缓冲的安全更新。snippet-editor 十场景补验空白隐藏、空值保存回退和实际表单占位宽度/单行。
- 宽度修正前完整工作区 Meson **80/80 通过**（linux-snippet-checkpoint）；最终修正后 editor/snippet-editor/watch-dialog/i18n 定向 **4/4 通过**（form-placeholder-width），零跳过、零超时。最终版本未重复全套。截图 /tmp/harbor-snippet-placeholder/snippet-placeholder.png 已检查单行示例与未填标题；真实输入法候选窗、Wayland 和完整跨端原型验收仍开放。


## 2026-12-10 关闭嵌套分屏的容器生命周期

- 在片段广播的成员增删回归中复现现有崩溃：关闭嵌套分屏时，GtkPaned 替换子项已释放旧分隔条，随后对旧控件 unparent 导致 SIGSEGV / GTK critical；GDB 定位到 remove_leaf。
- 关闭前先清除失效焦点，保留兄弟节点，通过所属 GtkPaned / GtkBox 先摘除空分隔条，再将兄弟接回原位置；不在控件释放后访问它，也不保留根容器中的空分隔条。
- 独立 workspace-lifecycle GTK 四场景通过（snippet-workspace）：覆盖嵌套起始/末尾叶子、Focus 模式退出再关闭、根节点收缩至单叶、旧页面和分隔条释放、剩余子树/焦点以及 take-last-page。使用真实 GTK 和只读 cat PTY，无 SSH/远程执行。本项单独修复与提交，片段发送保护继续验证。


## 2026-12-10 代码片段的原目标绑定与输入保护

- LIN-SNIP-01：按 FR-08、启动片段契约及 macOS TerminalInputDelivery / MainWindow.sendSnippet，在变量弹窗前捕获原页面、终端绑定代次、输入状态/修订号、活动 Tab 与工作区成员/广播/焦点代次。使用弱引用，关闭页面或重连后不保留裸 session 指针；普通发送切换再切回也失效，startup 始终绑定刚连接的原页面，不跟随焦点或广播。
- 初始读取、变量完成和最终发送均拒绝不存在、已删除、类型错误的记录。重命名仍按同一 ID 处理；已打开请求保留其正文/run 快照，新请求读取更新后的字段。敏感、连接中及已结束输入拒绝发送；忙碌/未知状态或广播列出原目标与状态，并明确仅粘贴/追加回车，默认聚焦取消。
- 每个终端使用核心 guarded typed batch，粘贴与 Enter 一起校验/编码/入队，保留各自 bracketed-paste 模式且不重复触发广播。先验证所有目标，再逐目标受保护提交；不宣称跨终端原子送达，后续目标在入队前突变时停止并提示部分未发送。
- 变量与确认上下文由弹窗持有，关闭断开按钮回调、销毁自动释放待发送请求；公共弹窗关闭按钮也绑定对话框对象生命周期。变量字段提供无障碍名称；固定完成构建后的 520px 首选宽度，避免自然最小宽度使输入框和目标列表收窄，仍由 AdwDialog 适配宿主空间。
- 新增真实 GTK + PTY 27 场景，PTY 使用独立 Python 字节记录器而不执行输入：正常粘贴/run、变量默认/记忆、忙碌/未知确认、关闭/结束/重绑/替换会话、Tab/焦点往返、输入状态往返、离线队列、缺失/删除/类型错误/重命名快照、startup 固定目标、广播增删与开关往返、敏感成员、两种 paste 模式、guard 临界时变化、部分发送及保留旧按钮。目标名称包含 < > &，以纯文本显示。
- 构建及发送/编辑器/监控/终端输入/i18n 定向 **5/5 通过**（snippet-send-final）；宽度修正后完整发送 27 场景通过（snippet-send-width），补充标题布局断言后 paste 场景再次通过。X11/Cairo 截图 /tmp/harbor-snippet-send 的变量与广播确认已检查。本项不代表真实 SSH startup、Wayland/IME 或完整片段原型验收；guarded batch 沿用核心不采集历史的语义，History 端到端仍待独立核验。


## 2026-12-10 片段准备失败不降级发送

- LIN-SNIP-01：使用 hb_snippet_vars_checked 区分无变量与提取失败；解析失败直接报错，不再把待填变量的原命令当作普通正文发送。变量渲染失败显示内联错误并保留输入、选区和请求，用户可重试，失败过程中不提交任何字节。
- GTK 故障注入覆盖解析失败零发送、重新激活、渲染失败的输入/选区/弹窗保留以及重试成功；错误弹窗截图 /tmp/harbor-snippet-send/snippet-prepare-error.png 已检查。发送现 **28 场景**，与 workspace-lifecycle/i18n 定向 **3/3 通过**（snippet-prepare-final）。新建两套 GTK 测试使用临时 key 标记走显式解锁，避免访问桌面 Secret Service，分屏四场景保持通过。
- 前一提交 28cd329 已从 Git 导出到独立 /tmp/harbor-snippet-commit-SutViz，Linux/core 全构建通过（server=false），发送 27 场景、分屏四场景、i18n **3/3 通过**（snippet-committed），证明发送改动不依赖工作区其余未提交内容。此独立目录未包含本次准备失败补丁；完整工作区回归继续执行。


## 2026-12-10 SSH 指纹图饱和格与完整回归检查点

- 本轮完整工作区 Meson 82 项中 **81 通过、1 失败**，零跳过/超时（linux-snippet-send-checkpoint）。唯一失败为 SSH TOFU 的 randomart 与 ssh-keygen 不一致；片段发送 28 场景、分屏关闭及其它 GTK 测试通过。
- 定位共享 core 的字符计数上限提前一档：字符表未包含 S/E，却预留了其索引，导致高频格止于 /、永远不能显示 OpenSSH 的 ^。分离访问计数与起止标记索引，保留起止重合时 E 覆盖 S。
- 新增固定公开主机密钥摘要与 ssh-keygen 输出的字节级向量，以及饱和后离开角落、起止重合/边界。修复前两条断言稳定失败（randomart-before）；修复后 ssh-randomart 与真实 sshd 全测试 **2/2 通过**（randomart-fixed）。独立修复不包含工作区其它 SSH recovery 测试修改；跨端调用共享修复，未声明 Mac 平台验收。


## 2026-12-10 受保护片段粘贴保留历史输入链路

- LIN-SNIP-01 / FR-08：新增共享 hb_session_paste_guarded，将用户片段的粘贴与可选 Enter 保持在同一受保护批次，成功后再接普通粘贴的历史拼行逻辑；失败不污染历史，离线恢复和安装脚本继续使用不采集启发式历史的原接口。Linux 发送流已接入。
- core session-net 覆盖已有输入前缀 + 片段 + 用户回车的完整历史、过期重复提交、无回显时自动回车不伪造已执行记录、前导空格/关闭历史/敏感输入、恢复批次不采集，以及真实传输 OSC B→C 输出后才产生历史事件。原 session 的真实 shell 隐藏输入及 OSC 回归保持通过。
- GTK 新增真实片段发送 → 终端事件分发 → 临时 Vault History 的全链路断言：仅粘贴不提前记录，回显后手动 Enter 存完整命令且只出现一次。发送现 29 场景；session-net/session/发送/i18n 定向 **4/4 通过**（snippet-history-final），无跳过或超时。此项补齐此前 guarded batch 的历史差异，不代表全部 History 页面与跨端同步验收完成。


## 2026-12-10 关闭窗口后通知回调的生命周期

- 真实 SSH 重连测试触发监控通知，复现已经关闭的旧窗口仍订阅全局 changed 信号，导致 update_badge 访问已释放 GTK 控件。独立双窗口回归在修复前 SIGSEGV（window-notify-before），不是 SSH 连接失败。
- 通知订阅改为绑定窗口对象生命周期。GTK 回归验证旧窗口实际释放后，通知只更新存活窗口角标，标记已读隐藏角标，全部关窗后清空通知也安全。
- watch-dialog 现十场景与 i18n、真实 SSH startup 定向 **3/3 通过**（startup-window-fixed）。本提交仅窗口订阅与独立回归；启动片段逻辑另行提交，不代表桌面通知守护进程及监控完整矩阵验收。


## 2026-12-10 真实 SSH 启动片段的单次触发

- LIN-SNIP-01 / FR-01：连接成功以控制器代次消费一次启动请求，先记录已触发再读取主机或打开变量/确认弹窗。重复通知、取消、片段删除后恢复都不自动重发；新连接代次可再次触发，避免用裸 session 地址判断身份。
- 新增 libssh2 → 本机 sshd → PTY 字节记录器的十个 GTK 场景，测试 Shell 不执行输入。覆盖 paste/run、重复成功通知、Start over 与关闭旧会话后保留滚动历史的正式重连入口、焦点切到另一条真实 SSH 仍发送原目标、变量/确认取消、替换/关窗后迟到按钮、等待中删除及连接前删除后恢复。记录器回传就绪标记，队列 barrier 验证负向场景无多余发送；父进程在断言失败后也停止测试 sshd。
- 修复前重复通知稳定创建两个变量弹窗（startup-before）；修复后 startup/发送/连接适配/i18n **4/4 通过**（startup-final），补充正式重连入口并修复独立窗口通知生命周期后 startup 十场景、watch-dialog、i18n **3/3 通过**（startup-window-fixed）。重复通知由真实连接后的信号注入模拟，不宣称网络自身发出重复事件。
- 发现连接元数据会复活已删除主机，另项修复；主机表单的标题/稳定 ID/旧字段恢复仍待补齐。本项不代表全部启动片段跨端及 Wayland 验收完成。


## 2026-12-10 迟到连接元数据不复活已删除主机

- FR-01：连接期间删除主机后，OS 探测与 last_connected 回写曾直接 hb_vault_put，隐式撤销删除，继而触发原启动片段。两处回写现在先检查当前记录仍是未删除 host；保持当前已连会话，不把元数据事件当作用户撤销删除。
- 真实 sshd 回归分别验证自动 OS 和固定 OS 主机在连接前删除后仍为 tombstone、字段不回写、无启动请求；显式恢复后重复连接通知也不补发。存活主机仍更新连接时间、自动识别 Ubuntu，并保留手工指定 Debian。
- 固定 OS 删除场景修复前稳定失败（host-metadata-before）；修复后 startup 现十四场景、linux-conn 与 i18n **3/3 通过**（host-metadata-fixed）。本项独立提交，不改变 Vault 显式 put/undelete 的恢复语义。


## 2026-12-10 主机启动片段的标题、稳定引用与旧数据

- FR-01 / LIN-SNIP-01：主机下拉改读 snippet.title，以稳定 ID 保存；片段变更实时刷新标题但保留当前未保存选择。被删除/缺失引用显示不可用项并保留原值，同名新片段不替换原关联；恢复原 ID 后恢复正常标题。关闭/销毁表单解除刷新订阅，重建模型先复制选中 ID 并释放旧模型引用。
- 主机表单和 SSH 成功回调共用引用解析：规范 startup_snippet（包括空字符串）优先；旧 snippet 标题仅唯一匹配时恢复，重名/缺失保留待选择。UUID 及已有对象 ID 不降级为标题匹配，防止失效 ID 指向恰好同名的另一片段。显式选择“无”保存空字符串，旧字段不能将其重新启用。
- 新增真实 GTK 主机表单十一场景，覆盖标签/重复标题/实时重命名、手工选择保留、删除/恢复、保存/重开、旧标题唯一/重名/缺失/旧 ID、规范空值/缺失 ID、明确清空和关闭后更新。真实 SSH startup 再增六个旧数据场景，现二十场景，验证实际记录的字节与零发送。
- 引用变更后表单/真实 SSH/片段发送/i18n **4/4 通过**（startup-reference-final）；补充应用样式与截图后表单十一场景通过（host-startup-visual）。X11/Cairo 截图 /tmp/harbor-host-startup 的重命名标题与不可用引用已检查；发现既有主机弹窗宽度随内容收缩，另项处理。未声明全主机表单或 Wayland 原型验收通过。


## 2026-12-10 主机表单宽度与长选项

- 主机表单在字段构建完后设置 520px 首选宽度，关闭内容追随但保留自然高度和 AdwDialog 宿主适配，避免短片段标题将表单缩成 372px。所有字符串下拉使用末尾省略的原生标签，完整文字保留为标签原文/tooltip，不让长片段、主机或密钥名称撑大最小宽度。
- 修复前尺寸断言复现 372≠520（host-width-before）；仅固定宽度时 600 字符标题还触发 GTK 最小宽度 8481 与首选宽度冲突，加入省略工厂后解决。表单十一场景、认证表单与 i18n **3/3 通过**（host-width-final）；补充实际标签原文、tooltip、Pango 省略方式与实时更新后 520px 断言，十一场景再次通过（host-width-label）。
- 已检查 /tmp/harbor-host-startup-fixed 的 X11/Cairo 截图，常规标题和不可用引用均保留表单布局、滚动区与保存/取消动作。完整主机表单原型细节及 Wayland/HiDPI 仍独立验收。


## 2026-12-10 启动片段完整回归与独立提交检查点

- 已提交产品代码 2b5cb7c 的工作区完整构建与 Meson **85/85 通过**（linux-startup-checkpoint），零失败、跳过或超时。此为当时完整工作区结果，包含其余尚未提交的 Linux/RD 等改动，不用它证明提交独立性。
- Git archive 2b5cb7c 到 /tmp/harbor-startup-commit-KAU2DQ，Linux/core 独立全构建通过（server=false）。五项定向检查中表单十一场景、片段发送二十九场景、监控十场景和 i18n 通过；SSH startup 一次未读到就绪标记，未将该轮标为全通过。
- 独立目录复现并诊断：会话已连接且输入 UNKNOWN，但首次布局将 24 行缩为 17 行，标记进入 7 行滚动历史；测试只查可见区误报超时。测试改查完整 VT 历史，并让记录器主动输出 32 个空行以稳定覆盖标记离屏；失败输出连接状态/尺寸/转义后的夹具终端片段，不放宽超时或跳过断言。
- 独立目录仅应用上述测试修正后，真实 SSH 二十场景连续三轮 **3/3 通过**（startup-history-marker）；主工作区最终 SSH/i18n **2/2 通过**（startup-history-marker-worktree）。未再次运行完整 suite，因为最后仅修改就绪判定测试；产品代码保持完整 85 项回归所测版本。FR-01/08 汇总行同步更新，剩余跨端/Wayland/History/导入导出等验收仍开放。


## 2026-12-10 History 主机名称与筛选身份

- FR-08：修复两处借用字符串越界生命周期：历史主机 ID 来自 SQLite 行回调，现复制后加入集合；历史行名称先复制进展示缓存，再释放 Vault 对象，不再返回已释放字段。真实 GTK 历史页在修复前触发 Pango Invalid UTF-8 警告并中止（history-before）。
- History 主机选择按稳定 ID 重建，包含未同步或已删除主机的历史来源；缺失来源显示 ID。“本地”空字符串与“全部”NULL 保持区分，切换子页不重置为全部。后台新增历史/主机重命名更新选项和行，删除所选主机或最后一条历史也保留显式筛选，不扩大显示范围。
- 重建选项期间抑制中间选择通知并释放模型引用；保留同一个搜索/筛选控件、查询、输入焦点和选区。新增真实 Vault + GTK 四场景覆盖主机名称/重复来源、本地切换、重命名/删除/未知 ID/清空后的筛选与搜索状态；History/片段编辑器/i18n **3/3 通过**（history-host-fixed）。历史行操作、失败反馈及完整导入导出仍继续核验。


## 2026-12-10 History 操作存活性与持久化反馈

- FR-08：历史行复制/转换/删除绑定页面生命周期，并校验当前显示的 History 列表成员；刷新后保留的旧按钮、隐藏子页和关闭页面不再执行。清空确认使用原页面/窗口弱引用，原页面已关闭时确认不删除历史。搜索、筛选和记录开关信号也随页面释放断开。
- 删除与清空检查真实数据库结果，失败提示且保留原行；记录开关保存失败恢复最后成功状态，外部 settings 更新同步现有开关，仍不改变独立的 history 云同步范围。
- 修复前真实 GTK 旧行操作测试复现刷新后仍删除原记录（history-actions-before）。修复后 History 十场景、片段编辑器、账号范围及 i18n **4/4 通过**（history-actions-fixed）；补充真实系统剪贴板后 History 十一场景与 i18n **2/2 通过**（history-actions-final）。覆盖清空取消/确认、关闭后迟到确认、SQLite 拒绝写入与重试、一键转片段保留命令/run=false、复制保留变量/换行/Tab/引号内空白，隐藏/退休/关闭按钮不改剪贴板。夹具使用核心既有首尾 trim 后的历史内容，不声明更改采集格式。


## 2026-12-10 片段下拉菜单动作路由

- 修复 New / Import / Export 的 GSimpleAction.activate 被 swapped 接到 GtkButton 回调，参数错位把 NULL 当页面的问题；三项共用正确签名的动作适配器，信号随页面释放断开，隐藏或脱离窗口的页面不再激活动作，并释放 action 创建者引用。
- 新回归从真实分体菜单模型读取动作名、经 GTK action 路由打开真实编辑器，验证 History 子页和窗口关闭后的迟到激活无操作。修复前复现 g_object_add_weak_pointer 断言（snippet-menu-before）；修复后编辑器十一场景、History 十一场景及 i18n **3/3 通过**（snippet-menu-fixed）。编辑器测试使用临时 vault.key 标记隔离桌面密钥服务，避免测试外部服务等待。JSON 内容与文件回调另项继续验收。


## 2026-12-10 片段 JSON 文件操作与跨端字段规则

- 对照原型 snipMenu 和 macOS VaultImport：支持 JSON 数组及单对象；校验非空白字符串 title、非空字符串 body、可选字符串 scope 与严格布尔 run。仅写入四个公开字段，生成新 ID，保留正文首尾空白/Tab/换行/变量；缺省 global 与 run=false。跳过无效条目并报告数量，格式/读取失败与无有效条目分别反馈；保存失败停止并报告实际已写入/跳过数量，不再把失败报成成功。
- 文件选择器绑定原窗口并限制 JSON，回调持有原页面/窗口弱引用；取消无成功提示，系统选择器错误明确反馈，页面关闭/移除/隐藏后迟到返回不读写文件或 Vault。导出复用跨端核心 JSON，并与 macOS 一样在打开保存框前生成快照；读库失败不打开选择器，写文件失败不报成功。
- 新增菜单动作驱动的文件集成十一场景，使用真实文件、Vault、SQLite 拒写触发器和 GTK 页面；仅 native file chooser 由异步 GTask 夹具返回选定 GFile/取消/错误，不声称验证真实桌面 portal。覆盖畸形/尾随 JSON、数组/单对象/无有效项、字段类型/默认值/新 ID、部分失败重试、父窗口/JSON 过滤、读写失败、迟到回调、导出快照及回导。
- 修复前错误 JSON 仍显示“已导入 0 条”回归失败（snippet-files-before）；修复后文件十一场景、History 十一场景、编辑器十一场景和 i18n **4/4 通过**（snippet-files-fixed）。真实桌面文件选择器、导入逐条警告详情、Wayland/跨端 UI 验收仍开放。


## 2026-12-10 通用确认弹窗只回调一次

- History 清空回归发现通用确认框关闭后立即释放回调数据，但保留的取消/确认按钮仍引用它；修复前迟到点击触发 adw_dialog_close 类型断言（confirmation-before）。确认上下文现由弹窗拥有，按钮信号绑定弹窗对象；关闭、已响应或不再显示的对话框不接受新动作。
- 回调先标记已完成再交付，允许回调销毁窗口/弹窗；未发 closed 就释放的弹窗按取消交付一次，取消时也回收调用方资源。正常动画中的多次响应只采纳第一次；保留的已关闭/无窗口弹窗与最终释放后的旧按钮均无操作。
- History 增至十三场景，包含真实清空按钮关闭后/释放后再次点击，以及销毁窗口、强制关闭、回调销毁窗口、保留已脱离窗口弹窗的取消生命周期。最终 History/片段发送/真实 SSH startup/监控/i18n **5/5 通过**（confirmation-final），覆盖受共用确认框影响的现有发送与安装确认路径。


## 2026-12-10 Snippets / History 完整回归及提交独立性

- 产品检查点 2b07879（History 操作、菜单路由、JSON 导入导出）完整工作区构建与 Meson **87/87 通过**，零失败/跳过/超时（snippets-checkpoint）。随后确认框修复 0423ea5 再次完整构建与 **87/87 通过**（snippets-final）。这些完整回归含工作区其余未提交 Linux/RD 等改动，不能等同于干净提交全套测试。
- Git archive 2b07879 到 /tmp/harbor-snippets-commit-qNSQzz，Linux/core 独立全构建通过（server=false），History/文件/编辑器/账号范围/i18n **5/5 通过**（snippets-commit）。确认 2b07879..0423ea5 仅三个文件后，将该提交的 dialogs.c、History 测试和 tracker 更新到同一隔离副本；再次全构建与 History 十三场景/i18n **2/2 通过**（confirmation-commit），未依赖工作区未提交代码。
- FR-08 汇总行更新为当前已证实范围。剩余卡片有效激活/编辑删除撤销生命周期、作用范围标签与可见名称搜索、导入逐条警告、真实桌面 chooser、Wayland/IME/跨端原型验收继续开放；完整 suite 通过不代表整项 Linux 功能对齐完成。


## 2026-12-10 片段作用范围标签与可见名称搜索

- 对齐原型 scope 标签和 macOS SnipKit：所有卡片展示本地化全局/主机/分组标签，指定主机显示名称，缺失/删除/无名称引用保留稳定 ID。标签和搜索共用同一次显示值计算，释放主机对象，修复原卡片主机分支对象泄漏。
- 搜索覆盖可见范围名称及原始 scope、标题、正文；仅匹配副本按 Unicode 空白去首尾并转小写，不改写输入框。主机重命名/删除/恢复也刷新片段，包括隐藏期间更新；现有输入、查询、焦点、选区保持。搜索信号绑定页面生命周期。
- 新增真实 Vault/GTK 列表四场景：全局/缺省/主机/分组/缺失 ID 标签，中文和大小写/Unicode 空白/原始 scope 搜索，主机重命名/删除/恢复/隐藏更新，以及主机和片段更新时的结果/焦点/选区。修复前按主机名称搜索返回零项（snippet-search-before）；修复后列表/编辑器/History/i18n **4/4 通过**（snippet-search-fixed）。作用范围筛选发送与完整卡片交互/原型布局仍独立验收。


## 2026-12-10 窗口操作提示的单次回调与销毁

- 片段撤销所用的窗口提示原在 dismissed 时释放数据，却保留 button-clicked 裸回调。修复前保留的已消失提示仍执行操作（toast-before）；现由 AdwToast 拥有动作上下文，执行最多一次，dismissed/窗口关闭后不再回调，资源在提示消失或最终释放时只销毁一次。
- 回调可同步关闭窗口或取消提示，执行期间延迟数据销毁，避免回调尚未返回时释放其参数。创建提示失败也交付 destroy，原有 9 秒上限与实际 AdwToast 呈现保持。
- 新增真实 HbWindow/AdwToast 五场景：重复点击、已消失提示迟到点击、回调关闭窗口、窗口先关闭、回调中主动取消提示；断言回调次数及执行期间不销毁参数。提示/History/i18n **3/3 通过**（toast-fixed），新增重入销毁断言后五场景通过（toast-final）。仅暂存窗口提示代码，保留其它未提交的 Sessions 变更。


## 2026-12-10 限时撤销提示优先呈现

- 删除失败后重试成功时，原错误 toast 会把撤销提示排到队尾，占用九秒撤销时间。窗口操作提示现使用 AdwToast 高优先级，立即展示操作按钮，普通信息提示保留原优先级。
- 新增真实窗口先展示错误、再显示操作 toast 并点击实际按钮的场景；修复前找不到撤销按钮（toast-priority-before）。修复后提示六场景、片段列表/删除十五场景及 i18n **3/3 通过**（snippet-delete-final），片段删除变更另项提交。


## 2026-12-10 片段删除确认与窗口撤销

- 删除确认弱引用原页面/窗口，退休卡片、关闭或隐藏页面后的迟到确认无操作；确认时重新验证当前 ID 仍是 live snippet，拒绝重复删除/错误类型，真实数据库失败不再显示成功或提供虚假撤销。用户标题先转义再用于 Pango 确认与 toast，保留尖括号/引号/与号原文。
- 撤销改由窗口持有 store 与 ID，关闭片段页后仍可使用；对照 macOS VaultDeletion 校验删除时 JSON（含 $tomb 字段版本），已恢复/再次删除/替换类型的对象不受旧撤销影响。九秒单调时钟上限独立于原生 toast 的暂停/排队，失败明确反馈，数据不覆盖。编辑/新建按钮同样绑定页面生命周期，旧编辑控件不再访问已释放页面。
- 原先 SQLite 拒写后仍创建撤销提示，回归修复前失败（snippet-delete-before）。新增真实确认/实际撤销按钮与 Vault 十一场景，包含取消/恢复字段、标题转义、退休/关闭控件、关闭/隐藏后确认、已删除/错误类型、导航后撤销、版本/类型改变、删除失败重试/撤销失败、真实九秒过期；列表共十五场景通过。最终列表/提示/i18n **3/3 通过**（snippet-delete-final）；本轮产品变更后的编辑器十一场景与 History 十三场景也通过（snippet-delete-fixed，其当轮列表因旧提示遮挡按钮失败，未记全通过）。


## 2026-12-10 片段卡片有效激活与真实 X11 输入

- 按 PRD FR-08 与 macOS SnippetCard：主按钮按下只进入按压态，原位置松开才发送；移动超过 3 逻辑像素、离开、隐藏、失焦/切换窗口取消，返回原位置或窗口不会恢复旧请求。Return/小键盘 Enter 每次按压只发送一次，Space 在有效释放时发送；组合键不发送，长按去重。
- 保留 GTK Button 的原生 activate/无障碍入口，以单一有效激活路径派发；原生延迟 clicked、退休卡片/隐藏页面/关闭窗口的迟到动作不发送。通过公开控制器 API 替换外层按钮的捕获点击手势，让行内编辑/删除继续独立接收实际鼠标事件，避免父按钮吞掉子按钮。
- 新增 XTest 注入真实 GDK/GTK 事件的十二场景：按下/释放、内部拖动、离开再返回、移出释放、隐藏再显示、窗口切换、三种键的真实 XKB 长按、组合键/焦点丢失、编辑删除独立点击、原生 activate 及退休/关闭后动作。发送入口仅计数，实际 GTK/PTY 字节发送由已有二十九场景共同验证；不声称 Wayland 或真实辅助技术客户端已验收。sysroot 增加 libxtst6 测试运行库。
- 修复前真实内部拖动仍发送一次（snippet-activation-before）；最终激活十二场景/列表十五场景/编辑器十一场景/片段发送二十九场景/i18n **5/5 通过**（snippet-activation-final）。bootstrap shell 语法检查通过。


## 2026-12-10 片段交互完整回归与独立提交检查点

- 检查点 9fa2fb7 包含可见范围搜索（65d0331）、窗口提示单次执行（85c9c30）/优先呈现（21bbac4）、删除与版本约束撤销（2d98c38）、有效卡片激活（9fa2fb7）。完整工作区构建及 Meson **90/90 通过**，零失败、跳过、超时（snippet-interactions）；包含工作区其余 Linux/RD 等未提交改动，独立性另行验证。
- Git archive 9fa2fb7 到 /tmp/harbor-snippet-interactions-4LR0QE，Linux/core 独立全构建通过（server=false）；提示、列表/删除、真实 X11 激活、编辑器、History、JSON 和 i18n **7/7 通过**（snippet-interactions-commit）。真实 XTest 使用独立 Xvfb，未引入桌面输入或执行夹具命令；输入发送入口的计数与已有真实 GTK/PTY 发送回归分开记录。
- FR-08 汇总更新，不将已完成的卡片/删除/范围搜索再次列为未开始；范围筛选发送全矩阵、导入逐条警告、真实 chooser/辅助技术客户端、Wayland/IME 和原型视觉仍待验收。其余 Linux 功能对齐阶段继续进行，未声明整体完成。


## 2026-12-10 导入警告文本弹窗的关闭按钮

- hb_dialog_text 的页脚原使用裸 swapped 回调持有对话框；弹窗释放后保留的关闭按钮再次点击会访问已释放对象。现用 object-bound 信号，弹窗释放时自动断开。
- 新增真实警告弹窗关闭、迟到点击、父窗口销毁后再次点击场景；修复前 SIGSEGV（text-dialog-before），修复后文件集成十二场景与 i18n **2/2 通过**（text-dialog-fixed）。导入逐条报告继续另项实现。
