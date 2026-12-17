# Windows Helper 发布与撤销

## Mac 启动器与目录刷新

收藏别名匹配当前连接的 Helper 目录时，Mac 保留收藏原文，并在选择和提交启动前核对应用标识、别名和路径。未发布应用的路径和发布命令也在复制前核对。目录刷新后记录发生变化时，旧菜单提示重新选择，保留输入草稿和剪贴板内容。没有匹配目录记录的收藏仍可按原有路径或别名使用。

2026-12-14 在 Mac 隔离 AppKit 宿主运行 `RemoteAppLauncherTests`，23 项通过，覆盖别名改指、大小写不同的收藏与未发布应用转为已发布。真实 Windows 目录刷新仍待联验。

## 接收文件到 Windows 桌面或资源管理器

接收前，Helper 在确认框中显示目标目录、总条目数、总字节数和前六个顶层文件或文件夹的名称。超过六项时另列剩余顶层项数，子项计入总数。读取文件列表时若剪贴板序号变化，重新取得 OLE 对象并重读一次。序号不可用或再次变化时停止。确认后若剪贴板发生变化，停止本批接收，用户需重新确认新列表。

2026-12-14 在 arm64 Mac 验证延迟生成、连续变化、序号不可用和 Unicode 目录预览，Core 文件样本与 Helper 读写测试通过。Windows 桌面确认框及实际 OLE 延迟生成待联验。

在仓库根目录执行以下可选测试，临时目录需容纳超过 4 GiB 的输出文件。

```sh
HARBOR_RD_FILE_LOOPBACK="$PWD/.cache/macos-build/arm64/core/tests/rd_file_loopback" \
HARBOR_RD_LARGE_FILE=1 go -C windows/helper test -count=1 -v -run TestLargeCoreClipboardStream ./...
```

2026-12-14 在 arm64 Mac 验证 Core 导出到 Helper 的流式落盘。源文件在起点、2 GiB 和 4 GiB 处写入不同内容，Helper 解析的长度、累计进度及最终文件大小均为 4,294,967,300 字节，逐文件 SHA-256 相同。测试使用管道传送 Core 输出，Windows OLE 接口仍待实测。

2026-12-14 在 arm64 Mac 执行 `python3 scripts/check-rdp-roundtrip.py --loopback .cache/macos-build/arm64/core/tests/rd_file_loopback --mib 4096`。Core 发送和接收两次传递 4,294,967,300 字节文件，SHA-256 均为 `139466881c1d2ef9d043152202586e51d9a40138ffd63f1c1ea98bc6a173e4c6`。空目录、零字节文件和 Unicode 名称一致，取消及同名冲突后完整目录清单未变。此处启用了大文件解析，Windows 剪贴板能力协商和 Finder 粘贴仍待实测。

显示接收确认框前记录目标目录身份。确认后、写入各项前、逐项发布前和清理前复核目标目录，建立暂存树后也复核暂存目录身份。检测到替换或无法核对时停止，跳过对失去确认的路径的递归删除并报告原路径。若目录已被移动，请检查移动后的位置是否留有 `.harbor-partial-*`。这些检查与文件操作分开执行，接收期间仍需保持目录位置不变。

用户确认后，Helper 通过 Windows IProgressDialog 显示整个批次的字节进度。读取每个最多 1 MiB 的数据块前后以及发布每个根项前检查取消和剪贴板变化。取消需等待当前 OLE 调用返回，未发布的临时文件和目录会清理，已发布的完整根项保留。若进度对话框不可用，另行提示是否接受无取消按钮的接收，默认不继续。

2026-12-14 Task 19 基于 `d7feaed7`，接收前及暂存每一项前也检查取消和剪贴板变化。Go 回归在创建零字节文件后模拟两种中断，验证后续目录没有创建且临时树已清理。Windows x64 静态检查和交叉构建通过，OLE 进度对话框实机操作仍待验证。

Mac 拖入文件并收到文件剪贴板就绪提示后，在同一个 Windows 会话显式运行 `HarborHelper.exe --receive-desktop`。该入口独立于应用目录和发布授权。通过 OLE 读取 FileGroupDescriptorW，显示条目数、总字节数和 Windows 已知桌面路径。用户确认后按原始索引读取 FileContents 的 IStream，剪贴板变化时终止。

接收器只处理有明确大小的普通文件和显式目录，最多 64 项、16 层、相对路径最多 259 个 UTF-16 单元。先在目标目录的临时树内完成读取，再按顶层项目分别调用 MoveFileW，禁止覆盖。读取失败会清理临时树。多个顶层项目之间没有统一事务，若发布时遇到冲突，之前已发布的完整项目保留。运行期间不要移动目标目录。

2026-12-14 Task 19 基于 `59daafbe`，最终移动时分别检查暂存路径和目标路径。达到 260 个 UTF-16 单元时为盘符路径或 UNC 共享路径加扩展前缀。相对路径限制保持不变。Mac 上完成路径边界和 Unicode 回归，Windows x64 测试程序交叉编译通过，长路径移动及同名冲突保留两份内容仍待 Windows 运行验证。

运行 `HarborHelper.exe --receive-pointer`，确认后有三秒时间将指针移到已打开的目标资源管理器窗口。Helper 用 IShellWindows 枚举窗口，按顶层 HWND 匹配 IWebBrowser2.LocationURL，并复核指针所在窗口。目标是窗口打开的目录，不解析悬停的子目录图标。只接受唯一匹配的本地盘目录，拒绝多重匹配、虚拟目录、UNC 和映射网络盘。核对完整路径再确认接收。无法定位时可在目标目录手动按 Ctrl+V。

