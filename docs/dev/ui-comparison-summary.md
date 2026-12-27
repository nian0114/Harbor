# Mac 原型 UI 对比汇总

## 2026-12-26 总判定

**部分通过，未完成验收。** 正式矩阵中有 10 个 ID 取得配对证据，确认 New Tab 搜索选区修复有效，同时发现两个快速连接场景的副标题偏差，以及 Sessions 空态引导和工具栏差异。八项 Mac 实现修复均待新构建复验，判定沿用对应版本的实测画面。历史抽样另发现主机列表、转发空表及协作圆桌差异。以下 PASS 只覆盖指定的静态状态或区域，整页、跨屏、动效和点击范围仍待实测。

| 范围 | 分母 | 已逐对检查 | PASS | FAIL | SKIP | BLOCKED |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| [正式矩阵](ui-baseline.md) 全平台 ID，按有无双端证据统计 | 1,574 | 10 | 3 | 3 | 4 | 1,564 |
| 其中按当前采集器规则适用于 Mac 的 ID | 1,516 | 10 | 3 | 3 | 4 | 1,506 |
| 其中选区修复后重点批次 | 8 | 8 | 2 | 2 | 4 | 0 |
| 独立历史抽样，限关键区域 | 1,080 对 | 1,080 | 24 | 96 | 684 | 276 |
| 其中 recap 前台重采子集 | 88 对 | 88 | 2 | 8 | 52 | 26 |

- 证据根目录为 `/tmp/harbor-ui-40/review/audit/`。下文索引目录为 `pairs.pU3NII/`。按现有工作区基线（SHA-256 前缀 `86c5be3245e6`）逐 ID 查找 manifest、核对主图 SHA-256，优先取修复后的批次。旧版的 16 项混入不同主题或尺寸的概括图，现只取正式双端交集。原型有图 168 个 ID，Mac 有图 10 个，158 个只有原型，1,406 个两端缺图。见 `formal.csv`。
- `scope.csv` 另列 `capture.planned_result` 的 macOS 静态规划。全表缺配对的 1,564 条含 39 条新版平台排除和 19 条旧版平台排除（13 Linux、6 Android），这 58 条不列作 Mac 待办。Mac 缺证据的 1,506 条中，1,365 条缺配方，130 条有配方但缺 Mac 图，10 条需同步或共享服务，1 条缺最近连接历史夹具。规划原因不代表本次执行失败。Mac 范围内有 139 条仅有原型，1,367 条两端无图。
- FAIL 代表观察到可复现的画面差异，根因单独判断。SKIP 表示数据、原型覆盖或平台语义不等价。BLOCKED 表示缺证据或采集状态无效。行之间有包含关系，抽样图不折算成正式 ID。

## 2026-12-26 重点证据复核

总体验收仍为**部分通过**，尚未结束。正式矩阵为 1,574 条场景记录。此前已在 macOS 26.7.1 登录桌面会话中，通过独立 d36cb5e6 checkout 和构建目录重采 6 个 New Tab 状态及 SM-23/24。两份新 manifest 的 revision 均为 `d36cb5e62f8f4aa44619983ebcc5e09718dd2371`，画面均为 1400×900。Mac 原 checkout `19328497` 及其中未跟踪文件没有改动。本轮尝试连接 `nian@192.168.8.10:22` 时系统返回 `No route to host`，尚未进入 SSH 认证阶段，因此没有执行 Mac 重采。

新鲜 Mac 图位于 `/tmp/harbor-ui-40/review/audit/recheck/fresh-07071/macos/` 和 `/tmp/harbor-ui-40/review/audit/recheck/fresh-72-75-watch/macos/`，配对原型图位于 `/tmp/harbor-ui-40/review/audit/matrix/proto/`。新 manifest 对 SM-N-070 至 075 记录隔离六主机夹具和搜索焦点；SM-N-071 至 074 在截图前执行 `postkey right`。新鲜重点 8 对及两张历史重点图判定如下。

