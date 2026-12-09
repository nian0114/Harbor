# 当前基线矩阵与驱动范围

矩阵读取支持旧版135/159/191项连续编号，以及新版保留的稀疏旧编号和独立的 `SM-N-*` / `SM-V4-*` 命名空间；每个场景须有标题和完整五列，重复或畸形ID直接报错。桌面运行器按指定基线验证请求，不再限制到SM-159。矩阵行数以所选文件实际内容为准，开发文档不进入Git。

先登记当前基线全部场景而不启动Chrome/APP、不改写已有PNG：

```sh
python3 scripts/capture-ui-diff/capture.py all --prepare-only \
  --out .shots/e4e8c6c-acceptance
```

该命令只写manifest和blocked清单；尚未执行的旧配方标记`not_attempted`，没有独立已核验配方的新ID标记`missing_capture_recipe`，不把命名空间尾号映射到旧场景。任一blocked时退出1；不表示已完成截图或APP缺少入口。同一基线哈希下保留既有结果，新基线请使用独立输出目录以保留旧manifest与证据。准备模式不把历史PNG重新宣称为当前构建已验收。

macOS准备和执行时，新命名空间中视口明确为Android专属或Linux专属的行单列为`platform_out_of_scope`，不计为macOS缺驱动；同时列有“双桌面”和Android的行仍须macOS验收。旧编号已批准的原生平台变体沿用其独立配方。重做准备可更新尚未尝试的blocked原因，但保留实际尝试的时间、失败原因及历史成功图片。

macOS默认只执行场景准备与截图，不再在每张图之后自动重复布局、色值、窄窗、主题、导入/删除等补充回归。`captured`只表示该场景PNG已生成，结果明确记录`verification.status=not_run`和`component_checks_not_requested`，不代表功能或像素验收。场景准备失败、缺入口/服务、无效PNG、尺寸错误或必要的真实动效采样帧缺失仍为blocked。动态Workspace/SSH/焦点帧在独立收尾步骤发布，不因关闭补充回归而被静态末帧替代。

只对受影响的代表场景显式启用补充校验，例如：

```sh
python3 scripts/capture-ui-diff/capture.py app SM-N-009 --foreground \
  --app .cache/be49-ui-fixes/Harbor.app --out .shots/e4e8c6c-acceptance \
  --verify-components
```

桌面运行器也支持`--verify-components`；默认关闭，请按批次选择，避免每条基线重跑。显式启用后补充断言失败仍严格blocked，不伪造passed；未请求时不执行这些会导航/缩窗/修改隔离数据的检查。manifest另记`component_verification_requested`；准备模式无论此开关如何均不执行GUI或校验。历史验收记录保留。

Harbor经典浅色场景的可选组件校验跟随现行PRD：表格等宽列12.5px、提示框实际行盒19.1875px（CSS声明仍为19.2px）、基础卡片Gaussian1及Snippet内容距外框17px（1px边框+16px内距）。保留真实等宽字体、圆角裁切、颜色、状态及像素检查，不以退休的13px/19.2px布局步长/Gaussian2/16px外框距离阻断已修APP；其它主题与物理窗口仍需各自取证。

新版基础场景有明确的桌面状态等价绑定：`SM-N-001 → SM-04`（Hosts初始网格）、`SM-N-002 → SM-05`（Hosts列表）、`SM-N-008 → SM-38`（Keychain正常）、`SM-N-015/016/018 → SM-136/140/138`（Known网格/列表/搜索10.88）、`SM-N-055/061 → SM-07/08`（Hosts prod分组/协议排序）。复用原型/APP已有动作与状态校验，主PNG仍按新版场景ID命名，manifest保存`recipe_binding`来源；不按尾号猜测。运行前核对标题、触发路径、视口和主题，任一变化则blocked并要求重核。仅绑定本轮macOS与mac原型；未执行时仍为`not_attempted`，不等于已截取或视觉一致。

`SM-N-003/009/012/014/019`分别复用Hosts/Keychain/Forwarding/Snippets/Known的空态动作，但通过`search_query`显式传递基线要求的`???`，并在manifest记录参数。原型经JSON传递到实际页面动作；APP走原有搜索字段，Known先展开搜索；Snippet补充校验结束后恢复同一查询。旧场景保持原来的`no-match-ui-capture`/`no-such-host`。Forwarding实际监听仍需SSH服务，Snippets默认页也不能冒用已过滤状态；这些不同状态保持待接入。

`SM-N-167`（新建转发默认表单）与`SM-N-267`（转发拆分菜单）分别显式绑定既有`SM-41`、`SM-84`动作，按新版ID保存PNG。默认表单只打开，不保存或启动规则；菜单只展开，不执行批量启停。两项都不依赖SSH服务。绑定仅证明触发路径已接入；表单SSH候选数据、默认自动启动差异及原生菜单实际渲染仍需读图核验，不计作实窗通过。

`SM-N-168`在表单打开后，通过现有dev动作点击真实`fwdf-kind`原生选择器，并等待跟踪菜单的三项标题与该控件选项完全相同，随后走现有系统菜单窗口截图。没有展开菜单、菜单不匹配或缺少录屏授权时仍为blocked，不使用关闭表单代替。仅接受此场景的白名单控件，不改变选项、不保存、不启动转发。Chrome原生`select`列表没有现成的CDP页面弹层取证路径，原型侧单独记`native_popup_capture_unavailable`，跳过Chrome启动；APP仍可独立截图。驱动回归使用临时mock图片，不是实窗验收。

`SM-N-013`显式传`snippet_state=default`，显示未搜索的Snippets页；`SM-N-169`传`snippet_state=new`，通过新建按钮打开空白表单。两项在隔离Vault建立原型三条样例（更新系统、Docker清理、跟踪日志），保存真实global/group:prod作用域，并使用core已有order字段0/1/2固定样例顺序；命令只作文本，不执行。原型分别清空搜索、调用newSnippetModal。旧SM-42的Docker过滤和SM-43的预填编辑保持不变，不能将其截图直接当作这两个新版状态。开启--verify-components时仅校验三条可见样例/空草稿，不运行旧编辑保存回归；未开启仍明确记not_run。

`SM-N-266/268`分别复用既有Keychain/Snippet拆分菜单动作，只展开菜单，不导入、不导出、不清空。上述绑定均保留标题/触发/视口/主题契约检查，尚无当前实窗截图时继续待验。

`SM-N-004`显式传`session_state=empty`：原型只进入Sessions、核实sessionTabs为空及空态可见；APP点击已有Sessions导航，要求实际sessions-empty视图存在且没有SessionCard。不会打开Local、清除会话或修改状态来制造空态。旧SM-16保留Local终端行为，不冒用为无会话场景；开启补充校验也只读当前空态。此场景用于实际Sessions页面余白/滚动文档验收，窗口外布局测试不代替其PNG。

