# Harbor 数据模型（Vault 对象字段约定）

Vault 是通用同步对象库（`core/vault`）。每个对象：`id`(uuid)、`type`、`data`(JSON)、
`secret`(加密 blob)、`vv`(版本向量)、`updated_at`、`tombstone`、`dirty`、`sync_seq`。

- `data` 顶层字段即下表字段；以 `_` 开头的键保留（`_fv` 字段版本）。
- `secret` 内的字段（"secret fields"）不存 JSON，走 `hb_vault_set_secret`/`get_secret`，
  在 `_fv` 中以 `"$secret"` 伪字段记录版本。
- `order` 字段用于列表排序（int，升序，再按 name/title NOCASE）。
- 删除与撤销删除（delete/undelete/put 复活）都会在 `_fv` 打 `"$tomb"` 伪字段戳
  （同步协议 §4.3）。
- `dirty`=1 表示有未推送的本地变更；`sync_seq` 为本地状态所基于的服务端 seq
  （0 = 服务端没有；推送时作 CAS 的 `base_seq`，协议 §7）。
- 设备本地字段不同步（封装时剥离、合并时保留本地值，协议 §4.4）：
  host `identity_file`/`certificate_file`/`rdp_cert_fp`/`last_connected`，forward `enabled`，
  settings `font_size`/`line_height`/`font_family`/`close_to_tray`/`start_at_login`/
  `language`/`keep_connected`/`option_meta`。

## sync_conflicts（合并冲突）

`sync_conflicts(id, type, fields, data, secret, created)`：一次字段级合并冲突一行
（协议 §5），`fields` 为冲突字段名 JSON 数组，`data` 为输方版本 data 的 JSON 明文
（附 `_tomb` 记录输方删除态），`secret` 为输方 secret map（本机 DEK 加密，编码同
`objects.secret`）。只在执行合并的设备上存在；resolve 后删除该行。

## host（主机）

| 字段 | 类型 | 说明 |
|---|---|---|
| name | str | 别名 |
| address | str | 主机名/IP |
| port | int | 端口 |
| user | str | 用户名 |
| proto | str | `ssh` \| `rdp` \| `vnc` \| `local` |
| os | str | `auto` \| `ubuntu` \| `debian` \| `generic` \| `local` \| `windows` |
| auth | str | `ask` \| `auto` \| `none` \| `password` \| `key` \| `cert` \| `agent` |
| key_id | str | 引用 key 对象 id |
| cred_id | str | 可选共享密码凭据 id；password/auto 认证优先读取该 cred 的 password，不回退至旧 host.password；失效引用在连接时询问 |
| group | str | 分组名 |
| jump | strv | 跳板 host id 列表，外→内有序 |
| startup_snippet | str | snippet id |
| keepalive | int | 秒，0=关闭 |
| session_mode | str | `ssh`（默认、零部署）或 `persistent`（显式允许 over-SSH 远端组件安装与使用）；随主机同步。Tab 的远端会话 ID/controller 不写此对象，不随主机复制或同步 |
| color | str | 颜色标签 |
| tags | strv | 标签 |
| tunnel | bool | 隧道开关 |
| certificate_file | str | 本机 OpenSSH 用户证书文件路径（不同步）；连接时验证并读取 |
| identity_file | str | 本地私钥路径（ssh_config 导入；不进 vault、不同步内容） |
| via | str | 隧道经 host id（vnc/rdp 用） |
| domain | str | RDP 域（留空 = 本机域） |
| rdp_cert_fp | str | RDP 受信证书指纹 `"SHA256:…"`（rd.h 格式；设备本地，同步 FR-11 需排除） |
| rd_quality | str | 画质 `fast` \| `balanced` \| `high`，默认 `balanced` |
| last_connected | int | ms |
| order | int | 排序 |
| watch_rules | strv | 每行一条：`name: 正则` 成功 / `!name: 正则` 失败；与全局 settings.watch_rules 合并后作为该主机会话的用户规则 |
| **secret**: password | | 密码（ssh 认证密码 / rdp、vnc 桌面密码，同一 secret） |

