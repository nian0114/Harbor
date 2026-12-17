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
服务端的 TOTP 共享密钥仍以明文存储，需单独复核。回环测试未覆盖系统日志、
真实设备密钥环、HTTPS 部署或 Android 互通。G3 正式验收仍需独立安全审计。

## 复跑

在已启用 core、server 和 tests 的 Meson 构建目录中先构建服务端，再运行测试。

```sh
ninja -C build
meson test -C build -j 1 --print-errorlogs vault sync backup share team server server-team server-e2e share-relay web-crypto
```