反向拖出仍使用 Windows 复制和 Finder 粘贴。公开的 RegisterDragDrop 只能为目标窗口注册 IDropTarget，无法让 Mac Finder 成为 Windows Explorer 的本地 OLE 目标。IShellWindows 也不提供正在拖动的 IDataObject。直接跨桌面拖出需要额外的拖放桥接，当前未实现，不向其他进程注入代码。

2026-12-17，`729ef522`，arm64 Mac 与 Windows x64 实机。首次指针选择无法定位资源管理器。图形子系统构建成功后，保留默认构建，仅在 `--receive-pointer` 脱离可能遮挡目标的控制台。复测在同一 RDP 连接内确认提示、移动鼠标到打开的临时目录、核对目标并接收（46.796 秒）。另测 `--receive-desktop`（40.180 秒）。两轮均通过 OLE 读取 5 个条目、3,145,745 字节，收到成功提示后从资源管理器选中落盘目录，复制回 Mac 独立剪贴板，核对目录清单、中文路径、空文件、空目录和所有字节。临时交互测试未入库。Finder 粘贴由[单独的 L1 测试](rdp-file-roundtrip.md)验证。

若已有顶层项目落盘，后续取消、冲突或其他发布失败会提示已保留数量、总数、目标目录和停止位置。清理临时目录失败也会显示错误。只有尚未发布任何项目且清理成功时，用户取消才静默结束。

2026-12-13 本机 Go 测试覆盖路径与层级限制、64 位大小、原始索引、空目录、短读、中断、已有目标、URL 解码及多窗口歧义。Windows x64 构建及 vet 通过。Windows OLE 与桌面实际落盘、资源管理器指针目标及多标签行为待实机验证。

## 构建与验证

Mac 上运行 `bash scripts/build-windows-agent.sh`。脚本使用固定的 llvm-mingw 编译探针和 Agent，用 Go 构建 Helper，并为三个 x64 程序嵌入来自根目录 Meson 的版本。产物在 `.cache/windows-agent/`，包括 `HarborHelper.exe`、`HarborProbe.exe`、`HarborAgent.exe` 和 `SHA256SUMS`。进入产物目录执行 `shasum -a 256 -c SHA256SUMS` 复核。Helper 和 Probe 支持 `--version`。Probe 仅用于能力测量，不能作为视频 Agent 发布。

签名使用 `bash scripts/sign-windows.sh 新目录 证书链.pem 私钥.pem 验证CA.pem`。默认调用 PATH 中的 osslsigncode，可通过 OSSLSIGNCODE 指定可执行文件。脚本先核对未签名文件的哈希，逐个签名并验签，全部成功后交付新目录和签名后的哈希。密钥与证书由签名环境提供，不进入版本库。当前未配置时间戳服务。

2026-12-14 在 Mac 上用 osslsigncode 2.16 和临时自签证书完成 Agent、Probe、Helper 三个产物的离线签名和验签。构建后运行 `bash scripts/test-windows-signing.sh` 可复测。签名脚本先复制三个程序，按构建脚本的固定顺序重新计算清单并逐字节核对，再对同一批副本签名。缺少 Agent 摘要或用 Probe 替换 Agent 时，回归确认不会生成交付目录。正式证书仍为外部条件阻塞。Windows 运行时版本输出和系统信任链待实机复核。

## 可选的 Agent 单应用发布

Helper 是用户主动启动的独立程序，退出后不保留后台服务。Mac 侧仍可使用手动发布引导。首次发布需要 Windows 管理员权限，每个确认框显示本机路径和目标别名，取消会结束后续发布询问。

管理员主动将视频 Agent 部署到 Windows 64 位 Program Files 下的 `Harbor\HarborAgent.exe`。从可信交付清单 `SHA256SUMS` 取该程序对应的 64 位十六进制摘要。若使用签名版，使用签名后生成的清单。摘要只校验文件一致性，发布者身份需另外核验。管理员在 Helper 所在目录的 PowerShell 中执行以下命令。

```powershell
$digest = Read-Host 'HarborAgent.exe SHA-256'
.\HarborHelper.exe --publish-agent $digest
```

Helper 在确认前后分别校验文件。确认后仅添加禁用命令行参数的 `Harbor.Agent`，同名项保留。此操作不会启动 Agent 或共享画面。用户从 RemoteApp 启动 `||Harbor.Agent` 后仍需配对和确认具体窗口。默认运行 Helper 不会询问发布 Agent。撤销沿用下述归属检查。

新发布项与归属记录使用同一 Windows 注册表事务提交。归属记录位于 `HKLM\SOFTWARE\Harbor\RemoteAppPublications` 的 64 位视图，按别名存储路径与随机标记。发布不覆盖同名项，不修改整机白名单策略。系统不支持事务或权限不足时操作失败。

在 Windows 上运行 `HarborHelper.exe --uninstall`，逐项确认要撤销的发布。仅处理标记与归属记录匹配、命令行参数禁用、名称和路径一致、值数量与类型正确且没有子项的发布。提交前重新读取并比对。旧版无记录的发布、手动创建或已改动的项目保留。撤销不删除远端应用程序。退出后可删除独立的 Helper 文件。

本机通过 Go 归属判定测试和 Windows x64 交叉编译。注册表事务、外部变更冲突与真实 Windows 权限行为待实机验收。
