# macOS 性能采集与实现边界

## 实现

终端仍用 CoreText 做字体回退和字形布局，用 Metal 字形图集绘制字符、背景、选区、查找、光标、IME 和滚动条。字形缓存包含真实 X/Y 缩放和基线的 1/64 设备像素相位，按该相位光栅化，再放置到整数设备像素边界；不先生成整数原点的字形再用双线性平移。这避免 1× 下笔画变糊，并保持缩放后的 CJK 字形使用实际绘制尺寸。2048² BGRA 图集有容量上限，换页不覆盖尚在 GPU 使用的纹理。远程桌面直接上传 BGRX 纹理，忽略 X 字节作为 alpha，两个纹理槽随提交轮转，避免 GPU 读取期间被下一帧覆盖。无 Metal 时保留原 CoreText/CGContext 与 Core Animation 图像路径。Intel 独显使用 managed 纹理，读回前同步；统一内存设备使用 shared 纹理。

终端输出按当前显示器的显示链接合流：macOS 14+ 用 NSView display link，macOS 13 用对应显示器的 CVDisplayLink，仅显示链接创建失败时才按屏幕上限使用计时器。空闲、隐藏、离窗及被遮挡时停止调度；换屏后重新建立。光标仍按原来的闪烁周期更新，不持续空转 120Hz。可见 VT 区域经 `hb_vt_copy_cells` 批量拷贝，原生锁释放后才做 Swift 颜色转换；generation、视口、布局不变时复用快照与行哈希。

libvterm 使用 O3 + LTO，保持上游解析器语义，不绕过转义、编码、组合字符和光标状态。独立构建标记使旧 sysroot 在下次 bootstrap 时重建该库；arm64 与 x86_64 使用相同优化。

SFTP 文件表的行复用与选中状态更新只刷新当前行内的继承文字和图标；相同前景作用域直接返回，主题切换仍保留全局刷新。此前每次行作用域赋值都会遍历全应用继承文字注册表并使全部注册图标失效，开着多个 Tab 时会放大滚动开销。文本列的固定字体与颜色仅在 cell 创建时绑定，纵向滚动不再重复写入表头尺寸与横向偏移，列宽不变时也不重复设置文档尺寸。

`InheritedScopeTests` 用 400 个无关绘制视图、80 次行作用域切换和 80 次重复状态赋值验证此路径：修复前产生 64,000 次无关绘制失效，修复后要求为 0，并保留主题全局刷新断言。这是失效范围回归，不是屏幕 FPS。`SftpScrollingTests` 另覆盖 4,000 项真实文件表的往返滚动、跨窗口文字访问与表头对齐；需要 `scripts/test-macos-controllers.py` 的应用宿主及可用桌面服务。本轮工具进程在 `NSApplication` 初始化时因桌面注册失败而中止，未取得该窗口用例及真实触控板/滚轮帧率的验收结果。

## 运行

先构建 Release 应用及 native debug core（后者供像素回归链接）。在普通 macOS Terminal 中执行：

```sh
python3 scripts/benchmark-macos.py --verify-metal --runs 5
```

该命令先运行 GPU 像素回归和一个短暂可见的 drawable 呈现测试窗口，再依次打开独立的 Harbor 窗口执行采集。每次使用独立数据目录与 Keychain DEK，不使用明文密钥测试开关，也不操作已有 Harbor 窗口或 SSH 会话。采集完退出自己的进程。首次 Keychain 授权交互会进入计时，应保留原始结果，授权后再单独采集稳定运行数据。结果默认位于 `.cache/performance-macos/summary.json`，每轮另有 report 和 process.log。GPU 回归失败会中止，不能以 skip 当作通过。

无桌面服务时可只运行解析器基线：

```sh
python3 scripts/benchmark-macos.py --vt-only
```

## 指标口径

