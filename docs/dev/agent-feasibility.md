# Windows Agent 会话可行性

## Task 27 发送积压恢复（2026-12-13）

正式发送队列满时清理未提交的画面，保留 QUIC 在途数据，等待 IDR 后恢复。未恢复时每 250 ms 再请求一次，1 秒后结束共享。Mac 本机测试使用 VideoToolbox 的 120 Hz 样本，C++ 队列丢弃 59 帧，Swift 解码并确认传输帧 1、2、3 对应画面标记 1、61、62。18 项视频回归通过。该样本含预设 IDR，Windows MF 实际响应请求的速度仍待验证。

复现时先用 `scripts/test-agent-encoder.py --fps 120 --seconds 2 --output .cache/windows-agent/video.hav2` 生成样本。用 `clang++ -std=c++20 windows/agent/tests/hav2.cpp -o .cache/windows-agent/queue-test` 编译，再运行 `.cache/windows-agent/queue-test .cache/windows-agent/video.hav2 .cache/windows-agent/recovery.hav2`。将两个文件的绝对路径分别作为 HARBOR_H264_FIXTURE 和 HARBOR_RECOVERY_FIXTURE 传给 `scripts/test-macos-controllers.py --filter AgentVideoTests`。

## Task 29 状态与回退（2026-12-13）

后续已接入按主机、会话类型分开的本地编码能力缓存。仅保存通过持续速率测试的编码器、档位和环境摘要。系统构建、更新版本、DXGI 适配器或驱动信息改变后重新评估，读取不到摘要时仅使用本次实测。自动增强需要匹配的能力记录或本次持续达标。缓存不包含窗口标识或授权。新增缓存回归后 95 项组合测试通过，原生恢复样本为 21.6 ms。QUIC 回环验证心跳和能力查询的回复顺序。Windows 真实环境摘要及故障注入仍待实测。

截至 `6b8755dd`，配对面板显示 QUIC、软硬件编码、实际呈现 FPS、目标档位、HAV2 码率与 P95 延迟。Mac 每约 400 ms 发起探测，按近五秒内低往返时间样本的中点校准 QPC 与 Mac 呈现时钟。半个往返时间作为偏差估计的不确定度。未取得样本时不显示延迟数值。心跳未回复、视频流未收齐或排队缺帧的超时均暂定一秒，预留原生呈现时间。最后一次回退原因显示在当前 RDP 视图菜单，收到原生帧的实际呈现回调才显示耗时。

arm64 Mac 的 94 项组合回归全部通过。单独运行和组合运行的 Metal 夹具从触发回退到原生首帧实际呈现分别为 23.3 ms 和 16.3 ms，验证原生纹理已更新。该测试不含跨机失联检测。QUIC 回环覆盖心跳、重复 IDR 请求与八条分帧流共用连接。Windows x64 只做交叉编译。实机中断、编码与解码故障、身份变化的恢复测试以及按主机环境缓存能力仍待完成。

## Task 28 同窗口切换（2026-12-13）

截至 `ee7c1d97`，Vault 主机字段 `rd_video_mode_v1` 可取 native、automatic、preferAgent。旧值、缺失值和未知值均按 native 处理。布局恢复只保存模式，不保存授权。用户在非原生模式下从当前 RemoteApp 菜单选择「使用共享画面」，核对 RAIL 与 Windows HWND 和 PID。绑定同时依赖当前 RDP 会话、RAIL 窗口代次和每帧的 HAW1 身份。标题仅显示给用户。

确认后发送 IDR 请求。首个解码关键帧呈现前保留独立查看窗口，5 秒未成功则取消。自动增强暂按画面宽高比误差不超过 5% 筛选，优先 Agent 允许手动确认后缩放。该阈值是实现暂定值，真实窗口装饰和多 DPI 仍需实测。能力缓存与基于性能的自动选择待 Task 29。

arm64 Mac 隔离测试覆盖设置往返和迁移、VNC 隐藏、窗口身份字节顺序、控制流重复请求合并。Metal 同窗口测试收到正的呈现时间，增强期间更新了原生纹理，恢复时读取最新纹理并核对窗口位置、画布、第一响应者和会话对象。使用本机测试码流及模拟原生图面，未验证 Windows 实际键鼠输入、跨机回退时延或 T 档。

