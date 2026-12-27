# Mac 原型 UI 对比汇总

## 2026-12-27 总判定

**部分通过，未完成整体验收。** Mac 适用的 1,516 项中有 46 项完成双端配对，41 项在指定范围内通过，5 项因夹具或交互差异跳过。本轮补齐 29 项，并用修复后的实窗复查了原先失败的六个主题。五条主机列表分隔线均已恢复。下表按矩阵 ID 统计，多个 ID 可以对应相同状态。历史抽样的 96 对差异保留原判，不能据正式配对中没有 FAIL 推断整页、跨屏、动效和点击范围已通过。

| 范围 | 分母 | 已逐对检查 | PASS | FAIL | SKIP | BLOCKED |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| [正式矩阵](ui-baseline.md) 全平台 ID，按有无双端证据统计 | 1,574 | 46 | 41 | 0 | 5 | 1,528 |
| 其中按当前采集器规则适用于 Mac 的 ID | 1,516 | 46 | 41 | 0 | 5 | 1,470 |
| 其中选区修复后重点批次 | 8 | 8 | 3 | 0 | 5 | 0 |
| 独立历史抽样，限关键区域 | 1,080 对 | 1,080 | 24 | 96 | 684 | 276 |
| 其中 recap 前台重采子集 | 88 对 | 88 | 2 | 8 | 52 | 26 |

- 证据根目录为 `/tmp/harbor-ui-40/review/audit/`。最新索引目录为 `vnc.bSxRTb/`，旧索引保留在 `host-review.NBNFOe/` 和 `pairs.pU3NII/`。按现有工作区基线（SHA-256 前缀 `86c5be3245e6`）逐 ID 查找 manifest、核对主图 SHA-256，优先取修复后的批次。旧版的 16 项混入不同主题或尺寸的概括图，现只取正式双端交集。原型有图 168 个 ID，Mac 完整配对 46 个，122 个只有原型，1,406 个两端缺图。见 `formal.csv`。
- `scope.csv` 另列 `capture.planned_result` 的 macOS 静态规划。全表缺配对的 1,528 条含 39 条新版平台排除和 19 条旧版平台排除（13 Linux、6 Android），这 58 条不列作 Mac 待办。Mac 缺证据的 1,470 条中，1,365 条缺配方，94 条有配方但缺 Mac 图，10 条需同步或共享服务，1 条缺最近连接历史夹具。规划原因不代表本次执行失败。Mac 范围内有 103 条仅有原型，1,367 条两端无图。
- FAIL 代表观察到可复现的画面差异，根因单独判断。SKIP 表示数据、原型覆盖或平台语义不等价。BLOCKED 表示缺证据或采集状态无效。行之间有包含关系，抽样图不折算成正式 ID。

## 2026-12-27 Retina 实窗复验

正式矩阵本轮在 macOS 26.7.1 x86_64 登录桌面使用独立构建 499c8dac，应用可执行文件 SHA-256 为 e3b8b3a8e3272fc5de89964723e1174078d258271c24ca03bafb396f65816350。36 个 ID 各取主图，六主题列表和搜索各有三态，主图是第一态的副本。共验收 60 个实窗状态。其余 10 项配对沿用下方 12 月 26 日的证据。

屏幕录制权限仍反复提示，本轮改用 VNC。正式矩阵每帧独立连接，在截图前后核对前台 Harbor 进程、窗口号、窗口位置和遮挡。以物理坐标 (400, 60) 为起点截取 2800×1800 RGB，按 2×2 平均缩至 1400×900。逐张核对原图摘要及缩放像素。排除旧帧和指针停在首行引入额外高亮的试拍。没有做 ICC 色彩校准、物理鼠标点击或光标闪烁同步测试。

### 主机列表和搜索

| 场景 | 实窗与原型对照 | 结论 | 分隔色或焦点框色 |
| --- | --- | --- | --- |
| SM-V4-006 | harbor-light，六行、五条线、第三行及连接按钮悬停 | PASS，限分隔线、分组标签和悬停区域 | #ebf1f3 |
| SM-V4-007 | harbor-light，聚焦、无匹配、清除后恢复 | PASS，限焦点框、无选区和结果切换 | #0d7a9e |
| SM-V4-039 | nordic-mist，六行、五条线、第三行及连接按钮悬停 | PASS，限分隔线、分组标签和悬停区域 | #edf2f7 |
| SM-V4-040 | nordic-mist，聚焦、无匹配、清除后恢复 | PASS，限焦点框、无选区和结果切换 | #2563eb |
| SM-V4-072 | warm-sand，六行、五条线、第三行及连接按钮悬停 | PASS，限分隔线、分组标签和悬停区域 | #efe7dc |
| SM-V4-073 | warm-sand，聚焦、无匹配、清除后恢复 | PASS，限焦点框、无选区和结果切换 | #c8622e |
| SM-V4-105 | midnight-slate，六行、五条线、第三行及连接按钮悬停 | PASS，限分隔线、分组标签和悬停区域 | #1e2942 |
| SM-V4-106 | midnight-slate，聚焦、无匹配、清除后恢复 | PASS，限焦点框、无选区和结果切换 | #3b8bff |
| SM-V4-138 | graphite-pro，六行、五条线、第三行及连接按钮悬停 | PASS，限分隔线、分组标签和悬停区域 | #242731 |
| SM-V4-139 | graphite-pro，聚焦、无匹配、清除后恢复 | PASS，限焦点框、无选区和结果切换 | #6b72ff |
| SM-V4-171 | forest-night，六行、五条线、第三行及连接按钮悬停 | PASS，限分隔线、分组标签和悬停区域 | #1c2f28 |
| SM-V4-172 | forest-night，聚焦、无匹配、清除后恢复 | PASS，限焦点框、无选区和结果切换 | #1eb880 |