| 场景 | 同场景观察 | 本轮结论 | 证据 |
| --- | --- | --- | --- |
| SM-N-070 | 最近连接顺序不同。Mac 是 10.10.21.84、10.87.102.179、10.88.2.11，原型是 10.10.21.84、10.88.2.11、10.87.102.179。隔离夹具没有等价连接历史，不能确认产品排序缺陷。 | SKIP，夹具语义不等价 | `recheck/fresh-07071/macos/SM-N-070.png`、`matrix/proto/SM-N-070.png` |
| SM-N-071 | 两边都只显示 10.88.2.11。Mac 插入光标在查询末尾，未选中文字，画面与原型状态一致。 | PASS，限于静态画面及查询焦点状态 | `recheck/fresh-07071/macos/SM-N-071.png`、`matrix/proto/SM-N-071.png`、`recheck/fresh-07071/manifest.json` |
| SM-N-072 | 两边都显示查询 `???` 和零结果空态。Mac 查询未被选中，画面与原型状态一致。 | PASS，限于静态画面及查询焦点状态 | `recheck/fresh-72-75-watch/macos/SM-N-072.png`、`matrix/proto/SM-N-072.png`、同目录 `manifest.json` |
| SM-N-073 | 两边都解析为 `new-host.example:2222`，查询未被选中。Mac 结果副标题多出“输入凭据连接”，原型没有该文案。 | FAIL，副标题偏离原型 | `recheck/fresh-72-75-watch/macos/SM-N-073.png`、`matrix/proto/SM-N-073.png` |
| SM-N-074 | 两边都解析出 `demo@new-host.example:2222`，查询未被选中。Mac 结果副标题多出“输入凭据连接”，原型没有该文案。 | FAIL，副标题偏离原型 | `recheck/fresh-72-75-watch/macos/SM-N-074.png`、`matrix/proto/SM-N-074.png` |
| SM-N-075 | 两边均为空查询且输入框聚焦。最近主机顺序与 SM-N-070 相同地存在差异，夹具没有等价连接历史。Mac 可见插入光标，原型参考图未见光标，可能是闪烁相位差异。 | SKIP，需对齐连接历史并同步捕获焦点相位 | `recheck/fresh-72-75-watch/macos/SM-N-075.png`、`matrix/proto/SM-N-075.png` |
| SM-23 | 旧 Mac 图在原生遮罩下，且没有保存控件状态。新原型图经右键菜单打开配置，记录初值为开，再按原型开关关闭；六个共有设置项与 PRD 本地默认策略一致。尚无同构建 Mac 新图可核对。 | SKIP，Mac 状态及视觉尚未复验 | `recheck/fresh-72-75-watch/macos/SM-23.png`、`watch-compare.FqI7I5/post-83-proto/proto/SM-23.png`、同目录 `manifest.json` |
| SM-24 | 点击原型“规则测试器”会在保留的监控弹窗上显示固定样例 Toast。Mac 实现另开可编辑样例编辑器并调用监控引擎，交互终态语义不同。PRD FR-13 描述规则测试能力，原型是演示占位。 | SKIP，不据此判 Mac 缺陷；新鲜 Mac 配对图仍待采 | `recheck/fresh-72-75-watch/macos/SM-24.png`、`watch-compare.FqI7I5/post-83-proto/proto/SM-24.png`、`ui-baseline.md` C-D-366 |
| SM-N-004 | 两端均为无会话。Mac 提示缺少“双击主机”，两个按钮分离。原型有操作说明和连体按钮。 | FAIL，见 C-D-103/104 与下文逐页复核 | `native-priority/macos/SM-N-004.png`、`matrix/proto/SM-N-004.png` |
| SM-116 | 两端均显示任务完成后的本地终端输出，均未见通知或角标，静态状态一致。 | PASS，限于该截图状态 | `native-priority/macos/SM-116.png`、`matrix/proto/SM-116.png` |