桌面Terminal的现有运行器可同时取得原型：在对应输出目录建立空文件`control/include-prototype`后，后续`app`任务会在同一个GUI会话依次截原型和APP，manifest记录`paired_reference_requested=true`；删除该文件恢复只截APP。无需重启已运行的desktop.py，也不改变只接收场景ID的队列格式。此开关用于工具会话无法启动Chrome而桌面会话可正常运行的环境；原型单项blocked仍保留原因，不阻止同场景APP取证。每批重拍前应归档原图和manifest。

桌面原型截图会隐藏展示用的平台切换/提示外框，将`#window`设为实际应用视口大小（普通1400×900，SM-80内部900×900），保留应用自身组件样式。manifest的`viewport.applicationFrame`由Chrome实际测量，必须填满视口才算驱动成功；PNG画布1400×900本身不能证明原型应用也是这个尺寸。旧版带展示外框的图保留为历史证据，不直接用于当前整窗像素对照。

诊断普通主窗口的视图缓存疑点时，可在该输出目录建立`control/native-window`，让后续普通macOS主窗口场景使用现有系统窗口截图路径；manifest记录`native_window_requested`及实际capture_method。已指定的Sheet/菜单/系统面板仍走各自路径。删除标记恢复默认；系统拒绝截图时保留blocked，不将缓存图片冒充物理窗口图。

实际重拍前，脚本自动将上一份manifest及本批目标的已有PNG/Sheet归档到`attempts/before-*`，新manifest记录`previous_attempt_archive`。失败的当前场景仍标blocked并移除当前位置的旧图，历史原图与原判定从归档追溯；仅prepare-only不创建重拍归档。

`SM-N-022`打开真实Shared默认页，用于本机空态组件对照。APP隔离数据为未登录状态；原型固定Pixel卡片是演示内容，manifest明确记录真实账号发现/Peer服务尚未验收。不伪造Peer或登录，不能以本机空态截图声明共享服务场景通过。

`SM-N-021`显式使用`???`搜索Logs，复用原有真实loopback SSH连接/退出生成日志的配方。OpenSSH夹具不可用时保持blocked，不写入伪造的成功连接日志，也不以其它页面的空态代替。

Known Hosts的SM-136～159导入场景使用固定公开ECDSA夹具，不再为只读公钥导入生成私钥或调用`ssh-keygen`。四主机、日期和真实core导入/指纹路径保留；重拍指纹可重复，但与原型模拟指纹的差异仍需报告。此项不提供SSH/账号测试服务，也不代表实窗验收通过。

同模块的明确状态绑定还包括`SM-N-164 → SM-39`（New key默认）、`SM-N-170 → SM-43`（Edit snippet预填）、`SM-N-171/176/259/260/296 → SM-148/154/150/152/158`（Known详情/导入/删除确认/删除后Undo Toast/导入无新增）。删除后Toast的取证不等于已执行“点击撤销恢复”，后者`SM-N-261`仍需独立配方；开启补充校验才会运行旧Known驱动中的真实撤销检查。其它含多个采样时刻或不同动作的场景不自动继承这些绑定。

`SM-N-256/257/258`分别显式使用`snippet_state=delete-confirm/delete-undo/delete-restored`，不能直接复用旧`SM-90`的代表帧。两端从完整三条Snippet夹具开始：确认框时保留3条；确认删除后为2条且Undo可用；点击真实Undo按钮后以原ID恢复3条并消耗该动作。原型保留完整对象与原顺序检查；macOS以真实Vault对象、原生删除确认和现有撤销按钮执行，在取帧前及取帧后核对ID/标题/范围、对话框和Undo状态。默认不运行旧`SM-90`额外的过期/跨页回归，也不发送命令；`capture_state_checks`只证明请求状态，不代替视觉或物理窗口验收。原生确认框可能仍是AppKit子窗口合成，以manifest的实际`capture_method`为准。

Hosts夹具为真实隔离Vault中的6条记录：prod2、lab3、local1，RDP经第三条SSH、VNC经第一条SSH建立真实`tunnel=ssh`/`via`引用，避免把“SSH隧道”误截为空组。名称/用户/端口/分组按原型数据形状固定；所有连接地址均为`127.0.0.1`，不触碰原型示例IP。manifest记录此数据范围，不伪造连接成功或历史；真实历史排序仍需单独验收。夹具修正不代表APP业务已修或实窗已通过。

Hosts分组`SM-N-054/056/057/058`在既有分组驱动上显式传入`host_group=all/lab/local/tun`，APP点击真实chip，原型调用对应分组动作，不再让这些场景全落到prod。排序`SM-N-059/060`显式传入`host_sort=name/recent`；名称排序选择真实原生菜单，旧编号及协议排序默认不变。`SM-N-060`的macOS配方因当前夹具没有连接历史，以`capture_fixture_incomplete`提前blocked，不启动APP；原型仍可独立取证。不能把无历史时的名称平局顺序当成最近连接排序验收，也不将它标成APP入口缺失。主PNG名称和manifest参数仍使用请求的场景ID。

New Tab的`SM-N-070…075`在`SM-81`驱动上显式传入`new_tab_state=initial/filtered/empty/quick-host/quick-user/focus`，两端打开真正的空标签页，保留旧编号行为。搜索依次为初始空值、`10.88`、非法主机名`???`、`new-host.example:2222`和`ssh demo@new-host.example:2222`；初始与focus均要求自动聚焦，不能用主动补焦掩盖入口失焦。APP复用六主机隔离夹具，只以名字匹配示例IP，地址全部为loopback，不伪造连接历史。每帧核对原生输入值、保存主机行ID集合、空态/快速目标可见性及账号/端口提示；不点击主机或快速连接、不执行Return、不创建Local或启动连接，也不运行旧New Tab的跨页/会话补充回归。原型输入事件会重建DOM，因此检查当前输入节点和焦点。驱动测试与`capture_state_checks`均不代替实窗或视觉验收。

Known Hosts的六套皮肤组合行`SM-V4-011/044/077/110/143/176`要求五个独立子图：`grid/card-hover/list/row-hover/detail`。原型经已有应用皮肤设置与页面动作进入状态，Hover通过CDP真实指针位置触发；APP从现有外观皮肤卡片选择主题，真实导入四条公开密钥，再走既有网格/列表/详情和本地Hover事件。记录实际背景色、参考色及Hover删除按钮alpha；视觉偏差仍保留截图，不因颜色或alpha与原型不同而阻断取证。原生行Hover只记录实际事件已投递，是否绘制正确需读图。