- 列表在五个横向位置复查三态。每条线占两行物理像素，第三行悬停底色与原型相同，首行未误亮。标签顺序为 prod、lab、prod、lab、lab、local。五个主题切换按钮悬停后，变化仅在第三行连接按钮内。暖砂复拍后按钮之外仍有单通道最多 4/255 的变化，超过该幅度的变化仅落在按钮内。Mac 另有编辑和删除按钮，分组及操作列位置与原型不同。
- 搜索分三个独立实例验证，每次核对输入焦点所在窗口，结果数量分别为 6、0、6。首次脚本填入 ??? 后 Mac 全选文本。37394c0a 修复采集器，确认目标窗口和全选范围后发送右方向键。复拍 18 张，选区长度均为 0，输入后插入点为 3。焦点框在 (218, 86) 的颜色与原型一致。Mac 多搜索图标，输入框底色、占位文本起点及部分按钮语言不同。

### 主机筛选和 Vault 页面

| 场景 | 实窗与原型对照 | 结论 |
| --- | --- | --- |
| SM-N-001 | 主机网格每排三张，共六张，名称与顺序一致 | PASS，限排列和主机身份 |
| SM-N-002 | 列表显示六行，用户、端口、协议及分组对应 | PASS，限数据和列表模式 |
| SM-N-003 | 搜索 ??? 显示零台主机、无匹配说明和两个操作入口 | PASS，限搜索空态 |
| SM-N-054 | 全部选中，显示六台 | PASS，限选中项和结果 |
| SM-N-055 | prod 选中，显示 10.10.21.84、10.88.2.11 | PASS，限选中项和结果 |
| SM-N-056 | lab 选中，显示 10.87.102.179、home-win、lab-vnc | PASS，限选中项和结果 |
| SM-N-057 | local 选中，仅显示 Local | PASS，限选中项和结果 |
| SM-N-058 | SSH 隧道选中，显示 home-win 和 lab-vnc | PASS，限选中项和结果 |
| SM-N-059 | 按名称排列，三台 SSH 后为 home-win、lab-vnc、Local | PASS，限排序 |
| SM-N-061 | 按协议排列，Local、RDP、三台 SSH、VNC | PASS，限排序 |
| SM-N-009 | 搜索 ??? 后保留五列表头并显示“无匹配密钥” | PASS，限表头和空态 |
| SM-N-012 | 预置规则后搜索 ???，前台实窗和原型均显示“无匹配规则” | PASS，限搜索空态，未测空库及窄列 |
| SM-N-013 | 更新系统、Docker 清理、跟踪日志三张卡片，顺序、范围及命令内容一致 | PASS，限卡片内容和排列 |
| SM-N-014 | 搜索 ??? 后只见放大镜和无匹配提示，Snippet 在 Mac 译为代码片段 | PASS，限空态结构及语义 |
| SM-N-015 | 已知主机四张卡片按 3+1 排列 | PASS，限网格和主机顺序 |
| SM-N-016 | 四条记录主机名、密钥类型和添加日期一致 | PASS，限列表和上述字段 |
| SM-N-018 | 搜索 10.88 仅保留 10.88.2.11 | PASS，限查询、选区及结果 |
| SM-N-019 | 搜索 ??? 后显示“无匹配条目”及清除筛选 | PASS，限查询、选区及空态 |
| SM-136 | 已知主机默认网格首排三张、末排一张 | PASS，限网格和主机顺序 |
| SM-138 | 展开搜索输入 10.88，唯一结果为 10.88.2.11 | PASS，限查询、选区及结果 |
| SM-140 | 切换列表后四行主机名、密钥类型和添加日期一致 | PASS，限列表和上述字段 |
| SM-142 | 首次点击日历，最新的 10.87.102.179 排首位 | PASS，限四条记录降序 |
| SM-144 | 再点日历，最早的 10.10.21.82 排首位 | PASS，限四条记录升序 |
| SM-146 | 搜索 no-such-host，显示“无匹配条目”及清除筛选 | PASS，限查询、选区及空态 |

