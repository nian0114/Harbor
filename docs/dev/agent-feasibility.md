# Windows Agent 会话可行性

## Task 25 · QUIC 依赖构建

2026-12-13，arm64 macOS。完成 macOS 引导并保留 OpenSSL 源码包后运行 `bash scripts/build-agent-quic.sh`。复用项目 OpenSSL 3.5.9，ngtcp2 1.26.0 使用发布包 SHA-256 固定。Windows 使用 llvm-mingw 和静态 OpenSSL，关闭汇编以减少交叉工具依赖，吞吐需要独立验证。

两端均编出并链接 libngtcp2 与 libngtcp2_crypto_ossl。Mac 运行 `check` 成功初始化 QUIC TLS 1.3 客户端。Windows 的 `check.exe` 为 PE32+ x86-64，仅导入 UCRT 和系统 DLL，未实机执行。

运行 `python3 scripts/test-agent-quic.py`，三轮各四项通过。ngtcp2 客户端与 Network.framework 监听器仅使用 IPv4 回环，临时证书在测试目录内生成。客户端信任本轮指定的自签服务端证书并校验 localhost，服务端比对客户端证书 SHA-256。验证双向流 ping/pong、服务端证书错误、客户端证书错误、ALPN 不一致，超时不算拒绝成功。Windows 客户端仅完成交叉编译。正式配对、两种视频流模式及网络压力测试待验收。

### 本机 HAV2 批量传输

同一脚本生成 1080p120 VideoToolbox 拖动样本，共 240 帧，IDR 为 1、61。可靠双向流按整文件 SHA-256 核验。分帧模式通过双向流发送 16 字节前导并回执，每帧一个单向流，按帧号校验 SHA-256。初始 32 条流额度用尽时曾卡在第 32 帧，接收端每校验一帧后递增 localMaxStreamsUnidirectional，保持 32 条额度。

| 方式 | 三轮批量传输耗时（ms） | 校验结果 |
|---|---|---|
| 单流 | 78.9、83.9、76.8 | 全部一致 |
| 分帧 | 83.0、77.1、81.2 | 全部一致，未观察到乱序 |

计时包含客户端启动、握手和应用回执，不含编码与呈现。额外一轮在握手后每 20 个出站数据报丢弃 1 个，每 7 个未丢弃的序号倍数延迟 3 ms。单流丢弃 2/42、延迟 6 个，耗时 150.3 ms。分帧丢弃 13/273、延迟 38 个，耗时 197.8 ms，11 帧迟于更大序号到达。两组全部通过摘要校验。独立流解码需要处理参考帧乱序。此处为小样本突发发送，尚不能决定正式传输模式。实时播放、流重置与长时间网络压力仍待验证。

### 本机分帧 QUIC 呈现

运行 `python3 scripts/test-agent-quic.py --app .cache/prd-macos-audit/Harbor.app --seconds 60`。arm64 Debug，内建屏 1、120 Hz、低电量关闭。VideoToolbox 预编码 1080p 拖动样本，120 Hz 重放，接收侧按帧号校验与排序后交付 agent-video。三轮各收到 7200 帧，标记验证开启，解码拒绝为零。

| 轮次 | 整轮呈现 | 预热后有效帧 / 源帧 | FPS | 长间隔 | 最大间隔 ms |
|---|---|---|---|---|---|
| 1 | 7197 | 7079 / 7080 | 119.6634 | 0.283% | 16.67 |
| 2 | 7195 | 7077 / 7077 | 119.6465 | 0.297% | 16.67 |
| 3 | 7196 | 7077 / 7077 | 119.5706 | 0.353% | 20.83 |

最初固定 2 ms 轮询时一轮 6 秒短测仅 119.39 FPS，后续按下一帧到期时间等待。三轮日志在 `.cache/d16-implementation/quic-playback.log`。本项为本机预编码回放，未同时施加丢包，未测 Windows 采集、网络端到端延迟或跨机稳定性。

### 实时 QUIC 重置恢复

执行 `python3 scripts/test-agent-quic.py --app .cache/prd-macos-audit/Harbor.app --reset`。Mac 内建屏 1、120 Hz、低电量模式关闭。实时 VideoToolbox 编码 720 个合成画面，在第 241 帧头发出后重置单向流。接收端通过控制流请求 IDR。恢复时间使用本机 CLOCK_UPTIME_RAW 和 Metal 实际呈现时间，包含发现序号缺口前的等待。

初测某轮重置至呈现 327.31 ms，其中重置至收到请求 271.60 ms。改为收到后续帧后最多等待两个帧周期，三轮分别如下。

| 轮次 | 重置至请求 ms | 重置至 IDR 进入发送端 ms | 重置至恢复呈现 ms | 成功解码 |
|---|---|---|---|---|
| 1 | 10.89 | 18.26 | 48.68 | 718 |
| 2 | 14.98 | 27.78 | 71.30 | 717 |
| 3 | 16.49 | 26.76 | 73.26 | 717 |

三轮均收到一次请求、末帧序号 720、零解码拒绝。250 ms 为本机回归阈值，不能用于判断跨机 P95 延迟。测试显式重置一帧，尚未覆盖真实拥塞触发的过期选择和跨机时钟校准。

## 2026-12-13 · 构建验证

在 arm64 Mac 上执行 `bash scripts/build-windows-agent.sh`。引导脚本固定 llvm-mingw 20261202 macOS Universal UCRT 版本，下载后校验 SHA-256，工具链解压至 `.cache/windows-tools`。