本次重点复核合计 **3 PASS、3 FAIL、4 SKIP**，包含 8 对新鲜图和 2 对历史图。SM-N-071 至 074 均未出现蓝色选区，修复后的真实 AppKit 截图证实清除选区动作有效。SM-N-073/074 的失败项是副标题文案差异，PRD FR-01 要求提交后按用户名进入相应认证步骤，未要求把提示附在结果行。原型 `app.js:641` 仅显示协议、可选用户名和地址端口，该批次的 Mac 额外拼接提示。SM-N-070/075 的最近主机顺序来自隔离夹具缺少等价连接历史，不能判为排序缺陷。SM-N-004 与 SM-116 的历史图来自 c9afac6f 基线，未作为修复后重采证据。

本轮提交 `83c721d0` 后，在 Linux 无头 Chrome 重新采集 9 张原型图，目录为 `/tmp/harbor-ui-40/review/audit/pairs.pU3NII/watch-compare.FqI7I5/post-83-proto/`。SM-23/24 manifest 记录相同的六个共有开关状态：监控关、免打扰开、EOF/AI/OSC133 开、空闲关。原型初始监控为开，采集操作将它关掉以对应 PRD 的 Mac 本地默认值。SM-24 的实际点击保持监控弹窗并出现固定演示 Toast，没有关闭父弹窗。历史 Mac 图没有这些状态元数据，本轮无法重采 Mac，因此两项仍为 SKIP，且不把 Linux 原型图当作 Mac 证据。SSH 重试仍在认证前返回 `No route to host`（退出 255）。

本次续查时，`192.168.8.10` 已可 ping 通，SSH TCP 连接也到达认证阶段；使用当前非交互认证设置时返回 `Permission denied (publickey,password,keyboard-interactive)`（退出 255）。因此本次仍未登录 Mac、未启动 GUI 或采集进程。此前记录的 `No route to host` 是较早一次连通性结果，不代表本次状态。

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

### 有效画面与偏差

| 观察区域 | 对数与判定 | 原型预期、Mac 实测和复验依据 |
| --- | --- | --- |
| known-modal | 24 PASS | 导入标题、说明、空字段、两按钮及初始焦点相符（原型 `pmVal`，Mac `known-import-text`）。离屏图边角可见白色，遮罩、圆角、阴影和按钮命中未签收。 |
| sessions-empty | 24 FAIL | 复看 `sessions-notes.png` 与 `sessions-empty.png`，原型提示双击主机，Mac 仅说从主机页连接。PRD 主机验收区分单击详情与双击连接，C-D-104 明列双击。原型 `app.js:1677–1680` 和 `styles.css:755,770–772` 使用连体按钮，距顶部 12px，Mac 分离 8pt、距顶部 18pt。两个偏差按一对计，连同 SM-N-004 从 SKIP 改判。保留本地化名称及 PRD 要求的 Mac 会话入口。 |
| hosts-list | 2 FAIL | 主题 5 常规窗两倍率，原型六行，Mac 计数 6 却只有表头。见 `recap/harbor-theme5-dpr1-regular-hosts-list.png` 及 2×。有行的图也未记录 NSTableView，批次只导出部分控件，不能据此推断未加载。需同时取系统窗口图和真实行数。 |
| hosts-list | 22 FAIL | 其余图有六行。原型 `app.js:1659` 用分组标签，Mac `HostListCell` 显示普通文本。PRD §6.1 要求表格分组使用行内标签。行内编辑和删除另有 PRD 依据。 |
| forward-empty | 24 FAIL | 双端空规则库搜索 `???`，原型“无匹配规则”，Mac 显示首次创建引导。旧版只检查规则总数。见 `copy.png`、`search.png`、C-D-135 和 `app.js:1718`。正式 SM-N-012 使用驱动 98，会预置规则，须另测空库。 |
| 同一转发表头 | 上述 24 对中的 12 对 | 六主题紧凑窗原型换行完整，Mac 截成“经由 S…”，常规窗单行。见 `forward-empty0.png`、`forward-empty1.png`。`87c73a38` 改了换行属性，仍需检查窄列实际行高及回宽。 |
| collab-workspace | 24 FAIL | 从 New Tab 进入三人圆桌，旧图显示 Mac 点阵间距为 22pt、原型为 20pt，中心人数也与原型图标节点不同。提交 `04a5c840` 固定点阵间距，`db586aec` 改为中心图标并保留真实人数辅助信息。旧图仍计 24 FAIL，修复后 Mac 构建、外观测试和复拍未运行；实线圆与虚线椭圆、边线及交互仍待复核。见 `CollaborationCanvas.swift`、`app.js:8137`、C-V7-018/020、FR-23。 |