Mac 主机卡片多分组标签及部分系统名称，密钥链说明涉及本机存储，已知主机工具栏多一个菜单。原型指纹为模拟值，Mac 从公钥夹具计算，未验收指纹文本等价或同步状态。已知主机初拍的日期都提前一天。ba57c861 将 UTC 零点改为本地正午写入测试数据，在洛杉矶、UTC、上海三个时区执行日期测试均通过。列表复拍确认 2026 年 9 月 18 日、10 月 2 日、10 月 14 日和 11 月 1 日与原型一致。0c460114 修正已知主机搜索全选并核对实际结果。两处搜索和日期修复均在采集器，未改产品逻辑。采集器完整回归 108/108 通过。

### 补充复验，端口转发空规则库

另以全新隔离库复拍六主题，每个主题取 900×900 和 1400×900 两种实窗，与历史原型 2× 图配对。截图前后检查 fwd 返回 rules=0 shown=0，搜索框内容为 ???。12 对均显示“无匹配规则”，未误显示首次创建引导。“经由 SSH 主机”在常规窗均为一行，紧凑窗 Mac 为三行、原型为两行，均完整可读。FR-06 为 Mac 编辑入口保留 130pt 操作列，原型为 104px，SSH 主机列取剩余空间。通过范围限空态文案和表头未截断，未验证有数据时的操作控件、连续缩放和 1× 显示器。

这 12 对未增加正式 ID，也不改写旧抽样。见最新索引目录 forward-checks.csv、forward/manifest.json、forward2x、forward900.png 和 forward1400.png。初版临时脚本因变量作用域错误未产图，修正后 rerun.log 记录 12 项成功。

### 本轮证据和限制

- 最新索引目录中，formal.csv 给出主图，checked.csv 覆盖本次与上次复测的 254 个不同文件，包含主图副本、三态及原始证据。vnc、supplement、focus、vault、current 下有 manifest 和 macos 子目录，对应 2× 图分别在 raw、more、caret、vault2x、current2x。以索引为准，暖砂用 supplement 复拍，主机搜索用 focus，已知主机用 current。未采用的试拍图不参与计数。
- manifest 记录 Mac checkout 的基础版本 499c8dac。另有原工作区三文件矩阵补丁、临时 driver 和分批应用的采集器修改，最终两处脚本差异见 capture.patch。原型取自 host-review.NBNFOe/prototype 和 matrix，均为 mac 模式且基线摘要一致。review.png、tags.png、groups0.png、groups1.png、post.png、v0.png 至 v2.png 和 k0.png、k1.png 是目视检查裁片。v1、v2 内已知主机初拍由 k0、k1 替换。
- compare.py 复核状态、摘要、分隔线、悬停区域和选区记录。主机身份、文案和布局等判断来自逐对目视检查。driver 限本次桌面尺寸和前台主窗口，无法捕获独立弹窗。单独的 HarborCapture 授权仍未解决。

### 修复前和 AppKit 诊断记录

- 依据 prototype/styles.css 第 846–849 行及 PRD §6.1。两端六个主题均可见六行、行内分组标签和第三行悬停。切换到按钮悬停后，表内变化集中于该行的连接按钮。Mac 另有编辑和删除动作。分组图在 x 为 510、715、862、1002、1200 处检查 y 为 328、378、428、478、528 的五条横线，旧实窗在边界前后连续同色。8b1cf695 将绘制移至 HostRowView.draw，避免 plain 表格跳过 drawSeparator。新增六皮肤位图测试覆盖末行不画线。
- 上次五个重试目录名称含 a5b8b1a5，实际采集脚本 revision 为 19328497，基线前缀 68951f00，窗口用英文 Connect。旧脚本只识别中文。499c8dac 补充英文标题及同窗口、同一行唯一命中检查。回归先复现 1 个错误，修复后 107/107 通过。旧图中 006 沿用 recheck/native-window-a5b8b1a5，其余五项由 499c8dac 采集器驱动此前获授权的 a5b8b1a5 应用，5/5 成功。manifest 的 revision 标识采集器，应用版本另见 mac/binaries.txt 和旧构建路径。
- 当时新构建两项试拍均被屏幕录制权限阻塞，改用 AppKit。默认缓存仅见表头，171 首次因 host-sel 报 no host，单项复跑成功。仅在 Mac 临时副本使用 mac/rows.patch，将已显示的行视图按实际坐标缓存至画布。六主题 × 三态的 18 张子图在五个横向采样点均仅于预期五处出现对应 line-soft 颜色，行悬停采样与原型一致，按钮变化位于 x 1236–1279、y 390–417。该方法漏掉卡片底色，不能证明整窗合成、圆角裁切或物理点击。诊断补丁已撤回并重建，应用已退出，未改动 Mac 原 checkout。
- 上轮目录为 /tmp/harbor-ui-40/review/audit/host-review.NBNFOe/。checked.csv 逐图列出 68 个文件的路径和 SHA-256，含主图副本。prototype/proto 为原型，mac/old-window/macos 为旧构建补拍，mac/appkit/macos 为新构建默认缓存，mac/rows/macos 为逐行诊断。mac/trial.log、mac/appkit.log、mac/appkit-retry.log 记录失败和重试，mac/rows.log 记录 7/7 成功。mac/build.log、mac/tests.log、mac/final-build.log 对应构建、18 个测试及撤回诊断补丁后的重建，均退出 0。capture-after.log、i18n.log、tokens.log 分别记录采集器、国际化、主题检查，均退出 0。