输出 `.cache/windows-agent/HarborProbe.exe`。交叉链接通过，llvm-objdump 确认为 x86-64 COFF，导入 D3D11、MFPlat、WinRT、WTSAPI32 与系统运行库，未依赖单独的 libc++ DLL。未签名、未部署。

探针创建自身测试窗口，检查 D3D11 硬件设备、WGC capture item、MF 的 NV12 到 H.264 编码器枚举以及 HarborAgent 动态通道打开结果。JSON 中 HRESULT 小于零表示失败，编码器数量 −1 表示枚举失败，策略为 null 表示未知。DVC 打开返回值不能证明双向回执成功。

## D3D11 与 WGC 测量模式

无参数时只执行能力检查。显式运行 `HarborProbe.exe --measure 120 60` 时，参数依次为目标帧率（30、60、120、144）及测量秒数（1–120）。测量要求 WTS 确认 RDP 会话，只采集探针自身的 1920×1080 无边框窗口。按 Esc 或关闭窗口中断。帧号标记 v1 位于 (64,64)，避免边框与圆角影响，只回读 128×32 像素。窗口尺寸不符或采集失败时返回非零。

预热 1 秒后，以 QPC 和 WGC SystemRelativeTime 统计同一窗口。submitHz 是 D3D11 提交速率，captureHz 是整段时长内有效标记数除以秒数，captureFPS 是首末有效标记间的平均帧率。报告另列重复、乱序、标记无效和长间隔。测量包含标记回读开销，不能推断编码速率或真实跨机呈现能力。

本机用 clang++ C++20 执行 `windows/agent/probe/tests/cadence.cpp`，验证四档节奏、预热、截止边界、短暂突发、重复与乱序以及有行填充的标记读取。Windows 测量模式仅完成交叉编译。

## 转换与编码测量

`HarborProbe.exe --measure 120 60` 末尾可追加以下模式。每轮只运行一种，保持相同会话、尺寸和目标负载。

| 模式 | 测量范围 |
|---|---|
| capture（默认） | WGC 与标记回读 |
| convert | 增加 D3D11 Video Processor 全范围 BGRA 到 BT.709 限幅 NV12、同步回读和行填充移除 |
| hardware | 增加首个硬件 H.264 MFT 的内存输入与编码完成统计 |
| software | 增加首个同步软件 H.264 MFT 的内存输入与编码完成统计 |

请求 High Profile、低延迟、零 B 帧。144 FPS 负载使用 Level 5.2，超过 5.1 的宏块速率上限，仅供压力测试。初始化失败时保留 HRESULT，不自动切换编码器。硬编若只接受 DXGI 表面，须另测 GPU 直通路径，不能据此判断硬件上限。

conversionHz 和 encodeHz 以整段秒数为分母。encodeFPS 与 encodeLongRatio 按输出完成时刻计算。仅匹配已提交源帧 PTS 的非空结果参与计数，最多跟踪 32 个在途输入。backpressure 和 unmatched 包含预热与收尾，分别统计未接收输入与无法匹配的输出。硬编和软编均包含同步回读开销，不能用作正式 GPU 直通链路的性能结论。

processCPUPercent 取预热后测量窗口内探针进程用户态与内核态时间增量，除以对应 QPC 实际间隔。100% 对应一个逻辑核，无法采样时为 null。包含渲染、采集和回读，不含外部服务。GPU 占用仍需在实机单独记录。

arm64 macOS 上已通过固定工具链交叉构建和可移植测试，覆盖 NV12 行跨度、容量、时间戳乱序匹配、重复回执与在途上限。尚无 Windows 运行证据。

### 录制样本

单独运行 `HarborProbe.exe --measure 60 5 hardware --record` 或对应的 software 模式。当前目录独占新建 `HarborProbe.h264`，文件已存在则失败。仅接受 Annex B 起始码，写入包含预热的合成窗口编码输出。recordedFrames 大于零的轮次包含同步写盘，排除在选档数据外。中断或失败可能留下不完整文件。仅使用正常退出并经过解码、色彩和标记验证的样本，完整文件放入本地缓存。

### 持续吞吐候选档

同一会话、配置和编码模式的四种负载各三轮，每轮 60 秒，将正常退出轮次的 JSON 逐行汇总。运行 `python3 scripts/agent_feasibility.py runs.jsonl --context remoteapp --configuration current`。桌面用 desktop，用户调整后用 adjusted。两个标签由操作者提供，需核对会话类型和系统配置记录。

脚本按 QPC 排除重复或重叠轮次，拒绝混用硬软编码、录制、标记异常和回执异常。每档负载分别取三轮各阶段最低持续速率。candidate 为 null 表示数据未支持任何档位。提交计数仅用作源端初筛，还需核对真实源帧、原生交付和设备证据，才能决定 T。

## 阶段 F 验收状态

| 证据 | 完整 RDP 桌面 | RemoteApp |
|---|---|---|
| 30、60、120、144 FPS 源画面与采集 | 待测 | 待测 |
| 硬件与软件编码吞吐、GPU/CPU | 待测 | 待测 |
| 原生交付与窗口映射 | 待测 | 缺可核对源帧的基线 |
| 双 DVC 收发与恢复 | 待测 | 待测 |
| 会话策略及用户调整后对照 | 待测 | 待测 |

目标档位未定。用户此前确认暂无可用于正式 Agent 联验的 Windows 环境，先完成本机链路。未运行旧的临时动画程序，也未修改 Windows 配置。参见[阶段 F 选档规则](macos-d16-agent-plan.md)。
