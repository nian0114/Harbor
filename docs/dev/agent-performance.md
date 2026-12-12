# Agent 与 RemoteApp 帧统计

## 2026-12-13 · 720p 本机基线

环境为 arm64 Debug，内建屏 1，120 Hz，低电量模式关闭。以 `8551d7f6` 加本次统计改动构建。下表为 Task 2 单轮接入检查，不是 1080p 性能验收。

| 路径 | 整轮 | 预热后 | 长间隔 | 源端缺帧 |
|---|---|---|---|---|
| HAV1 图案，本机 TCP | 1080 收到、1080 提交、1079 呈现 | 959 帧，7.9832 s，120.00 FPS | 0/958 | 0/959 |
| RemoteApp 合成窗口 | 598 个有效呈现回调 | 477 帧，3.9666 s，120.00 FPS | 0/476 | 无源帧号，未计算 |

运行 `python3 scripts/benchmark-agent-video.py --app .cache/prd-macos-audit/Harbor.app` 和 `HARBOR_RAIL_DISPLAY=builtin python3 scripts/test-macos-controllers.py --build-dir .cache/prd-macos-audit --filter RemoteAppWindowTests.testDynamicSurfacePresentation`。真实 Windows 的 RemoteAppLiveTests 也接入同一统计，本次未运行跨机测试。

预热自首次成功呈现起算一秒，分母起点为首个进入测量的有效帧。HAV1 图案的序号经像素校验，结束序号已知，包含末尾未呈现的帧。无标记的路径只统计回调节奏，不提供丢帧结论。长间隔严格大于目标周期的 1.5 倍。JSON 中的 lastTimes 使用单调时钟秒，缺少的采集、编码、发送阶段不填零。

首次尝试时系统报告低电量模式开启且窗口可见性检查失败，仅约 60 FPS。该轮不计入验收，并据此补测末尾帧未呈现的情形。