在 Mac 保留的独立源码目录中可复跑定向回归。默认整窗缓存仍有上述限制。

~~~sh
set -e
cd /tmp/harbor40-mac.c77h0P/src
export HARBOR_MACOS_SYSROOT="$HOME/.local/harbor-macos"
source scripts/env-macos.sh
python3 scripts/build-macos-dev.py --build-dir ../build
python3 scripts/test-macos-controllers.py --build-dir ../build --filter 'HostMetadataTests|ForwardTableLayoutTests|NewTabPageTests|SessionEmptyLayoutTests|CollaborationCanvasAppearanceTests|HostCardThemeTests|KnownTableHoverTests'
out=$(mktemp -d /tmp/harbor40-review.XXXXXX)
python3 scripts/capture-ui-diff/capture.py app SM-V4-006 SM-V4-039 SM-V4-072 SM-V4-105 SM-V4-138 SM-V4-171 SM-N-012 --foreground --app ../build/Harbor.app --out "$out"
~~~

## 2026-12-26 Mac 复测与配对结论

总体验收仍为**部分通过**。从 Linux 当前代码隔离出实现基线 a5b8b1a5，应用矩阵输入补丁后，在 Mac 登录桌面构建并采集。构建产物为 /tmp/harbor-40-build-a5b8b1a5/Harbor.app。定向 controller XCTest 共 **27/27 通过**。Mac 原 checkout 19328497 和原有未跟踪文件未改动。新鲜 Mac manifest 的 revision 为 a5b8b1a5bf82b059b160e40d3744e0219e9a3ab2，尺寸 1400×900，9/9 场景采集完成。原型用同一版矩阵和 Mac Chrome 重采 9/9，原型源码从 83c721d0 到该实现基线没有变化。证据如下：

- Mac：/tmp/harbor-ui-40/review/audit/recheck/fresh-a5b8b1a5/
- 配对原型：/tmp/harbor-ui-40/review/audit/pairs.pU3NII/watch-compare.FqI7I5/post-83-proto/
- 逐行正式矩阵：/tmp/harbor-ui-40/review/audit/pairs.pU3NII/formal.csv；完整范围和摘要输入：同目录 scope.csv

以下 10 对均已人工逐对查看。9 个正式场景引用改为最新构建和新原型图，SM-116 保留既有历史证据。PASS 仅覆盖表中说明的状态。

| 场景 | 同场景观察 | 结论 | 证据 |
| --- | --- | --- | --- |
| SM-N-070 | 两端最近连接顺序不同。Mac 为 10.10.21.84、10.87.102.179、10.88.2.11，原型为 10.10.21.84、10.88.2.11、10.87.102.179。隔离夹具没有等价连接历史。 | SKIP，排序数据不等价 | recheck/fresh-a5b8b1a5/macos/SM-N-070.png、post-83-proto/proto/SM-N-070.png |
| SM-N-071 | 查询与唯一匹配主机相同，但 Mac 副标题为 nian@127.0.0.1:22，原型为 nian@10.88.2.11:22。manifest 记录 Mac 主机名与 loopback endpoint，不能当作相同数据下的视觉通过。 | SKIP，endpoint 夹具不等价 | 同目录 SM-N-071.png、manifest.json |
| SM-N-072 | 两端显示查询 ??? 和零结果空态，Mac 查询未被选中。 | PASS，限静态空态和焦点 | 同目录 SM-N-072.png |
| SM-N-073 | 两端均解析 new-host.example:2222，查询未被选中。Mac 结果行不再显示旧版额外“输入凭据连接”副标题。 | PASS，限静态结果行和焦点 | 同目录 SM-N-073.png |
| SM-N-074 | 两端均解析 demo@new-host.example:2222，查询未被选中。修复后 Mac 副标题与原型一致。 | PASS，限静态结果行和焦点 | 同目录 SM-N-074.png |
| SM-N-075 | 两端均为空查询并显示最近连接，但最近连接顺序仍有夹具差异；Mac 光标可见，原型在捕获帧中不可见。 | SKIP，数据和闪烁相位未对齐 | 同目录 SM-N-075.png |
| SM-23 | Mac 配置窗含终端通知及更完整的本地设置项，原型只展示简化的完成信号/空闲设置。初始六个共有开关已在 manifest 中对齐。差异符合原型演示简化，不能据此判 Mac 缺陷；遮罩和整个窗口视觉也不相同。 | SKIP，原型覆盖不等价 | Mac 同目录 SM-23.png 与 SM-23.png.sheet.png；原型 post-83-proto/proto/SM-23.png |
| SM-24 | Mac 打开可编辑样例编辑器并调用监控引擎；原型在监控弹窗上显示固定样例 Toast。PRD FR-13 要求规则测试能力，原型路径是演示占位。 | SKIP，交互终态不等价 | Mac 同目录 SM-24.png 与 SM-24.png.sheet.png；原型 post-83-proto/proto/SM-24.png |
| SM-N-004 | 新 Mac 图显示“在主机页双击主机建立连接”及 Local/Workspace 新建提示，和原型空态的操作含义一致。侧栏和导航分组仍因原生页面组织不同。 | PASS，限空态内容和创建入口 | Mac 同目录 SM-N-004.png、matrix/proto/SM-N-004.png |
| SM-116 | 两端均显示任务完成后的本地终端输出，未见通知或角标，静态状态一致。 | PASS，限截图状态 | native-priority/macos/SM-116.png、matrix/proto/SM-116.png |

