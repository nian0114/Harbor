# Mac 原型 UI 对比汇总

## 总判定

尚不能作为最终验收结论。当前只能判为部分通过。已有配对截图和构建、静态检查结果，但没有完成全量页面状态的逐对视觉判定。截图采集数量不作为通过数量。修复后 New Tab 重采确认查询没有被全选，同时发现快速连接副标题及 Sessions 空态引导文案差异，语义仍需按 PRD 核验。recap 复核新增 SM-N-002 列表空白视觉失败，根因仍待定位；另发现多份 recap manifest 保留文本选区，输入状态需修正后再判断。另复核两张历史重点图，SM-116 状态一致，SM-N-004 空态提示文案待核实。

## 2026-12-26 重点证据复核

总体验收仍为**部分通过**，尚未结束。正式矩阵为 1,574 条场景记录。此前已在 macOS 26.7.1 登录桌面会话中，通过独立 d36cb5e6 checkout 和构建目录重采 6 个 New Tab 状态及 SM-23/24。两份新 manifest 的 revision 均为 `d36cb5e62f8f4aa44619983ebcc5e09718dd2371`，画面均为 1400×900。Mac 原 checkout `19328497` 及其中未跟踪文件没有改动。本轮尝试连接 `nian@192.168.8.10:22` 时系统返回 `No route to host`，尚未进入 SSH 认证阶段，因此没有执行 Mac 重采。

新鲜 Mac 图位于 `/tmp/harbor-ui-40/review/audit/recheck/fresh-07071/macos/` 和 `/tmp/harbor-ui-40/review/audit/recheck/fresh-72-75-watch/macos/`，配对原型图位于 `/tmp/harbor-ui-40/review/audit/matrix/proto/`。新 manifest 对 SM-N-070 至 075 记录隔离六主机夹具和搜索焦点；SM-N-071 至 074 在截图前执行 `postkey right`。新鲜重点 8 对及两张历史重点图判定如下。

| 场景 | 同场景观察 | 本轮结论 | 证据 |
| --- | --- | --- | --- |
| SM-N-070 | 最近连接顺序不同。Mac 是 10.10.21.84、10.87.102.179、10.88.2.11，原型是 10.10.21.84、10.88.2.11、10.87.102.179。隔离夹具没有等价连接历史，不能确认产品排序缺陷。 | SKIP，夹具语义不等价 | `recheck/fresh-07071/macos/SM-N-070.png`、`matrix/proto/SM-N-070.png` |
| SM-N-071 | 两边都只显示 10.88.2.11。Mac 插入光标在查询末尾，未选中文字，画面与原型状态一致。 | PASS，限于静态画面及查询焦点状态 | `recheck/fresh-07071/macos/SM-N-071.png`、`matrix/proto/SM-N-071.png`、`recheck/fresh-07071/manifest.json` |
| SM-N-072 | 两边都显示查询 `???` 和零结果空态。Mac 查询未被选中，画面与原型状态一致。 | PASS，限于静态画面及查询焦点状态 | `recheck/fresh-72-75-watch/macos/SM-N-072.png`、`matrix/proto/SM-N-072.png`、同目录 `manifest.json` |
| SM-N-073 | 两边都解析为 `new-host.example:2222`，查询未被选中。Mac 结果副标题多出“输入凭据连接”，原型没有该文案。 | FAIL，存在可见文案差异；是否符合 PRD 待核实 | `recheck/fresh-72-75-watch/macos/SM-N-073.png`、`matrix/proto/SM-N-073.png` |
| SM-N-074 | 两边都解析出 `demo@new-host.example:2222`，查询未被选中。Mac 结果副标题多出“输入凭据连接”，原型没有该文案。 | FAIL，存在可见文案差异；是否符合 PRD 待核实 | `recheck/fresh-72-75-watch/macos/SM-N-074.png`、`matrix/proto/SM-N-074.png` |
| SM-N-075 | 两边均为空查询且输入框聚焦。最近主机顺序与 SM-N-070 相同地存在差异，夹具没有等价连接历史。Mac 可见插入光标，原型参考图未见光标，可能是闪烁相位差异。 | SKIP，需对齐连接历史并同步捕获焦点相位 | `recheck/fresh-72-75-watch/macos/SM-N-075.png`、`matrix/proto/SM-N-075.png` |
| SM-23 | Mac 与原型的监控总开关和多个设置项不同，采集没有证明两端偏好及配置夹具等价。Mac 画面背景也处于原生遮罩下，暂不作视觉通过判断。 | SKIP，夹具未对齐 | `recheck/fresh-72-75-watch/macos/SM-23.png`、`matrix/proto/SM-23.png` |
| SM-24 | 原型显示固定样例结果 Toast，Mac 显示可编辑测试器弹层。原型函数和基线记录为固定演示结果，PRD 6.2 描述测试规则能力；两图仍非同一交互终态。 | SKIP，差异符合原型演示简化的可能性，需等价终态复采 | `recheck/fresh-72-75-watch/macos/SM-24.png`、`matrix/proto/SM-24.png`、`ui-baseline.md` C-D-366 |
| SM-N-004 | 两端均展示 Sessions 空状态，布局和层级相近；说明文字表述不同。 | SKIP，需按 PRD 核实文案等价性 | `native-priority/macos/SM-N-004.png`、`matrix/proto/SM-N-004.png` |
| SM-116 | 两端均显示任务完成后的本地终端输出，均未见通知或角标，静态状态一致。 | PASS，限于该截图状态 | `native-priority/macos/SM-116.png`、`matrix/proto/SM-116.png` |