## group（分组）

| 字段 | 类型 | 说明 |
|---|---|---|
| name | str | 分组名 |
| order | int | 排序 |

## key（凭据）

| 字段 | 类型 | 说明 |
|---|---|---|
| name | str | 名称 |
| kind | str | `ed25519` \| `ecdsa` \| `rsa` |
| bits | int | ed25519 为 256；ecdsa 为曲线位数（256/384/521）；rsa 为模数位数 |
| format | str | 导入来源格式：`openssh` \| `pem` \| `pkcs8` \| `pkcs12` |
| public | str | OpenSSH 单行公钥；加密 PEM 在首次使用前可为空 |
| fingerprint | str | `SHA256:...` |
| comment | str | 注释 |
| confirm | bool | 签名前确认（Linux 无生物识别 API，实现为每次使用前弹出"使用前确认"对话框） |
| created | int | ms |
| **secret**: private | | 私钥（OpenSSH/PEM 文本） |
| **secret**: passphrase | | 私钥口令 |

编辑key时用`hb_vault_update_key_metadata`在事务内读取当前存活key，仅修改name/confirm（confirm=-1保留现状）；保留其它元数据和secret。拒绝不存在/已删除目标，不将旧编辑快照回写为复活记录；失败回滚且不通知，实际变更成功后通知一次，无变化不发通知。

## cred（密码凭据）

元数据包含`name`与`created`，实际密码仅放在加密secret的`password`字段。新建须调用`hb_vault_create_credential`将对象和密码在同一事务提交；密码非空，已有ID（含tombstone）返回EXISTS且不覆盖。任一步失败回滚对象、secret及设备计数器，不发变更；成功后只发一次cred变更。调用者对象保持不变，界面失败原位保留草稿，成功或取消清临时密码。

编辑使用`hb_vault_update_credential`在事务内更新当前存活对象的名称及可选新密码（NULL 保留原密码），失败不丢失旧值，不复活已删除对象。`cred`随`keys`范围加密同步并纳入 HBBK v1 备份；`host.cred_id`引用在跨设备和恢复后保留。删除调用`hb_vault_delete_credential_cascade`：同一事务清除引用并将主机认证改为`ask`；撤销仅恢复仍存活、未另选凭据且仍为`ask`的主机。旧客户端无法使用 cred 引用时应询问密码，不应回退到旧 host.password。

## snippet（代码片段）

| 字段 | 类型 | 说明 |
|---|---|---|
| title | str | 标题 |
| body | str | 正文（多行，可含 `{{var}}` / `{{var=default}}` 变量占位） |
| scope | str | `global` \| `host:<id>` \| `group:<name>` |
| run | bool | false | 发送后追加回车执行 |

## forward（端口转发）

| 字段 | 类型 | 说明 |
|---|---|---|
| kind | str | `local` \| `remote` \| `dynamic` |
| bind_addr | str | |
| bind_port | int | |
| dest_addr | str | |
| dest_port | int | |
| via | str | 经 host id |
| autostart | bool | 对应 SSH/SFTP 会话连上 via 主机时自动启动（FR-06） |
| enabled | bool | 用户的开/关意图：开关打开= true。应用启动时恢复启动所有 enabled 规则；非重试失败自动置 false（开关熄灭）。**设备本地字段**：FR-11 同步实现后须从同步中排除，不跨设备复制 |
| order | int | 列表排序（约定取创建时刻秒级时间戳） |

## known（known hosts）

| 字段 | 类型 | 说明 |
|---|---|---|
| host | str | |
| port | int | |
| keytype | str | |
| key | str | base64 公钥 |
| fingerprint | str | |
| added | int | ms |
| line | str | 原始 known_hosts 行（hashed 条目） |

## watch_rule（完成信号规则）

| 字段 | 类型 | 说明 |
|---|---|---|
| name | str | |
| pattern | str | POSIX ERE |
| scope | str | `global` \| `host:<id>` |
| enabled | bool | |
| kind | str | `ok` \| `fail` |

## settings（单例，id="settings"）