组合行各子态均以新的隔离数据目录执行，文件为`<场景ID>--<子态>.png`，详情原生子窗可能另存`.sheet.png`。manifest的`required_variants`和`variants`列出全部五态、各自状态/路径/哈希/取图方法；任一子态失败则整行`blocked/compound_state_incomplete`，保留已成功子图，不能将默认网格冒充整行覆盖。全部成功后才发布惯例路径`<场景ID>.png`（明确复制自grid），并不增加独立状态数量。重拍前归档旧主图、所有子态和sheet及原manifest，失败的新尝试不残留旧主图。`captured`仍只代表图像产出，不代表实窗或像素审计通过；查看每个子态的实际capture_method，详情可能仍是AppKit合成。

Snippets六皮肤的`SM-V4-010/043/076/109/142/175`分别要求`card-hover/card-active/scope-tag/code-block/empty-search`，同样五态独立取图、任一失败则整行blocked，主图明确复制自首态card-hover。manifest另记`variant_parameter=snippet_state`，不能误传Known参数。两端使用完整三条Snippet与`???`空查询；核对原ID/范围、真实scope标签及完整代码文本。APP选择现有外观卡片，Hover走既有handler，Active走`ui-pointer-phase down`真实应用内事件；只有实际`tactilePressed`生效才截，取帧后通过drag/up到卡片外取消，不发送命令。取帧后校验失败也执行取消，额外组件检查引用已取帧状态，不将取消后的未按住状态冒充按住帧。原型用CDP实际mousePressed验证`:active`，PNG写入后移动到卡片外松开；错误路径同样释放。没有强制CSS伪类、直接修改产品pressed状态或新增业务/dev hook；视觉颜色/阴影/字体度量仍需读图验收。

Hosts六皮肤列表行`SM-V4-006/039/072/105/138/171`各取`row-hover/action-hover/group-tag`，搜索行`SM-V4-007/040/073/106/139/172`各取`search-focus/no-match/clear-filter`，共12行36态。manifest参数为`host_variant`。APP通过实际视图按钮切网格/列表、原生搜索字段输入`???`、点击真实清除筛选按钮，核对六个原主机ID/分组标签/当前查询/焦点及未创建会话。操作Hover先用指定行和实际按钮window frame定位，再`ui-hover ... --at ... --hit`命中行内HBtn；不能退回按同名文字选中顶部按钮，旧构建缺少该DEBUG选项时明确blocked。原型通过公开页面动作、清除按钮和CDP实际指针触发对应行/按钮:hover。主图是首态的副本，不能替代另外两态；每态仍独立隔离数据和PNG，任何视觉偏差保留给读图判断，不执行连接。

以下为旧版驱动与验收记录；有编号配方仅表明可尝试驱动，不代替当前基线的触发路径、主题、尺寸、状态和动画采样验收。新增命名空间场景需接入独立配方后才能截图，不为取得PNG修改业务代码。

# Workspace / Tab 新版切片（99ea8d6）

统一入口支持有序的 135、159 或 191 项截图矩阵。SM-160–191 的偶数为 macOS，奇数为 Linux；本版只执行 16 个 macOS 场景。原型和 APP 输出保存在独立版本目录，历史截图不覆盖。

```sh
python3 scripts/capture-ui-diff/capture.py all --foreground \
  --app .cache/prototype-99ea8d6/Harbor.app --out .shots/prototype-99ea8d6 \
  SM-160 SM-162 SM-164 SM-166 SM-168 SM-170 SM-172 SM-174 \
  SM-176 SM-178 SM-180 SM-182 SM-184 SM-186 SM-188 SM-190
```

配方覆盖 New Tab、搜索空态、标签显示三档、设置、单终端和分屏操作显隐、聚焦脉冲、真实 SSH 连接过渡、pane 入场及减少动效。使用隔离 Local / OpenSSH 会话；New Tab 取消、UUID 槽位复用与真实 Return 执行另有行为核验。动态帧使用当前隔离 APP 的系统窗口截图，并记录捕获方式；Reduce Motion 仅通过 DEBUG 进程内开关验证，不修改系统设置。系统已开启减少动效时不会强行覆盖该设置。

本版本 SM-81 改为完整 New Tab 页；旧 Find / Assist / Focus / 顶部工具栏对应的 SM-25/26/28/30/31/32/119 已退役，APP 明确记录原因，不恢复旧入口。下文有关这些入口、旧新建菜单与五节点 SSH 视觉的描述属于历史版本验收记录，不是新版验收规则。外观页静态主题预览仍保留工具栏。

# Known Hosts 新版切片（6fd4c4b）

读取新版基线时，SM-136–159 为 Known Hosts 专用场景；偶数为 macOS、奇数为 Linux。本版只执行12个 macOS 场景。旧账号/查找/SSH补充参考改用 `extra-account-*`、`extra-find-*`、`extra-connect-*`，避免编号冲突。不会把源仓库的开发文档和截图复制入 Git。

```sh
python3 scripts/capture-ui-diff/capture.py all --foreground \
  --baseline /Users/nian/Documents/Qoder/2026-11-17/adf6368b/docs/dev/ui-baseline.md \
  --app .cache/macos-dev/Harbor.app --out .shots/known-hosts-6fd4c4b \
  SM-136 SM-138 SM-140 SM-142 SM-144 SM-146 SM-148 SM-150 SM-152 SM-154 SM-156 SM-158
```

APP使用隔离Vault、真实known_hosts解析器与有效测试公钥；指纹由Core计算，云同步显示实际账号状态，均不伪装为原型的模拟数据。删除后截图与Undo恢复分别验收；其它历史场景不因此自动通过。

# 批量截取 UI 基线

`SM-14` 的额外回归使用可暂停、释放真实字节的 loopback OpenSSH 中继，验证五个真实阶段的 22pt 节点、3pt 灰蓝连接线、13pt/26pt 日志及 Hide/Show 空间折叠。另存 `MAC-SSH-*.png` 与 JSON，覆盖 640×480、连接中 Start over、后台成功不切 Tab、真实远端启动输出、终端焦点、退出重连及失败操作区滚动。Core 合法拒绝活动会话的 VT 转移也有独立 PTY 回归。原型内部配方 `extra-connect-shown/hidden` 只提供 Chrome 实际 CSS 参考（原型三节点模拟进度），不扩展 135 场景矩阵、不注入 APP 握手/MOTD。SM-114 仍是 SFTP 隐藏日志，SM-115 仍是 Local 重连，不能用它们代替 SSH 路径通过。

密钥与 SFTP 补充回归：`SM-39/109` 注入实际 SQLite secret 拒写，验证失败不留下半成品密钥、重试后才发布成功卡；生成缓存口令与导入不缓存源口令分别检查。`SM-49/55/56` 验证逐格 8×14px 内距、长文件名尾省略和完整 tooltip、最小宽度窄窗（请求900px，APP按内容限制实际宽度，以记录的窗口frame和PNG尺寸为准）、150/130/110px 传输文字区域及运行/完成进度样式。文字宽度与内距按原生 alignment rect 度量，不用含光学边距的 NSTextField 外 frame 替代。运行主图等待真实传输至少达到 3%，不伪造进度；只读 `ui-info` 报告字体、alignmentWidth、单元格内距和 gradientVisible。