本次重点复核合计 **3 PASS、2 FAIL、5 SKIP**，包含 8 对新鲜图和 2 对历史图。SM-N-071 至 074 均未出现蓝色选区，修复后的真实 AppKit 截图证实清除选区动作有效。SM-N-073/074 的失败项是副标题文案差异，当前尚未确认它们是 Mac 缺陷。SM-N-070/075 的最近主机顺序来自隔离夹具缺少等价连接历史，不能判为排序缺陷。SM-N-004 与 SM-116 的历史图来自 c9afac6f 基线，未作为修复后重采证据。

历史概括批次有 1,080 对，覆盖 16 页、45 个状态、六主题、两种 DPR 和两种窗口尺寸。原批次有 88 份 Mac 图记录 `appActive=false` 且 `keyWindow=false`；recap 目录现有对应 88 份前台有效、尺寸匹配的重采图和 manifest。11 张缩略配对页用于初筛，不计 PASS。对 recap 88 对逐对核对图像和相关 manifest 后，汇总为 **2 PASS、4 FAIL、56 SKIP、26 BLOCKED**，没有尚未归类的 recap 配对。16 对 Mac 输入框保留非空全选状态，另有 `notice/empty` 四对和 `hosts/recovered` 四对焦点不等价、`snippets/confirm` 两对原生确认框内容不可读，均为 BLOCKED。`hosts/list` 两对及主题 6 紧凑转发空表两对为画面 FAIL。其余 SKIP 涵盖账号/登录态、SFTP 地址、转发承载主机、Keychain 能力、原型未覆盖的 Mac 控件、字段夹具和本地化差异。正式矩阵的 1,574 条记录和 1,080 对概括截图属于不同统计口径。

## 88 张 recap 图的视觉初筛

88 对 recap 配对已逐对归类，新增主题 6 紧凑转发表头截断差异；其中 2 PASS、4 FAIL、56 SKIP、26 BLOCKED。缩略页只用于初筛，不计验收结论。其余 992 对概括截图尚未逐对视觉复核。