| 字段 | 类型 | 默认值 |
|---|---|---|
| theme | str | `harbor` |
| font_size | int | 13 |
| line_height | double | 1.5 |
| autocomplete | bool | false |
| tab_mode | str | `auto` | 标签栏模式：`always` / `auto` / `never`；活动标签保留文字，Vault/SFTP 在多标签时仅非活动项图标化；随 settings 同步 |
| font_family | str | `Monospace` |
| scrollback | int | 10000 |
| close_to_tray | bool | true |
| start_at_login | bool | false |
| keep_connected | bool | false | 休眠时保持连接（macOS 防止休眠断言） |
| notify_body | str | `full` | `full` 通知正文含命令/输出；`host` 仅显示主机名（OSC 9/777 与监控通知共用） |
| watch_default_ssh | bool | true |
| watch_default_local | bool | false | SSH/Local 会话的"启用完成监控"默认态（会话级开关，页内可改） |
| watch_min_duration_s | int | 5 | 任务最短时长（秒）：更短的任务不报（OSC133/规则/空闲共用） |
| watch_idle | bool | false | 新会话信号掩码里是否默认含"空闲启发式" |
| watch_idle_n | int | 10 | 空闲启发式：输出活动 ≥ N 秒 |
| watch_idle_m | int | 5 | 空闲启发式：随后静默 ≥ M 秒且停在输入态 |
| watch_rules | strv | | 全局自定义规则（格式同 host.watch_rules；与主机规则合并） |
| watch_focus_dnd | bool | true | 窗口活动且聚焦该 Tab 时不弹系统通知（只亮角标） |
| watch_dnd | str | `` | 全局免打扰时段 "HH:MM-HH:MM"，可跨零点；空 = 关 |
| watch_sound | bool | false | 命中时 gdk_display_beep 提示音 |
| osc52 | bool | false |
| cursor_blink | bool | true |
| history_enabled | bool | true | Shell History 采集总开关（OSC 133 / 回退启发式） |
| history_sync | bool | false | 历史随账号同步（同步上线后可选；目前 UI 仅展示、insensitive） |
| log_retention_days | int | 90 | 连接日志保留天数（UI 选项 30/90/180/365/永久；<=0 = 永久不清） |
| sftp_concurrency | int | 3 | SFTP 并发传输数（1-8；经 `hb_sftp_set_concurrency` 应用到每个 SFTP 会话） |
| ui_theme | str | `light` | `light`/`dark`/`system`；映射 `ADW_COLOR_SCHEME_FORCE_*`/`DEFAULT`，settings 变更实时生效（含同步推送） |
| shortcuts | strv | | 快捷键覆盖项，每条 `id@idx=accel`（如 `palette@0=<Control><Alt>p`）；`accel` 为 GTK accelerator 名，`""` = 禁用该绑定；idx 是 `hb-shortcuts.c` 静态表行号。`tab-n`（Alt/Ctrl+1…9）家族固定不可改、不落盘。dispatcher 每次按键现算 defaults+overrides，改后即时生效 |
| shortcuts_macos | strv | | macOS 快捷键覆盖项（同步，Mac 间共享），每条 `id=keyequivalent`（修饰位编码见 `ShortcutKit`），`""` = 禁用；与 Linux `shortcuts` 互不影响 |
| cursor_style | int | 0 | macOS 光标样式 0块/1下划线/2竖线（同步；Linux 仅有 cursor_blink） |
| option_meta | bool | false | macOS：Option 键作为 Meta（设备本地，键盘相关） |
| language | str | `system` | 界面语言（设备本地）：`system`（兼容 `""`）= 跟随系统，`zh_CN`（兼容 `zh`）= 简体中文，`en` = English；默认跟随系统，重启后生效 |

`font_family`/`font_size`/`line_height`/`close_to_tray`/`start_at_login`/
`keep_connected`/`language`/`option_meta` 为设备本地字段（`is_device_local`，
不同步）；macOS 终端外观沿用共享键 `theme`/`scrollback`，与 Linux 跨平台同步。
macOS 早期版本写入的 `term_*` 键在 vault 打开时一次性迁移到上表新键。