统一入口为 `capture.py proto|app|all`。它读取 `docs/dev/ui-baseline.md` 的截图矩阵，校验完整且有序的135项或159项场景表；新版表通过 `--baseline` 指定。不会修改业务代码，也不进行视觉审计。

需要 Python 3.9+、Node.js 18+ 和 Chrome/Chromium；不需要安装 npm 包或 Playwright。原型通过 `prototype.mjs` 的 Chrome DevTools Protocol 管道执行 `prototype.js` 中的场景配方。APP 使用当前平台的 Harbor DEBUG 构建及现有调试接口。

```sh
python3 scripts/capture-ui-diff/capture.py all
# 前台启动 Chrome，并激活每个隔离的 macOS APP 实例：
python3 scripts/capture-ui-diff/capture.py all --foreground --app ~/harbor-build/Harbor.app
# 分别运行或只重跑指定 ID；保留其余场景结果：
python3 scripts/capture-ui-diff/capture.py proto SM-09 SM-67
python3 scripts/capture-ui-diff/capture.py app SM-11 --app ~/harbor-build/Harbor.app
```

`--chrome` 指定浏览器可执行文件；`--app` 指定 APP 二进制或 `.app`；`--out` 指定输出目录；`--baseline` 指定同格式场景表。默认 macOS APP 为 `macos/.build/debug/Harbor`，Linux 为 `build/linux/harbor`。

## 原型

浏览器视口和 PNG 固定为 1400×900、设备像素比为 1。每个场景重新加载页面，固定日期、时区、随机种子并逐步推进演示定时器；截图前固定动画进度和隐藏 caret，避免不同运行时刻影响任务/传输/Toast 帧。页面和状态均通过原型已有函数、输入与按钮触发。

矩阵中的 Android 专属场景使用原型 Android 模式；桌面主 PNG 仍为 1400×900。`SM-80` 在固定画布中嵌入真实的 900px iframe 以触发 CSS media query。一个场景行包含多个步骤或分支时，配方选取一个显式定义的代表帧，不声称穷举每个分支。原生浏览器 Prompt 无法出现在 CDP 的网页 PNG 中，记录为 blocked，不用 DOM 伪造。

## macOS APP

`SM-25` 追加查找栏验收：实际⌘F/逐键查询/Enter/Shift-Enter循环、原生按钮Space、Esc/关闭按钮/按钮焦点Escape回焦，以及关闭后首键到真实raw PTY（关闭与导航不得泄漏输入）。四主题验证42pt栏、外置13pt搜索图、340×27输入/5×10内距、7pt组距、mono11.5计数、蓝焦点边和三个按钮即时hover。`fixtures/find-lines.json`为原型和实际PTY共同的四行夹具；同一行重复词按行计3，另验证空白/无命中/过长查询与真实新输出1/3→1/4→1/3自动刷新。`MAC-FIND-*`补图与原型内部配方 `extra-find-*`独立于135场景矩阵，原型同时记录实际CSS几何/焦点/hover，避免拿不同输出样本比较1/3或1/4。

`SM-15/16/22/25/26/63/64/65` 复验终端13pt/1.5默认、原生字体实际格高、14×16内距、11.5pt状态文字和连接/结束状态。`SM-16/64/65` 另由真实PTY执行隔离Python输出96个匹配VT行（含同一行两次关键词、ANSI红、RGB真彩、Unicode与SGR2），验证按VT行计数/跳转/整行琥珀底/当前描边/清除、9pt滚动条槽与2pt透明边后的5pt着色内容。`SM-16` 再验证实际Paper Light终端，并保留主窗系统原PNG、ICC转sRGB后的PNG与填色采样；不捕获其他应用窗口；仅主窗采样使用screencapture -a排除输入法/tooltip附属窗，避免家族截图越出主窗边界，不裁剪或缩放伪造主窗尺寸。只读DEBUG命令`terminal-style`报告实际布局/颜色/命中与绘制run，配合原生状态栏AX标识取证。Core已提供SGR2的DIM属性；真实PTY夹具必须检出DIM字符，并核对bg+(fg-bg)×0.55的实际绘制色。固定语义dim Token与ANSI弱化仍分别取证；普通前景与显式ANSI输出保持终端语义，不注入演示MOTD。

`SM-80` 另存 `MAC-ACCOUNT-LOGIN-01` 与 `MAC-RECOVERY-01…07` 补充取证：真实空邮箱登录表单、一次性随机 BIP39 恢复词、关闭保护、命名剪贴板实际写入比对、640×480 窄窗、随机三词错误/正确确认与关闭清理；不改系统通用剪贴板。恢复词填入命令在 manifest 中脱敏。`MAC-RECOVERY-01-screen.png` 单独保留系统窗口图，以便区分 AppKit 缓存与实际圆角。优先 ScreenCaptureKit，Harbor 缺权限时使用已授权桌面会话的现有主窗/子窗 ID 隔离捕获；两者均失败时仅将此附加系统图记为 blocked，不把基础900pt场景误标为失败。桌面分窗捕获不包含外部投影，不据此宣称阴影验收。原型补图通过原型现有恢复码函数和未登录状态获取 mac 模式、1400×900 画布（内部配方 `extra-account-recovery/login`），不扩展135行截图矩阵、不复用Android SM-79，也不替代仍缺服务的 SM-103/106/107/108。

`SM-31/32/62–66/130` 记录实际终端字体、字体度量/VT格高、主题卡和300pt预览。`SM-130` 通过公开“恢复默认”按钮取主图，并用方向键逐刻度验证两个滑杆、三个真实PTY即时同步、四主题单选、设置写入失败原样保留及重试、关闭补全和光标两个真实相位。客户区激活后才投递按键，按 Tab/Session UUID 核对终端未被替换。脚本合成鼠标拖动未获有效结果，失败入口已撤去，物理拖动仍未自动验收；不把按键或写设置当成拖动通过。只读 `appearance-state` 包含隐藏Tab终端，`ui-info` 提供卡片halo、slider范围/刻度和实际字体网格。数值型与旧字符串型偏好均兼容读取，不迁移覆盖用户值。

`SM-80` 使用真实 900×900pt 窗口，主 PNG 将其按原尺寸居中放在 1400×900 画布中，与原型的 900px iframe 取证口径相同。驱动读取实际客户区尺寸，并额外验证 Hosts、设置双栏和 Assist 的 900/901pt 往返、640pt 窄窗、480pt 矮窗滚动到底，以及长 Snippet 的空格/换行保真。附图和 `SM-80-responsive.json` 保存在 `.shots/ui-fixes-macos/macos/`；请求尺寸与实际窗口或 PNG 不符时记为 blocked。已登录账号仍需既定本地测试服务，设置页组件通过不代替账号实图验收。Linux 的 SM-80 驱动保持原状态。