## Task 27 配对基础（2026-12-13）

截至 `46d7b7e4`，配对后选择目标窗口，点击 Share window，核对 Mac 指纹、PID、HWND 并单独确认。Windows 将 WGC 的采集时间与 MF 输出按 PTS 配对，发送 HAV2 H.264。Mac 在独立只读窗口通过 VideoToolbox 和 Metal 显示。停止、断线或关闭查看窗口后需重新配对。软件编码需先通过速率判定。当前按 60 档试运行，未通过时尝试软件 30 档，未验收跨机性能。

本机分段回归覆盖 8 条独立单向流的数据和内存释放、240 帧 C++ 封装与 VideoToolbox 样本逐字节一致、14 项 AgentVideo 测试（含连续 30 帧解码标记、尾随数据、截断、错误序号）。实际 Windows 编码器的 SPS/PPS、分辨率变化、WTS 延迟与共享停止时效仍需联验。正式链路过载时目前停止共享，尚未接入基准中的动态反馈及 IDR 恢复。

截至 `182c4d53`，arm64 Mac 通过四组 Core 回归（DVC、插件、RAIL 和绘制）。插件逐字节接收 PAIR，覆盖未授权、过期确认、篡改指纹、写失败、撤销和重连。C++ 客户端通过进程内 Core 对接测试。Mac 隔离宿主 `testAgentSessionIdentity` 验证两次生成的临时指纹不同，证书摘要匹配，导入后签名和验签成功。Windows x64 交叉编译与三项 SHA-256 校验通过。

双端入口已在 `a68d7ba1` 和 `5213f50e` 接入。Mac 在交互式 RDP 的视图菜单打开「Harbor Agent 配对」，选择本机局域网 IPv4 地址，发起配对。Windows 在同一会话的 Agent 窗口点击 Pair with Mac。核对两端的 Mac 和 Agent 两行 SHA-256 指纹，先在 Windows 点击 Confirm fingerprints，再在 Mac 点击「确认指纹」。未确认时限为 120 秒，Mac 关闭面板或 Windows 点击 Disconnect 可撤销。选择预览窗口与配对分别确认。

本轮通过 Windows 交叉构建、Mac 隔离宿主指纹格式及签名验证、中英文目录检查。配对授权后 Agent 主动连接 Mac 的 QUIC 控制流。运行 `python3 scripts/test-agent-quic.py`，正式 AgentLink 客户端在 Mac 回环使用测试证书，验证未获授权时拒绝启动、正确随机数回执、错误回执明确拒绝。另有双向证书不匹配、ALPN 不匹配、顺序流、分帧流和丢包回归。Windows WTS、双端交互和跨机撤销仍待实测。跨机档位 T 未定。

## Task 26 · Windows 本地预览

运行 `bash scripts/build-windows-agent.sh` 输出 `.cache/windows-agent/HarborAgent.exe`、探针、Helper 和 SHA-256 清单。签名脚本覆盖三个程序，正式证书仍待提供。

Agent 仅在 RDP 会话中运行。选择可见的顶层窗口，点击 Preview，核对 PID、HWND 和标题后确认。确认前后核对会话、进程创建时间和窗口线程，WGC 绑定该捕获项，按代次检查选择。Stop、Refresh、锁屏、断开、捕获项关闭、目标隐藏或最小化会终止预览，恢复需要重新确认。尺寸变化时重建捕获池与交换链缓冲。当前界面为英文，预览在 640×360 范围内按源画面比例居中，几何测试覆盖竖屏、宽屏和极端长宽比。

预览前可选 Test H.264 encoding，默认关闭。目标尺寸按比例缩至 1920×1080 以内并向下对齐偶数。优先测试 60 FPS 硬件 MFT，GPU 转换及 DXGI 输入复用探针组件。失败后尝试软件 60、30 档。各档预热 2 秒，再采样至少 2 秒，界面显示编码方式、目标档、已完成输出速率和进程 CPU。源端不足且转换与编码占用不足 90% 时显示等待画面变化。尺寸变化后重新测试。编码不可用时保留本地预览，编码输出不保存、不传输。当前配置不用于决定 T。

