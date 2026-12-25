# Harbor

跨端原生 SSH / SFTP / 远程桌面（VNC / RDP）客户端与凭据工作台，核心协议与终端引擎使用 **C11** 实现为跨平台共享库，界面层采用各平台原生框架（**macOS: Swift + AppKit**、**Linux: C + GTK4 / libadwaita**），不使用 Electron / Web 壳。

## 核心能力

- **Vault 凭据中心**：主机管理（网格/列表、分组、排序、拖拽、跳板机与 SSH 隧道）、密钥链（Ed25519 / RSA / 生物识别 / 私钥导入与原子持久化）、端口转发、代码片段与 Shell 历史、Known Hosts 指纹管理、连接日志。
- **多标签工作区**：多 Tab 终端、Workspace 多分屏与键盘广播、双栏 SFTP 文件浏览与传输队列、VNC / RDP 远程桌面（支持经 SSH 隧道穿透）。
- **云端联动与提醒**：端到端加密（E2EE）多端同步、共享 Console 同屏协作、长任务（AI CLI / 编译）完成监控与系统通知。
- **独立外观体系**：6 套应用外观皮肤（3 浅 3 深）与 8 套护眼终端配色相互独立，与高保真原型 [prototype/index.html](prototype/index.html) 保持同一套语义 Design Token。

## 目录结构

```text
core/                 跨平台 C11 核心库（Vault、VT 终端、SSH/SFTP/PF/RDP/VNC、同步与共享协议）
macos/                macOS 原生应用（HarborKit + Harbor AppKit UI + HarborTests / HarborAppTests）
linux/                Linux 原生应用（GTK4 / libadwaita）
server/               自托管同步与共享中继服务（harbor-server）
prototype/            高保真交互原型与冻结视觉参考（index.html / styles.css / app.js）
po/                   中英文翻译目录（en.po，macOS 与 Linux 共用）
docs/                 PRD、协议规范与架构文档（docs/PRD.md、docs/api/）
scripts/              构建、打包、本地调试服务与自动化验证脚本
scripts/ui-verify/    macOS UI 全自动无人值守验收与 Golden 视觉回归套件
```

---

## 构建与运行

### macOS（Apple Silicon / Intel，最低系统版本 macOS 13）

所有 macOS 依赖、构建缓存与打包产物均默认收拢在仓库相对路径 `.cache/` 下（已加入 `.gitignore`，不依赖 `$HOME` 绝对路径，仓库整体移动后仍可直接运行）：

1. 首次准备双架构静态依赖 sysroot（默认生成到 `.cache/macos-sysroot`）：
   ```bash
   bash scripts/bootstrap-macos.sh
   source scripts/env-macos.sh
   ```
2. 快速增量构建本机架构 Debug 版 `.app`（默认输出 `.cache/macos-dev/Harbor.app`）：
   ```bash
   python3 scripts/build-macos-dev.py
   ```
3. 完整 Universal 构建、测试与 Release DMG 打包（构建缓存位于 `.cache/macos-build/`，最终成品输出到 `dist/Harbor-0.1.0.dmg`）：
   ```bash
   bash scripts/build-macos-app.sh --test       # 运行 Swift 单元测试
   bash scripts/build-macos-app.sh --release    # 构建 Universal Release（arm64 + x86_64）
   bash scripts/package-macos.sh                # 打包到 dist/ 并校验 Release 包不含任何 DEBUG/dev hook 字符串
   ```

### Linux（无 root 开发环境）

依赖与打包工具均默认位于仓库相对路径 `.cache/`（`linux-sysroot` / `linux-debs` / `linux-tools`），最终安装包统一输出到 `dist/`（已加入 `.gitignore`）：

```bash
bash scripts/bootstrap-sysroot.sh
source scripts/env.sh
meson setup build && ninja -C build
meson test -C build --print-errorlogs

# 无头 GUI 运行
Xvfb :99 -screen 0 1400x900x24 &
DISPLAY=:99 GDK_BACKEND=x11 ./build/linux/harbor

# Release 构建与打包（成品输出到 dist/）
meson setup build-release -Dbuildtype=release -Db_ndebug=true
ninja -C build-release
bash scripts/package-deb.sh        # → dist/harbor_<ver>_amd64.deb、dist/harbor-server_<ver>_amd64.deb
bash scripts/package-appimage.sh   # → dist/Harbor-<ver>-x86_64.AppImage
```

### 本地调试服务（免 root）

```bash
bash scripts/dev-sshd.sh                                        # 本地 SSH 测试服务 (127.0.0.1:2222)
bash scripts/dev-desktop.sh                                     # 本地 VNC (:5901) / RDP (:13389)，密码 pw123
./build/server/harbor-server --listen 127.0.0.1:8787 --data DIR # 本地同步/共享中继服务
```

多开隔离实例可指定不同的 `HARBOR_DATA_DIR`；调试控制钩子仅在 Debug 构建且显式设置 `HARBOR_DEV_ACTIONS=1` 时启用（macOS 经 `$HARBOR_DATA_DIR/dev.sock` 配合 `scripts/dev-mac.sh` 通信）。

---

## macOS UI 全自动验证与回归（无人值守）

为避免陷入低效的人工盯图与笛卡尔积穷举矩阵，仓库内置了一套**固定范围、可自动停机、零人工盯梢**的分层自动化验收套件（位于 [scripts/ui-verify/](scripts/ui-verify/)），在 2 分钟内自动给出确定性的红/绿灯结论。

### 1. 一次性安装常驻桌面运行器（macOS Aqua `LaunchAgent`）

实窗截图依赖登录后的 macOS Aqua 图形会话。只需在终端执行一次安装命令，系统会自动托管 `com.harbor.ui-runner` 常驻后台（`KeepAlive=true`，自动继承当前 `PATH` 含 `node` 与构建工具，无需再手动开终端守着）：