每个场景独立创建 `/tmp/hb-shot-*`，设置 `HARBOR_DEMO=1`、`HARBOR_DATA_DIR`、`HARBOR_DEV_ACTIONS=1`、`HARBOR_DEK_FILE=1`；结束后停止自己的进程并清理临时目录。XDG 目录和 `ZDOTDIR` 同样隔离。日常 Vault 不参与运行。

窗口通过 `scripts/dev-mac.sh resize 1400 900` 固定。当前 DEBUG APP 须包含 `ui-info` / `ui-click` / `ui-menu` / `snapshot-ui` / `snapshot-screen` 调试命令，详见 `docs/dev/ui-debug.md`。AppKit 的精确 2× backing-scale 截图归一为 1400×900；其余错误尺寸均阻塞。当前 macOS 不处理 `HARBOR_DEMO` 主机注入，配方使用现有 `mkobj` 接口在临时 Vault 中补入演示对象。

当多个按钮同名且没有独立ID时，DEBUG `ui-hover <容器选择器> --at <容器内x> <容器内y> --hit`可用AppKit的实际hitTest找到该容器内的子控件，再调用它现有的mouseEntered/mouseMoved；返回`target=<实际类名>`，不发送点击或连接动作。可追加`--leave`执行该命中对象的mouseExited。默认仍直接作用于所选view。坐标按容器bounds解释，内部转换到父坐标后命中，支持翻转父视图；容器外/无窗口/无命中明确报错，不访问其它应用。该入口仅DEBUG且需HARBOR_DEV_ACTIONS=1。

主 PNG 使用 `snapshot-ui` 按实际窗口坐标包含子窗口；部分原生 sheet 另存为 `<ID>.png.sheet.png`。原生菜单和系统文件选择器改用 ScreenCaptureKit 在 Harbor 主窗口边界内仅捕获本实例窗口（macOS 14+，需系统录屏权限）。脚本会排除其他应用窗口；系统权限由用户手动批准，脚本不自动修改。通知横幅另需 Harbor 通知权限。

开发构建的二进制哈希变化可能使 Harbor 的录屏授权失效。前台运行器所在的桌面 Terminal 已获录屏授权时，原生文件面板可改用系统 `screencapture -l <windowID>`：窗口号仅来自本隔离实例的 DEBUG socket，只截主窗及其原生文件面板，按实际坐标合成。远程文件面板的窗口号可能直接返回完整父窗图像，按父窗尺寸处理。此路径需要 Pillow；权限拒绝继续 blocked，不改系统权限，也不降级为截取整块屏幕。

截图运行额外设置 `HARBOR_CAPTURE_PANEL_DIR`，仅 DEBUG 钩子在原生文件选择器展示前将其初始目录定位到本次临时目录。macOS 录屏额外确认即使在 preflight 通过后也可能出现；需在前台处理后重跑受影响的 ID。系统通知截图额外包含与主窗相交的通知窗口，不存在可见横幅时保留 blocked。

APP 必须从可以连接 WindowServer 的会话运行。`--foreground` 传入 `.app` 时经 LaunchServices 启动，并激活每个隔离实例；直接可执行文件路径仍受支持。如果自动化会话无法启动 GUI，可从正常桌面 Terminal 启动专用运行器：

```sh
python3 scripts/capture-ui-diff/desktop.py --app ~/harbor-build/Harbor.app
```

默认 APP 即 `~/harbor-build/Harbor.app`。运行器只接受场景 ID，不接受 shell 命令；在 `.shots/control/` 写入 `request-001.tmp` 后原子重命名为 `request-001.json`，内容为 `{"ids":["SM-60","SM-118"]}`，空数组表示全量 macOS APP。每次请求使用不同编号，结果见 `result-001.json` 和 `.log`。通过 Ctrl-C 或创建 `.shots/control/stop` 停止；默认空闲 45 分钟退出。相同输出目录只允许一个运行器。

### 本地连接夹具

SSH/SFTP 使用系统 `/usr/sbin/sshd`、临时密钥与独立配置，监听随机 loopback 端口；不改 `~/.ssh`。延迟/限速 relay 提供可截取的连接与传输状态。VNC 使用真实 RFB 3.8 协议与合成测试画面。RDP 使用真实 FreeRDP TLS 服务，经实际 SSH 隧道连接；桌面与按键反馈是合成画面，不验证远端操作系统或 NLA。manifest 的 `fixtures` 记录这些来源和限制。

`SM-54` 的原型图为 Android 参考；macOS 配方截取实际的原生传输目标框，manifest 明确记录平台变体。目标框回归使用 SFTP 默认目录限定在本次临时夹具中的真实 SSH 服务，验证取消、连接后续传和来源排除。Local 续传分支用已删除的临时源文件验证入队与失败反馈，不在真实用户主目录创建测试文件。

VNC/RDP 画面生成需要 Python Pillow。RDP 夹具复用已有 Harbor macOS SDK，无需新增 Homebrew 包；首次运行先构建：

```sh
python3 scripts/capture-ui-diff/build-fixtures.py
# 可选 --sysroot PATH --link-line PATH，默认分别为：
# ~/.local/harbor-macos/universal、~/harbor-build/link-line.txt
```

每场景结束时关闭夹具并清理临时数据。账号/设备/共享所需的 Harbor 同步服务独立于这些协议夹具；本轮按用户决定将相应 11 项保留为缺少测试服务。缺失入口和系统权限继续记录 blocked，不为截图修改业务代码。

## Linux APP

本轮仅验证 macOS，以下 Linux 路径保留供后续运行，未在本轮校验。先加载 `scripts/env.sh` 的构建环境。需要 Xvfb、xauth、xdotool、D-Bus、gdbus 和 timeout：

```sh
source scripts/env.sh
python3 scripts/capture-ui-diff/capture.py app
```

每场景使用私有 X11 显示和 D-Bus 会话、临时数据目录。通过 xdotool 将窗口设为 1400×900，再调用 `--screenshot` 或 D-Bus `dev-ui` / `shot`。PNG 尺寸必须匹配要求才算 captured。本机无法执行另一系统的 APP，Linux 配方须在 Linux 上运行验证。

## 结果与阻塞

输出为 `.shots/proto/<ID>.png`、`.shots/macos/<ID>.png` 或 `.shots/linux/<ID>.png`。这些产物在 `.gitignore` 中排除。