## logs / history（本地表；history/logs 默认关闭，可选 E2EE 同步）

本地表保存明文行；开启同步范围 `history`/`logs` 后以 E2EE 对象（§4.5）上传，
关闭时仅本机删除。默认不开启、不上传。

`logs(id, ts, user, host, host_id, proto, result, reason, duration_s, saved)`
result: `connecting|ok|auth_failed|unreachable|hostkey_changed|hostkey_rejected|timeout|error|cancelled|skipped|interrupted`；
结果和时长独立：`connecting/-1` 表示连接尚未成功，收到真实 CONNECTED 后更新为
`ok/-1`（成功且会话进行中）；正常关闭为 `ok/>=0`，取消/失败保留对应最终结果。
macOS 的 SSH/SFTP/RDP/VNC 共用每次连接尝试的日志生命周期，时长按单调时钟从尝试开始计；
ERROR 后的 EXIT/销毁/重试不能覆写已收尾结果。旧版桌面 `closed` 行保留原值，UI 映射为成功。
主机抽屉按稳定 `host_id` 取最近本地连接结果（排除 `SFTP/Transfer`），不按可能重名/改名的 host 标签匹配。

macOS 的每次文件传输尝试额外写 `proto=SFTP/Transfer` 的最终结果行，区别于
承载连接日志：`ok`/`error`/`cancelled`/`skipped`，`duration_s >= 0`。
`host` 包含文件名与源/目标标签，`host_id` 绑定远端目标（下载则为远端源），
`reason` 保留发起时的源/目标路径及失败原因。冲突确认前取消和重复请求不创建任务日志；
重试作为新的尝试记录。全 Vault 擦除后的迟到回调不再写入结果日志。

`history(id, ts, host_id, cmd)`：shell 历史，host_id NULL = 本地会话；按 host
判重（连续重复不入库）；空白命令与密码/敏感输入不落库（见
`hb_session_set_history` 的过滤规则：无回显、password/密码/口令/pin/token/OTP
类提示、alt-screen、前导空格 ignorespace 均丢弃）。
启动与 settings.log_retention_days 变更时 `hb_vault_log_purge` 清理过期日志；
`hb_vault_log_clear` 全量清空。

## Hosts JSON bundle（导入/导出）

`hb_hosts_export_json` 输出的格式（`hb_hosts_import_json` 同时接受该 bundle
和 `hb_vault_export_json("host")` 的裸主机数组）：

```json
{
  "format": "harbor-hosts",
  "version": 1,
  "exported_at": 1730000000000,
  "groups": [ { "id": "...", "name": "prod", "order": 1 } ],
  "hosts":  [ { "id": "...", "name": "...", "address": "...", ...host data 字段 } ]
}
```

- 只含非 tombstone 对象；`proto=local` 的主机不导出；无 secret、无 `_fv`。
- 导入：主机按 (name, address, port, user, proto) 判重，命中 → skipped，
  否则换新 id 创建；`jump[]`/`via` 经旧→新 id 映射重指，无法解析的引用
  丢弃并产生警告；`key_id`/`startup_snippet` 仅当目标对象存在时保留。
- 组对象按 name 去重创建。导入结果见 `hb_import_result`（hostio.h）。


### 终端系统字体标识

macOS 的 `font_family=system` 表示系统默认等宽字体，通过系统字体 API 在本机解析；设置选项名称可翻译，但持久化值保持 `system`。已有 `SF Mono`、`Menlo` 等明确字体名及 `Monospace` / `ui-monospace` 兼容读取保持原含义，不因打开设置而写回或迁移。该字段继续遵循同步协议中的 device-local 设置规则。宽字形大小适配只影响绘制，不修改 VT 字符、宽度或选区。


终端字体修正：`system` 当前通过 `NSFont.userFixedPitchFont(ofSize:)` 解析；未设置、`Monospace` 与 `ui-monospace` 同样使用该系统默认。明确命名的字体保持选择，SF Mono 继续解析为系统等宽UI字体。字形按原生字号绘制，宽字符的两格仅表示VT占位，不再要求字形填满。

