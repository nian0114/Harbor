# 日志六列与移除 Saved

来源：参考项目 `ab87a43c264deda88e6c633c4379aaf507a11c52`。这份增量覆盖旧 UI 基线及此前日志书签需求，PRD FR-10 同步更新。

- 原型的 app.js / styles.css / index.html 逐字节同步指定提交。
- macOS/Linux 移除 Saved 列、行内书签、仅看已保存筛选；macOS dev action `logs-saved` 与 devState 的 saved 字段同步移除。Linux 原因文字收进结果工具提示，形成相同六列。
- macOS 按 Date 176px、User 12%、协议 15%、结果 104px、时长 96px 布局，Host 使用余宽；窄栏固定列缩放并为 Host 预留空间。保留现有日期排序、关键字筛选、保留期、清空及导出全部记录行为。
- CSV 使用参考 download 路径；导出 CSV/JSON 均移除 Saved/saved。原生 CSV 保留 Reason，JSON 保留 reason/id/host_id 等审计字段，避免丢失真实失败诊断。CSV 的 UTF-8 BOM、CRLF、引号和多行转义保持。
- 数据库 saved 字段及底层 C API 仅为旧数据和 ABI 兼容保留；不执行破坏性迁移，不为历史标记删除或隐藏任何记录。保留期清理规则不变。
- 截图验证脚本不再执行移除的书签动作，改为验证真实日志结果、筛选与导出无 saved；旧版截图编号保留以便追踪。

回归覆盖旧 saved=0/1 日志均可见、六列结构、宽窄窗口筛选保留、无匹配空态、保留期持久化、全量导出及原始失败原因/转义。

## 验证记录（2026-12-08）

- 双架构核心静态库（arm64/x86_64）及 Swift 应用编译通过。
- 最终专项回归 17 项全部通过：M2bVaultTests、VaultExportTests、LogsBrowserTests、ToolPageLayoutTests、VaultToolbarLayoutTests；核心 Meson vault 测试通过。
- 国际化覆盖检查通过，原型三文件逐字节匹配 `ab87a43`，截图验证脚本完成语法检查。
- 另尝试的两项 PaletteLogExportTests 需要完整应用控制器宿主，普通测试会话按既有规则跳过；未宣称桌面导出文件对话框端到端验收。
- 本机无 GTK 构建环境，Linux 仅完成源码同步和审阅，编译/实窗待 Linux 环境复验；本轮未宣称桌面截图或动画验收。

## Mac 原型对照（2026-12-13）

参考库 `ab87a43`、`d16a114` 与当前 `prototype/app.js` 的 `logsView()` 函数文本 SHA-256 均为 `fe43eaf693d7c364eb72e47f08736169be88d305e840a4edc6c5d954ddb53e59`。使用 `scripts/capture-ui-diff/prototype.mjs` 的 mac 模式在 1400×900 下演练，原生版本 `db7c1108` 使用隔离数据库和 AppKit。两端测试数据不同，逐项对照布局与交互。

| 检查 | 原型 | Mac |
|---|---|---|
| 场景 45 | 日期向上，五条记录按时间升序 | 日期表头双向切换，两条新旧格式记录顺序反转，过滤条件保留 |
| 场景 101 | 搜索 `ssh` 返回三条 SSH 记录 | 忽略大小写与首尾空白，支持主机、用户、协议、可见结果连续搜索及无匹配状态 |
| 列与详情 | 日期、用户、主机、协议、结果、时长，无 Saved | 同列序，旧书签记录仍可见。长字段可悬停查看，失败原因在结果提示中保留 |
| 工具栏 | 搜索和 CSV 导出 | 保留这两项及原生保留期、JSON 导出与清空功能 |

设置 `HARBOR_THEME_CAPTURE_DIR` 后运行 `LogsBrowserTests`，三项通过。中英文、六主题各生成 600 与 1200 点宽的 2× 截图，复核窄窗日期显示到分钟及英文 Failed 标签未侵入时长列。截图留在本机缓存。