2026-12-13 在 arm64 Mac 通过授权身份、代次、编码尺寸、预览几何、软件降档与行跨度单测、Go 发送端回归、llvm-mingw 交叉编译及三项 SHA-256 校验。未部署到 Windows，预览行为及实际软硬编兼容性待验证。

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

### 实时 QUIC 压力回报

同一测试入口将 `--reset` 换为 `--adaptive`（拖动）或 `--motion`（高运动）。实时编码 6 秒，第 2 至 3 秒对新开流的载荷按帧限速，分别为 20000 和 1450000 字节/秒。控制流回传接收与呈现压力，编码器目标从 40 依次降至 30、22、20 Mbps。

高运动首次测试逐数据报等待可读事件导致积压，预热后仅 83.55 FPS。改为连续发送同一访问单元的待发包并轮询接收，复测 116.87 FPS，长间隔 2.68%，720 帧全部解码，11 次回报含 7 次传输压力。每秒实际 HAV2 载荷含帧头依次为 25.61、12.31、12.82、9.61、9.45、7.82 Mbps。内容也影响输出大小。压力反馈闭环通过，该轮未达到 120 档性能门槛。

### 排队超时与参考帧

同一实时入口使用 `--expiry`，按相对排队时间选择过期操作。首次限速试验同一拥塞段触发五次重置、少解码 109 帧。增加 IDR 与队列恢复条件后，复测一次重置、一次 IDR 请求、成功解码 714/720，零解码拒绝。预热后 114.76 FPS，长间隔 3.55%，未达 120 档。另有一轮窗口不可见、末帧 463，客户端超时，原因未复现。

本轮 VideoToolbox 没有触发非参考帧省略。该分支仅有 C++ 多切片分类与时间边界、Swift 受控插入跳过标记和默认拒绝的回归证据。13 项 AgentVideoTests 通过。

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
| dxgi | 使用独立 NV12 纹理和 DXGI 设备管理器直接输入硬件 MFT，不回读完整画面 |
| software | 增加首个同步软件 H.264 MFT 的内存输入与编码完成统计 |

请求 High Profile、低延迟、零 B 帧。144 FPS 负载使用 Level 5.2，超过 5.1 的宏块速率上限，仅供压力测试。初始化失败时保留 HRESULT，不自动切换编码器。硬编若只接受 DXGI 表面，须另测 GPU 直通路径，不能据此判断硬件上限。

conversionHz 和 encodeHz 以整段秒数为分母。encodeFPS 与 encodeLongRatio 按输出完成时刻计算。仅匹配已提交源帧 PTS 的非空结果参与计数，最多跟踪 32 个在途输入。backpressure 和 unmatched 包含预热与收尾，分别统计未接收输入与无法匹配的输出。硬编和软编均包含同步回读开销，不能用作正式 GPU 直通链路的性能结论。

processCPUPercent 取预热后测量窗口内探针进程用户态与内核态时间增量，除以对应 QPC 实际间隔。100% 对应一个逻辑核，无法采样时为 null。包含渲染、采集和回读，不含外部服务。GPU 占用仍需在实机单独记录。

arm64 macOS 上已通过固定工具链交叉构建和可移植测试，覆盖 NV12 行跨度、容量、时间戳乱序匹配、重复回执与在途上限。尚无 Windows 运行证据。

### GPU 输入对照

`HarborProbe.exe --measure 120 60 dxgi` 使用同一 D3D11 设备和支持 MF_SA_D3D11_AWARE 的硬件编码器。仍回读标记小区域以验证来源，转换计数表示 GPU 命令已提交，实际编码完成以输出匹配为准。每个在途样本独占纹理。若硬件不支持此模式会返回错误，不混用其他编码路径的结果。仅通过交叉编译和选档脚本测试，尚未在 Windows 验证设备管理器或真实吞吐。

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