- `.shots/manifest.json`：135 个 ID 的标题、触发路径、基线视口、主题、来源，以及每个已执行目标的 `captured` / `blocked`、原因、执行时间。成功图片记录实际尺寸与 SHA-256；同时记录基线哈希、macOS 实际驱动命令、截图方式和协议夹具来源。失败项保留 traceback 和可获取的状态诊断。
- `.shots/blocked.md`：按平台及原因分组的完整阻塞 ID 清单。阻塞只说明截图运行条件或驱动限制，不等于已确认 APP 入口缺失。
- 重跑先将本批条目标记为 `run_incomplete`，逐场景原子更新，避免中断后误用上次成功状态；同一输出目录通过文件锁串行执行。基线哈希改变时不沿用旧结果。
- 运行失败会移除该 ID 的旧主图和 sheet，防止将旧图误认为新图；不会改动其他 ID/平台的结果。只要本批有 blocked，退出码为 1。

缺少本地 SSH/RDP/VNC/Relay 服务、场景驱动步骤或平台不适用时记录 blocked，等待决定补 dev hook、补测试服务还是标记入口缺失。


`SM-72` 额外登记为本版本已确认新增的 macOS Sessions 页面变体（1400×900）。原型仍是 Android 参考，manifest 的 `platform_variant` 明确区分。macOS 配方使用真实 Local/Workspace Tab，验证卡片切换、忙碌/结束状态、关闭取消、确认期间重排不误关、空态和 Local/Workspace 新建入口；另存 `SM-72-empty.png`。`SM-67` 的附加回归通过真实 SSH/RDP/VNC 夹具补四类会话列表图，不把共享服务缺失的状态伪造为已验证。


`SM-81` 现由真实标题条加号打开 macOS 原生新建菜单，使用隔离 SSH/RDP/VNC 夹具验证合法候选、连接路由、取消和菜单打开后协议变更保护；Serial 保持明确禁用。`SM-16` 额外验证空库菜单的方向键/Return 新建 Local，以及只有两个 Local 目标时创建 Workspace。`SM-27` 创建多个真实 PTY，验证溢出菜单按 Tab UUID 访问首尾、固定页位置、重排同步与缩窗后活动 Tab 可见，另存 `SM-27-overflow.png`。

`SM-09/23/25/33/67/69` 额外验证全局 Escape、原生只读设置 sheet 关闭、程序切 Tab 清通知及焦点恢复。`SM-25` 在真实 Local PTY 内读取原始字节，验证关闭浮层的 Escape 不进入终端，而无浮层时仍可发送 Escape。只读 DEBUG 命令 `ui-focus-info` 返回当前 firstResponder 的类型、原始输入控件 ID（解析共享 field editor）和窗口号，不修改焦点。

`SM-87/88/89/90/91` 保留删除前确认图，并额外输出 `SM-<ID>-undo.png`。行为验证覆盖取消/Escape、支持时的关闭按钮、数据库失败回滚、跨页面非阻塞 Undo 和原字段/加密 secret 恢复；SM-87 使用真实 SSH/SFTP 与无关 Local PTY 验证删除只关闭目标会话，撤销不重开会话；SM-88 验证密钥级联引用恢复；SM-90 等待真实 9 秒过期。SFTP 的 `SM-95/135` 沿用原有文件删除事务回归。

`SM-56/113/126/135` 核对统一操作卡的真实几何、标题/正文、6s/9s 生命周期与 300ms/350ms 退场参数。`SM-126` 补拍 `SM-126-stack.png`，验证 Certificate / Touch ID / FIDO2 / Serial 说明不增加通知中心未读、不抢输入焦点，切页面后卡片仍按 10px 间距堆叠，真实计时经过退出阶段后移除。只读 DEBUG 命令 `toast-state` 返回卡片内容、几何、生命周期和呈现层动画状态。

`SM-134` 使用 LaunchServices 启动所选 `.app`，显式传入隔离数据环境，并校验该实例的 bundle 路径后跟踪和清理其 PID。脚本最多等待 60 秒让系统通知授权完成；拒绝、未决定或不可见的原生横幅仍记为 blocked，不以应用内卡片替代。其他前台场景传入 `.app` 时同样使用 LaunchServices，非前台和直接可执行文件路径保留原启动形式。

`SM-12` 另用 SQLite 失败注入验证保存失败保留编辑、同 ID 重试及复制失败不新增记录，保存失败态另存 `SM-12-write-error.png`。`SM-113` 按基线核对公钥复制，并比对系统剪贴板与 Vault 的真实 public 字段；`SM-123` 验证取消原生导出面板不提示成功。导出文件实际写入及写入失败反馈有隔离文件回归；原生远程保存面板的“确认后完成导出”尚未自动验证，失败尝试保留在 fixes-66…69，不计为通过证据。

文件交换回归：`SM-46` 在保存面板出现前验证实际 CSV 及写入失败；`SM-121` 追加七种导出格式的真实内容/条数/带空格路径/失败反馈和秘密字段排除，以及 SSH config、主机 JSON、Snippet、Known Hosts 的实际导入计数、重复项、映射、警告详情、坏文件和部分拒写。`SM-110/111` 验证取消导入面板不修改 Vault；`SM-46/122/123/124` 验证取消导出不产生文件或成功提示。`SM-124` 的主 PNG 保留转发导出，另存 `SM-124-snippet-save.png` 补 Snippet 普通菜单的真实导出面板，避免把转发面板当成 Snippet 证据。

DEBUG 命令 `export-file <hosts|snippets|forwards|public|known|csv|logs> <path>` 和 `import-file <ssh|hosts|snippets|known> <path>` 复用正式文件交换流程，路径可含空格；截图配方只传当前隔离目录中的文件。实际系统文件面板由独立进程承载，DEBUG 的本地 AppKit Return 无法确认其保存按钮；manifest 明确记录 `native_save_panel_confirmation=not_automated_remote_panel_runs_in_system_process`，不把共用文件写入函数的通过等同于系统确认按钮已自动验收。

`SM-89` 使用真实 SSH 承载的运行中转发规则，验证删除失败保留监听、删除后停止，以及切到其他页面后 Undo 恢复规则并重新进入 listening，避免撤销能力依赖已销毁的转发页。

`SM-13` 额外注入 Known Hosts 写入失败：显式信任后保存失败必须取消握手、不新增记录；解除故障后重新连接仍需 TOFU。成功反馈以实际持久化为准，不宣称云端已同步。另存 `SM-13-trust-write-error.png`，并继续核对指纹变更的拒绝/取消及显式替换路径。

运行 `python3 scripts/capture-ui-diff/tests/test_cleanup.py` 可验证 PTY 退出时迟到的 shell history 写入不会把有效 PNG 误记为 blocked；临时目录只对 ENOTEMPTY/EBUSY 做有时限重试，权限错误仍报告失败。

