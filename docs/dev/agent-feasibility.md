# Windows Agent 会话可行性

## 2026-12-13 · 构建验证

在 arm64 Mac 上执行 `bash scripts/build-windows-agent.sh`。引导脚本固定 llvm-mingw 20261202 macOS Universal UCRT 版本，下载后校验 SHA-256，工具链解压至 `.cache/windows-tools`。

输出 `.cache/windows-agent/HarborProbe.exe`。交叉链接通过，llvm-objdump 确认为 x86-64 COFF，导入 D3D11、MFPlat、WinRT、WTSAPI32 与系统运行库，未依赖单独的 libc++ DLL。此构建仅提供能力检查，未签名、未部署。

探针创建自身测试窗口，检查 D3D11 硬件设备、WGC capture item、MF 的 NV12 到 H.264 编码器枚举以及 HarborAgent 动态通道打开结果。JSON 中 HRESULT 小于零表示失败，编码器数量 −1 表示枚举失败，策略为 null 表示未知。DVC 打开返回值不能证明双向回执成功。

## 阶段 F 验收状态

| 证据 | 完整 RDP 桌面 | RemoteApp |
|---|---|---|
| 30、60、120、144 FPS 源画面与采集 | 待测 | 待测 |
| 硬件与软件编码吞吐、GPU/CPU | 待测 | 待测 |
| 原生交付与窗口映射 | 待测 | 缺可核对源帧的基线 |
| 双 DVC 收发与恢复 | 待测 | 待测 |
| 会话策略及用户调整后对照 | 待测 | 待测 |

目标档位未定。用户此前确认暂无可用于正式 Agent 联验的 Windows 环境，先完成本机链路。未运行旧的临时动画程序，也未修改 Windows 配置。参见[阶段 F 选档规则](macos-d16-agent-plan.md)。