```bash
bash scripts/ui-verify/install-launchagent.sh             # 安装并启动常驻运行器
bash scripts/ui-verify/install-launchagent.sh --status    # 查看运行器状态与 ready.json
bash scripts/ui-verify/install-launchagent.sh --uninstall # 停止并卸载
```

> 默认使用 `Harbor.app` 内置的 `snapshot-ui`（named sRGB 离屏窗口渲染），**不依赖系统录屏 TCC 权限，也不打断正常桌面使用**。运行器只接受受限的白名单任务 JSON（`scenes` / `skin-sweep`），不执行任意 shell 命令。

### 2. 日常一键验收命令

```bash
# 全量门禁：Token 契约 + i18n + Core C 测试 + Swift/AppKit 测试 + 36 场景实窗对比 & Golden 回归
python3 scripts/ui-verify/verify.py

# 仅跑无头 CI 门禁（不依赖桌面会话，秒级出结果）
python3 scripts/ui-verify/verify.py --skip-capture

# 仅跑 Token 契约 + 36 场景视觉回归（跳过单元编译，约 2 分钟完成）
python3 scripts/ui-verify/verify.py --skip-tests

# 复用已拍摄的 PNG 重新计算自动指标并生成报告
python3 scripts/ui-verify/verify.py --skip-tests --reuse-existing

# 当界面发生有意改动并确认无误后，刷新 Golden 回归基线
python3 scripts/ui-verify/verify.py --skip-tests --update-golden

# 按需启用系统窗口录屏模式（覆盖 NSSavePanel / NSPopupMenuWindow 等 OS 原生弹层）
python3 scripts/ui-verify/verify.py --skip-tests --native-window
```

### 3. 分层门禁与产物说明

| 门禁阶段 | 工具 / 范围 | 判定标准 |
|---|---|---|
| **Stage 1 · Design Token 契约** | `scripts/ui-verify/check_tokens.py` | 自动解析 `prototype/styles.css` 与 `AppTheme.swift` / `TermTheme.swift`，逐项校验 **6 套应用皮肤（450 色值 + 564 角色）+ 9 套终端配色（126 色值）**，要求 0 误差 |
| **Stage 2 · i18n 与 C Core** | `scripts/check-i18n.py` + Core 单元测试 | 校验所有 CJK 字面量已包裹且 `po/en.po` 翻译完整，运行确定性核心库测试 |
| **Stage 3 · Swift / AppKit UI** | `HarborTests` + 定向 `HarborAppTests` | 覆盖 Vault 原子存储、工具栏几何、五类空态、多行表单与重试、刷新保焦点等真实 AppKit 控件断言 |
| **Stage 4 · 36 场景实窗与真窗交互** | `suite.json` + `skin_sweep.py` | 1400×900、`HARBOR_DEMO=1`、隔离临时目录：30 个核心场景（单批双端拍齐）+ 6 套皮肤单进程连拍及画布像素 RGB 精确比对 + `C-D-139` 真窗异步刷新保焦点检测 + Golden SSIM 回归（`SSIM >= 0.985`，变更像素 `<= 1.5%`） |

**输出与退出码：**
- 产物位置：`.shots/ui-verify/report.json`（机读汇总）、`.shots/ui-verify/report.html`（原型 vs macOS APP 并排可视化对比页，支持按 `Failed / Warn / Passed` 过滤）、`.shots/ui-verify/golden/`（锁定回归基线）。
- 退出码：`0` = 全部门禁通过；`1` = 存在真实失败项（仅需在红灯时打开 `report.html` 查看标红项）；`2` = 桌面运行器未在线。
- 收敛策略与白名单：[scripts/ui-verify/waivers.json](scripts/ui-verify/waivers.json) 显式登记 CoreText vs Blink 换行差、1× 0.5pt 取整、WindowServer 系统窗框圆角及 PRD 保留项，固定场景集不动态膨胀，同一视觉问题最多尝试修复 2 轮即熔断，防止无限空转。

### 4. `scripts/ui-verify/` 文件一览

- [suite.json](scripts/ui-verify/suite.json) — 冻结的 32 核心场景 + 6 皮肤正交抽样清单与无头测试过滤配置
- [waivers.json](scripts/ui-verify/waivers.json) — 原生/渲染引擎差异机器可读白名单与停机熔断规则
- [check_tokens.py](scripts/ui-verify/check_tokens.py) — CSS-vs-Swift Design Token 确定性校验器
- [skin_sweep.py](scripts/ui-verify/skin_sweep.py) — 单进程 6 皮肤连拍、像素色值校验与 `C-D-139` 真窗检测
- [runner.py](scripts/ui-verify/runner.py) — macOS Aqua 常驻队列运行器
- [install-launchagent.sh](scripts/ui-verify/install-launchagent.sh) — `LaunchAgent` 安装 / 状态查询 / 卸载脚本
- [verify.py](scripts/ui-verify/verify.py) — 一键自动化总控入口、SSIM 差异分析与 HTML/JSON 报告生成器

---

## 国际化与开发规范

- **字符串国际化**：中文界面字面量必须包裹在 `_()` / `N_()`（Linux）、`HB_TR()`（Core）或 `L()`（macOS Swift，参数须为纯字面量，插值使用 `String(format: L("…"), …)`）；英文词条统一维护在 [po/en.po](po/en.po)。
- **协议与规格**：产品需求见 [docs/PRD.md](docs/PRD.md)，同步/共享/备份协议以 `docs/api/` 为准。
- **提交规范**：`<type> <scope>: <subject>`（`type` 取 `chore | docs | feat | fix | refactor | style | test`），每次提交聚焦单一逻辑变更。