### 采集阻塞和跳过依据

- **192 对全选**。hosts 与 newtab 的 empty、failed，加上 known-empty、palette-empty、keys-modal、forward-modal。Mac 非空蓝色全选，原型无选区。重新输入后需核实焦点窗口与光标末尾。转发弹窗还缺承载主机，密钥弹窗需记录生物识别能力。此处是旧批次，不能推翻正式 New Tab 修复后结果。
- **48 对焦点不一致**。notice-empty、hosts-recovered 中 Mac 保留 `hosts-search` 焦点框，原型未聚焦。**12 对确认框不可读**。主题 4–6 的 snippets-confirm 仅见白板与红按钮。**24 对预览内容缺失**。settings-normal、hover 常规窗的 Mac 终端预览只有背景。需将系统窗口图与离屏图对照，再判断原生弹窗及终端图层是否漏采。
- **数据或状态不等价**。hosts-normal、focus、hover、selected 的首卡系统与组字段不同。hosts-modal、disabled 对应同一原型配方，Mac 缺地址时禁用保存，原型未生成相同禁用态。newtab-normal、hover、focus、recovered 最近首项是 Local 与 alpha。palette-normal、selected 的第三、四项次序不同。sftp-normal、ssh-loading 端点不同。share-empty 为未登录与固定远端共享卡。均 SKIP。
- **平台或原型简化**。keys-empty、menu 涉及平台存储和凭据能力。account-normal、logs-empty、snippets-modal 涉及注册与服务器配置、JSON 导出与清空、变量帮助及回车运行选项，参照 FR-02/08/10/11。主题 1–3 的 snippets-confirm 为可读原生确认框与自绘框。均 SKIP。
- **文案或可见范围不同**。forward-menu 及 snippets 的 normal、empty、hover、menu、restored、undo 主要为工具栏、空态或撤销提示的中英术语差异。settings-normal、hover 紧凑窗主题说明不同，预览在首屏以下。均 SKIP，不推断交互相同。

## 修复与当前复验状态

Mac 复验所需的实现基线为 `a5b8b1a5`。本次 SSH 到达认证阶段但认证未通过，尚未进入 Mac 会话。**以下八项 Mac 界面修复的 Mac 编译、XCTest、修复后实窗复拍均为 BLOCKED**。这些待复验项与表内历史结果分开记录，不再增加矩阵分母。