12 月 26 日的十项为 **5 PASS、0 FAIL、5 SKIP**。SM-N-073/074 新鲜图推翻了旧构建上的两个 FAIL，确认修复有效。SM-N-004 的新鲜空态图也确认提示已补齐，旧 FAIL 改为限定区域 PASS。SM-N-071 从 PASS 改为 SKIP，依据是 endpoint 不同，不把回环地址截图包装成等价数据。SM-N-070/075 保持 SKIP。SM-23/24 的 Mac 和原型图已是新鲜配对证据，但原型语义和覆盖范围不同，继续按 SKIP 处理。

## 历史抽样的逐页检查

`/tmp/harbor-ui-40/pages.csv` 和 `states.csv` 列出 22 页、207 个抽样状态，已取得 16 页、45 个状态的图，尚缺 162 个状态。每个已采状态含六主题 × 两档宽度（900 / 1400，高 900）× 两档离屏渲染倍率。两档倍率来自同一布局，不能证明真实屏幕切换正常。

按 `pairs.csv` 逐对核对 Mac 和原型的目标区域，结合 PNG 尺寸、主题、前台、输入焦点和可用的选区记录。旧元数据不全时用文件名、配方与画面交叉确认。原始图位于 `/tmp/harbor-ui-40/screens/`，文件名为 `{harbor,prototype}-themeN-dprD-{compact,regular}-页面-状态.png`，元数据同名 JSON。原批次 88 份非活动 Mac 图只用 `recap/` 同名图替代。索引目录的裁图左 Mac 右原型，星号表示替代图。结论由人工查看对应区域后登记，索引脚本只复算和校验。协作旧文件名 `collab-modal` 已按画面改为 `collab-workspace`，未重拍。

| 页面 | 已采状态 / 清单 | 图对数 | PASS | FAIL | SKIP | BLOCKED | 已采状态 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| hosts | 10 / 11 | 240 | 0 | 24 | 144 | 72 | disabled, empty, failed, focus, hover, list, modal, normal, recovered, selected |
| sessions | 1 / 9 | 24 | 0 | 24 | 0 | 0 | empty |
| keys | 3 / 10 | 72 | 0 | 0 | 48 | 24 | empty, menu, modal |
| forward | 3 / 10 | 72 | 0 | 24 | 24 | 24 | empty, menu, modal |
| snippets | 8 / 13 | 192 | 0 | 0 | 180 | 12 | confirm, empty, hover, menu, modal, normal, restored, undo |
| known | 2 / 9 | 48 | 24 | 0 | 0 | 24 | empty, modal |
| logs | 1 / 9 | 24 | 0 | 0 | 24 | 0 | empty |
| share | 1 / 9 | 24 | 0 | 0 | 24 | 0 | empty |
| settings | 2 / 9 | 48 | 0 | 0 | 24 | 24 | hover, normal |
| account | 1 / 9 | 24 | 0 | 0 | 24 | 0 | normal |
| newtab | 6 / 10 | 144 | 0 | 0 | 96 | 48 | empty, failed, focus, hover, normal, recovered |
| sftp | 1 / 9 | 24 | 0 | 0 | 24 | 0 | normal |
| palette | 3 / 9 | 72 | 0 | 0 | 48 | 24 | empty, normal, selected |
| notice | 1 / 9 | 24 | 0 | 0 | 0 | 24 | empty |
| ssh | 1 / 9 | 24 | 0 | 0 | 24 | 0 | loading |
| terminal | 0 / 9 | 0 | 0 | 0 | 0 | 0 | 未采 |
| workspace | 0 / 9 | 0 | 0 | 0 | 0 | 0 | 未采 |
| desktop | 0 / 9 | 0 | 0 | 0 | 0 | 0 | 未采 |
| markdown | 0 / 9 | 0 | 0 | 0 | 0 | 0 | 未采 |
| collab | 1 / 9 | 24 | 0 | 24 | 0 | 0 | workspace |
| watch | 0 / 9 | 0 | 0 | 0 | 0 | 0 | 未采 |
| restore | 0 / 9 | 0 | 0 | 0 | 0 | 0 | 未采 |