`SM-51/93/94` 使用隔离真实文件验证 SFTP 操作反馈：重命名 trim/重名不覆盖、新建空白名称默认目录/重名失败、确认期间切目录取消、外部文件经刷新进入列表后才提示，以及直接编辑八进制权限、非法输入拒绝和多项 chmod 部分失败。另存成功/错误结果图；`SM-56/95/135` 保留传输和删除撤销回归。

`SM-125` 在保留运行承载失效/关闭监听验证的同时，补真实批量启动、停止回归：有效、延迟握手及非法承载共三条规则；切页后统计仍为实际监听/连接/失败/停止数；停止后探测实际端口关闭，后续 Stop 会取代旧 Start，迟到回调不得发布旧结果。另存 `SM-125-batch-{cross-page,mixed,stopped}.png`。

`SM-68` 额外通过 Hosts 的普通键帽按钮和原生 `⌘K` 事件验证打开/重复关闭及回焦；九个真实 Local 主机验证 44px 行高、340px 滚动区、首尾循环后选中行可见、鼠标移动选中不抢输入焦点、实际最小窗布局和 Return 新建真实 PTY，另存滚动、Hover 和 Snippets 图标图，以及只包含 Harbor 窗口的 WindowServer 截图 `SM-68-shadow-screen.png`，避免仅凭 cacheDisplay 判断阴影。`ui-hover` 仅调用可见视图的正常鼠标处理器，`postkey cmd+k` 走 AppKit 菜单快捷键派发；`pal-open` 仍为脚本提供幂等打开，用户入口为 toggle。

`SM-16/25/27` 读取真实 TerminalView 的 `ui-ax` 接口，验证 AXTextArea/名称、可见 VT 文本、UTF-16 长度及聚焦 pane；在单终端/分屏的真实 PTY 中等待一个字节，先聚焦 Find 再点击输出，并由原生 Space 事件验证首键恰好到达原 pane、没有写进 Find。另存 `SM-<ID>-ax.json` 和 `SM-<ID>-focus.png`；这些结果验证原生接口和键盘路由，不代表已实际验收 VoiceOver 朗读。

`SM-59/118` 在真实 VNC / 经 SSH 隧道的 RDP 画布上核对原生名称、提示、焦点与 2px 蓝环；Palette 接管键盘时蓝环关闭，Escape 后恢复，RDP 的下一次原生 Return 确认到达实际协议服务。另存 `SM-<ID>-focused.png` / `-unfocused.png` / `-ax.json`。原生 key-view loop 另有隔离 AppKit 回归，不修改系统键盘导航设置。

`SM-92/93/112` 验证原生提示框的初始输入焦点、UTF-16 预填选区、首个真实 Space 和 Escape 取消；重开后保留预填值，SM-92 用原生 Return 完成真实重命名，SM-93 用原生 Return 创建默认目录。`ui-focus-info` 仅额外报告选区范围。带明确“取消/关闭”按钮的 NSAlert 在字段编辑器拥有焦点时也消费 Escape；危险确认的 Return 仍按既有显式确认规则处理。

`SM-11` 通过普通字段聚焦依次移动到别名、地址和别名，核对只有实际 field editor 所属容器显示蓝色边框与 3px/13% 外环，文本输入内距为 12px；另存 `SM-11-field-focus.png`。容器通过编辑/窗口更新通知观察焦点，保留原控件 delegate 与原生 select 行为。

`SM-04` 补主机卡片连接按钮的原生角色/目标名称/tooltip/悬浮图，并从普通按钮创建真实 Local PTY、写入隔离标记文件；卡片复用和恰好一次路由另有回归。`SM-69` 验证通知按钮名称/tooltip与白色8% Hover，`SM-45` 验证 Date 文字 Hover/移出、现有原生 AX press 排序入口和方向切换。`ui-hover <selector> --at x y` 可定位控件内实际坐标；`ui-ax-press` 只调用目标的原生 accessibilityPerformPress，不直接修改业务数据。表头保留 <th> 的14px外层内距，排序文字没有额外内距。

焦点取证按控件的 `currentEditor()` 识别共享 field editor，避免依赖临时 delegate 类型；`activate` 恢复最上层 sheet，`ui-focus-info` 跳过隐藏的辅助 key window，并报告 appActive/keyWindow。提示框键盘验证先确认应用前台、sheet拥有键盘，取消后等待实际 sheet 解附再重开，不用后台父窗口的焦点代替当前输入框。

`SM-16/25/27` 额外核对可见 VT 的原生 AX 文本、UTF-16 范围与查找框→输出首键投递；输出有隐藏属性时不暴露相应文字。`SM-59/118` 验证远程画布的名称、键盘帮助、2px 焦点环及真实 RDP 按键。`SM-11` 按字段 ID 核对别名→地址→别名的唯一聚焦外框和12px文本内距。

`SM-92/93/112` 用实际 field editor 验证预填选区、首键、Return/Escape，并等待旧 sheet 完全解附后重开；`postkey <key> --window <windowNumber>` 将原生事件绑定到 `ui-focus-info` 返回的窗口，未指定窗口的旧形式保留给退出嵌套循环。Snippet 重启回归通过隔离标记文件证明新 PTY 已能执行命令，旧发送请求仍不得改投。AppKit 测试与桌面截图应串行执行，避免互抢前台。以上接口验证不等同于 VoiceOver 实际朗读验收。

颜色回归：`SM-01/16/63/64/65` 现拍独立 `*-appkit-srgb.png`，并按本实例 `MainWindow` 窗口号调用桌面 `screencapture -l` 保留 `*-screen-native.png` 的原始像素、尺寸和 ICC profile；需要运行器所在桌面 Terminal 的录屏授权。以嵌入的 ICC（或显式 sRGB 标记）转换后再缩放，另存 `*-screen-srgb.png` 和 `*-colors.json`。未声明色彩空间的系统图片保留 blocked，不猜测 profile。逐场景核对标题条、激活 Vault Tab、内容/侧栏/选中项、三个终端背景及四张实际主题预览底色；AppKit 每通道容差1，系统 ICC 的8位往返容差2，记录全部实际值。主题文字色、暗色 palette、alpha 与饱和红蓝另有原生绘制/PNG回归，不用文字抗锯齿像素反改 Token。普通主图仍为1400×900，系统原始附图可为2× backing scale。

颜色验证必须在收集器发布前重新调用 `snapshot-ui`，禁止把输出目录里上轮成功的主图当成本轮图。`test_color_verification.py` 用故意过期的主 PNG 回归这一点；原生窗口捕获测试同时核对窗口范围、像素和 profile 原样保留。

