# 新密钥的原子保存

`hb_vault_create_key(vault, key, private_text, passphrase)` 用于保存已经由密钥解析器或生成器产生的新密钥。`key` 必须是新 ID 的 `key` 对象，`private_text` 必须非空；`passphrase` 为 NULL 或空字符串时不缓存口令。

对象元数据、加密的 `private` secret、可选的 `passphrase` secret 在同一 SQLite 事务内提交。任一步失败都会回滚，不留下可见的半成品密钥，不发布变更通知。成功提交后只发布一次 `key` 通知。输入对象不被修改，调用方仍负责释放对象及清理 `hb_key_info`。已有 ID（包括 tombstone）返回 `HB_ERR_EXISTS`，不会覆盖或复活原对象。

此接口复用既有 Vault secret 的锁定内存、XChaCha20-Poly1305 密文与版本向量格式，不改变同步或备份协议。它不验证私钥格式；调用方先使用 `hb_key_generate` 或 `hb_key_inspect_file`。

macOS 私钥导入只把源口令用于解析，不缓存该口令。OpenSSH-v1 的检查可在未验证源口令时提取公钥元数据，因此“导入成功”表示完整持久化成功，不表示源口令或远端认证已验证。实际使用时仍按需询问并验证口令。

## Connection-time credentials

A host with `auth = "ask"` requests credentials for each new session. It must not consume an older saved host password, try automatic credentials in place of that choice, or implicitly persist a response. Missing `user` stays empty in the object until an explicit save; a connection-time value belongs to the in-memory session. Normal encrypted host/secret changes and enabled sync scopes apply only to an explicit save. Clearing an old host password when saving `ask` is an explicit configuration change; failure must be reported.

SSH key selection stores the selected key object ID (`key_id`), never a copied private key or a list index. Deleted keys require a new selection. Existing identity-file and Agent configurations retain their semantics. This change adds no private key bytes to host metadata or plaintext exports.
