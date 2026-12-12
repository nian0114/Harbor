# Agent 与 RemoteApp 帧统计

## 2026-12-13 · 1080p 本机单矩形基线

在 `e89f858f` 加双槽 Metal 上传缓冲复用的 arm64 Debug 构建中，执行三次 `python3 scripts/benchmark-agent-video.py --app .cache/prd-macos-audit/Harbor.app --version 2 --height 1080 --seconds 60`。内建屏 1，120 Hz，低电量关闭，窗口可见。每轮发出并收到 7200 个带标记的不同源帧。下表前三列计数为整轮，FPS、长间隔与丢帧使用首秒预热后的窗口。

| 轮次 | 接收 | 提交 | 呈现 | 预热后呈现 / 源帧 | FPS | 长间隔 | 丢帧率 |
|---|---:|---:|---:|---:|---:|---:|---:|
| 1 | 7200 | 7190 | 7186 | 7066 / 7069 | 119.917 | 3 / 7065 | 0.0424% |
| 2 | 7200 | 7200 | 7197 | 7079 / 7079 | 120.002 | 0 / 7078 | 0% |
| 3 | 7200 | 7200 | 7197 | 7078 / 7078 | 120.002 | 0 / 7077 | 0% |

移动色块与固定标记的单矩形覆盖大量静态背景，每轮 4,062,041,872 字节，约 67.7 MB/s。该场景达到本机局部更新门槛，尚未覆盖四类场景、压缩视频及跨机验收。

## 2026-12-13 · HAV2 动态尺寸短测

运行 `python3 scripts/benchmark-agent-video.py --app .cache/prd-macos-audit/Harbor.app --version 2 --height 720 --resize-at 300`。Go 经本机 TCP 发送 1080 帧，Swift 从第 300 帧切换至 1080p，全部通过帧号校验并提交。内建 120 Hz、低电量模式关闭，全程实际呈现 1073 帧。预热后 956/960 帧，平均 119.501 FPS，长间隔 1/955。传输 547183696 字节，当前仅发送单一变化包围矩形。HAV1 兼容复测预热后 120.001 FPS。

该次短测混合两种尺寸，仅用于协议互通和纹理切换验证。尚未完成固定 1080p 三轮 60 秒验收。

## 2026-12-13 · 720p 本机基线

环境为 arm64 Debug，内建屏 1，120 Hz，低电量模式关闭。以 `8551d7f6` 加本次统计改动构建。下表为 Task 2 单轮接入检查，不是 1080p 性能验收。

| 路径 | 整轮 | 预热后 | 长间隔 | 源端缺帧 |
|---|---|---|---|---|
| HAV1 图案，本机 TCP | 1080 收到、1080 提交、1079 呈现 | 959 帧，7.9832 s，120.00 FPS | 0/958 | 0/959 |
| RemoteApp 合成窗口 | 598 个有效呈现回调 | 477 帧，3.9666 s，120.00 FPS | 0/476 | 无源帧号，未计算 |

运行 `python3 scripts/benchmark-agent-video.py --app .cache/prd-macos-audit/Harbor.app` 和 `HARBOR_RAIL_DISPLAY=builtin python3 scripts/test-macos-controllers.py --build-dir .cache/prd-macos-audit --filter RemoteAppWindowTests.testDynamicSurfacePresentation`。真实 Windows 的 RemoteAppLiveTests 也接入同一统计，本次未运行跨机测试。

预热自首次成功呈现起算一秒，分母起点为首个进入测量的有效帧。HAV1 图案的序号经像素校验，结束序号已知，包含末尾未呈现的帧。无标记的路径只统计回调节奏，不提供丢帧结论。长间隔严格大于目标周期的 1.5 倍。JSON 中的 lastTimes 使用单调时钟秒，缺少的采集、编码、发送阶段不填零。

首次尝试时系统报告低电量模式开启且窗口可见性检查失败，仅约 60 FPS。该轮不计入验收，并据此补测末尾帧未呈现的情形。
