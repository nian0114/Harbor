# Mac 原型 UI 对比汇总

## 总判定

尚不能作为最终验收结论。当前只能判为部分通过。已有配对截图和构建、静态检查结果，但没有完成全量页面状态的逐对视觉判定。截图采集数量不作为通过数量。新鲜 New Tab 配对图确认查询文字仍被全选，当前归类为采集状态缺陷。

## 2026-12-25 Mac 续查

本节记录在上述历史基线之后新增的复现和采集。证据保存在 Mac 独立审计目录 /tmp/harbor-ui-40/review/audit/，没有复制到仓库。视觉对照尚未逐项完成，因此这些采集只证明配方执行、控件状态和指定行为通过，不计为视觉验收 PASS。

| 项目 | 原型预期与实测 | 证据 | 结论 |
| --- | --- | --- | --- |
| New Tab 六个重点场景 SM-N-070..075 | 在 nt2、nt3 两批新鲜 Mac 1400×900 截图中逐张对照原型参考。SM-N-070 最近主机顺序不同，Mac 将 10.87.102.179 排在 10.88.2.11 前面；场景种子没有真实连接历史，排序差异待归因。SM-N-071..075 查询字段均呈全选高亮，原型参考中查询文字未选中。manifest 中 postkey right --window … 已执行且焦点检查通过，但截图仍保留选区。 | /tmp/harbor-ui-40/review/audit/nt2/manifest.json、nt2.log、nt2/macos/SM-N-070..071.png；nt3/manifest.json、nt3.log、nt3/macos/SM-N-072..075.png；refs/SM-N-070..075.png | 6/6 新鲜采集并逐对复核。6 项均有可见差异，其中 5 项确认选区问题，1 项排序差异待归因。 |
| 片段主题 6 个场景 SM-V4-010/043/076/109/142/175 | 原配方寻找文本 group:prod，实际 DOM 将分组标签放在 .sc-title .tag，代码在 .sc-code。调整配方后，六主题的默认、悬停、按下、分组标签、代码块和空搜索状态都在 Mac Chrome 159、1400×900 实际采集。悬停与按下由 CDP 真实指针状态确认。 | snippet-retry/manifest.json、snippet-retry.log | 6/6 场景采集成功，尚未完成逐图视觉判定。首轮未命中证据保留在 proto-matrix.log。 |
| 会话监控和规则测试 SM-23/24 | 新鲜 Mac 图与 refs/SM-23.png、refs/SM-24.png 配对核实。SM-23 确认为监控设置页。SM-24 Mac 显示第二个“规则测试器”原生弹层；原型显示固定样例结果 Toast 并关闭监控弹窗。该差异符合原型 testRule() 固定演示逻辑。 | /tmp/harbor-ui-40/review/audit/verifywatch2/manifest.json、verifywatch2.log、verifywatch2/macos/SM-23.png、SM-24.png、refs/SM-23.png、refs/SM-24.png；docs/dev/ui-baseline.md C-D-366；prototype/app.js testRule()；macos/Sources/Harbor/WatchDialog.swift WatchTester | 2/2 新鲜采集并逐对核实。SM-24 差异归为原型演示占位，不登记为 Mac 缺陷。 |
| 监控截图中的状态栏 | 通过 ui-info id=terminal-status-watch 查询空状态栏字段时，自动化接口不返回隐藏字段。该项原检查报 IndexError，界面本身及状态栏默认隐藏逻辑由现有 WorkspaceStatusFieldsTests 覆盖。 | watch.log | 不能据此认定 UI 故障；完整状态栏视觉核验仍未完成。 |

片段配方变更只用于读取原型现有 DOM 结构，未改原型本身。Mac 场景中状态栏与终端画面的离屏渲染边界仍然存在，不能将终端内容的像素结果作为通过依据。

### 本次复核与当前连接限制

本次确认 ssh mac 仍因主机名无法解析而失败。审计目录中发现此前未纳入报告的 nt2、nt3、watch2 和 verifywatch2 Mac 批次。New Tab 两批生成于 2026-12-26 04:13 和 04:17 UTC，监控批次生成于 05:26 UTC。New Tab manifest 未请求自动配对图，但目录已有对应原型参考，本次已人工逐对查看。

SM-N-071..075 的新鲜截图仍保留完整蓝色文本选区。SM-N-071 和 SM-N-073 放大图位于 /tmp/harbor-ui-40/review/audit/crop-071.jpg 和 crop-073.jpg。证据指向采集器清选区动作未生效，不能推断为产品默认焦点缺陷。当前 Mac 连接不可用，无法继续修复或重采。