历史抽样维持原账。六主题列表实窗和逐行复验见上方 12 月 27 日记录，旧离屏图缺行不能证明产品缺行。

### 有效画面与偏差

此处 24 对 sessions-empty 属于早期独立历史抽样，不是上文新鲜 SM-N-004 单对。新鲜图确认空态引导内容已修复；早期 24 对仍按旧构建画面计为 FAIL，不能回写为当前构建结果。

| 观察区域 | 对数与判定 | 原型预期、Mac 实测和复验依据 |
| --- | --- | --- |
| known-modal | 24 PASS | 导入标题、说明、空字段、两按钮及初始焦点相符（原型 `pmVal`，Mac `known-import-text`）。离屏图边角可见白色，遮罩、圆角、阴影和按钮命中未签收。 |
| sessions-empty | 24 FAIL（历史构建） | 该独立抽样取自旧构建，原型提示双击主机，旧 Mac 图仅说从主机页连接。PRD 主机验收区分单击详情与双击连接，C-D-104 明列双击。新构建的 SM-N-004 单对已显示完整双击说明和创建入口，不能把旧 24 对统计回写成当前构建结果。 |
| hosts-list | 2 FAIL（旧离屏图结论待重分类） | 旧主题 5 常规窗两倍率的离屏图只有表头，曾据此记为 FAIL。2026-12-27 的 SM-V4-006 实际窗口图显示六行，证明该旧观察不能作为当前 Mac 列表缺行的产品证据。旧两对计数暂留在历史账目，需按原始配对重新登记后再调整汇总。证据见 `recheck/native-window-a5b8b1a5/macos/SM-V4-006.png`。 |
| hosts-list | 22 FAIL | 其余图有六行。原型 `app.js:1659` 用分组标签，Mac `HostListCell` 显示普通文本。PRD §6.1 要求表格分组使用行内标签。行内编辑和删除另有 PRD 依据。 |
| forward-empty | 24 FAIL | 双端空规则库搜索 `???`，原型“无匹配规则”，Mac 显示首次创建引导。旧版只检查规则总数。见 `copy.png`、`search.png`、C-D-135 和 `app.js:1718`。正式 SM-N-012 使用驱动 98，会预置规则。空库另见上方 12 对复测。 |
| 同一转发表头 | 上述 24 对中的 12 对 | 六主题紧凑窗原型换行完整，Mac 截成“经由 S…”，常规窗单行。见 `forward-empty0.png`、`forward-empty1.png`。`87c73a38` 改了换行属性，本轮 2× 紧凑窗已完整换行，连续回宽仍待实测。 |
| collab-workspace | 24 FAIL | 从 New Tab 进入三人圆桌，旧图显示 Mac 点阵间距为 22pt、原型为 20pt，中心人数也与原型图标节点不同。提交 `04a5c840` 固定点阵间距，`db586aec` 改为中心图标并保留真实人数辅助信息。旧图仍计 24 FAIL，后续构建和外观测试已通过。实线圆与虚线椭圆、边线及交互仍待实窗复核。见 `CollaborationCanvas.swift`、`app.js:8137`、C-V7-018/020、FR-23。 |

### 采集阻塞和跳过依据

- **192 对全选**。hosts 与 newtab 的 empty、failed，加上 known-empty、palette-empty、keys-modal、forward-modal。Mac 非空蓝色全选，原型无选区。重新输入后需核实焦点窗口与光标末尾。转发弹窗还缺承载主机，密钥弹窗需记录生物识别能力。此处是旧批次，不能推翻正式 New Tab 修复后结果。
- **48 对焦点不一致**。notice-empty、hosts-recovered 中 Mac 保留 `hosts-search` 焦点框，原型未聚焦。**12 对确认框不可读**。主题 4–6 的 snippets-confirm 仅见白板与红按钮。**24 对预览内容缺失**。settings-normal、hover 常规窗的 Mac 终端预览只有背景。需将系统窗口图与离屏图对照，再判断原生弹窗及终端图层是否漏采。
- **数据或状态不等价**。hosts-normal、focus、hover、selected 的首卡系统与组字段不同。hosts-modal、disabled 对应同一原型配方，Mac 缺地址时禁用保存，原型未生成相同禁用态。newtab-normal、hover、focus、recovered 最近首项是 Local 与 alpha。palette-normal、selected 的第三、四项次序不同。sftp-normal、ssh-loading 端点不同。share-empty 为未登录与固定远端共享卡。均 SKIP。
- **平台或原型简化**。keys-empty、menu 涉及平台存储和凭据能力。account-normal、logs-empty、snippets-modal 涉及注册与服务器配置、JSON 导出与清空、变量帮助及回车运行选项，参照 FR-02/08/10/11。主题 1–3 的 snippets-confirm 为可读原生确认框与自绘框。均 SKIP。
- **文案或可见范围不同**。forward-menu 及 snippets 的 normal、empty、hover、menu、restored、undo 主要为工具栏、空态或撤销提示的中英术语差异。settings-normal、hover 紧凑窗主题说明不同，预览在首屏以下。均 SKIP，不推断交互相同。

