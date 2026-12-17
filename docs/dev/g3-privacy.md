# G3 加密同步与隐私验收说明

## 注册与存储

按照[同步协议](../api/sync-protocol.md)，客户端用口令、随机盐和成本参数通过
Argon2id 派生 MK，再从 MK 派生 `auth_key` 和 `wrap_key`。客户端独立随机生成
账号数据密钥 VK，用 `wrap_key` 和从恢复码熵派生的 `rc_wrap` 分别封装 VK。

注册请求包含 `auth_key` 和 `rc_auth`。服务端接收这两项凭据，数据库保存对应的
`auth_hash` 和 `rc_hash`，以及 KDF 参数和两份 VK 密文。口令、MK 和 VK 明文
留在客户端。登录响应包含会话令牌，后续认证请求也会携带令牌。生产环境须使用
HTTPS。服务端存储和日志的扫描结果不能用来推断认证流量中没有凭据。

## 本地 Vault 扫描

[t_g3_privacy](../../server/tests/test_server_e2e.c) 使用合成凭据，扫描各设备
的 SQLite 主库和当时存在的 WAL、SHM。主库缺失或文件读取失败会使测试失败。

| 设备 | 检查时点与标记 |
| --- | --- |
| A | 首次推送前检查主机密码、私钥、私钥口令和凭据密码。本地改密后检查新密码。冲突收敛后检查初始密码和双方新密码。 |
| B | 拉取后检查四类凭据。解决冲突前检查初始密码和双方新密码。 |
| C | 备份导入后检查四类凭据和双方新密码。 |

这些断言仅检查指定标记。主机名、片段正文和历史命令等本地非 secret 字段可明文保存。

## 服务端认证存储迁移

服务端用 libsodium KDF 从 32 字节的 `server.secret` 派生两个用途独立的密钥
（上下文 `hb2fa001`，编号 1 和 2）。普通账号的 TOTP 种子和管理员安全状态分别用
XChaCha20-Poly1305 加密，附加认证数据分别为账号 ID 和 `admin_security`。
每次写入生成新随机 nonce。服务端能解密验证 TOTP，数据库和密钥文件一同泄露时也能解密。

升级前停服，备份完整数据目录并限制访问，另行保护好匹配的 `server.secret`。
首次启动自动转换旧数据，执行 VACUUM 并截断 WAL，需预留数据库重建空间。
若中断，重启时会重试未完成的清理。历史备份和文件系统快照可能仍含明文。
已有数据库缺失密钥文件、密钥长度错误或密文认证失败时，服务端拒绝启动。
请恢复匹配的密钥。回滚旧版需同时恢复升级前的数据，不能直接用旧程序打开新库。

`server-accounts` 使用本机 HTTPS 和临时 CA 验证账号流程、升级和重启。
该测试未覆盖生产 TLS 部署、系统日志、真实设备密钥环或 Android 互通。

## 工程复审结论

据项目负责人提供的模型辅助复审结果，本轮 G3 通过。范围限于 Mac、Core 和同步服务端的凭据端到端加密，
以及服务端存储和日志中不可还原用户私钥、密码和会话正文。复审确认五类整改及新增回归通过。
本结论不构成专业第三方安全认证，不覆盖其他平台、跨平台互通或复审后的代码变更。

复审后修复了选择另一版本时忽略凭据写入错误的问题。对象、凭据、删除状态和冲突记录在同一事务中提交。
测试覆盖密文损坏、凭据写入失败、冲突记录删除失败和重试成功。修复后本地复跑 Meson 12 项全部通过，
其中 sync 1258 项检查。该修复未包含在上述独立复审及原发布包内。

## 2026-12-17 Mac 版整改记录

基线 `f3814663`，Mac 包与 Swift 测试对应 `a1c2c33e`，最终 Core 回归截至 `c1d9edd8`。在 macOS arm64 工作区使用已有的
本地构建脚本改动，范围为 Mac、Core 和服务端。整改记录提交为 `8ea91aa6`。

- 同步收发均过滤设备本地字段及其版本戳。历史冲突选择其他版本也不接收远端指纹。
  双 Vault 测试覆盖首次拉取和两端分别保留自己的 RDP 指纹。另以旧客户端格式的密文验证第一次拉取时剥离指纹和值对应的字段戳。
- HBBK 在一次事务中写入。注入 secret 写入失败后数据库空、成功计数为零，撤销触发器后导入成功。
- 密钥缓冲区显式检查锁定结果，备份和同步凭据 JSON 使用按线程切换的 cJSON 分配器，
  整个内存池在操作结束后清除。不能据此保证 Swift String、URLSession 和 GLib 内部副本均可擦除。
- 服务端扫描缺少必需文件或读取失败均报错，只有可选 SQLite 旁文件不存在时可跳过。
  Meson 12 项全部通过，无跳过。sync 1241、server-e2e 325、share-relay 244、
  server-accounts 168 项检查。首次重新生成构建目录缺少 GIO 的 pkg-config 路径，
  补齐 Homebrew 和 sysroot 的 PKG_CONFIG_LIBDIR 后构建成功。
- HarborTests 共 472 项，471 通过。独立 RDP 图形服务器测试缺少环境而跳过。
  TransportLoopbackTests 首轮使用系统 LibreSSL 启动失败。改用 Homebrew OpenSSL 后，
  真实 TLS 1.3 URLSession 挑战覆盖不受信任证书、首次保存指纹、同公钥续签和换钥拒绝。
  信任锚只设置在测试请求上。
- 在隔离目录启动 Release，错误长度的 vault.key 保留且诊断失败。替换为合成的 32 字节文件后，
  Keychain 写入和回读均返回 0，旧文件删除。重启 readSecret 和 verifyVault 均返回 0。
  即使设置开发环境变量也未生成 dev.sock。已删除测试钥匙串条目。
- Universal DMG 包含 arm64 和 x86_64。发布脚本检查通过，重新挂载后严格检查 ad-hoc 签名，
  主程序与签名后的构建副本逐字节相同。SHA-256 为
  `55842e65a9246ab04c61816b21d5ffd58a81e12fcd3bfc20fa59cab4b6f77dde`。
  未覆盖公证、Intel 实机、生产 TLS 配置、硬件钥匙或历史快照。

### 控制器测试

首次命令行 XCTest 在默认钥匙串等待授权，手动停止。隔离重跑时未托管的控制器测试因跳过初始化后清理空窗口而退出，
已修复清理代码。随后将 HarborTests 和通过 `scripts/test-macos-controllers.py` 托管的 HarborAppTests 分开验证。

控制器首轮共 1728 项，36 项跳过，28 个用例失败（40 条断言）。
首轮缺少同目录的应用包，完成组装后复跑 28 项剩 6 项失败。按类隔离复跑后终端焦点测试通过，
仍有以下 3 个界面测试失败。本轮未修改相关 UI，也没有基线对照证明它们是历史问题。

- `SftpPickerScrollChromeTests.testHeaderCornerAndPersistentScrollerUseTheTableSurfacesInBothThemes`
- `ToolPageLayoutTests.testToolTableColumnsFitActualClipAtWideAndNarrowWidths`
- `WorkspaceStatusFieldsTests.testSplitActionsUpdateTotalAndDemotionRestoresSingleTerminalMetadata`

## 复跑

在已启用 core、server 和 tests 的 Meson 构建目录中先构建服务端，再运行测试。

```sh
ninja -C build
meson test -C build -j 1 --print-errorlogs vault sync backup share team server server-team server-e2e share-relay web-crypto server-admin server-accounts
```
