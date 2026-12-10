# macOS G2 优化与屏幕核验（2026-12-11）

目标：完整 Release 应用经真实 PTY 执行大文件 `cat`，吞吐至少 100 MB/s，120Hz 下掉帧率低于 1%。解析器单测不能代替完整应用验收。

## 屏幕与电源条件

最早的性能探测确实使用过 Dell。此前仅记录 `NSScreen` 名称和最大刷新率，不足以独立核验负载期间窗口的位置；现在在 ready、cat-start、cat-end 保存显示器 ID、真实模式刷新率、WindowServer 窗口坐标、屏幕交集、电源和热状态。负载中换屏、窗口未完整位于目标屏、低电量模式开启或缺少证据时，G2 不予通过。

本机一次已核验的真实负载记录如下，坐标均为 WindowServer/Quartz 坐标：

| 项目 | 记录 |
|---|---|
| 显示器 | 内建视网膜显示器，ID 1，builtIn=true |
| 屏幕范围 | x=2560、y=0、宽1512、高982 |
| 验收窗口 | x=2616、y=73、宽1400、高870 |
| 窗口落在内建屏的面积比例 | 100% |
| 模式及最大刷新率 | 120Hz / 120Hz |
| 缩放 | 2× |

原系统在接电时也启用了低电量模式。用户关闭后，旧版本也恢复到约 120fps，因此不能把从 60fps 到 120fps 的全部提升归因于代码。经过用户明确允许，另做了一次约3秒的主显示器切换探针；三块显示器坐标已核对并完全恢复，没有保留主屏设置修改。

当前会话也曾被切换为只有“虚拟屏93”的60Hz桌面。对应5次 ready-present 超时保留在 `app-verified/`，不算成功样本，也不用于吞吐比较。

## 实现

- 在固定版本 libvterm 0.3.3 上添加可选的已解码 ASCII 连续段回调。解析器继续负责字符集、组合字符、插入模式、双宽/双高行和换行；其既有 callback table ABI 不变。macOS bootstrap 应用 `core/patches/libvterm-0.3.3-ascii-runs.patch` 并更新独立 stamp，未打补丁的头文件继续使用原逐字形回调。
- Core 批量写入单格字符，并复用循环行中已初始化的统一样式。缓存描述物理单元格前缀，独立于逻辑 `used`；擦除、移动、历史恢复等任意修改均失效。缩窄后写入仍裁剪 `used`，避免已不可见的旧内容影响后续裁行和历史顺序。
- Metal 缓存空轮廓字形，避免每帧为每个空格重复查询 CoreText。缓存有上限，atlas rollover 保留既有生命周期；普通字形的临时分配失败不缓存为空字形。
- 验收默认选内建屏，也可显式指定 `HARBOR_PERF_DISPLAY_ID`。`report.display.json` 在负载执行时实时写出，可直接检查当前窗口位置；`screenSamples` 保存起止证据。脚本支持 `--core-benchmark`，使非默认构建目录的应用与解析器基准对应。

## 同条件比较及回归

在内建120Hz屏幕、低电量模式关闭的同一条件下，旧版本3次完整应用吞吐的中位为 **86.74 MiB/s**。新版本早期单次为 **127.33 MiB/s、119.15fps、掉帧0.71%**，吞吐相对上述中位提高约47%；这个样本已经跨过 G2 门槛，重复验收另行记录。

此前43.95 MiB/s的数据包含低电量模式影响，不作为纯软件收益的比较基线。

- Core 完整回归：41/41 通过。
- VT 的 ASan/UBSan：31,933项检查通过，含传输分片、组合字符、宽字符、属性、换行以及缩窄后逻辑范围回归。
- 与原实现做10,000次确定性编辑/缩放差分，光标、所有 cell、颜色属性、超链接、历史和换行状态完全一致；不启用依赖扩展的编译路径也通过相同差分。
- Swift 模型层：343项，342通过，1项真实RDP集成跳过。
- 渲染回归：19项，18通过，1项独立屏幕呈现测试按显式设备测试门禁跳过；包含空格缓存像素与重复渲染回归。
- 最终 Universal Release 的 arm64/x86_64 架构、签名和发布字符串门禁均通过。可执行文件 SHA-256 为 `d6da789ea745e63d444e221656868b4a631ba1561f9b63d64e2f804d0ca30192`。

## 重复验收

最终构建的5轮重复验收尚未完成：当前图形会话再次只提供60Hz虚拟屏。上述优化过程中的单次通过早于最后的空字形缓存失败重试处理和缩窄范围修正，不能代替最终二进制的重复验收。条件等待脚本在300秒内未检测到稳定的真实120Hz桌面，未产生新的有效样本；临时 LaunchAgent 已清理。待真实120Hz桌面持续可用后补齐重复结果。

在正常 macOS 桌面运行，保持内建屏可用并关闭低电量模式：

```sh
source scripts/env-macos.sh
BUILD_DIR="$PWD/.cache/g2-optimization/release" bash scripts/build-macos-app.sh --release
python3 scripts/benchmark-macos.py \
  --app .cache/g2-optimization/release/Harbor.app \
  --core-benchmark .cache/g2-optimization/release/arm64-rel/core/tests/bench_vt \
  --output .cache/g2-optimization/app-verified-normal --runs 5
```

本机工件目录：`.cache/g2-optimization/`。`baseline-normal-power/` 是旧版3次比较；`app-cache/` 是上述单次达标证据；`core-verified.log`、`asan-final.log`、`renderer-final-tests.log`、`fuzz-*.log` 保留验证结果。原始失败、探针和临时脚本留在本机缓存，不提交到仓库。