## 早期修复与复验状态

实现基线 a5b8b1a5 已在 Mac 构建成功，定向 controller XCTest 为 27/27 通过。八项修复均进入本次构建。SM-N-073/074 的快速连接副标题与 SM-N-004 的空态说明获得新鲜实窗复拍支持。其它修复目前有代码级回归。主机整窗已在上方 499c8dac 批次补验。转发空库及窄列表头已在六主题 2× 实窗复测。协作圆桌仍缺相应构建的配对实窗图。

| 提交 | 修复的偏差 | 回归与复拍检查 |
| --- | --- | --- |
| cf26ac37 | 空规则库中搜索无结果时误显示首次创建引导 | ForwardTableLayoutTests 检查空库输入、空白和清除。六主题两种宽度的空库实窗均显示“无匹配规则” |
| ba35bc8d | 快速连接副标题多出凭据提示，改放在辅助功能帮助中 | NewTabPageTests 检查有无用户名时的标签、帮助及点击意图。新鲜 SM-N-073/074 已确认副标题修复及无选区 |
| 701e5bc1 | 主机列表分组缺行内标签 | HostMetadataTests 检查限宽、复用、空值及提示。六主题新构建实窗显示六行、行内分组和五条分隔线，三态已复验。 |
| f80e2f44 | 87c73a38 启用换行后仍固定 37pt。现与 Vault 共享断行和绘制，按最高列增加上下内距与分隔高度 | ForwardTableLayoutTests 检查 1400 → 838 → 640 → 900 → 1400 的换行、回宽与首行位置。紧凑窗三行完整可读。其它 Vault 表头另验 |
| 6de59ca7 | Sessions 中英文空态缺少双击连接说明 | SessionEmptyLayoutTests 检查真实文案、长说明及窄窗滚动。新鲜 SM-N-004 已确认空态引导 |
| c19bef15 | Sessions 工具栏按钮间距、顶部内距、宽度和圆角偏离原型 | 同一测试类检查中缝、宽度、缩放和独立点击。新鲜截图覆盖空态与 Local/Workspace 创建入口，命中行为未实测 |
| 04a5c840 | 协作圆桌点阵密度跟随绘制状态偏离原型 20pt 间距 | CollaborationCanvasAppearanceTests 检查 1×/2×及缩放。新构建配对圆桌复拍待做 |
| db586aec | 协作圆桌中心缺少原型节点图标 | CollaborationCanvasAppearanceTests 检查中心图标、辅助信息、悬停和选中状态。新构建配对圆桌复拍待做 |

### 本地验证

| 命令或改动 | 实测结果 | 索引目录中的证据 |
| --- | --- | --- |
| Mac Debug build 与定向 controller XCTest | 构建成功，27/27 通过。未覆盖全部视觉矩阵，测试输出日志未复制到 Linux 审计目录 | Mac 临时构建 `/tmp/harbor-40-build-a5b8b1a5/Harbor.app`，新鲜采集 manifest 记录相同 revision |
| `acc29de4` 修正转发采集校验 | 旧校验要求等宽列和 126 操作列，违背 FR-06 比例列和 130 操作列。修复前 1 失败、1 错误。有数据的真实窗口校验待跑 | `forward-before.log`、`capture-after.log` |
| `python3 -m unittest discover -s scripts/capture-ui-diff/tests` | 提交 `83c721d0` 后 106/106，退出 0。含模拟采集，不能签收实机 | `/tmp/harbor-ui-40/review/capture-tests-watch-83c721d0.log` |
| `node --check scripts/capture-ui-diff/prototype.js` 与 `prototype.mjs` | 两项语法检查退出 0 | 当前工作区，提交 `83c721d0` |
| 原型采集 SM-23、SM-24、SM-N-070 至 075、SM-N-004，Mac Chrome，prototype-mode mac | 9/9 原型图 captured，退出 0。与 Mac 原生图分别采集，不能用退出码替代配对视觉判断 | /tmp/harbor-ui-40/review/audit/pairs.pU3NII/watch-compare.FqI7I5/post-83-proto/ |
| `python3 scripts/check-i18n.py` | 退出 0，Mac 2,174 条、C 1,095 条。首次替换词条时发现 Linux 仍用旧文案，保留旧译文并独立新增后复跑通过 | `session-after.log`、`session-retry.log`、`latest-i18n.log` |
| `python3 scripts/ui-verify/check_tokens.py` | 退出 0，6 套应用和 9 套终端主题，0 错误 | `latest-tokens.log` |
| 仓库根目录运行索引目录的 `parse.py` | Tree-sitter 对比 `2e861caf` 以来 11 个相关 Swift 文件，语法树无错误，退出 0。未做类型检查 | `latest-swift.log` |
| 索引目录运行 `python3 index.py && python3 scope.py` | 核对路径、摘要、维度和规划，退出 0。人工结论仅适用本批次 | `index.log`、`scope.log`、三个 CSV。改判前数据留在 `before-sessions/` |