Mac SSH 用户证书存储为 key.certificate（规范化 OpenSSH 公钥行），随 keys 范围 E2EE 同步；不复制私钥，连接时以对应 key.private 进行签名。主机 auth=cert 使用该证书；identity_file/certificate_file 仅本机保留。

## team_access (V1.1)

A personal, account-bound access record, transported by the `keys` sync scope.
Data fields: `server`, `account`, `team`, `owner`, `status`, `name`. Secret field
`state` contains the pinned owner identity, signed encrypted wire snapshot,
confirmed cache, and observed epoch/revision/digest. Status is pending, waiting,
active, revoked or stale. This record contains no personal VK or login token.
Use `hb_team_store` for atomic metadata/secret persistence and `hb_team_load`
for account binding and device-local rollback checks. See
[Team Vault v1](../api/team-vault.md) for byte-level contracts.

Read-only virtual key/cred IDs are `team:<access UUID>:<item UUID>`. Existing
host `key_id`/`cred_id` fields may reference these IDs. They are projected from
active access records, never independently stored, synced or backed up. Display
names include the team name; `team_id` and `team_name` identify their source.
Existing secret resolvers handle these references, while local mutations are
rejected. Known revocation, sign out and stale snapshots stop projection.
Device-local `team.guard.*` metadata stores the pinned owner key and highest
accepted epoch/revision/digest; it is excluded from sync/backup and cleared by a
full local wipe.

## macOS device-local collaboration

`SessionLayout.Tab.collaboration` is an optional boolean in schema 1. It refers
to the local workflow with the same stable Tab UUID, without embedding output,
messages or credentials in `session-state.json`. A restored workflow initially
shows the design editor; its hidden PTYs remain gated until explicitly viewing
terminals. A picker-only design tab is ready for editing/reopen, which does not
mean any planned member is a ready Agent.

`collaboration/<Tab UUID>/board-state.json` stores the current
`CollaborationGraph`, engine rounds/tickets/history, availability/cooldown and
typed messages/receipts. It is outside Vault sync/backup, private to this device,
bounded, atomically replaced and protected by a lifetime owner lock. Detail `.md`
files are immutable and hash/length checked. Alternate scene editor histories
are retained in memory for the open tab; current selected graph/prompt edits are
durable. Schema and protocol boundaries are in `docs/api/collaboration.md`.

A member binding contains source Tab UUID, pane UUID and optional SSH host ID.
Names are display values rather than identity: a single-terminal member follows
the source Tab's full custom/generated title; a Workspace pane follows its pane
title. Adoption reuses its original process and does not infer CLI readiness from
SSH connectivity. Launch metadata carries only Vault secret references; ephemeral
member/process capabilities are never written to the graph or message journal.

`SessionLayout.Pane.agent` optionally stores `{channel,memberID}` UUIDs for a
Local Agent terminal. The associated launch configuration stays in the private
board, with Vault credential references only. Restoring validates the original
Tab/pane binding and requires the explicit Start member button; automatic Local
activation and wake reconnect cannot start that Agent. Ordinary Local panes
without this optional field preserve their existing behavior.

`agent-library/agent-library.json` schema 1 holds device-local named connection
profiles. A member's `launch.profileID` references a stable profile UUID; the
profile owns tool/environment metadata, model display-name/ID candidates and
optional cooldown estimate. Stored environments contain only Vault references
for secrets. A missing or wrong-tool profile fails launch, and deletions do not
cascade into inherited credentials. The library is bounded to 2 MiB with private
atomic writes and serialized read-modify-write transactions; it is not part of
Vault sync/export. See `docs/api/collaboration.md` for lifecycle guarantees.

The optional `AgentLibrary.prompts` array adds personal role templates while
keeping profile-only files compatible. Assignments optionally copy template
UUID/name and a version with their own role text; deleting/updating the library
does not rewrite those copies. Per-ticket instruction and round dispatch records
retain the version/text actually claimed. Native template switching caches
independent drafts per work/member/template for the open editor.