| 本次复核场景 | 新鲜 Mac 图 | 逐对视觉判定 | 结论 |
| --- | ---: | ---: | --- |
| SM-N-070..075 | 6/6 | 6/6 | 5 项选区差异，1 项最近主机顺序差异待归因。 |
| SM-23/24 | 2/2 | 2/2 | 场景身份和弹层差异已核实，SM-24 判为原型占位。 |
| 合计 | 8/8 | 8/8 | 5 项采集状态差异、1 项待归因排序差异、2 项监控场景核实。正式矩阵其余范围未复核。 |

验收仍为部分通过。当前连接不可用阻止了选区问题修复和重采，报告已按新证据更正，不再将这 8 项误报为 BLOCKED。

## 基线与范围

- 仓库基线：c9afac6f9f7f7e11f62417a4653ab08253a20cc4。
- 主清单：[ui-baseline.md](ui-baseline.md)，记录原型界面、交互、动效和截图矩阵。仓库基线 `c9afac6f` 的矩阵有 1,572 条，当前工作区又加了 SM-N-070 和 SM-N-071 两条，当前文件合计 1,574 条。截图证据生成时使用的是仓库基线，未覆盖后来增加的两条。
- 本轮自建的概括执行清单：/tmp/harbor-ui-40/pages.csv 与 /tmp/harbor-ui-40/states.csv，统计为 22 个页面和 207 个页面状态。这是抽样状态清单，不代表覆盖完整原型矩阵的 1,572 / 1,574 条场景。
- 截图证据：/tmp/harbor-ui-40/screens/，原型 1,080 张、Mac 1,080 张、配对元数据 1,080 份，匹配成 1,080 对。按文件名复算，它们覆盖 **16 个页面、45 个页面状态**，并在 6 套主题、2 种截图 DPR 和 2 种窗口尺寸下采集。遗漏协作页会把页面数误报为 15。
- 原协作截图误标为 `collab-modal`，实际画面是协作工作区，不是模态框。我已将 96 个相关截图和元数据文件改名为 `collab-workspace`，并同步修正临时采集脚本与 `states.csv`。图片没有重采，也没有因此增加视觉验收通过数。
- Mac 截图通过应用离屏渲染生成。DPR 1 和 2 表示截图倍率，不证明两种物理显示器环境均已验证。另有 88 / 1,080 份 Mac 截图元数据记录 `appActive=false` 且 `keyWindow=false`，包括若干 focus、弹窗和菜单状态；这些截图不能作为应用前台及键盘焦点状态的可靠证据，需复核或重采。
- 逐对人工检查没有形成完整验收记录，因此合格视觉 PASS 数为 0。其余 6 个页面和 162 个概括页面状态没有进入该批截图。正式矩阵的全量场景还远大于这 207 个概括状态。

## 覆盖记录

| 范围 | 已采集 | 已逐对判定 | 结论 |
| --- | ---: | ---: | --- |
| 16 个页面、45 个概括状态的配对截图 | 1,080 对 | 0 对完成全量判定 | BLOCKED，证据未完成视觉审查 |
| 其余 6 个页面、162 个概括状态 | 0 对 | 0 | NOT RUN |
| 正式截图矩阵 | 基线 1,572 条；当前工作区 1,574 条 | 未完成 | 未验收 |

已采集的概括状态包含主机、会话、密钥链、转发、片段、已知主机、日志、共享、外观、账号、新标签、SFTP、命令面板、通知、SSH 和协作页面中的部分状态。终端、Workspace、桌面、Markdown、监控和恢复等 6 个页面没有配对截图。其他已覆盖页面也只截取了部分状态。状态级明细见 states.csv，不要仅按页面名推断整页通过。

独立生成的 `acceptance/manifest.json` 有 1,572 条场景记录，原型侧全部标记为 `blocked`，其中 1,404 条缺少截图配方、101 条有配方但未执行、66 条配方没有在该平台核验、1 条是浏览器原生 prompt 无法由页面截图取得。该 manifest 是 `prepare_only` 清单，不是通过报告。它还早于工作区新增的两条基线场景。

## 已确认的对比边界

- Vault 和 SFTP 固定标签在多标签时收起为图标，原型和 Mac 均有精简策略。当前证据不足以把它登记为缺陷。
- New Tab 的 Local、Workspace、多 Agent 协作和新建主机入口在两端均可找到。入口存在不代表各自交互状态已完成对比。
- 已实际打开 Mac Workspace 分屏选择器和会话监控对话框。Markdown 抽屉和会话恢复只核对了实现入口及既有测试，完整状态矩阵仍未逐项采集。
- 当前没有依据配对截图逐项确认的视觉缺陷。没有确认缺陷不等于没有差异。