图标回归：`python3 scripts/capture-ui-diff/check-icons.py` 读取原型SVG片段，并编译当前Swift的解析器、图标数据和实际`hbIcon`绘制函数，分别用本地headless Chrome与AppKit生成独立图谱。无需npm包或账号服务；需要Swift、Chrome和Pillow。默认产物位于`.cache/ui-fixes/icon-atlas/`，可用`--out`/`--chrome`调整。覆盖41个共享SVG（含既有Windows图形）、13/16/18/20/26/48pt，共246样本；保留PNG、逐样本bounds、1px范围内未匹配墨迹比例及像素误差、源码hash和浏览器版本。容差是未匹配墨迹≤10%、56×56区域平均归一化像素差≤0.035，不把Core Graphics与Chrome的抗锯齿差异声明为逐像素相同。Back及平台专用额外图标不计入这一包；Local的`>_`和braces另用实际页面及原生字体回归验证。

`seed-hosts` 夹具现按真实OS字段分别创建Ubuntu、generic、RDP、VNC与Local，不再将所有演示主机标为Ubuntu；主机集合仍仅存在当前隔离Vault中。登录设备的laptop接线已改，账号服务缺失仍按既定范围保留未验收。

SFTP 浏览与队列回归：`SM-47/48/49/55` 另存 `MAC-SFTP-*.png` 与逐场景 evidence JSON。通过真实 AppKit 普通/⌘点击和 `⌘A` 验证多选、真实隐藏文件及 640×480 长路径/权限列横滚；权限列必须实际落入 clip 可见范围才通过，不能仅检查滚动条已启用。连接日志通过暂停/释放真实 loopback SSH 字节验证显隐、滚动与成功。队列通过实际文件复制、ENOENT 和恢复原目录后重试，验证保留所有运行/失败项、只留最近三条完成/取消项、分别清理及 max180。`SM-55` 等待真实上传达到至少 3% 再取消，并核对旧目标字节与取消日志；截图等待操作提示自然到期。补图保存在独立修复目录，不改原审计图。

这些回归使用只读 `sftp-entries <side>`、`ui-info` 的表格/连接/队列几何；`ui-scroll --edge left|right` 走原生 clip 滚动，`ui-pointer-click --modifiers command,shift,option,control` 和 `postkey cmd+a` 派发原生事件。原型补充参考同时记录真实 computed style。所用 DEBUG 接口不注入传输结果、选择结果或模拟连接阶段，不代表其它服务器、系统输入法或 VoiceOver 已验收。

共享组件回归：`SM-13/38/40/62` 在业务回归前读取实际警告/代码文本、状态Pill、卡片和面板的只读几何/样式，另存`*-components.json`。核对TOFU三色、12pt/19.2pt提示、12.5pt逐字符代码、真实指纹列字号、6px当前色圆点、内层裁剪与外层阴影、标题后12pt间距。`SM-62`额外保留本实例系统窗口的原profile截图和sRGB转换图，采样真实面板边缘外的像素，验证轻阴影确实向下可见；不能只凭shadow参数非零判定。诊断在失败时也保留，以区分状态刷新错误、坐标方向和驱动问题。

监控回归：`SM-17/18/20/23/24/116` 另存 `MAC-WATCH-<场景>-*.png` 和 evidence JSON。实际 PTY 验证 idle 低置信度、EOF 非零退出、OSC133 命令/信号/退出码/耗时、连续同色角标从最新命中计 4 秒、真实 focus/quiet 抑制系统投递和仅主机名脱敏。普通控件验证当前会话开关不改新 Local 默认，以及非法正则不保存、真实规则引擎命中/未命中/失败样例和禁用后的未命中；样例并非真实执行 pytest。只读 `watch-state` 返回实际 mask、角标版本、保存默认与规则；`ui-info` 返回监控原生 checkbox 的真实 state。系统通知调用记录不等同于已拍到系统横幅。

OSC133 补证包含同批输出：Core 已按标记边界修复 raw/VT 顺序，B/命令回显/C 可由一次 printf 连续输出，不再用人工延迟规避缺 command。原型额外打开真实通知中心并保存计算样式，保留 mock ai-task 与实际进程结果的区别；不注入 APP watch hit 或固定成功反馈。聚焦免打扰检查在实际任务等待期间维持并记录真实 appActive/keyWindow 条件，不使用强制聚焦标志代替系统状态。

监控编辑框补图还检查实际 NSTextView 文档宽度等于可见宽度、横向原点为 0，并保存真实文本/文档尺寸/visibleRect。仅凭引擎读到样例或得到命中结果不能证明文字可见；先前 NSAlert 二次布局把零尺寸 scroll 的文档拉宽到 842px、clip 只有 413px，导致样例位于可见范围之外，现有附件布局与实际字形回归覆盖此问题。

剪贴板回归：`SM-13` 在真实 TOFU 期间比对系统剪贴板与实际 SSH 指纹，补“已复制 ✓”、重复点击后的 1400ms 保留/恢复图，并检查按钮尺寸不变。`SM-38` 复制真实生成的 public 字段，验证 6s 信息卡自然消失；仅清空隔离 Vault 的 public 字段后点击，确认给出错误且不写入其它字段。`SM-113` 保留实际 public-only 剪贴板比对。

`SM-79` 另登记为 macOS 恢复码弹窗的等价状态（1400×900），原型仍为 Android 参考。通过已有 DEBUG 随机 BIP39 夹具和命名剪贴板验证真实 24 词复制、可见结果、无额外按钮倒计时和三词确认；不伪造已登录账号，命令日志继续脱敏恢复词。`SM-103/129` 缺账号/共享测试服务时保持 blocked。共享链接的 1500ms 和写入失败用实际生产组件的隔离原生测试图补证；图中明确标注非在线共享，不替代 SM-129，也不声称注入的写入拒绝是真实系统授权失败。

macOS `.app` 必须在替换可执行文件、更新资源后重新整体签名，不能只保留链接器给单个 Mach-O 的临时签名。官方 `scripts/build-macos-app.sh` 已包含该步骤；手动维护调试包时执行 `bash scripts/sign-macos-app.sh <Harbor.app>`，由该入口带入 Harbor 应用标识并执行整包严格验证。不带 entitlements 的手动重签会移除 Secure Enclave 所需的应用标识。截图驱动启动前校验整包签名；签名无效时不会启动并误报通知授权等待。

`SM-134` 的桌面运行器使用已有 Terminal 录屏许可，按实际 Harbor 与 Notification Center 窗口 ID 截取。`notification-windows.swift` 只查询指定主窗口和系统通知中心的窗口元数据，不操作鼠标或读取其他应用窗口内容。横幅必须实际出现、能够唯一识别且完整位于主窗口截取区域内；桌面小组件、整屏透明系统层和区域外横幅均不会被当作通过，也不会移位拼入主图。诊断保存到 `SM-134-system-windows.json`。系统已授权、已接受通知请求，仍不代表屏幕上出现了横幅；未能确认时保持 blocked，不能用应用内卡片替代。