| 场景 | 初筛观察与依据 | 当前处理 | 证据 |
| --- | --- | --- | --- |
| `hosts/list` | prototype 显示六行。Mac 计数为 6，表头可见但行区域为空。配方在 Mac 隔离 Vault 中用 `seed_hosts()` 创建六条记录，再执行 `mode list`；两种 DPR 的 Mac 重采都为空。前台 manifest 的视图树没有主机行。 | **FAIL**，SM-N-002 可见状态不一致；Mac 渲染与采集时序根因待定位 | `recap/harbor-theme5-dpr1-regular-hosts-list.png`、`recap/harbor-theme5-dpr2-regular-hosts-list.png` 及同名 JSON、对应 `screens/prototype-theme5-dpr1-regular-hosts-list.png` 和 DPR 2 图；`scripts/capture-ui-diff/hosts_extras.py`、`native.py` |
| `forward/modal` | 四对的 Mac 输入框都有非空全选，prototype 没有选区；此外 Mac 缺少承载 SSH 主机夹具，保存按钮禁用。 | **BLOCKED**，输入状态不等价，且夹具需补齐后再复核 | `recap/harbor-theme5-dpr*-regular-forward-modal.png`、`theme6-dpr*-compact-forward-modal.png` 及同名 JSON、对应 prototype 图；`scripts/capture-ui-diff/native.py` 的 `SM-41` recipe；PRD FR-06 |
| `keys/modal` | 两对 Mac 输入框都有非空全选，prototype 没有选区。Mac 环境另显示 Biometry unavailable，签名生物识别控件不可用；FR-02 允许无生物识别能力时使用普通密钥。 | **BLOCKED**，输入状态不等价；当前图不能判表单视觉 | `recap/harbor-theme5-dpr*-regular-keys-modal.png` 及同名 JSON、对应 prototype 图；PRD FR-02 第 7 条 |
| `snippets/modal` | 四对中 Mac 表单都有 prototype 未显示的“发送后回车运行”开关及变量帮助说明。PRD 要求该字段，基线 `C-D-258` / `D-N-051` 的原型表单未覆盖。 | **SKIP**，记录为 prototype 覆盖差异，不据此判 Mac 缺陷 | `recap/harbor-theme5-dpr*-regular-snippets-modal.png`、`theme6-dpr*-compact-snippets-modal.png` 及对应 prototype 图；PRD FR-08、基线 `C-D-258` / `D-N-051` |
| `snippets/confirm` | prototype 使用自绘确认框。Mac 使用 `NSAlert`，两种 DPR 的 recap 图都只捕获白色弹层和删除按钮，标题与正文不可见。Mac 实现入口为 `SnippetsPage.swift` 的删除确认。 | **BLOCKED**，截图内容不足以验证原生确认框文字和完整外观 | `recap/harbor-theme6-dpr1-compact-snippets-confirm.png`、`dpr2` 同名图及对应 prototype 图、`macos/Sources/Harbor/SnippetsPage.swift` |
| `logs/empty` | 两种 DPR 下空列表和六列结构相近。Mac 多出保留期下拉、JSON 导出和清空按钮；PRD FR-10 要求 macOS 具备这些控件，prototype 只展示 CSV 导出。 | **SKIP**，属于 prototype 覆盖差异，不登记为 Mac 缺陷 | `recap/harbor-theme6-dpr*-compact-logs-empty.png` 及同名 JSON、对应 prototype 图、PRD FR-10、基线 SM-V7-008 |
| `sessions/empty` | 两种 DPR 下标题、空态图标和工具按钮布局相近。prototype 引导使用“Hosts 双击”及 Local/Workspace，Mac 使用“主机页”及本地终端/工作区，语义接近但逐字文案不同。 | **SKIP**，文案语义与术语待按 PRD 核实，不计视觉 PASS | `recap/harbor-theme5-dpr*-regular-sessions-empty.png` 及同名 JSON、对应 prototype 图、基线 C-D-104 |
| `share/empty` | 四对图覆盖主题 5 的常规窗和主题 6 的紧凑窗，各自 DPR 1/2。prototype 中“来自其它设备的共享”展示 Pixel 8 共享卡片；Mac 该区域显示登录提示和“前往账号登录”。SM-N-022 明确包含固定 Pixel 卡片，当前 Mac 账号夹具没有等价登录态。 | **SKIP**，账号和远端共享设备状态不等价，需准备等价账号状态后再比较；不据此登记 Mac 产品缺陷 | `recap/harbor-theme5-dpr1-regular-share-empty.png`、`harbor-theme5-dpr2-regular-share-empty.png`、`harbor-theme6-dpr1-compact-share-empty.png`、`harbor-theme6-dpr2-compact-share-empty.png`、对应 prototype 图、基线 SM-N-022 |
| `known/empty` | prototype 搜索字段显示 `???` 且没有选区。Mac recap 图的 DPR 1 和 DPR 2 两张图中同一文本均呈蓝色全选，对应 manifest 的 `focus.selection` 和 `after.selection` 均为 `{0, 3}`。虽然 appActive 与 keyWindow 为 true，输入状态仍不等价。 | **BLOCKED**，两种 DPR 的图都不能用于产品视觉判定；需修正聚焦后的选区状态并重采 | `recap/harbor-theme5-dpr1-regular-known-empty.png`、`recap/harbor-theme5-dpr2-regular-known-empty.png`、同名 JSON、对应 prototype 图 |
| 另外 14 对选区不等价状态 | `hosts/empty` 四对（主题 5/6、DPR 1/2）、`hosts/failed` 两对、`keys/modal` 两对、`forward/modal` 四对和 `palette/empty` 两对。合并 `known/empty` 已列两对后，非空 selection 总数为 16 对；Mac 截图能看到蓝色全选，prototype 没有选区。 | **BLOCKED**，均不用于产品视觉 PASS / FAIL 判定，需把光标移到末尾后重采 | `/tmp/harbor-ui-40/review/audit/recap/harbor-theme*-dpr*-*-{hosts-empty,hosts-failed,keys-modal,forward-modal,palette-empty}.png` 及同名 JSON、`/tmp/harbor-ui-40/screens/prototype-*.png` |
| `notice/empty` | 四对分别覆盖主题 5 常规窗和主题 6 紧凑窗的 DPR 1/2。Mac recap 图的 Hosts 搜索框有焦点边框，manifest 的 focus 与 after 均指向 `hosts-search` 且 selection 为 `{0, 0}`；对应 prototype 图的搜索框没有焦点边框。通知中心内容和空态相同，输入焦点状态不同。 | **BLOCKED**，四对不能用于视觉 PASS / FAIL；需捕获两端相同焦点状态 | `recap/harbor-theme5-dpr1-regular-notice-empty.png`、`theme5-dpr2-regular-notice-empty.png`、`theme6-dpr1-compact-notice-empty.png`、`theme6-dpr2-compact-notice-empty.png` 及同名 JSON、对应 `/tmp/harbor-ui-40/screens/prototype-*.png` |
| `ssh/loading` | 两对均显示 SSH 连接进度，但 prototype 目标为 `beta:22`，Mac 目标为 `127.0.0.1:63950`，进度条位置也不同；两端没有相同连接夹具和捕获阶段。 | **SKIP**，夹具与连接阶段不等价，不将目标文字或进度差异登记为 Mac 缺陷 | `recap/harbor-theme6-dpr1-regular-ssh-loading.png`、`theme6-dpr2-regular-ssh-loading.png` 及同名 JSON、对应 `/tmp/harbor-ui-40/screens/prototype-*.png` |
| `snippets/empty`、`snippets/normal`、`snippets/restored` | 10 对图中卡片内容与显示状态相符。prototype 工具栏用 `New snippet` / `Shell History`，Mac 用“新建代码片段”/“Shell 历史”；空态 prototype 写“无匹配 Snippet”，Mac 写“无匹配代码片段”。PRD FR-08 和 SM-N-013 未规定这些逐字文案。 | **SKIP**，记录为 prototype 本地化覆盖差异，不判作 Mac 缺陷 | `recap/harbor-theme*-dpr*-*-snippets-{empty,normal,restored}.png` 及同名 JSON、`/tmp/harbor-ui-40/screens/prototype-*.png`、PRD FR-08、基线 SM-N-013 |
| `account/normal` | 四对 Mac 登录画面多出“注册新账号”和“配置服务器”。PRD FR-11 明确要求 macOS 账号页提供独立“配置服务器”入口；基线 `C-N-018` 描述的是原型登录与恢复表单。该入口差异符合原型简化。 | **SKIP**，记录为原型未覆盖的 Mac 规格能力，不判 Mac 缺陷 | `recap/harbor-theme1-dpr*-compact-account-normal.png`、`harbor-theme4-dpr*-regular-account-normal.png`、对应 prototype 图、PRD FR-11、基线 `C-N-018` |
| `forward/empty` | 主题 6 紧凑窗两种 DPR 下，prototype 表头“经由 SSH 主机”换行完整显示；历史 Mac 图表头被截成“经由 S…”。根因是共享 `vLabel` 默认尾部截断，窄布局压缩文本列。已在 `ForwardPage.makeHeader` 为表头启用最多两行的按词换行，并增加布局断言。 | **FAIL，待 Mac 构建和重采验证**。现有配对图仍是修复前证据，不能提前计为 PASS。 | `recap/harbor-theme6-dpr1-compact-forward-empty.png`、`dpr2` 同名图及对应 prototype 图、`VaultChrome.swift` 的 `vLabel`、`ForwardPage.swift`、`ForwardTableLayoutTests.swift`、基线 SM-N-012、PRD FR-06 |
| `forward/menu` | 主题 5 常规窗和主题 6 紧凑窗共四对，菜单结构相符，按钮/菜单文案存在中英差异；没有证据表明交互项缺失来自 Mac 实现。 | **SKIP**，记录为 prototype 本地化覆盖差异 | `recap/harbor-theme5-dpr*-regular-forward-menu.png`、`theme6-dpr*-compact-forward-menu.png` 及对应 prototype 图、基线 SM-N-267 |
| `sftp/normal` | 四对主机名与列表状态相符，但 prototype 显示 `demo@alpha:22` 等地址，Mac 显示 `demo@127.0.0.1:22`。 | **SKIP**，端点夹具不等价，不将地址文案差异登记为 Mac 缺陷 | `recap/harbor-theme1-dpr*-compact-sftp-normal.png`、`theme4-dpr*-regular-sftp-normal.png` 及对应 prototype 图 |
| `hosts/focus` | 主题 5 与主题 6 共四对都显示六个主机卡片和聚焦搜索框；Mac 卡片有系统类型/组标签，prototype 使用简化描述，字段夹具不等价。 | **SKIP**，不将卡片字段差异判为 Mac 缺陷 | `recap/harbor-theme5-dpr*-regular-hosts-focus.png`、`theme6-dpr*-compact-hosts-focus.png` 及同名 JSON、对应 prototype 图、PRD FR-01 |
| `hosts/recovered` | 主题 5 与主题 6 共四对主机卡片状态相符；Mac 搜索框有焦点，prototype 图和 manifest 没有搜索焦点。 | **BLOCKED**，两端焦点状态不等价 | `recap/harbor-theme5-dpr*-regular-hosts-recovered.png`、`theme6-dpr*-compact-hosts-recovered.png` 及同名 JSON、对应 prototype 图 |
| `hosts/selected` | 两种 DPR 下 prod 筛选均留下 alpha、beta 两张卡片；Mac 卡片另显示 OS 类型和组标签，prototype 使用简化描述。 | **SKIP**，数据展示字段覆盖不同，依据 FR-01 不判为 Mac 缺陷 | `recap/harbor-theme5-dpr*-regular-hosts-selected.png` 及对应 prototype 图、PRD FR-01 |
| `keys/empty` | 两种 DPR 下搜索查询、空表和列结构对应；底部存储提示按平台提到 Keychain/Secure Enclave 或 Android Keystore。 | **SKIP**，平台存储能力提示不等价，当前不计视觉 PASS | `recap/harbor-theme5-dpr*-regular-keys-empty.png` 及对应 prototype 图、PRD FR-02 |
| `snippets/hover` | 两种 DPR 下卡片内容和 hover 状态相符，工具栏/卡片局部文案存在英文与中文差异。 | **SKIP**，本地化文案覆盖不同 | `recap/harbor-theme5-dpr*-regular-snippets-hover.png` 及对应 prototype 图、PRD FR-08、基线 SM-N-013 |
| `snippets/menu` | 主题 5 与主题 6 共四对菜单项结构相符，工具栏新建按钮与历史入口存在英文/中文差异。 | **SKIP**，本地化文案覆盖不同 | `recap/harbor-theme5-dpr*-regular-snippets-menu.png`、`theme6-dpr*-compact-snippets-menu.png` 及对应 prototype 图、基线 SM-N-013 |
| `keys/menu` | Mac 菜单提供生成密钥、导入私钥、导出公钥及 SSH Agent 等入口；prototype 只展示生成、导入和导出三个固定演示项。PRD FR-02 规定 Mac 密钥管理能力，截图中的额外入口不能证明是 Mac 缺陷。 | **SKIP**，记录为 prototype 覆盖差异 | `recap/harbor-theme6-dpr1-compact-keys-menu.png`、`dpr2` 同名图及 JSON、对应 prototype 图、PRD FR-02、基线 SM-N-266 |
| `known/modal` | 两种 DPR 下都显示 Known Hosts 导入弹窗，标题、说明、空文本框和取消/确认按钮结构相符。prototype 元数据显示 `pmVal` 聚焦，Mac 元数据显示 `known-import-text` 聚焦，均为弹窗中的空文本输入状态。 | **PASS**，限于该弹窗静态状态和焦点状态 | `recap/harbor-theme6-dpr1-compact-known-modal.png`、`dpr2` 同名图及 JSON、对应 prototype 图 |
| `snippets/undo` | 两种 DPR 下均显示删除后的撤销 Toast，位置和动作结构相符；标题或提示文案存在 prototype 英文、Mac 中文的差异。 | **SKIP**，逐字文案未由 PRD 或基线规定 | `recap/harbor-theme6-dpr1-compact-snippets-undo.png`、`dpr2` 同名图及 JSON、对应 prototype 图、PRD FR-08、基线 SM-N-258 |