已检查本轮提交范围。工作区全局 `git diff --check` 仍报 `HostLifecycleTests.swift` 既有 12 处冲突标记，未改动。

### 下一轮待办

1. 对齐 New Tab 的最近连接历史和 endpoint 夹具，消除 SM-N-070/071/075 的 SKIP 原因，并同步捕获焦点光标相位。
2. 对 SM-23/24 先区分 PRD 要求与原型简化，再用一致的共有控件状态记录可比区域；规则测试器需分别记录两个产品的交互终态。
3. 继续补正式矩阵中有配方但缺 Mac 图的状态，优先 Sessions、有数据的转发窄列和协作圆桌。
4. 在每个可比场景重采 Mac 与原型图，核对 manifest、实际窗口截图和状态，不以控件检查、截图数量或成功退出码替代视觉判定。
5. 截图、manifest 和日志继续留在 /tmp；每个独立 Mac 缺陷与采集器缺陷分开处理和提交。复核本轮正式矩阵可运行：

```sh
set -e
audit=/tmp/harbor-ui-40/review/audit/vnc.bSxRTb
(cd "$audit" && python3 compare.py && python3 scope.py && python3 forward-review.py)
python3 "$audit/verify-report.py"
```

## 历史验证，不能代表当前构建

| 检查 | 结果 | 证据与限制 |
| --- | --- | --- |
| Mac Debug 构建 | PASS | scripts/build-macos-dev.py 完成。构建应用位于独立审计副本，不改写当前仓库源码。 |
| CJK / gettext / Swift 国际化 | PASS | python3 scripts/check-i18n.py，2,174 条 Mac 文案和 1,095 条 C 文案均已翻译。 |
| UI token 对照 | PASS | python3 scripts/ui-verify/check_tokens.py，6 套应用主题和 9 套终端主题，0 个错误。 |
| Linux 构建 | PASS | ninja -C build。 |
| Linux 全套测试 | 62/62 PASS | 当前 `build/meson-logs/testlog.txt` 记录完整测试集 62 项全部通过。 |
| Mac core 全套测试 | 52 PASS、1 FAIL、1 SKIP；`persistent-client` 单项复测 PASS | 复测只覆盖 `persistent-client`，没有证据表明完整 core 测试套件复跑全绿。 |
| Mac AppKit 定向 XCTest | FAIL | 选定的 48 项中 5 个测试方法失败，共 10 条断言失败。涉及主机拖拽预览、Markdown 预览和 Tab 淡出 / 悬停动画。这不是完整 Mac 测试套件结果。此次没有修改实现或测试来消除失败。 |
| Mac controller 定向 XCTest | PASS | 基于实现基线 a5b8b1a5，NewTabPageTests、HostMetadataTests、ForwardTableLayoutTests、SessionEmptyLayoutTests、CollaborationCanvasAppearanceTests 等定向集合共 27/27 通过。只证明这些测试覆盖的代码行为，不代表全部 UI 场景视觉通过。 |

## 文件与日志

- 完整原型规格和截图矩阵：[ui-baseline.md](ui-baseline.md)。
- 页面清单：/tmp/harbor-ui-40/pages.csv。
- 状态清单：/tmp/harbor-ui-40/states.csv。
- 配对截图及元数据：/tmp/harbor-ui-40/screens/。
- Linux 测试日志：/tmp/harbor-ui-40/test-retry.log 和 /tmp/harbor-ui-40/server-retry.log。
- Mac 测试日志：/tmp/harbor-ui-40/results、/tmp/harbor-ui-40/resumeapp.log，以及 Mac core 构建目录下的 `b/meson-logs/testlog.txt`。
- 检查命令输出：/tmp/harbor-ui-40/i18n-final.log、/tmp/harbor-ui-40/tokens-final.log、/tmp/harbor-ui-40/build-retry.log。
- 截图工具测试复跑日志：/tmp/harbor-ui-40/review/capture-tests-resume-fixed.log。

截图、索引和日志仅留临时目录。历史独立构建曾向 Mac 用户 sysroot 添加 FIDO2 依赖。旧 `native-priority` 的十张图中六张 New Tab 和两张监控图已由后续重采替换。本轮在 Mac 独立临时 checkout 中完成构建、controller 测试和 GUI 采集。原 checkout 的未跟踪 TMP.MD、macos/.build、既有锁文件和控制文件均未改动。