| 提交 | 修复的偏差 | 回归与复拍检查 |
| --- | --- | --- |
| `cf26ac37` | 空规则库中搜索无结果时误显示首次创建引导 | `ForwardTableLayoutTests` 检查空库输入、空白和清除。另取空库前台图核实“无匹配规则” |
| `ba35bc8d` | 快速连接副标题多出凭据提示，改放在辅助功能帮助中 | `NewTabPageTests` 检查有无用户名时的标签、帮助及点击意图。复拍 SM-N-073/074 并确认无选区 |
| `701e5bc1` | 主机列表分组缺行内标签 | `HostMetadataTests` 检查限宽、复用、空值及提示。复核六主题列表的 group-tag 子图。主题 5 空行原因仍未知 |
| `f80e2f44` | `87c73a38` 启用换行后仍固定 37pt。现与 Vault 共享断行和绘制，按最高列增加上下内距与分隔高度 | `ForwardTableLayoutTests` 检查 1400 → 838 → 640 → 900 → 1400 的换行、回宽与首行位置。复拍紧凑窗，并复查其它 Vault 表头 |
| `6de59ca7` | Sessions 中英文空态缺少双击连接说明 | `SessionEmptyLayoutTests` 先检查真实文案，再测长说明及窄窗滚动 |
| `c19bef15` | Sessions 工具栏按钮间距、顶部内距、宽度和圆角偏离原型 | 同一测试类检查中缝、宽度、缩放和独立点击。复拍 SM-N-004 并实测两项操作 |
| `04a5c840` | 协作圆桌点阵密度跟随绘制状态偏离原型 20pt 间距 | `CollaborationCanvasAppearanceTests` 检查 1×/2×及缩放。Mac 定向 XCTest 与圆桌配对复拍待运行 |
| `db586aec` | 协作圆桌中心缺少原型节点图标 | `CollaborationCanvasAppearanceTests` 检查中心图标、辅助信息、悬停和选中状态。Mac 定向 XCTest 与圆桌配对复拍待运行 |

### 本地验证

| 命令或改动 | 实测结果 | 索引目录中的证据 |
| --- | --- | --- |
| `acc29de4` 修正转发采集校验 | 旧校验要求等宽列和 126 操作列，违背 FR-06 比例列和 130 操作列。修复前 1 失败、1 错误。真实窗口校验待跑 | `forward-before.log`、`capture-after.log` |
| `python3 -m unittest discover -s scripts/capture-ui-diff/tests` | 提交 `83c721d0` 后 106/106，退出 0。含模拟采集，不能签收实机 | `/tmp/harbor-ui-40/review/capture-tests-watch-83c721d0.log` |
| `node --check scripts/capture-ui-diff/prototype.js` 与 `prototype.mjs` | 两项语法检查退出 0 | 当前工作区，提交 `83c721d0` |
| 原型采集 `SM-23 SM-24 SM-N-070…075 SM-N-004`，无头 Linux Chrome，`--prototype-mode mac` | 9/9 原型图 captured，退出 0。仅作原型状态证据，不能签收 Mac 实机 | `/tmp/harbor-ui-40/review/audit/pairs.pU3NII/watch-compare.FqI7I5/post-83-proto/` |
| `python3 scripts/check-i18n.py` | 退出 0，Mac 2,174 条、C 1,095 条。首次替换词条时发现 Linux 仍用旧文案，保留旧译文并独立新增后复跑通过 | `session-after.log`、`session-retry.log`、`latest-i18n.log` |
| `python3 scripts/ui-verify/check_tokens.py` | 退出 0，6 套应用和 9 套终端主题，0 错误 | `latest-tokens.log` |
| 仓库根目录运行索引目录的 `parse.py` | Tree-sitter 对比 `2e861caf` 以来 11 个相关 Swift 文件，语法树无错误，退出 0。未做类型检查 | `latest-swift.log` |
| 索引目录运行 `python3 index.py && python3 scope.py` | 核对路径、摘要、维度和规划，退出 0。人工结论仅适用本批次 | `index.log`、`scope.log`、三个 CSV。改判前数据留在 `before-sessions/` |

已检查本轮提交范围。工作区全局 `git diff --check` 仍报 `HostLifecycleTests.swift` 既有 12 处冲突标记，未改动。

### Mac 最短复验步骤

1. 恢复授权 Mac 的 SSH 网络和已登录桌面，准备独立临时 checkout、对应本机依赖、Chrome 和采集脚本依赖。源码 checkout 固定在实现基线 `a5b8b1a5`，它包含待复验的最新应用和采集器提交。原步骤使用的 `c19bef15` 比该基线少五个提交，包含协作圆桌实现修复和监控采集修复，因此不能用于这些修复的复验。索引目录中的 `matrix-inputs.patch` 只保存本次使用的基线、配方与矩阵测试工作区差异，未提交。将其放到 Mac 的 `/tmp/harbor-40-matrix.patch`，仅对独立副本应用。已在 Linux 导出的实现基线归档上检查并应用该补丁，重现 1,574 行矩阵且包含 SM-N-070/071。
2. 在该副本根目录执行。构建和测试共用同一临时目录的 `link-args.json`。测试脚本使用临时数据。若依赖在副本外，先把 `HARBOR_MACOS_SYSROOT` 指向已有依赖目录。