SM-N-002 的视觉差异已在两种 DPR 下复现，当前只判画面失败，根因仍待定位。主题 6 紧凑转发表头差异的根因已定位，Mac 代码修复已提交为 `87c73a38`，但当前没有可用 Mac 构建和重采证据，因此继续计为 FAIL。SM-41 的四对转发弹窗因非空输入选区不等价且承载主机夹具缺失而 BLOCKED。SM-39 的两对密钥弹窗也因输入选区不等价而 BLOCKED，同时记录当前环境缺少 Touch ID 能力。SM-43 的 Snippets 弹窗差异来自 prototype 未覆盖 PRD 要求字段，列为 SKIP。Snippets 删除确认框还需可读的原生弹窗截图才能完成视觉判断。

| 验收范围 | 分母 | 本轮逐对判定 | PASS | FAIL | SKIP | 未完成或阻塞 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 正式矩阵 | 1,574 条记录 | 16 个重点场景 | 3 | 3 | 10 | 1,558 条未完成 |
| 概括配对截图 | 1,080 对 | 88 对 recap 配对已复核并分类 | 2 | 4 | 56 | 26 对 BLOCKED；其余 992 对尚未逐对视觉复核 |
| 修复后重点 Mac 重采 | 8 个目标 | 8 个已采集并逐对复核 | 2 | 2 | 4 | 0 未采集；4 项仍需等价夹具或语义核实 |

