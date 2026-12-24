# RDP 文件目录往返验收

2026-12-14 基于 `c9acf338`，在 macOS arm64 上将 Core 生成的 FileGroupDescriptorW 与原始索引顺序的 FileContents 交给 Go Helper。目录包含空子目录、空文件、1200000 字节的 Unicode 文件及一个深度不同的文本文件。Helper 按深度排序后仍按原索引读取，逐字节比对及空目录检查通过。此处使用本机文件系统，未经过 Windows OLE 或网络。

```sh
.cache/macos-sysroot/tools/venv/bin/meson test -C .cache/macos-build/arm64 rd-file-offer rd-file-receive rd-rdp-roundtrip rd-rdp-receive --print-errorlogs
HARBOR_RD_FILE_LOOPBACK=$PWD/.cache/macos-build/arm64/core/tests/rd_file_loopback go -C windows/helper test -count=1 -run TestCoreClipboardOffer -v
```

2026-12-14 基于 `93798db3`，统一 Core 和 Helper 对 COM0、LPT0、CLOCK$ 及 C1 控制字符的拒收规则。将合法 U+FFFD 文件名加入目录样本后，macOS arm64 的 rd-file-offer、rd-file-receive、rd-rdp-receive、rd-rdp-roundtrip 均通过。Helper Go 测试、Windows x64 vet 和构建通过。尚未验证 Windows 与 Finder 实机往返。

2026-12-13 基于 `7f80ff00` 加目录回环测试，Mac arm64 Debug、FreeRDP 3.32.2。Core 的 11 项 RDP 测试和 Mac 的 17 项文件剪贴板测试通过。回环使用生产发送快照、FileGroupDescriptorW 编解码、FileContents 分块读取和目录接收器。两次传输分别核对源、中间和返回目录，文件按 SHA-256 和字节数核对，目录包括空目录，名称按 Unicode NFC 对齐。遇到同名目标时保留原内容，分块中断后无暂存树或已发布目标。

## 复测

基于 `a872b669` 在 macOS arm64 Debug 补测接收中断与发布冲突。进程内 FreeRDP 通道重连后，首文件写完 3 字节、第二个文件写入 2 字节时触发通道断开，失败回执记录 5 字节，目标和暂存树均不存在。另一轮在首文件写完后创建同名空目录，收到全部 7 字节后发布失败，空目录保留且无暂存残留。`rd-rdp-receive` 共 482 个断言通过，`rd-rdp-roundtrip` 通过。

```sh
.cache/macos-sysroot/tools/venv/bin/meson test -C .cache/macos-build/arm64 rd-rdp-receive rd-rdp-roundtrip --print-errorlogs
python3 scripts/check-rdp-roundtrip.py --loopback .cache/macos-build/arm64/core/tests/rd_file_loopback --mib 2048
python3 scripts/test-macos-controllers.py --build-dir .cache/prd-macos-audit --filter 'RdpRemoteFilesTests|RdpClipboardFilesTests'
```

大文件为 2147483652 字节，三次比对均无差异，SHA-256 为 `c5d2bf408bd6946cb19aa0fe4bc2049c6f209c8c3b059ef338de711679f0c6ee`。另有中文、空格、组合字符、非 BMP 字符、空文件及嵌套空目录。

## Windows 资源管理器实测

2026-12-17，`44aed21b`，arm64 Mac 通过真实 RDP 将目录粘贴至 Windows 资源管理器的 `%TEMP%`，再复制回 Mac。生产接收器通过独立 NSPasteboard 按需提供文件 URL。目录清单、中文与空格、空目录、空文件、48 个各 64 KiB 的不同数据块和尾部 17 字节全部匹配。测试宿主未获得键盘焦点，未覆盖系统剪贴板和 Finder。

在专用交互测试桌面上配置既有 Windows 测试环境变量，另设 `HARBOR_RDP_EXPLORER_TEST=1`，筛选 `SafeDesktopRestorationTests.testOptInExplorerDirectoryRoundTrip`。测试要求英文键盘布局，会向远端发送 Win+R、Ctrl+V 和 Ctrl+C，改变远端剪贴板。远端保留 `%TEMP%\Harbor-<UUID>` 测试树，避免按键误删其他项目。

## Finder 实机粘贴

2026-12-17，arm64 Mac，开启 `HARBOR_RDP_EXPLORER_TEST=1` 和 `HARBOR_RDP_FINDER_TEST=1`。需要辅助功能与发送事件权限。测试将真实 RDP 文件事件转给使用系统剪贴板的独立生产接收器，核对远端随机目录名、Finder 前台窗口的 UUID 标题和剪贴板版本，再向 Finder 发送 ⌘V。该路径更改系统剪贴板，不覆盖正式窗口的焦点路由。

两轮 Finder 实际粘贴通过，目录清单、空子目录、空文件、中文和空格路径、3 MiB 加 17 字节内容均一致。中间一轮 Windows 资源管理器未消费文件而超时，增加首帧和远端画面更新检查后，`0ba5ddc1` 复测通过（13.009 秒）。画面更新不能保证窗口已就绪，慢速桌面仍可能超时。

### PROMPT31 RDP 文件往返通过

2026-12-24，基于 `b6ca9a70`，运行 `SafeDesktopRestorationTests.testOptInExplorerDirectoryRoundTrip` 共 8 轮。首轮 Windows 资源管理器未读取目录，等待超时，原因未确定。随后连续 7 轮通过，Finder 接收的目录结构、中文及空格路径、空目录、空文件和 3,145,745 字节文件均与源样本一致。首轮日志为本机 `.cache/g31-fr25/real-1.log`，后续为 `real-2.log` 至 `real-8.log`。

本轮直接调用拖放处理方法，反向通过剪贴板粘贴到 Finder。实际鼠标拖放、同名冲突和中断清理仍待实机验证。

## 手工扩展测试

用 `python3 scripts/check-rdp-roundtrip.py --fixture SOURCE --mib 2048` 创建新的测试目录。拖到 RDP 画布，在 Windows 资源管理器按 Ctrl+V。选中落盘目录按 Ctrl+C，在 Finder 另一目录按 ⌘V。用 `python3 scripts/check-rdp-roundtrip.py --compare SOURCE RETURNED` 核对两个不同路径。再按相反方向重复，记录剪贴板方向、取消、断开及同名冲突的实际结果。Core 回环不经过 Windows Shell、网络和 Finder，不能替代这些证据。