```sh
set -e
git apply --check /tmp/harbor-40-matrix.patch
git apply /tmp/harbor-40-matrix.patch
source scripts/env-macos.sh
build=$(mktemp -d /tmp/harbor-40-build.XXXXXX)
python3 scripts/build-macos-dev.py --build-dir "$build"
APP="$build/Harbor.app"
python3 scripts/test-macos-controllers.py --build-dir "$build" --filter 'NewTabPageTests|HostMetadataTests|HostTagTypographyTests|HostListMetricsTests|ForwardTableLayoutTests|ForwardTooltipTests|VaultTableLayoutTests|SessionEmptyLayoutTests|SessionsCardLayoutTests|VaultPageScrollLayoutTests|CollaborationCanvasAppearanceTests'
out=$(mktemp -d /tmp/harbor-ui-40-run.XXXXXX)
python3 scripts/capture-ui-diff/capture.py all SM-N-070 SM-N-071 SM-N-072 SM-N-073 SM-N-074 SM-N-075 SM-23 SM-24 SM-N-004 --foreground --prototype-mode mac --app "$APP" --out "$out"
extra=$(mktemp -d /tmp/harbor-ui-40-extra.XXXXXX)
python3 scripts/capture-ui-diff/capture.py all SM-N-012 SM-V4-006 SM-V4-039 SM-V4-072 SM-V4-105 SM-V4-138 SM-V4-171 --foreground --prototype-mode mac --app "$APP" --out "$extra"
```

3. 保留每批失败记录，逐项检查 manifest、实际取图方式、焦点、选区和子图。上述默认配方无法证明连接历史、监控偏好或 SM-24 交互终态等价。需另对齐夹具、补空规则库查询和圆桌，实测六主题、两档宽度、1× / 2× 真实显示器切屏和命中。按 `scope.csv` 继续补齐配方和服务。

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
| Mac controller 定向测试脚本 | 未通过，原因未分类 | `/tmp/harbor-ui-40/results` 仅记录 `controllers` 和 `controller2` 两次退出码均为 1；该目录没有对应 `.log`，无法复算用例数或区分用例失败与测试运行器问题。当前工作机是 Linux，不能在此重跑 AppKit controller 测试。不能计为通过。 |

## 文件与日志

- 完整原型规格和截图矩阵：[ui-baseline.md](ui-baseline.md)。
- 页面清单：/tmp/harbor-ui-40/pages.csv。
- 状态清单：/tmp/harbor-ui-40/states.csv。
- 配对截图及元数据：/tmp/harbor-ui-40/screens/。
- Linux 测试日志：/tmp/harbor-ui-40/test-retry.log 和 /tmp/harbor-ui-40/server-retry.log。
- Mac 测试日志：/tmp/harbor-ui-40/results、/tmp/harbor-ui-40/resumeapp.log，以及 Mac core 构建目录下的 `b/meson-logs/testlog.txt`。
- 检查命令输出：/tmp/harbor-ui-40/i18n-final.log、/tmp/harbor-ui-40/tokens-final.log、/tmp/harbor-ui-40/build-retry.log。
- 截图工具测试复跑日志：/tmp/harbor-ui-40/review/capture-tests-resume-fixed.log。

截图、索引和日志仅留临时目录。历史独立构建曾向 Mac 用户 sysroot 添加 FIDO2 依赖。旧 `native-priority` 的十张图中六张 New Tab 和两张监控图已由后续重采替换。本轮未在 Mac 启动任何进程，也未修改原 checkout 的锁或控制文件。