采集器首轮因场景绑定与基线文案不符而拒绝 SM-N-070/071，随后在独立 clone 中修正绑定并完成采集；Mac 原 checkout 的 `.shots/control` 既存锁及控制文件均未改动。FIDO2 bootstrap 曾向 Mac 用户 sysroot 添加构建依赖。截图通过清单 SHA-256 核验，且配方检查与视觉判定分别记录。

## 基线与范围

- 仓库基线：c9afac6f9f7f7e11f62417a4653ab08253a20cc4。
- 主清单：[ui-baseline.md](ui-baseline.md)，记录原型界面、交互、动效和截图矩阵。仓库基线 `c9afac6f` 的矩阵有 1,572 条，当前工作区又加了 SM-N-070 和 SM-N-071 两条，当前文件合计 1,574 条。截图证据生成时使用的是仓库基线，未覆盖后来增加的两条。
- 本轮自建的概括执行清单：/tmp/harbor-ui-40/pages.csv 与 /tmp/harbor-ui-40/states.csv，统计为 22 个页面和 207 个页面状态。这是抽样状态清单，不代表覆盖完整原型矩阵的 1,572 / 1,574 条场景。
- 截图证据：/tmp/harbor-ui-40/screens/，原型 1,080 张、Mac 1,080 张、配对元数据 1,080 份，匹配成 1,080 对。按文件名复算，它们覆盖 **16 个页面、45 个页面状态**，并在 6 套主题、2 种截图 DPR 和 2 种窗口尺寸下采集。遗漏协作页会把页面数误报为 15。
- 原协作截图误标为 `collab-modal`，实际画面是协作工作区，不是模态框。我已将 96 个相关截图和元数据文件改名为 `collab-workspace`，并同步修正临时采集脚本与 `states.csv`。图片没有重采，也没有因此增加视觉验收通过数。
- Mac 截图通过应用离屏渲染生成。DPR 1 和 2 表示截图倍率，不证明两种物理显示器环境均已验证。另有 88 / 1,080 份原批次 Mac 截图元数据记录 `appActive=false` 且 `keyWindow=false`。recap 中已有 88 份前台有效、尺寸匹配的重采图，已逐对分类为 2 PASS、4 FAIL、56 SKIP、26 BLOCKED。另有 992 对尚未逐对视觉复核。逐对目视核验了全部 16 份非空选区 manifest 对应图像，证实元数据与 Mac 图中的蓝色全选一致，且对应 prototype 图没有选区。该发现表明前台状态字段不能单独证明输入状态等价。
- 原先 8 对新鲜重点图和 2 对历史重点图为 3 PASS、2 FAIL、5 SKIP。recap 另增加 SM-N-002、SM-N-022 两项正式矩阵场景，故当前 16 个重点场景为 3 PASS、3 FAIL、10 SKIP。其余 6 个页面和 162 个概括页面状态没有进入历史概括截图。正式矩阵的全量场景还远大于这 207 个概括状态。

