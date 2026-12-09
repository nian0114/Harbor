# 新密钥的原子保存

macOS 本地 Vault DEK 与同步 VK/token 存在按数据目录隔离的 Keychain 条目中。普通运行及 Release 不再创建未加密的 `vault.key` / `sync.key` 回退文件。旧文件只有在写入 Keychain 并读回核对相同字节后才移除；写入拒绝、读回失败、内容冲突或删除失败均保留旧副本并报告错误，不重建保险库密钥。Keychain 更新使用原子更新，不先删除已有条目。同步登录后的持久化失败保留本次内存会话并明确提示无法跨重启保留登录。

仅 DEBUG 且显式 `HARBOR_DEK_FILE=1` 的隔离开发/测试目录保留文件 DEK；该模式不适用于发布包。证书公钥 pin 也存于本机 Keychain，与同步保险库和账号密码分开管理。

Secure Enclave 包装/解包失败保留原始 Keychain OSStatus，启动错误按系统状态区分授权交互、签名权限、设备私钥缺失及服务不可用，另行区分旧密钥冲突和读回验证失败。只有实际存在旧密钥文件时才提示该文件被保留；错误信息不包含密钥字节或任意 NSError 查询载荷。错误详情用于恢复诊断，不绕过授权、不自动替换现有保险库密钥。

本地 ad-hoc macOS 包使用 `macos/Harbor.entitlements` 声明 `com.apple.application-identifier=dev.harbor.Harbor`。此模式不声明需要 provisioning 授权的显式 `keychain-access-groups`，不声明其他应用的访问组。构建和打包重签统一经过 `scripts/sign-macos-app.sh`，不能以不带 entitlements 的重签覆盖。仅有该应用标识并不足以确认具备设备密钥访问权限；签名和原生进程启动验证不能代替用户 GUI 环境中的实际密钥访问验收。

Vault 密钥访问的原生步骤仅记录固定步骤名和 OSStatus。启动失败提示显示对应失败步骤，并在数据目录写入 `vault-key-diagnostic.json`（0600）：时间、进程号、成功/失败状态、步骤及状态码，以及当前应用签名的哈希、团队标识和 Harbor 应用标识是否匹配。不记录密钥、密文、查询参数、账号或任意错误载荷；后续密钥读取成功会将状态更新为 ready。这份诊断不参与密钥选择，不改变查询、授权或迁移策略。

仅本地 ad-hoc DEBUG 包在确认签名有效、应用标识匹配、无旧文件，且原生调用严格为“原 Keychain 读取成功 → 未找到设备私钥 → 访问控制创建成功 → 设备私钥创建缺少授权（-34018）”时，可显示“暂缓迁移并继续”。只有用户选择后才再次读取原 Keychain；读回必须成功且恰为 32 字节，整个恢复路径不写 Keychain 或密钥文件。该选择仅本次启动有效，状态记录为 `ready` 并额外带 `enclave_migration=deferred`。Release 不编译此恢复路径；已包装、缺失、格式异常或读取被拒的密钥均不适用。

`hb_vault_create_key(vault, key, private_text, passphrase)` 用于保存已经由密钥解析器或生成器产生的新密钥。`key` 必须是新 ID 的 `key` 对象，`private_text` 必须非空；`passphrase` 为 NULL 或空字符串时不缓存口令。

对象元数据、加密的 `private` secret、可选的 `passphrase` secret 在同一 SQLite 事务内提交。任一步失败都会回滚，不留下可见的半成品密钥，不发布变更通知。成功提交后只发布一次 `key` 通知。输入对象不被修改，调用方仍负责释放对象及清理 `hb_key_info`。已有 ID（包括 tombstone）返回 `HB_ERR_EXISTS`，不会覆盖或复活原对象。

此接口复用既有 Vault secret 的锁定内存、XChaCha20-Poly1305 密文与版本向量格式，不改变同步或备份协议。它不验证私钥格式；调用方先使用 `hb_key_generate` 或 `hb_key_inspect_file`。

macOS 私钥导入只把源口令用于解析，不缓存该口令。OpenSSH-v1 的检查可在未验证源口令时提取公钥元数据，因此“导入成功”表示完整持久化成功，不表示源口令或远端认证已验证。实际使用时仍按需询问并验证口令。

## Connection-time credentials

A host with `auth = "ask"` requests credentials for each new session. It must not consume an older saved host password, try automatic credentials in place of that choice, or implicitly persist a response. Missing `user` stays empty in the object until an explicit save; a connection-time value belongs to the in-memory session. Normal encrypted host/secret changes and enabled sync scopes apply only to an explicit save. Clearing an old host password when saving `ask` is an explicit configuration change; failure must be reported.

SSH key selection stores the selected key object ID (`key_id`), never a copied private key or a list index. Deleted keys require a new selection. Existing identity-file and Agent configurations retain their semantics. This change adds no private key bytes to host metadata or plaintext exports.