## 验证结果

| 检查 | 结果 | 证据与限制 |
| --- | --- | --- |
| Mac Debug 构建 | PASS | scripts/build-macos-dev.py 完成。构建应用位于独立审计副本，不改写当前仓库源码。 |
| CJK / gettext / Swift 国际化 | PASS | python3 scripts/check-i18n.py，2,174 条 Mac 文案和 1,095 条 C 文案均已翻译。 |
| UI token 对照 | PASS | python3 scripts/ui-verify/check_tokens.py，6 套应用主题和 9 套终端主题，0 个错误。 |
| Linux 构建 | PASS | ninja -C build。 |
| Linux 全套测试 | 62 项中 61 PASS、1 FAIL；server 单项复测 PASS | 全套失败为 server 限流时序断言。server 单项重跑通过，但没有再次运行完整 62 项并得到全绿。`persistent-client` 在该次全套中已通过。 |
| Mac core 全套测试 | 52 PASS、1 FAIL、1 SKIP；`persistent-client` 单项复测 PASS | 复测只覆盖 `persistent-client`，没有证据表明完整 core 测试套件复跑全绿。 |
| Mac AppKit 定向 XCTest | FAIL | 选定的 48 项中 5 个测试方法失败，共 10 条断言失败。涉及主机拖拽预览、Markdown 预览和 Tab 淡出 / 悬停动画。这不是完整 Mac 测试套件结果。此次没有修改实现或测试来消除失败。 |
| Mac controller 定向测试脚本 | 未通过，原因未分类 | `/tmp/harbor-ui-40/results` 仅记录 `controllers` 和 `controller2` 两次退出码均为 1；该目录没有对应 `.log`，无法复算用例数或区分用例失败与测试运行器问题。当前工作机是 Linux，不能在此重跑 AppKit controller 测试。不能计为通过。 |
| 截图工具单元测试 | PASS | 修正两条 New Tab 场景的配方触发文案，并将“未映射场景”用例改为真正未绑定的 SM-V4-462 后，101 项全部通过。此前 3 项失败由这些过时测试预期造成。 |
| 工作区检查 | 已记录 | 未暂存 git diff --check 通过。暂存区检查被既有 HostLifecycleTests.swift 冲突标记挡住，相关用户改动保留。 |

## 下一步清单

1. `collab-modal` 已改名为 `collab-workspace`。对现有 1,080 对截图逐对视觉判定，并记录页面状态、主题、DPR、窗口、PASS / FAIL / SKIP / BLOCKED 和证据路径；优先复核 88 份前台状态无效的 Mac 证据。
2. 把两条新增基线场景 SM-N-070 / SM-N-071 纳入执行清单，并为剩余 6 个页面、162 个概括状态及正式矩阵中尚未执行的场景建立真实可复现配方。
3. 每发现一个视觉差异，先复现并记录原型预期、Mac 实测、根因和回归路径，再决定是否修复。
4. 重跑完整 Linux、Mac core 测试和受影响的 Mac AppKit 测试，保留基线失败与新失败的区分。
5. 在交互式 macOS GUI 运行器上重采 88 份前台/key window 证据缺口，或将相应状态标记为 BLOCKED。

## 文件与日志

- 完整原型规格和截图矩阵：[ui-baseline.md](ui-baseline.md)。
- 页面清单：/tmp/harbor-ui-40/pages.csv。
- 状态清单：/tmp/harbor-ui-40/states.csv。
- 配对截图及元数据：/tmp/harbor-ui-40/screens/。
- Linux 测试日志：/tmp/harbor-ui-40/test-retry.log 和 /tmp/harbor-ui-40/server-retry.log。
- Mac 测试日志：/tmp/harbor-ui-40/results、/tmp/harbor-ui-40/resumeapp.log，以及 Mac core 构建目录下的 `b/meson-logs/testlog.txt`。
- 检查命令输出：/tmp/harbor-ui-40/i18n-final.log、/tmp/harbor-ui-40/tokens-final.log、/tmp/harbor-ui-40/build-retry.log。
- 截图工具测试复跑日志：/tmp/harbor-ui-40/review/capture-tests-resume-fixed.log。

截图和执行日志位于临时目录，没有加入仓库。此前 `native-priority` 批次已有 10/10 场景截图且 `blocked.md` 写明目标已完成；该批次目录当前没有 `.capture.lock`。本轮运行环境没有可用的 macOS GUI 会话或远端 Mac 配置，因此没有执行修复后的截图采集，旧图仍保留为历史证据。