## 覆盖记录

| 范围 | 已采集 | 已逐对判定 | 结论 |
| --- | ---: | ---: | --- |
| 16 个页面、45 个概括状态的配对截图 | 1,080 对 | 88 对 recap 已逐对分类；其中 26 对 BLOCKED | 2 PASS、4 FAIL、56 SKIP；另有 992 对尚无逐对视觉结论 |
| 其余 6 个页面、162 个概括状态 | 0 对 | 0 | NOT RUN |
| 正式截图矩阵 | 当前 1,574 条 | 重点状态复核 16 个 | 3 PASS、3 FAIL、10 SKIP；1,558 条未完成 |

已采集的概括状态包含主机、会话、密钥链、转发、片段、已知主机、日志、共享、外观、账号、新标签、SFTP、命令面板、通知、SSH 和协作页面中的部分状态。终端、Workspace、桌面、Markdown、监控和恢复等 6 个页面没有配对截图。其他已覆盖页面也只截取了部分状态。状态级明细见 states.csv，不要仅按页面名推断整页通过。

独立生成的 `acceptance/manifest.json` 有 1,572 条场景记录，原型侧全部标记为 `blocked`，其中 1,404 条缺少截图配方、101 条有配方但未执行、66 条配方没有在该平台核验、1 条是浏览器原生 prompt 无法由页面截图取得。该 manifest 是 `prepare_only` 清单，不是通过报告。它还早于工作区新增的两条基线场景。

