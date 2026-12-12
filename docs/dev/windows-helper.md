# Windows Helper 发布与撤销

## 构建与验证

Mac 上运行 `bash scripts/build-windows-agent.sh`。脚本使用固定的 llvm-mingw 编译探针，用 Go 构建 Helper，并为两个 x64 程序嵌入来自根目录 Meson 的版本。产物在 `.cache/windows-agent/`，包括 `HarborHelper.exe`、`HarborProbe.exe` 和 `SHA256SUMS`。进入产物目录执行 `shasum -a 256 -c SHA256SUMS` 复核。两个程序均支持 `--version`。Probe 仅用于能力测量，不能作为视频 Agent 发布。

签名使用 `bash scripts/sign-windows.sh 新目录 证书链.pem 私钥.pem 验证CA.pem`。默认调用 PATH 中的 osslsigncode，可通过 OSSLSIGNCODE 指定可执行文件。脚本先核对未签名文件的哈希，逐个签名并验签，全部成功后交付新目录和签名后的哈希。密钥与证书由签名环境提供，不进入版本库。当前未配置时间戳服务。

2026-12-13 在 Mac 上用 osslsigncode 2.16 和临时自签证书完成两个产物的离线签名和验签。正式证书仍为外部条件阻塞。Windows 运行时版本输出和系统信任链待实机复核。

Helper 是用户主动启动的独立程序，退出后不保留后台服务。Mac 侧仍可使用手动发布引导。首次发布需要 Windows 管理员权限，每个确认框显示本机路径和目标别名，取消会结束后续发布询问。

新发布项与归属记录使用同一 Windows 注册表事务提交。归属记录位于 `HKLM\SOFTWARE\Harbor\RemoteAppPublications` 的 64 位视图，按别名存储路径与随机标记。发布不覆盖同名项，不修改整机白名单策略。系统不支持事务或权限不足时操作失败。

在 Windows 上运行 `HarborHelper.exe --uninstall`，逐项确认要撤销的发布。仅处理标记与归属记录匹配、命令行参数禁用、名称和路径一致、值数量与类型正确且没有子项的发布。提交前重新读取并比对。旧版无记录的发布、手动创建或已改动的项目保留。撤销不删除远端应用程序。退出后可删除独立的 Helper 文件。

本机通过 Go 归属判定测试和 Windows x64 交叉编译。注册表事务、外部变更冲突与真实 Windows 权限行为待实机验收。
