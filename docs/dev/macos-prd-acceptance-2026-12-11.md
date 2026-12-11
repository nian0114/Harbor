# macOS PRD 修复与验收记录（2026-12-11）

依据 `docs/PRD.md`。本记录区分代码修复、自动回归与设备验收；不能据自动测试通过宣称 G1–G7 全部完成。

## 已修复

- Workspace 在线计数、断开和唤醒判断使用实际叶子会话，覆盖辅助窗口。
- 主机分组 chip 更新标题后保留当前主题文字颜色。
- 窄主机卡片隐藏的隧道、本地及自定义标记仍可从完整 tooltip 读取。
- 跨窗口移动最后一个标签后，关闭空源窗口优先保留接收窗口的前景顺序。
- 配对码自然宽度为分数点时，原生文字单元格不再意外多换一行；窄布局和文字选择保留。
- 开发截图按请求的像素尺寸生成 sRGB 缓存，避免 Retina 缓存缩小后改变字形边缘与半透明边框。
- SSH 压力测试等待远端进入 raw PTY 模式再发送二进制数据，消除控制字符误触发信号的竞态。
- 更新陈旧的导出、页面保留、表单、按钮和手势测试契约；等待真实的异步呈现，保留操作与草稿断言。

## 回归证据

| 检查 | 结果及边界 |
|---|---|
| Core | 41/41 通过 |
| Swift 模型层 | 343 项，342 通过；1 项真实 RDP 集成跳过 |
| AppKit | 完整运行 403 类后复验受影响类；合并结果 1370 通过、0 失败、2 跳过 |
| AppKit 跳过项 | 独立屏幕呈现和拖动分隔后的 Metal 呈现；普通 suite 不启用这两个显式设备测试 |
| 截图修复回归 | 41 类、145 项全部通过；未放宽像素颜色或字形断言 |
| SFTP 1 GiB | 隔离真实 SSH/internal-sftp，上传与下载、SHA256、mtime、权限检查，192 项通过 |
| 持久 SSH | 真实 SSH/SFTP 安装、脱离与重附着；直连及 ProxyJump 各 28 项检查通过 |
| i18n | 1637 个 Swift msgid、1088 个 C msgid 均有英文翻译 |
| Universal Release | arm64/x86_64 构建、签名及无开发钩子门禁通过；最新 DMG 约 17.18 MiB |

SFTP 可重复验收命令：

```sh
source scripts/env-macos.sh
ninja -C .cache/macos-build/arm64 core/tests/test_sftp
HARBOR_SFTP_TEST_1GIB=1 .cache/macos-build/arm64/core/tests/test_sftp test_main_ops
```

测试隔离了数据目录和 SSH 服务；没有停止或控制用户已有的 Harbor 会话。工具会话中的其他 Harbor 进程仍在运行，因此性能数据也不是专用空载机器的结果。

## 性能及尚未签收的项目

性能运行打开独立 Release 窗口，读取真实 Metal drawable 呈现时间及进程 physical footprint。窗口选择在启动居中之后执行，报告读取实际呈现窗口所在屏幕；G2 同时要求负载期间的目标刷新率至少 120Hz。

当前机器：Apple M5、macOS 27.0；内置屏幕当前模式及标称时钟均为 120Hz，两台外接 Dell 为 60Hz。只读屏幕探测和实际呈现结果不能互相替代。

- **G1**：最终 5 次重复进程启动样本均低于 1.5 秒，中位 861.6 ms、最慢 1274.0 ms；没有清空文件缓存，也没有模拟 Finder 点击，因此严格冷启动验收仍待完成。
- **G2：最终5轮通过**。内建120Hz屏、低电量模式关闭，窗口100%位于内建屏；吞吐中位111.05 MiB/s，最低104.51 MB/s，实际119.67–120.00fps，掉帧0–0.28%。相较同电源条件旧版3轮吞吐中位提高约28%。此前43.95 MiB/s、约60fps的数据受低电量模式影响；实现、失败记录和逐轮证据见 [macos-g2-optimization.md](macos-g2-optimization.md)。
- **G3**：已有加密、同步和备份回归通过，正式独立安全审计仍未完成。
- **G4**：缺少跨设备、同城网络上的真实端到端 P95 测量；本机 relay 测试不能代替。
- **G5**：规则引擎回归不代替 20 个真实 AI CLI/编译/下载任务的通知准确率统计。
- **G6**：最终 5 次空闲内存的 physical footprint 最高 97.67 MiB，低于 150 MiB；Universal DMG 低于 40 MB。
- **G7**：持久会话直连/跳板重附着已验证；这不等同于全部弱网和 60 秒断网场景签收。
- **硬件与兼容性**：用户确认有正常桌面和 120Hz 屏幕，目前无 FIDO2 安全密钥及 USB 串口设备。真实注册/触摸/PIN/串口收发仍待硬件验收；macOS 13、Intel 实机、VoiceOver 和 Touch ID 交互也未据本机测试签收。

## 本机工件

目录：`.cache/prd-macos-audit/`。日志和二进制不提交到仓库。

- `core-final.log`、`kit-final.log`、`merged-final-results.json`：回归结果；合并记录明确标记完整运行与后续复验。
- `final-ui/`、`capture-ui/`、`pairing-fixed.log`：各测试类原始日志。
- `sftp-1gib.log`、`persistent-direct.log`、`persistent-jump.log`：真实网络协议测试。
- `release/Harbor.app`：最新 Universal Release；`dist/Harbor-0.1.0.dmg`：对应安装包；`package-latest.json` 和 `package-latest.log`：最新门禁、体积与 SHA256。
- `gui-performance-final/summary.json`：最终 5 次样本及逐项判定，全部运行完成。
- `gui-performance-120hz-final/`、`launch-services-probe/`、`gui-performance-cadence/`：中间探测；较早一次 cat 起始标记缺失的失败保留。调高显示时钟最小刷新率未改善 60fps，试验代码已撤回。
- `display-rates.log`：屏幕实际模式与标称时钟。