## 已确认的对比边界

- Vault 和 SFTP 固定标签在多标签时收起为图标，原型和 Mac 均有精简策略。当前证据不足以把它登记为缺陷。
- New Tab 的 Local、Workspace、多 Agent 协作和新建主机入口在两端均可找到。入口存在不代表各自交互状态已完成对比。
- 已实际打开 Mac Workspace 分屏选择器和会话监控对话框。Markdown 抽屉和会话恢复只核对了实现入口及既有测试，完整状态矩阵仍未逐项采集。
- 当前已由新鲜配对图确认两项可见文案差异，是否属于 Mac 产品缺陷仍待 PRD 语义核实。其他场景没有足够证据判定有无缺陷。

## 验证结果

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
| 截图工具单元测试 | PASS | `/tmp/harbor-ui-40/review/audit/recheck/capture-tests.log` 记录 103 项全部通过。 |
| 工作区检查 | 已记录 | 未暂存 git diff --check 通过。暂存区检查被既有 HostLifecycleTests.swift 冲突标记挡住，相关用户改动保留。 |

## 下一步清单

1. `collab-modal` 已改名为 `collab-workspace`。recap 的 88 对已逐对分类，另对其余 992 对逐步开展视觉判定，并记录页面状态、主题、DPR、窗口、PASS / FAIL / SKIP / BLOCKED 和证据路径。
2. 把两条新增基线场景 SM-N-070 / SM-N-071 纳入执行清单，并为剩余 6 个页面、162 个概括状态及正式矩阵中尚未执行的场景建立真实可复现配方。
3. 每发现一个视觉差异，先复现并记录原型预期、Mac 实测、根因和回归路径，再决定是否修复。
4. 在可用 Mac 环境复核既有 Mac core 与 AppKit 测试失败，区分基线失败和本轮回归。
5. 核实 SM-N-073/074 副标题与 PRD 的连接凭据语义，并准备等价连接历史和监控配置夹具，复采 SKIP 场景。