- **启动**：父进程启动子进程前的系统 Mach host clock 时刻，到完整应用启动后的本地登录 Shell 实际执行唯一标记命令，以及包含标记的终端 drawable 呈现。命令中的标记用八进制转义，不能把 PTY 输入回显误判为命令输出。报告分别保留 Shell 往返与真实呈现时长。这是直接进程启动场景，不能冒充 Finder 图标启动或已清缓存的冷启动；不主动清系统缓存。
- **内存**：Shell 就绪后空闲三秒，分别读取 `task_vm_info.phys_footprint` 与 RSS；只计算应用进程，子 Shell/命令进程另算。没有 footprint 时保持缺失，不用 RSS 替代。吞吐测试在空闲样本之后开始，避免大文件分配污染空闲结果。
- **吞吐**：100 MiB、180 字节 ASCII 日志行，通过本地登录 Shell 的 `/bin/cat` 连续输出三次，记录输出开始/结束标记的真实间隔。另保留原生 VT 解析器的 ANSI/CJK 混合短行、ASCII 日志行两种独立基线。单位明确为 MiB/s，验收比较时转回十进制 100 MB/s。解析器基线不包含 PTY、GPU 或网络。
- **刷新**：只从 `MTLDrawable.addPresentedHandler` 的 `presentedTime` 统计；不把 VT/FRAME 通知、提交次数或定时器频率当作 FPS。仅统计持续 cat 工作区间；原始输出标记先等待 native feed 完成，再请求带递增序号的新绘制，只接纳该序号之后实际呈现的帧，避免误计尚在 GPU 中的旧画面。每个间隔按目标刷新周期估计缺失帧，报告 FPS、P95 间隔和掉帧比例。120Hz 判定同时要求真实屏幕上限、足够呈现样本、吞吐和掉帧阈值。隐藏/遮挡窗口不能取得有效显示验收样本。
- **共享**：可选使用真实 ShareService、真实 REST/两个 WebSocket peer、owner 本地 Shell 和输出 peer 的 drawable。输入从一个 peer 发出，计至另一个 peer 呈现唯一输出，连续测 100 次。全部时间在同一 Mac 的 monotonic 时钟上，走所配置的实际 Relay。该基线不等同于跨设备、同城网络、真实键盘事件的 G4 最终验收；跨设备结果仍需另行采集。

可选共享场景需要专用测试账号的 `HARBOR_PERF_SHARE_TOKEN`、`HARBOR_PERF_SHARE_VK`（32 字节 VK 的 Base64）、`HARBOR_PERF_SHARE_DEVICE`，并显式传 `--share-server https://…`。HTTP 只接受字面回环地址；远端继续要求 TLS 1.3、系统信任和持久公钥 pin。测试创建自己的临时共享，结束时 DELETE 并记录清理结果，不自动注册账号。结果与日志不记录这些凭据。只应对测试账号运行，不在正常账号中自动制造验收数据。

## 当前验收状态

工具会话可以完成 C/Swift 编译、原生解析测试、CPU 像素回归和解析器计时，但无法取得 Metal 设备/桌面 GPU 服务。Metal 像素对照因此明确跳过；Release 窗口呈现、启动、物理内存和同城跨设备共享延迟没有在该环境下验收。不能把构建成功等同于 G1/G2/G4/G6 已达标。

优化前 M5 arm64 Release 单轮解析器基线：混合短行 51.489 MiB/s，ASCII 日志行 58.532 MiB/s。O3/LTO 集成后单轮为 54.903 / 65.682 MiB/s，仍低于 100 MB/s；这是单轮基线，稳定数据以多次采集的 JSON 为准。达到吞吐目标仍需继续优化原生解析/PTY 链路并验证实际绘制，不能只添加 Metal 后勾选 G2。

安全相关变化独立于性能验收：普通/Release 不明文落盘 DEK 或同步密钥，按新版 FR-02 使用设备本地、不同步 iCloud 的普通 Keychain，不再创建 Secure Enclave 私钥或强制硬件包装。已有普通 32 字节 Keychain DEK 原位读取及验证，不重写；旧 vault.key / HBSE1 包装密钥经原数据库密文认证、独立 Keychain 目标写入及读回验证后迁移；失败保留来源，不替换 DEK。旧硬件信封仅保留解包兼容路径，实际硬件解包仍依赖原设备和授权；新建及普通密钥启动不需要硬件能力。DEBUG 文件密钥模式仍仅供隔离测试。同步与共享要求 TLS 1.3 + 系统信任 + 持久 SPKI TOFU pin。Developer ID 正式签名、Hardened Runtime 和公证按当前任务约定暂缓。

桌面回归曾确认 BGRX 纹理测试通过，但 1× 字形与 CPU 的行像素误差约 17/255，超过原有 12/255 阈值。原因是图集丢失小数基线与字距位置；修复保留上述设备像素相位，验收阈值保持不变。增加不依赖 Metal 的掩码合成对照，覆盖 1×/2×、小数字距和 X/Y 缩放；该测试与 GPU 使用同一光栅器，工具会话也能验证此回归。M5 桌面重跑已通过字形和 BGRX 纹理像素回归；可见窗口的实际 drawable 呈现仍需独立验收。

计时兼容 macOS Python 3.9：其 `time.monotonic()` 使用进程内原点，不能直接与另一个 Swift 进程的 uptime 相减。父进程通过 `mach_absolute_time` 与 timebase 换算传入系统 host time，并以跨进程 Swift uptime 对照验证。

屏幕呈现与离屏像素分开验证：终端在 AppKit 的普通 backing layer 下持有独立 CAMetalLayer，布局阶段同步子图层尺寸，避免 AppKit 的 contents 更新接管 drawable 表面；显示链接使用 SDK 要求的单参数回调。报告记录显示时钟 tick、可见/遮挡状态、表面挂载、提交/完成/实际呈现/跳过计数与 GPU 错误，超时保持失败，不用提交或 GPU 完成代替呈现。`--verify-metal` 的可见窗口冒烟测试先核对实际呈现回调，然后才运行完整应用采集。