## 文件与日志

- 完整原型规格和截图矩阵：[ui-baseline.md](ui-baseline.md)。
- 页面清单：/tmp/harbor-ui-40/pages.csv。
- 状态清单：/tmp/harbor-ui-40/states.csv。
- 配对截图及元数据：/tmp/harbor-ui-40/screens/。
- Linux 测试日志：/tmp/harbor-ui-40/test-retry.log 和 /tmp/harbor-ui-40/server-retry.log。
- Mac 测试日志：/tmp/harbor-ui-40/results、/tmp/harbor-ui-40/resumeapp.log，以及 Mac core 构建目录下的 `b/meson-logs/testlog.txt`。
- 检查命令输出：/tmp/harbor-ui-40/i18n-final.log、/tmp/harbor-ui-40/tokens-final.log、/tmp/harbor-ui-40/build-retry.log。
- 截图工具测试复跑日志：/tmp/harbor-ui-40/review/capture-tests-resume-fixed.log。

截图和执行日志位于临时目录，没有加入仓库。此前 `native-priority` 批次已有 10/10 场景截图且 `blocked.md` 写明目标已完成；该批次目录当前没有 `.capture.lock`。本轮已完成 8 个新鲜 Mac 截图采集，正式矩阵其余范围仍未完成视觉验收。
