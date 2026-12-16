# Mac 多 Agent 协作

默认 L1。绑定本地或 SSH 终端后，每 0.75 秒观察当前 VT 页面，分析末尾最多 8192 个字符中的最近 12 个非空行。只在内存中保留状态。成员详情的复制操作仅写入任务文本到剪贴板，用户自行粘贴提交。

## L2 自动派发

AGY 仅适配明确绑定的 SSH 终端和已加载模型的英文 accept-edits 页面。检查上下分隔线、快捷键提示、空输入或灰色占位，逐行核对回显后回车。生成中不登记回执，等待独立编号结果紧邻恢复的空输入框。Harbor 不切换代理权限模式。

CodeBuddy 2.191.3 使用本地直接启动预设或明确指定的 SSH 工具。仅识别带上下分隔线、反色光标、英文 agents 状态栏的空输入框。分段粘贴后按行核对，折叠或出现草稿时停止。回执需匹配实心圆结果行和恢复的空提示符，可间隔一行 Worked for 耗时。

MiMoCode 中文 Build 首页使用与 OpenCode 相同的分段粘贴规则。检查中文空提示和输入框边界，忽略边框外动画，回执仅允许在已知列位置出现滚动条。遇到服务协议、登录或信任提示时不自动提交。

Kiro SSH 适配要求 Default 状态栏、英文空提示、反色光标和分隔线。逐行核对续行缩进，回执要求带圆点的结果行、Credits 耗时行及恢复的空编辑器。产品不会替用户信任目录。

本地 Qoder、Qoder CN 和 CodeBuddy 通过 Harbor 对应预设直接启动时，若前台进程组首进程为 Node 且仍是该 PTY 的会话首进程，Harbor 使用内存中的启动预设标识工具。其他已识别 CLI 或 Shell 同组时拒绝该推断。保留实际进程名、PID 和启动时间，不读取进程参数。手动在 Shell 内启动的通用 Node 程序、SSH 终端和自定义命令不使用这一规则。此判定不能证明二进制来源或输入框可用。

按成员启用，逐任务预览并确认。每位成员最多有一项待投递工作。仅本次工作区内有效，按成员、工作和轮次防重复。上游未通过时排队，切回人工或暂停监控取消。重新打开不重发。

本地检查唯一前台 CLI 身份。SSH 检查已绑定会话和已验证端点，用户须确认远端前台程序，Harbor 无法从 SSH 页面证明其进程身份。目标需启用括号粘贴，光标位于空白的 `❯ ` 或 `› ` 后。可见权限提示、限流、工作中或上下文已满会阻止写入。

任务最多 4084 UTF-8 字节，允许换行，拒绝其他控制字符。通过 PTY 输入队列写入带括号的粘贴。五秒内仅在核对完整回显和输入计数后追加一次回车。换行重排、摘要折叠或其他不匹配会停止提交，已粘贴内容保留。提交只代表回车入队，不生成完成回执。

成员详情可单独暂停屏幕监控。暂停标志保存在本机 Board，暂停期间仅检查绑定与连接，跳过该成员的页面读取。断线优先显示。恢复后重新采样，暂停和恢复均不控制 CLI 运行或提交任务。

每次打开派发确认框时设定一小时的授权期限。排队、回显确认、回执观察、备用成员接替和一次返工共用该期限，系统睡眠期间继续计时。五秒回显窗口不能延长授权。到期后不再追加输入，已粘贴的文本由用户核对。

本地 Claude Code 使用原始终端模式时自行绘制输入。仅在前台进程身份、进程组、终端模式和编辑区分隔线均匹配时识别这种输入框。连接认证、密码提示和规范模式隐藏输入仍禁止派发。若出现行数匹配的折叠标记及 `paste again to expand` 提示，允许在原五秒窗口内再次粘贴一次以展开，核对每行后才发送回车。无法完整核对时停止。Claude 的结果行可带 `⏺` 标记，输入框前可有一行耗时说明。

SSH 成员选择 Claude Code 时，Harbor 要求输入区上下分隔线与空提示符匹配，折叠行数、光标和展开提示均符合时才尝试展开一次。随后仍须逐行核对完整正文。SSH 不提供本机的前台进程身份检查，用户需确认已绑定的远端程序。其他 SSH 工具不启用此展开动作。

Codex CLI 0.163.0 的本地和 SSH 自动投递要求光标在 `› ` 后，且 `Ask Codex to do anything` 的每个字符均为暗色占位。普通同文草稿、其他占位文案或不完整的多行回显均不能触发提交。逐行比对时仅扣除首行提示符和续行两格缩进。本地原始终端允许 Node 启动器作为前台组首进程，仍要求唯一 Codex 身份连续。SSH 需明确选择 Codex。

OpenCode 1.19.3 支持初始 Build 页面。检查输入边框、光标和英文占位，按不超过两行的非空片段组合成一次括号粘贴队列。无法拆分时停止，避免空白片段触发系统剪贴板读取。仅在每行正文和边框完整匹配时回车。回执须紧邻 Build 耗时行和空编辑框。

### 可选屏幕回执

普通参与成员可勾选「按屏幕回执推进工作」。Harbor 在任务末尾附加回复要求和随机编号，确认窗口展示完整正文。关闭时任务原文不变。无需 Hook、CLI 配置、远端助手或额外通信通道。

回车入队后最多观察一小时。要求原会话、原工作轮次、输入计数及本地前台进程仍匹配。回执格式为独立一行 `HB-<UUID> pass`、`HB-<UUID> fail` 或 `HB-<UUID> blocked`，下一非空行须为原提示符。重复编号、无效结果和人工输入会停止登记。编号只关联本次投递，不能认证程序或证明任务质量。终端内其他输出也可能仿造回执，仅对可信终端开启。

Codex 要求结果行带 `• ` 前缀，紧接已验证的空输入框。中间仅允许空行和一行形如 `Worked for <1s • 23:47` 的耗时提示。出现冲突结果时停止登记。

Board 记录成员、编号和结果，不复制终端正文。执行和审计工作等待全部普通参与成员的结果，检查与讨论按引擎策略判定。失败按已配置目标退回，阻塞交给人工。回执不会批准 CLI 的权限申请。

### 单次返工与限流接替

两项均需启用屏幕回执并在派发确认框单独授权。检查退回重投只在原成员交付 pass 后等待，要求下一轮有退回结果编号、任务配置不变、原会话仍有效且输入计数未变。重投使用原任务和新回执编号，不转发检查终端正文。再次退回需重新授权。

单人任务可指定一个已开启自动派发、已绑定且没有待发任务的成员。原任务提交后，空提示符正上一行须为 `429 Too Many Requests`、`HTTP 429` 或 `Error: 429`。不匹配时不自动切换。屏幕内容可能误报，只应向可信任且有权接收任务的成员授权。目标终端须保持原身份、空提示符及输入计数。接替只发送预览过的任务并更新编号，回车入队后再更新分工。分工写入失败时须核对目标终端。接替不再串联下一次换人。文件交接仍经用户单独确认。

## 限流后的人工转交

未绑定成员可选择「新建 SSH 终端」，从已保存的 SSH 主机中选择目标。新终端使用标准 SSH，沿用正常认证流程，跳过主机启动片段。用户自行进入工作目录并启动 CLI。原终端继续保留。

识别到限流时，成员详情按工作显示「转交任务」。用户选择已连接、未参与该工作的其他成员，默认仅交接任务，可选择共享目录或独立目录。确认后仅变更所选工作的成员 ID，保留岗位、参与方式、提示词和模板信息，并同步该工作负责人。普通「交接工作区」不修改工作分配。

提交前核验工作、协作目标和两端的绑定与会话。取消或校验失败不转交。独立目录先应用文件，再提交任务归属，两者不具备跨主机原子性。文件已写入但任务更新失败时，可在工作区交接中回滚文件。任务文本由用户自行粘贴和提交，不迁移 CLI 内部对话。

## 工作区交接

源和目标均为已绑定的活动终端。仅任务交接或共享目录直接切换到目标终端，可选复制源成员的任务。共享路径由用户确认，Harbor 不挂载 NFS，不修改当前目录。独立目录要求两端已有目录，使用绝对路径。SSH 使用已保存主机另开 SFTP 连接并核对当前终端的主机身份。

独立目录扫描前暂停两端写入，确认允许源码在本机留存。默认跳过常见密钥、环境文件、版本控制目录和构建缓存，无法自动识别所有敏感内容。两端根目录的 `.harborignore` 取并集，每行一个文件名或相对路径通配符，井号开头为注释。符号链接中止扫描，可显式排除。

Mac 在数据目录的 `workspace-snapshots` 下按 SHA-256 去重，文件内容和基线、回滚清单采用 AES-256-GCM 加密，认证数据包含缓存文件名。文件名中的摘要和文件大小可见。密钥保存在本机钥匙串，按缓存目录的规范路径区分。首次打开时迁移旧版数据。已有加密库缺少密钥时停止，不能仅靠复制缓存目录跨机恢复。

同一快照库一次只允许一项交接。下次打开时验证所有清单，回收没有基线或回滚引用的副本和遗留的本地暂存文件。上传和超过 256 KiB 的下载会在私有目录短暂落盘明文，正常结束后删除。异常退出可能留下暂存数据。没有固定容量上限。

初次同名异内容默认保留目标。后续以相同方向、目录和排除规则下的共同版本为基线。「查看差异」展示目标和拟应用内容的行号及增删行。无冲突的插入、删除和修改自动合并，保留各行原始字节和换行符。

冲突文件默认不选，勾选文件表示整份采用来源，含删除。存在共同文本基线且权限无冲突时，可启用「逐段合并」。此时保留双方独立改动，重叠段默认保留目标，逐段勾选「此段使用来源」可替换该段。切换文件保留选择，关闭逐段合并则重置该文件的段选择。应用前不修改工作目录。

逐行比较限每份文件不超过 1 MiB、最多 20,000 个换行符的无 NUL UTF-8 文本。去除共同前后缀后，两侧非空差异区合计超过 4,000 行时跳过行级比较。二进制文件及超限差异显示摘要，需按文件选择。

应用前重新校验，逐文件写入，失败可能留下部分修改。未完成的交接与上一次已完成交接分别记录，两者引用的内容均保留在加密缓存中。相同方向、路径和排除规则下重试时，仍与上次写入结果相符的路径沿用首次写入前的版本。重试成功后，回滚覆盖中断前和重试时的改动，不撤销期间的无关修改。

原交接入口按原成员方向和路径回滚，兼容旧清单。新写入的回滚记录在加密清单中保存目标身份与目录的组合摘要、原路径和规范路径、合并排除规则、目标独立规则、来源显示名与目录、时间。接收成员可从「恢复工作区」选择当前主机匹配的记录，仅连接目标端。预览和应用均复核目标身份、目录、目标规则和清单，扫描沿用交接时的合并规则。每份清单优先恢复未完成交接，相关路径已被改为其他内容时拒绝恢复。文件回滚不改变任务归属。

仅变化文件写入目标。工作区上传中断后，使用原主机、路径和内容重新预览并应用，可复用通过逐字节校验的远端前缀。前缀不匹配时保留断点和目标，停止该文件写入。超过 256 KiB 的 SFTP 下载失败并留下非空临时文件时，按主机、路径和大小加密保存断点。下次读取时解密并校验，前缀不匹配则从头读取。打开库时清理超过七天的下载断点。前缀校验会重新从网络读取相应内容。进程异常退出时未完成加密的临时文件下次打开库时清除。

### 可选分块传输

默认关闭。勾选后经独立 SSH exec 通道临时执行 Python 3，路径及补丁通过标准输入传递。不安装常驻组件，不向 CLI 输入命令。适用于已有同尺寸基线、超过 256 KiB 且不超过 24 MiB 的普通文件。

- 下载按 32 KiB 块比对 SHA-256，返回变化块和完整摘要。变化超过一半或多于 96 块时改用 SFTP。重建后验证完整摘要，非法块序号、重复块、长度错误或校验失败会终止交接。
- 上传仅对首尾变化之间跨度不超过 32 KiB 的修改发送连续补丁。远端校验基线和结果后创建临时文件，Mac 复核文件和目标状态后执行替换。
- 缺少运行环境或不满足分块条件时使用 SFTP。远程 Board 快照索引和运行进程迁移未实现。

以下涉及自动化的内容均为已下线的历史方案，不作为当前接口或验收要求。

# Collaboration design and runtime contract

## One-time manual assignment

The native owner may preview a single eligible assignment for a connected
member with a current hello and unknown input state. Confirmation rechecks
the channel credential, member, round, instructions, dependencies, concurrency
and cooldown. Any availability change for the selected member invalidates
the open preview, even if the member returns to the same state. Other
members' availability changes do not invalidate it by themselves.
The optional ticket field `ownerConfirmed: true` records this
decision. No RPC can grant it. The member remains unverified if it was
unverified before. The UI copies a `task WORK_UUID` command for the user to
run. This ticket never triggers an automatic PTY notice. Pausing, revoking,
ending the process or entering cooldown releases the assignment.

## Manual inbox access

After `hello`, the member inspector can copy a `pending` command for an active,
unpaused local or SSH member with outstanding receipts. The command names the
current helper or exact remote socket. Copying does not write to the PTY,
claim work or change input readiness. Reading messages still requires a
separate `ack` for each receipt. Reconnect requires a fresh `hello`.

## Native design model (macOS)

`CollaborationGraph` schema 1 is device-local design metadata, shared by the
canvas and scheduler. Stable UUIDs identify a workspace, work, member and edge;
display names are editable and may repeat. A member binding references the
original Tab, terminal pane and optional SSH host. A pane may occur only once in
a workspace's member pool; assignment to several works reuses that identity.
Unbound preset members are plans and never imply a live Agent or a ready channel.

Execution, discussion, review and audit use the same work model. Each work owns
its goal, deliverable, acceptance text, assignments and editable versioned role
prompts, concurrency, discussion-round/retry limits, voting policy, optional
leader and rework target. Review assignments separate participants from on-demand
members; an identity cannot occupy both duties in one work. Removing an assigned
leader clears the designation. Names and positions do not alter prompts or order.

Pass edges are a validated DAG. Rework may target any existing work, including
itself. Downstream invalidation follows current pass edges exclusively. Deleting
a work removes incident edges and rework references without closing its members'
terminal sessions. Moving a connected work onto a pass edge reconnects its old
neighbors and inserts it on the selected edge in one atomic transaction. Cycle
or schema failures leave the preceding graph unchanged.

`CollaborationEditor` retains up to 100 design undo snapshots. It includes
positions, membership, duties and dependencies. Undo never replays terminal
input, retracts board messages or rewinds a live execution. Each scenario must
retain its own editor; arrangement uses current dependencies rather than preset
stage numbers. Limits: 64 works, 256 members and 1024 pass edges per workspace.

`AgentLaunchConfiguration` contains argument vectors and environment metadata,
never an interpolated shell command. Merge order is inherited environment,
connection profile, then member overrides. Disabled entries have no effect;
explicit removal deletes an inherited/profile key. Credential keys such as
`ANTHROPIC_AUTH_TOKEN` require Vault references and cannot carry plaintext values
in design metadata. Secrets resolve only for explicit launch or API metadata tests and must not enter prompts,
board records or ordinary logs. Explicit model selection conflicts with an
effective model environment variable instead of silently overriding it.
Environment merging selects final sources/removals and checks model conflicts
before any credential lookup. Overridden or removed Vault references are never
read, so an obsolete profile credential cannot block a member that does not use it.

Core `hb_pty_opts.argv` launches an absolute executable directly with a
NULL-terminated argument vector (at most 256 entries), bypassing login-shell
parsing. It cannot be combined with `command`. `environment`, when non-NULL,
provides the complete final environment; only explicit `env_extra` overrides
apply afterward. An empty vector clears all variables, including terminal
metadata. The native launch plan inserts Harbor's terminal defaults before
profile/member merging, so explicit overrides and removals survive execution.
Nil `environment` preserves the existing inherited/defaults/extra behavior for
login shells. Arrays are borrowed until spawn returns.
Direct launches exit 126 if the requested directory cannot be entered and 127
if exec fails; they never fall back to a different directory or a shell. They
are not classified as idle login shells by the session input observer. Existing
zero-initialized shell callers retain their login-shell/environment behavior.

## Deterministic execution rules

`CollaborationEngine` consumes the same graph and verified availability supplied
by the host. Tickets bind a work, round, member and exact process identity.
Revoked, replaced and previous-round tickets cannot submit completion. One
member holds at most one work ticket at a time; concurrency is a maximum, and
on-demand review members never replace designated primary reviewers. Primary and
on-demand capacity are counted separately: active primary tickets cannot consume
invitation slots, and assistance cannot consume the primary concurrency limit.
Global one-ticket-per-member exclusivity applies across both duties.

For execution and audit, each issued assignment requires a result. Losing an
active ticket leaves that delivery outstanding. Its place changes hands only
when a replacement receives a new ticket. Unused concurrency does not create
additional required results. The dispatch history retains both tickets.
When a different executor takes over, the previous executor's blocked result
leaves the current result set. Its original board message remains available.
Explicitly releasing a live ticket does not count as an Agent failure. Submitted
results and dispatch history remain, while the work returns to waiting once no
live ticket remains; the same round may issue a replacement ticket.

Review collects every primary result, in batches if necessary. All pass accepts;
all fail returns to the referenced/configured responsible work without asking a
judge to override it. Mixed results collect every designated on-demand opinion
before applying unanimity/majority/human policy. A tie or unresolved unanimity
requires a human. Assistance with a blocked check still requires the primary
reviewer to submit again; assistance cannot manufacture a passing check. Any new
primary result invalidates collected assistance votes and in-flight on-demand
tickets from the prior evidence context. Late verdicts are rejected; automatic
policy may invite fresh adjudication, while a manual invitation must be renewed.
Board messages and dispatch history retain the original evidence. Evidence
is required for negative/blocked results and blocker flags. Missing participants,
targets or judges are explicit gates, never implied approval. Manual intervention
is available independently of automatic disagreement/blocked triggers.

Discussion owns its finite discussion-round count independently of message
correlation rounds. Majority retains dissent; unanimity cannot be overridden by
the leader. Exhausting discussion rounds or a blocker requires a human. A human
decision requires a nonempty recorded reason. Automated evaluation never clears
a human gate.

Returns for repair increment actual executors' consecutive-failure counts and
invalidate only the target and its current pass descendants. At the per-work
retry limit, execution selects another eligible member. All exhausted means a
human gate; cooling/paused/offline candidates with attempts remaining cause a
wait instead. A designated discussion/check participant who exhausts retries
requires explicit replacement rather than silently omitting their result.
Only acceptance of the subsequent repair resets its executor's streak; merely
submitting another unverified delivery does not. History preserves prior rounds.
Moving/renaming cards does not revoke tickets, while strategy/input/dependency
or bound-terminal changes invalidate the affected work and descendants.
Role/prompt/template-version and member launch edits apply to the next dispatch.
Each new ticket freezes the workspace goal, work fields and its member's role
draft/version, excluding other members' drafts and all launch credentials.
`task` returns this snapshot while that ticket is active; without a ticket it
returns the current preview. Current and historical rounds retain their dispatch
records even after completion or release. Optional instruction/history fields
keep existing schema-1 snapshots decodable; restart still revokes live claims.

Automatic scheduling is level-triggered. While automatic mode is enabled, the
native owner re-evaluates claims after each runtime observation, so the last
upstream pass, ticket release or cooldown expiry can dispatch without waiting
for another idle notice. Manual mode still requires explicit confirmation, and
remote members never receive automatic claims.

For an active ticket, `deliveryTargets` lists direct successors in graph order.
`repairTarget` identifies the configured return destination when present.
Each target carries only `workID` and participant `memberIDs` in assignment
order, excluding the caller and on-demand judges. These optional fields
reflect the current graph. Refresh before posting and explicitly address
the intended UUIDs. No recipients are added automatically. A preview omits
both fields.

With an active ticket, `task` also returns `upstreamMessageIDs` for current
results and verdicts of passed direct dependencies and `repairMessageIDs`
for failed checks or results targeting this repair round. Both arrays follow
board order and include only non-stale messages visible to the caller.
Preview responses and older implementations may omit the fields. Address
deliveries to the intended reviewers and failed checks to the repair team.
An empty list gives no information about private evidence. Fetch each
reference with `read` and acknowledge received messages after reading.

For active tickets, optional `inputSummaries` includes visible referenced
messages in board order. Each entry carries `id`, `kind`, `summary` and
`hasDetail`. The response includes up to 32 entries and 64 KiB of UTF-8
summary text. Entries exceeding the remaining text budget are skipped.
The two ID arrays remain authoritative. Reading a task does not acknowledge
any messages. Treat summaries as member-supplied content.

`AgentCooldown` persists observation time, source, estimated/explicit basis,
availability time, backoff and recent event IDs. Duplicate/older observations
do not postpone availability. Explicit simultaneous reset windows use the latest;
relative Retry-After uses observation time. Without them, use configured duration
or 60-second exponential backoff capped at one hour. A newer successful request
resets backoff. Expiry is calculated against wall time after sleep/restart and
does not clear independent paused/offline/exited/permission states. Cooldown
never increments repair-failure counts or takes work back from a replacement.

## Durable board model (macOS)

`CollaborationBoard` serializes message/receipt, availability and engine changes
under one owner. `board-state.json` is bounded to 16 MiB and 5000 messages, written
using a 0600 exclusive temporary file, fsync and atomic rename in a private 0700
directory. Symlinks, non-regular files and state readable by other users are
rejected. New detail files are private immutable UTF-8 `.md` files (256 KiB max),
addressed by message UUID and checked by SHA256/length on every read. A failed
state write leaves the in-memory engine unchanged and removes any newly staged
detail. No hint may be delivered before the transaction returns successfully.
The owner holds a nonblocking exclusive `flock` on the private `.board-owner`
file for its lifetime. A second live controller/process cannot open the same
board for writing. `close()` revokes credentials and releases ownership; delayed
mutations on that closed owner fail. Read-only snapshot inspection remains safe.

Credentials are ephemeral random 256-bit capabilities bound by the native owner
to a member and observed process. They are absent from the graph/journal and are
revoked on restart or rebinding. Server code derives sender identity from the
credential, ignoring any caller-supplied sender field. A channel member must also
be assigned to the work to post. Recipients must belong to the channel; reads and
message evidence are restricted to the original sender/recipients. Unbound preset
members cannot receive credentials. `hello` confirms the communication contract;
it cannot assert a connected, verified Agent or manufacture input-idle state.

Typed posts use `propose/question/reply/agree/reject/deliver/check/verdict/blocked`,
a 200-character summary, work/round IDs, optional detail, original-message reply
ID, and typed evidence. Code evidence requires `path:line`, document evidence
`path#section` or `path§section`, and message evidence an accessible UUID. Negative,
blocked and blocker results require evidence. Non-result kinds cannot carry an
outcome. Completion additionally needs the exact current process ticket and a
kind appropriate to that work; posting arbitrary prose never completes work.

Messages carry a caller-generated UUID and canonical request hash: retrying the
same post returns its original record, while reusing an ID for different content
or another sender is rejected. Old-round posts remain marked `stale` in history
and never enter current-round evaluation. Local and SSH clients can receive
`ok: true` and `message.stale: true` together. This confirms storage only.
Refresh `task` and check the active ticket before acting. Replaying the old
UUID returns the original receipt. A new result requires a fresh UUID.
Terminal notifications only select messages from the active round of an
existing work item. This excludes late posts and messages queued before
rework. Explicit `pending`, `list`, `read` and `ack` retain their usual
visibility and receipt rules for earlier rounds.
Receipt progression is queued →
delivered → acknowledged; delayed delivery callbacks cannot regress an ack.
Expiry/restart preserves cooldown and messages while revoking process readiness
and outstanding process claims. Configuration observations cannot silently clear
a cooldown or claim the communication contract has been acknowledged.

## Local CLI and socket protocol v1

`Harbor board ...` (or a prepared `harbor` executable link) exits before
NSApplication, the Vault, performance hooks or askpass initialization. Connection
is specified by `--socket PATH --credential FILE` or `HARBOR_BOARD_SOCKET` and
`HARBOR_BOARD_CREDENTIAL`. Credentials are JSON from `writeCredential`, owned by
the current UID with no group/other permissions; symlinks are refused. Tokens
are never CLI arguments or command output. `--detail-file` reads a bounded UTF-8
regular file without following symlinks. The CLI does not change shell profiles.

The Unix socket parent must be a private 0700 directory owned by the current UID;
the socket is 0600. The server verifies peer UID/PID, limits simultaneous clients
to eight, and uses nonblocking bounded reads/writes. A failed second bind does
not remove a live listener. Stop only removes the socket inode it created.
Each connection carries one request and one response, each framed as a 4-byte
unsigned big-endian byte length followed by UTF-8 JSON. Length is 1…2097152;
transfer timeout is five seconds. There is no TCP listener in this layer.

Requests contain `version: 1`, `operation`, `credential` (channel/memberID/
processIdentity/token), and operation fields. UUIDs are JSON strings. Responses
contain boolean `ok`, `version: 1`, and an appropriate payload or stable error
code (`unauthorized`, `stale_round`, `invalid_message`, `storage`,
`response_too_large`). Wire `createdAt` timestamps are Unix seconds. JSON
escapes control characters; terminal content is never replayed as a CLI response.

| Operation | CLI | Request/payload |
|---|---|---|
| hello | `harbor board hello` | Acknowledge contract v1; no input-idle assertion |
| status | `harbor board status` | Own assigned work summaries, rounds and exact current ticket |
| task | `harbor board task UUID` | `id`; work/goal, own role draft and ticket; excludes other role drafts |
| list | `harbor board list [--after UUID]` | Optional `after`; at most 10 visible messages per page |
| pending | `harbor board pending [--after UUID]` | Up to 10 queued or delivered messages addressed to this member. Start without a cursor on reconnect. A visible acknowledged message remains a valid cursor. Deduplicate by UUID and explicitly ack after reading. |
| read | `harbor board read UUID` | `id`; visible message plus verified UTF-8 detail; does not imply ack |
| ack | `harbor board ack UUID` | `id`; only an original recipient may acknowledge. Repeating a successful ack returns success without a new journal write or change notification. |
| post | See below | `post`; typed `BoardPost` with a stable message UUID |

`post` requires `--work UUID --round N --kind KIND --summary TEXT`. It supports
`--id UUID` (reuse for retries), `--ticket UUID`, `--to work|all|@all|UUIDS`,
`--reply-to UUID`, `--result pass|fail|blocked`, `--responsible-work UUID`,
`--blocker`, `--detail-file PATH`, and repeated `--evidence` values in the forms
`code:path:line`, `document:path#section`, or `message:UUID`. Unknown or repeated
non-evidence flags fail before sending. The server repeats schema/permission
validation, so callers cannot bypass it with a custom client. CLI exit status is
0 success, 1 server rejection, 2 invalid arguments/schema (including an unsafe or
missing private file), 3 transport/credential-decoding failure. A failed post
reports its request UUID for a safe retry. JSON replies
never echo capabilities. `--help` is available without a connection.

## Native owner controls and audit

`CollaborationBoard.workAction` is a native-owner API, deliberately absent from
member RPC/CLI verbs. It supports explicit human approval, return to a selected
work, and invitation of configured on-demand review members. The reason is
required, at most 4096 UTF-8 bytes, and rejects control characters other than
newlines/tabs. Passed work is not acted on again; work configuration and the
entire run snapshot must still match the dialog's captured context. A deleted
target, stale round/results/tickets or unavailable work is rejected.

Schema 1 optionally adds `ownerActions` (at most 2000 records); old files without
it still decode. Each receipt has a request UUID, action kind, work ID/name,
round, reason, creation time, optional rework target ID/name and before/after
phase/round. Receipt and engine transition commit in the same atomic snapshot;
a storage failure changes neither in-memory state nor the durable record. The
same request ID and intent return its existing receipt without re-execution;
reuse for a different work/round/kind/target/reason fails. Names are historical
snapshots and deleting a work does not delete its owner receipts. No raw PTY
output, resolved launch environment or member credential is added to the audit.
Human decisions do not invent Agent votes, messages or acknowledgments, and do
not terminate, restart or type into a terminal. The native history shows up to
50 recent receipts for the selected work, with the full journal retained locally.

Manual repair reasons remain local by default. The owner may opt in for one
target work and its new round. The sheet resets this choice when the target
or decision changes. The native API checks the selected work snapshot before
committing. Consent is part of the idempotent request and is recorded as
`sharedWithRepairTeam: true` on the receipt. The target run's optional
`sharedRepairID` points to this receipt until the next round.

Only an active target ticket, including a replacement ticket in that round,
can read `ownerRepairReason` through `task`. Previews and legacy records omit
the field. The reason may reach the configured model through task context.
The receipt itself stays local. No member message or delivery is synthesized.

`setPaused` changes only the selected member's manual pause gate and reconciles
reservations atomically. It compares the captured member with current metadata;
process observations preserve the pause instead of accidentally resuming it.
Pause survives restart while live-process/contract assertions are reset. Resume
and cooldown expiry cannot clear connection, permission, input verification or
contract gates, claim a task, or increment repair-failure counts. Native details
show these independent conditions and actual stored 429 evidence, distinguishing
reported resets from estimates; the UI never synthesizes a 429 to populate them.
For different event IDs with the same observation time, the latest explicit
reset wins over any estimate. These events advance backoff only once. A newer
observation starts a new window, and older events cannot change the deadline.

The native work/availability labels update from the current board without
rebuilding active editors. Owner actions have no design Undo entry. Safe input
adapters, actual CLI dispatch, live output-based 429 recognition and the full
runtime navigation/message surface remain separate implementation work.

## SSH member requests

Each attachment binds exactly one remote host, Tab, pane, member and process
identity. Its v1 JSON request carries `version`, `operation` and only the
corresponding `id`, `after`, `post` or `state` fields. The Mac supplies the
credential from memory. Client-supplied identity fields have no effect. The same 2 MiB
limit, recipient checks and reply schema apply as for local board requests.
Reconnecting invalidates the old attachment, including when the process ID
is unchanged. A late disconnect cannot revoke the replacement. Each attachment
requires its own successful `hello`. Until then all other valid operations
return `unauthorized` and leave pending receipts untouched. A successful
`hello` alone leaves CLI readiness unknown.

The optional POSIX bridge requires Python 3. The remote user installs
`remote/harbor_board.py` at `$HOME/.local/lib/harbor/harbor_board.py`.
`hb_ssh_board_open` accepts one attachment per connected ordinary SSH terminal
and returns an owned nonblocking socket. Closing the socket detaches the bridge.
The existing SSH worker runs `python3 -I "$HOME/.local/lib/harbor/harbor_board.py" --stdio`
on a dedicated SSH exec channel without a PTY. Each payload is prefixed with
its unsigned 32-bit big-endian byte count (1 through 2097152). The first
payload is a JSON object with `version: 1` and `socket`, an absolute path
under a fresh 0700 directory in the remote home. The Unix socket is 0600.
Subsequent frames alternate one remote request and one Mac reply. EOF ends
the bridge and cleans up the private directory on normal shutdown.

The remote member calls `python3 -I harbor_board.py --socket PATH OPERATION`.
`read`, `ack` and `task` take a positional UUID. `pending` and `list` accept
`--after UUID`. `post` reads the v1 BoardPost JSON object from stdin.
`claude-state` reads one Claude Code hook JSON object from stdin and forwards
only the minimal lifecycle fields described below. Only the reply is written
to stdout. Programs running under the same remote Unix account can access its
private socket, so the bridge requires a trusted account.

### Opt-in remote Claude Code task context

After SSH hello and manual assignment, select the SSH Claude member and
choose **Copy Claude Launch Command**. Run it in a POSIX shell on that host
to start a new Claude session. Harbor does not submit it to the existing PTY.
The equivalent command uses the socket and work UUID from the task command.

```sh
settings=$(python3 -I "$HOME/.local/lib/harbor/harbor_board.py" --socket "$socket" claude-settings "$work") &&
  claude --settings "$settings"
```

Only the exact prompt `Harbor task` triggers the UserPromptSubmit hook.
It fetches the current owner-confirmed ticket via the existing task RPC,
including repair context on later rounds. This sends the task to the configured
model provider. Other prompts do not query the board. Missing assignments,
socket loss, or task JSON above 64,000 UTF-8 bytes block the special prompt.
Malformed hook events, events larger than 2 MiB and invalid ticket replies
return an explicit block decision without including any task data.
The configuration is scoped to that socket and work. Reconnection requires
a new configuration. Existing sessions can keep using the manual task command.
This hook never reports PTY readiness or submits a prompt.

With an active ticket, `pendingInputIDs` lists visible upstream, repair and
review inputs with an outstanding receipt for this member. Acknowledging
an input removes its ID from this list on the next task read. Its evidence
remains available. Older boards can omit this field. The SSH draft provides
`delivery.ack` for individual receipts after processing. Fetching the task
or reading a message leaves receipts unchanged.

With an active ticket, task replies include the board UUID in `channel`
and other participants of the same work in `peerIDs`. Their role prompts
remain private. The SSH hook adds a `delivery` draft for confirmed execution
and audit tickets on boards providing these fields. Its `command` references
the interpreter, client and socket through launch-scoped environment variables.
Its `stdin` is a BoardPost with a blank summary. Check the recipients before
submitting. The draft combines peers and direct downstream participants in
order, removing duplicates. An empty list uses work scope. Fill the summary
only after completing the work. The message ID is UUIDv5 with the ticket UUID
as namespace and `harbor-delivery` as name. Retry only the identical post.
Reassignment or rework issues a new ticket and therefore a different ID.

For a confirmed review ticket the same hook supplies a `check` draft with
UUIDv5 name `harbor-check`. Its proposed recipients also include participants
of the configured repair target. Verify the list before submitting. Replace
`<message UUID>` in `delivery.read` with a visible upstream message ID to
inspect the source. Set `result` explicitly to `pass`, `fail` or `blocked`.
The latter two require supporting evidence. Neither the decision nor the
evidence is prefilled. The board forwards the review summary to recipients
when the task is returned for repair.

An on-demand review assignment instead receives a `verdict` draft
(UUIDv5 name `harbor-verdict`). Only `pass` and `fail` are valid.
`reviewMessageIDs` lists visible primary results of the current review.
`reviewDecisions` maps those message UUIDs to decisions. The same visibility
filter applies to summaries. A missing result gives no indication of its vote.

For a participant holding a review ticket, `judgeIDs` names the on-demand
judges of that review. The SSH check draft includes them as proposed recipients.
Removing a judge from the final recipients keeps that check private from them.
Receiving a check does not issue a verdict ticket.

### Remote Claude Code lifecycle state

`claude-settings WORK_ID` installs the official hook configuration for nine
events: `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`,
`PermissionRequest`, `Notification`, `Stop`, `StopFailure` and `SessionEnd`.
The existing task-context hook stays first on `UserPromptSubmit`; a second
hook with timeout 2 seconds runs `claude-state` on every event. The state hook
command carries the socket path but no work or member UUID. Harbor does not
install this configuration globally and does not modify an existing CLI
session. `claude-state` reads at most 2 MiB of hook JSON, rejects subagent
events (`agent_id` present), empty or over-256-byte `session_id` values and
unknown events, and ignores all errors without writing stdout or a non-zero
exit status so Claude Code approvals are unaffected. The parent process name
and start identity come from `/proc` on Linux or `ps` on POSIX hosts and must
resolve to `claude` or `claude.exe`.

Only these fields cross the private socket to the Mac in a `.state` request:

```json
{"version":1,"operation":"state","state":{
  "session":"<sha256 of session_id, 64 lowercase hex>",
  "kind":"start|working|toolActivity|permission|idle|notification|unknown|completed|rateLimit|ended",
  "pid":1234,"start":"linux:<starttime>|posix:<lstart>","name":"claude",
  "sequence":1234567890123456789}}
```

`sequence` is required and must be positive. The helper assigns a strictly
increasing counter from a private per-board sequence file
(`<socket>.sequence`, mode 0600) under an exclusive lock. The counter survives
helper process restarts and does not use wall-clock or per-process timing, so
separate hook processes cannot assign the same sequence. If the file is
missing, corrupt or exhausted, the helper sends no state. Assignment does not
make socket delivery atomic: concurrent hook processes can send an allocated
sequence out of order, so the Mac treats the sequence as the total order and
rebuilds it instead of trusting arrival order. Missing or zero sequences are
rejected; a duplicate or already-applied sequence is ignored. The sequence is
attachment-scoped and not persisted; reconnecting starts a fresh channel and
requires a new `hello` and `start`. A deleted or reset counter file fails
closed until the attachment reconnects.

Prompts, tool arguments, `cwd`, transcript paths and `error_details` are never
forwarded. Hook mapping is `SessionStart` → `start`; `UserPromptSubmit` →
`working`; `PreToolUse`/`PostToolUse` → `toolActivity`; `PermissionRequest` →
`permission`; `Notification.idle_prompt` → `idle`; other permission or
elicitation notifications → `permission`; other notifications → `notification`;
`StopFailure.error=rate_limit` → `rateLimit` (other errors → `unknown`);
`Stop` → `completed`; `Interrupt` → `unknown`; `SessionEnd` → `ended`.

The Mac accepts `.state` only through the current SSH attachment credential
after `hello`, only for a remote-bound member whose tool is `claude`, and only
when the event validates. A remote CLI instance is identified by the hash of
the current attachment process identity, member UUID, workspace channel UUID,
session digest, PID, process start identity and lowercased executable name.
Channel ordering and instance authorization are separate layers: sequence
determines when an event is eligible for processing, while identity determines
whether it may affect the current instance. An event from another or retired
instance can consume its channel position but can never replace or alter the
current instance's lifecycle state.

Replacing an instance retires the previous identity and invalidates all tickets
for that member. Retired identities are remembered in a fixed 8 KiB, four-hash
Bloom filter per member. A `start` for a retired identity is not adopted: an
exact replay or even a forged-newer start cannot revive the retired instance
without an unbounded history. A Bloom false positive can only suppress a new
identity until the attachment reconnects; it cannot revive an old one. A stale
event at or below the last applied sequence is likewise never adopted, but its
identity is recorded as known non-current so that later events from that process
can be classified correctly.

For the contiguous channel stream, the Mac processes one sequence at a time.
Events ahead of a missing sequence are held in a bounded, per-member reorder
buffer of at most 64 distinct positions and never more than 64 positions beyond
the last applied sequence, regardless of whether their instance is current,
unknown or retired. A future event from an unseen instance remains pending and
makes input unassignable; it becomes eligible when that instance's `start`
arrives through the sequence stream, or its identity is identified from a stale
channel position.

An early event from a retired instance occupies its real channel position and is
rechecked when that position becomes contiguous. Consuming it keeps the channel
sequence continuous, but its current identity classification prevents any
lifecycle change. An exact retired duplicate is discarded; a payload conflict at
the same sequence or an event outside the reorder window is not silently
skipped and puts the channel into recovery. When any head event is applied, the
Mac continues consuming contiguous pending events in one transition.

A new `start` beyond the next sequence is an explicit resynchronization point.
When the channel is not already in recovery, the Mac seeks to that start,
records identities held below it as known non-current, preserves pending events
at or above it when they remain inside the reorder window, and applies the start
in the normal instance state machine. A duplicate buffered event is dropped. A
conflicting event at the same sequence, a buffer overflow or an event outside
the reorder window marks ordering as lost, drops pending events and records the
highest sequence that was discarded or otherwise observed unreliably. While that
protection is active, later events may raise the high-water mark but cannot
change lifecycle state. A new-instance `start` clears the protection only when
its sequence is above that mark; a same-instance, retired or lower/equal start
cannot claim to supersede events that were already discarded. The mark is reset
by an accepted resynchronizing start or cleared by reconnect, revoke or an
identity change.
The applied sequence, pending events, gap/lost flags, unreliable high-water mark,
replay filter and retired identities are ephemeral; a same-instance `start` is
ordered like any other same-instance event.

The initial `start` marks agent verification and leaves input `unknown`.
`working` and `toolActivity` set `working` from any non-ended state;
`permission` sets `permission`; `idle` is accepted only from `unknown`;
`notification` only clears `idle`. `completed` only clears `working` to
`unknown` and records a successful turn for cooldown recovery; it never clears
`permission`. A late `idle`/`notification` cannot clear a permission prompt
produced by an accepted newer event. `unknown` clears to `unknown`; `ended` is
terminal except that one late `rateLimit` from the current instance can still
be recorded. `rateLimit` records at most one structured cooldown per instance
and does not revive an ended process.

Disconnecting or closing the attachment revokes the credential, clears the
remote instance and marks input `ended`; a reconnected attachment has no
inherited `hello`, verification, idle state or input permission and needs a
fresh `start`. A helper that omits `sequence` is rejected as
`invalid_message`; redeploy the helper and reconnect rather than accepting
unordered lifecycle events.

Remote automatic dispatch is intentionally disabled. The Mac can observe local
foreground process groups and PTY input generations, but it has no independent
view of the remote foreground process or keystroke ownership: official hooks
run as child processes of the remote CLI and report lifecycle only, and the
user may type directly in the remote terminal while a turn or permission
dialog is active. Harbor does not parse terminal text or infer remote input
safety. Automatic notices and normal engine claims skip remote-bound members.
The owner-confirmed manual offer remains available for remote members only when
connected, contract-acknowledged, unpaused, not cooling down, not waiting to
repair an ordering gap, and input is `unknown` or `idle`; it only copies a
task-read command and never writes to the remote PTY. Status labels distinguish
contract pending, input unverified, ordering recovery needed, remote idle (no
automatic input), working, awaiting permission, exited and unknown input.

## Local Claude Code events

New local Claude members launched by Harbor use a per-launch inline
`--settings` object following the [Claude Code hook reference](https://code.claude.com/docs/en/hooks).
Harbor preserves existing processes and explicit `--settings` or `--bare` launches.
The child reads at most 1 MiB of hook JSON. Only a session digest and event category
go to a private per-launch Unix socket. The observer checks the hook process parent
against the foreground CLI PID and start time. An unmatched process or changed
session has no verified input state. This is lifecycle evidence, not binary attestation.

`UserPromptSubmit` and tool activity indicate working. Permission prompts suspend
readiness. `Stop` clears readiness. After observed work, a normal `Stop` from
the same process resets exponential backoff for future limits without changing
the current deadline. Only `Notification.idle_prompt` from an inactive
turn can signal idle, for at most three seconds and invalidated by new local input.
Unrelated notifications invalidate idle readiness but preserve active work
and pending permission requests, even if a delayed idle notification follows.
Harbor omits the unsupported `Interrupt` key from generated settings because
Claude Code 2.1.197 stops interactive startup to report invalid hook keys.
An SSH Board link belongs to the selected member tool as well as the SSH
session and endpoint. Changing tools revokes outstanding tickets and closes
the Board link while keeping the SSH shell alive. A pending registration
for the previous tool is rejected. Open a fresh link and repeat hello
before manually assigning work to the replacement.

The manual assignment prompt references one owner-confirmed ticket, work ID
and round. Local members use the private contract and CLI flags. SSH members
send a JSON post on stdin to the remote helper. Copying the prompt writes
no PTY bytes and does not acknowledge any message. Already copied text may
outlive an assignment. Check the current ticket again before submitting.

### CLI lifecycle events

For newly launched local CodeBuddy sessions, Harbor adds read-only hooks
through session settings when no conflicting settings flag is present.
The first SessionStart or UserPromptSubmit identifies the process. A Node
wrapper must match the observed PID and birth time. A failed Stop does not
mark a successful request. Neither idle notifications nor a working signal
authorize automatic PTY input. Batch limit reporting remains separate.

Local hooks and SSH state messages use the same v1 event names. The
adapter declares the command, aliases, provider capabilities and supported
batch operation. A tool match alone never authorizes input.

| Event | Effect on input |
|---|---|
| `start`, `notification` | Clear a cached idle observation |
| `working`, `toolActivity` | Mark work in progress. Ignore late local tool activity after a rate limit |
| `permission` | Wait for the user |
| `idle` | Accept only from unknown with an unambiguous foreground target locally |
| `completed` | Clear working status. A delayed completion cannot clear a permission wait |
| `unknown`, `rateLimit` | Invalidate readiness |
| `ended` | End this instance permanently |

Late rate limits can still update cooldown after exit. The local hook
checks PTY input generation and idle expiration. SSH retains sequence and
instance checks and never enables automatic PTY writes. Batch reports
only affect cooldown on a matching active assignment.

### Batch limit reporting

The member inspector can copy a batch command for an owner-confirmed Codex,
OpenCode or CodeBuddy assignment. Install `remote/harbor_batch.py` as
`$HOME/.local/lib/harbor/harbor_batch.py` on the execution host. For SSH,
also update `harbor_board.py` in that directory. Run the command from a
separate shell with access to the active Board helper. It uses the CLI's
own defaults and sends the assignment prompt to the configured provider.
Copying alone never launches a job.

CodeBuddy uses `--print --verbose --output-format stream-json`. Only a final
`result` with `is_error=true`, subtype `error_during_execution` and a single
explicit `429 rate_limit_exceeded` error triggers `codebuddyLimit TICKET`.
The CLI may exit zero for this failure. Unknown 429 messages, quota errors
and assistant text leave the ticket in place.

Run `remote/harbor_batch.py` explicitly on the CLI host. Keep the member's
Board attachment live. Use the work UUID and ticket UUID from the confirmed
assignment. Pass the Board command as separate arguments before `--`.
The remaining arguments go to `codex exec --json` or `opencode run --format json`.

```sh
python3 -I remote/harbor_batch.py codex "$WORK" "$TICKET" "$BOARD_HELPER" -- "Your assigned task"
python3 -I remote/harbor_batch.py opencode "$WORK" "$TICKET" python3 -I "$REMOTE_HELPER" --socket "$SOCKET" -- "Your assigned task"
```

The wrapper checks the current ticket before launch and forwards CLI stdout.
On a terminal rate-limit failure it sends `codexLimit TICKET` or
`opencodeLimit TICKET [SECONDS]`. The v1 request uses the operation name,
ticket UUID in `id` and optional integer `retryAfter` (1 through 31536000)
for OpenCode. The current Board member, tool, process, hello and ticket must
match. Reports are member assertions and cannot grant input readiness.
Only the ticket ID and optional delay accompany the operation. No provider
response is sent to the Board. Codex uses estimated cooldown when its
terminal event omits retry timing. The wrapper does not post the final
work product or send any keystrokes.

### Local Claude input

For local Claude terminals Harbor sends the single-line notice inside
bracketed paste delimiters. After 200 ms it rechecks the same attachment,
foreground process, eligibility, notice and hook state before queuing Return.
Both writes check the PTY input generation. Intervening input or a hook event
cancels Return. The pasted draft can remain visible, so the workspace suppresses
duplicate automatic pastes. Only a queued Return permits a delivered receipt.
Reading a ticket without completing it never starts a timed PTY retry. If
multiple active tickets exist for one member, automatic notice selection
stops until there is a unique assignment.
Control characters in the notice body are rejected.
The write alone does not acknowledge a board message.
The hook never supplies an approval decision. `StopFailure.error=rate_limit` records
a structured cooldown with an estimated reset. Only a new `UserPromptSubmit`
allows another limit event. Late tool activity cannot restart a limited turn.
A late limit after `SessionEnd` still counts once and leaves the process ended.
No transcript or prompt parsing
is used. Contract acknowledgment, pause, connection and cooldown checks remain
independent.

For PTY input the owner defaults to manual delivery. The separate owner-confirmed
task command above only uses the clipboard. The toolbar mode is persisted on the
board. Manual delivery selects one member, automatic delivery polls eligible
local Claude members. Both require a fresh idle signal, the same foreground
process and unchanged input generation. An unacknowledged contract gets a
setup hint first. A task hint includes a persisted work ID and ticket ID.
Message hints refer to original UUIDs. The PTY receives short notices only.
The workspace suppresses duplicate hints per attachment. A fresh attachment
can replay unacknowledged messages. A delivered receipt means the workspace
submitted a hint to the PTY queue. Only an explicit recipient ack confirms it.

## Native editor and session integration

The macOS New Tab menu opens an AppKit collaboration workspace. Its design view
overlays the existing Workspace instead of replacing/restarting PTYs or changing
their terminal grid. View terminals and the enabled tab's status/context entry
switch surfaces. Ordinary Local terminals offer an entry while a recognized
foreground executable is running; opening it adopts the original pane and
directory without sending input. A visible key window samples at 0.75 seconds;
hidden/inactive windows suspend that timer. Core obtains the executable basename
and process birth time from OS process metadata, never a terminal title or
output. `AgentProcessObservation` derives identity from Session UUID, PID,
birth time and executable name. Matching a name is advisory, not official-binary
attestation, input-idle evidence or authorization. Ordinary shells, unknown
executables, Node wrappers and SSH processes do not automatically qualify yet.
The four scenarios cache separate editors during the open tab's lifetime; the
current graph is durable. Preset role goals/prompts are localized editable text.

The canvas has no native scrollbars. Pointer-anchored wheel/pinch zoom is bounded
to 0.22…1.8; blank dragging pans. Fit centers current content and accounts for
floating controls; opening/closing the 320-point docked inspector refits it.
Discussion uses an outer-ring layout with member/leader markers and ports away
from seats. Rework routes use target colors, R labels, dashed lanes and arrows.
Double-clicking a work name edits it in place. Count labels support a single
click; discussion rule cards expose native policy and eligible-Leader menus,
with a separate Leader row and undoable changes. Work settings expose
type, goal, deliverables, acceptance, concurrency/round/retry limits, policy,
leader, assignments/duties, rework target and per-member role prompts. Changing
templates retains custom drafts for the open editor; the selected prompt persists.

Node/port drag and port-then-target clicks share graph mutations and cycle checks.
Dropping on the highlighted pass edge inserts and arranges in one undo operation.
Member drag moves an assignment; Option copies it. Hover removal keeps its
terminal. Delete/Undo/Redo operate only with canvas focus; text/IME editing keeps
native editing semantics. Blank clicks/Escape/close dismiss the inspector, while
blank panning does not. Escape cancels an unfinished link first. The fixed
inspector header stays reachable while its theme-colored thin scroller moves.
No-op edit-end callbacks must not rebuild a field that AppKit is reselecting.
An inline editor starts editing once through `selectText`; an additional focus
request can prematurely finish and remove that editor before the user types.

Pool chips are native dragging sources. Their bounded workspace/member UUID
payload may assign only an existing member in the same workspace. Drop hit
testing applies the current viewport transform; assignment, target role/default
prompt and its single undo are atomic. A duplicate drop neither duplicates the
identity nor adds history. It never starts a process or copies another member's
private role draft. The horizontal pool fades its right overflow edge and scrolls
new/selected members into view. Chips reuse the application's button styling.

Rework dashes move toward the existing arrow, with target-colored R labels.
The 24 Hz design-view timer runs only for a visible, unoccluded, non-minimized
canvas with rework routes. Hidden/detached views, terminal mode and system Reduce
Motion stop it and retain static route/arrow information. This is a direction
preview, not a simulated task state. The discussion body's extra Leader row is
included in shared arrangement/fit geometry; no saved coordinate schema changes.

Existing Local/SSH tabs bind by stable Tab/pane IDs. Single-terminal members
follow the complete Tab title, including custom names; panes in multi-terminal
Workspaces follow their pane title. Renaming in member details changes that
original name. Adoption does not restart the process, move its directory or
assert Agent readiness. New preset members remain explicitly unbound plans.

`SessionLayout.Tab.collaboration` is optional device-local metadata. True reopens
the graph for the same Tab UUID, initially in design view. Hidden Local/SSH PTYs
stay gated until View terminals; merely reopening or selecting the design tab
does not start them. Old layouts without the flag decode normally. A workflow
with only picker slots is a ready design tab and can enter the recently closed
stack, while its members still have no live-process readiness.

## Implementation boundary

### Explicit local member startup

An unbound member can explicitly start in a new real Local PTY. The inspector
edits working directory, custom model, executable (custom tools), individually
entered arguments and member environment entries. Environment entries support
enable/disable, explicit removal, plain values or existing Vault `cred` references.
Only the credential's encrypted `password` field is resolved for launch; deleted
or wrong-type references fail without a fallback. Sensitive-key plaintext fails
validation. Neither the role prompt, board journal nor layout contains resolved
secrets. The resolved plan is ephemeral and its debug description is redacted.

Claude, Codex and Gemini map explicit models to a separate `--model` argument;
Kiro starts `kiro-cli chat`, and agy starts `agy-cli`. Unknown model mappings and
reasoning capabilities require keeping CLI defaults, or an explicitly configured
custom command. Extra model/config switches conflict with explicit model
selection. No approval-bypass or authentication flags are added. Resolution uses
the merged process PATH; missing executables/profiles/directories fail before
creating a Tab or changing the binding. The SSH launch field cannot create a
local substitute. Existing bound sessions expose navigation, not a replacement
launch. A successfully created process still has an uninitialized board contract
and no inferred input-ready Agent state.

Launch edits update the created tab's future configuration without restarting
its current process. Explicit restart resolves credentials again. Wake reconnect
does not restart these processes. `SessionLayout.Pane.agent` optionally stores
only channel/member UUIDs, under `kind: local`. Reopen resolves the private board
and verifies the saved Tab/pane binding; missing or changed references preserve
the failed restore record. An Agent restore stays gated through selection,
ordinary Local activation, View terminals and Cmd-Shift-T; only its explicit
Start member button launches it. Existing layouts without this field still work.

### Named connection profiles

`agent-library/agent-library.json` schema 1 is a private device-local library,
outside sync and exports. Profiles have stable UUIDs, a display name, tool,
validated environment metadata, user-maintained model `{name,id}` candidates
and an optional estimated cooldown duration. The 0700 directory/0600 file use a
2 MiB limit, non-following reads, a transaction lock, re-read of current state,
fsync and atomic replacement. Invalid, corrupt or unsafe files are preserved
and rejected. Editing compares the original profile before replacing it, so
another window's intervening change is not silently lost.

Member details select an existing profile or keep current CLI configuration,
edit a selected profile, save the combined profile/member environment under a
new name, or explicitly delete a profile. Saving a new combined profile moves
the member's overrides into it without resolving secrets or changing effective
removal/disabled behavior. Other members may select the same UUID. Launch looks
up the current profile and verifies its tool each time; missing/deleted/wrong-tool
references fail instead of selecting another profile or inherited credentials.
Editing/deleting a profile leaves running processes intact.

Candidate labels and actual model IDs are distinct, editable and explicitly
unverified for inference. They do not restrict custom IDs. Environment preview shows inherited/profile/member sources and
explicit removals; Vault and potentially sensitive values stay masked, as do
inherited values outside the small public terminal/path/model set. Preview never
reads Vault secrets or makes a provider request.

### Explicit API metadata connection tests

Profile drafts and member details offer an explicit model-list test using the
same inherited/profile/member environment merge and Vault resolver as launch.
Missing profile references fail; remote SSH members require a future remote
adapter and never test the local environment as a substitute. Supported tools:

| Tool | Base environment variable | Model endpoint | Credential headers |
|---|---|---|---|
| Codex / OpenAI-compatible | `OPENAI_BASE_URL` (default `https://api.openai.com/v1`) | `/models` under base | `Authorization: Bearer OPENAI_API_KEY` |
| Claude / Anthropic | `ANTHROPIC_BASE_URL` (default `https://api.anthropic.com`) | `/v1/models` (no duplicate `/v1`) | Nonempty `ANTHROPIC_AUTH_TOKEN` as Bearer, otherwise `ANTHROPIC_API_KEY` as `x-api-key`; `anthropic-version: 2023-06-01` |
| Gemini | `GOOGLE_GEMINI_BASE_URL` (default `https://generativelanguage.googleapis.com`) | `/v1beta/models` (preserves existing `/v1beta` or `/v1`) | Nonempty `GEMINI_API_KEY`, otherwise `GOOGLE_API_KEY`, as `x-goog-api-key` |

Only HTTPS and literal loopback/localhost HTTP are accepted. Addresses cannot
contain URL credentials, queries or fragments; headers reject control characters.
Non-loopback endpoints require explicit API credentials. Tests use an ephemeral
URLSession without cookies, cached credentials or redirects. HTTP authentication
challenges cannot negotiate another credential or retry implicitly. No CLI login
file is read, no CLI starts, and no conversation/inference request is sent.

The default timeout is eight seconds, response bytes are capped at 256 KiB even
without Content-Length, and at most 128 candidates from the first page are kept.
Additional pages/truncation are explicit; Gemini's `models/` prefix is removed
from candidate IDs. HTTP authentication, permission, quota, 429/Retry-After,
unsupported catalogs, other HTTP errors, network, timeout, TLS, cancellation,
oversize and invalid response schemas have distinct results without echoing a
raw response body. A catalog success does not prove model inference or CLI OAuth
sign-in works. A missing catalog does not prove inference is unavailable.

Candidates are added only on an explicit import into the profile's unsaved draft;
Save remains a separate transaction. Changed drafts/member/profile configuration
invalidate pending results and old imports; dismissing cancels the test without
saving or launching anything. Tests do not modify live member availability or
scheduler cooldowns. Actual process-output 429 observations, paid inference,
CLI-login verification and remote environment tests remain subsequent work.

### Personal role templates

The library's optional `prompts` array retains profile-only schema-1 file
compatibility. Each personal template has a stable UUID, name, role, version and
bounded nonempty role text. It contains no member launch environment or resolved
credentials. Saving, updating (with stale-editor comparison) and deletion use the
same private transaction store. Updating advances the version; deletion removes
the library entry without altering existing works or dispatch records.

An assignment optionally records `templateID` and `templateName` alongside its
own prompt and `templateVersion`. Applying a personal template copies its text;
it does not create a live link that future library edits can rewrite. Native
role/personal switching caches separate drafts for each work/member/template in
the open editor. Restore original reloads the current library version explicitly;
missing templates remain visibly deleted with their copied text intact. Workflow
reopen preserves assignment text and provenance. Template/provenance edits are
future dispatch configuration; existing task tickets retain their snapshots.

### Native local channel ownership

`BoardLocalRuntime` binds the workspace's durable board to a short-lived private
Unix socket under `/private/tmp/harbor-board-<uid>/<random-run>/rpc.sock`.
The UID directory must be owned by the current user, mode 0700, and not a link;
each fresh run owns its own socket and never deletes another run. Long
Application Support paths are not used for Unix socket addresses.

Native sampling associates each bound local non-shell process with its Session,
PID, start time and current binding. Each instance gets a private 0700 directory,
0600 credential/contract files, and a 0700 `board` helper wrapping the actual
Harbor executable. The helper quotes fixed paths and preserves argument
boundaries. Tokens appear only in the private credential file, never in helper
arguments, contract text, copied instructions or board state. The helper has the
same verbs as `harbor board`. Remote members never receive a local substitute.

Core's bounded `hb_session_foreground_processes` snapshot includes the current
local PTY's foreground group leader and group children (maximum 64), with actual
executable basename, PID and start stamp only. It excludes other/background
groups and returns no partial snapshot on overflow or foreground changes.
Native known-tool detection requires exactly one recognized executable; a Node
or shell wrapper does not hide a separate recognizable CLI child, and the
child's identity owns its capability. Multiple candidates prevent new
attachments, automatic PTY input and new automatic dispatch. An existing
recognized member retains its board attachment, process identity, contract
acknowledgment, assigned tickets and message receipts only while the exact
original identity remains in the foreground group under the same binding and
tool. Entering ambiguity cancels a pending notice Return without retracting
the visible paste, clears cached idle, and ignores idle events received while
ambiguous; busy, permission, 429 cooldown and ended events remain recorded.
Once a unique candidate is observed again, a fresh official idle signal and
the unchanged PTY input generation are required before any new input; cached
pre-ambiguity or ambiguous-period idle is not reused, and repeated unambiguous
polls do not clear a legitimate post-recovery idle. If the original process
exits, is replaced or leaves the foreground group, its attachment and credential
are revoked even if a same-name process remains. Changing the member's tool, terminal binding or deleting/unbinding the
member also revokes the old attachment. A
Node-only CLI without a recognizable child requires explicit user identification
to prepare communication; official input-state adapters remain separate work.
Names remain advisory, never a source of official-binary or idle verification.

For a manually bound unrecognized local CLI, `AgentProcessDeclaration` records
an explicit user choice of the member's selected tool and the current observation.
The confirmation sheet shows the actual executable basename and PID, and
acceptance rechecks the member UUID, exact binding/tool, Session UUID, PID, birth
stamp and executable name. Exactly one non-shell unrecognized candidate is
required when opening the sheet; shells, remote bindings, recognized tools and
ambiguous candidates are refused. A later unrelated helper does not replace the
chosen instance, but a recognizable CLI child supersedes the advisory choice.
No argv, environment or CLI login files are inspected.

Declarations are memory-only and are revoked on observed process/session,
binding/tool changes, foreground disappearance, member removal or workspace close.
Returning to an old configuration does not revive a revoked declaration. Retained
sheets reject replacement processes; updating status does not rebuild a field
editor. Manual identification permits only the private communication contract;
`agentVerified` remains false, input remains unknown and the real `hello` receipt
is still required. It cannot authorize a task or automated PTY input.

The native owner samples every 750 ms, revokes capabilities when it observes a
process/Session/binding change, and prepares a new instance when appropriate.
Revocation removes the in-memory capability even if saving availability fails.
Closing the workspace stops the listener, revokes identities and removes only its
own run files; it does not terminate adopted terminals. No background service is
started for an unbound graph or an ordinary shell. Credentials are ephemeral and
are recreated after application restart, never restored from layout/board state.

Member details show the real hello acknowledgment separately from Agent/input
verification. The acknowledgment updates the status label without rebuilding
the inspector or disturbing its field editor. View contract/copy initialization
instructions allow explicit setup while input-idle adapters remain incomplete;
preparing files does not type into a terminal, invoke a model, or claim readiness.

The native editor and local durable CLI/socket are live for manually confirmed
local Claude PTYs and level-triggered local automatic dispatch. Remote board
forwarding, manual ticket confirmation and reconnected pending replay are live;
remote automatic PTY input remains disabled until input ownership can be
independently verified.
Selected native connections expose draggable source and destination handles.
Dragging previews without graph mutation; dropping on a work commits one atomic
`reconnect`/`reconnectRework` edit and Undo reverses it once. Invalid DAG cycles,
self/duplicate pass edges and overwriting another source's rework route reject
the whole edit. Rework self-targets remain valid. Esc/empty drops cancel; history
and graph changes clear handles for removed links.

Pass/rework polylines use a deterministic orthogonal A* router over world-space
work boundaries, with Manhattan distance and a bend penalty. Ordinary cards and
the full discussion surface (ring plus rule card) are obstacles. Endpoint stubs
exit their own surfaces; routing first uses 12-point clearance, then four and
zero for narrow gaps. Rework retains destination lanes below the current works
and a common destination inlet. Redundant collinear vertices are removed while
preserving reversals and exact endpoint anchors. Non-overlapping routable work
surfaces are avoided; when overlapping works cover an endpoint, a selectable
fallback relationship is retained rather than silently removing the edge.

Geometry is cached until the graph or drag exclusion changes; zoom, pan, hover,
and dash animation reuse it. Drawing, hit testing, reconnect handles, fit and
insertion use the same paths. During a work drag, that work is excluded as an
obstacle on unrelated edges so an insertion candidate cannot keep moving away
from the pointer. The preview does not persist positions; release commits once
and cancellation/Undo restores the previous graph and route. Return targets are grouped into one rendered trunk and inlet each, with short
spans on inner lanes and longer spans outside. Clearance is chosen separately
for each branch and the common inlet, so a narrow source does not create another
destination entrance. Branches retain their source UUID and R number; branch
paths, source labels and reconnect/delete actions address only that relationship.
Destination labels show name/count and select the target work. Both labels have
native accessibility buttons, current zoomed screen bounds, and stale-action
checks. Fit includes destination labels. Only interior branch/inlet joins on the
common trunk receive junction dots; ordinary trunk bends do not. Crossing halos
remain visual separation, not graph edges. More complex dense crossing and
above-trunk shared-segment annotations remain subsequent canvas work. Availability
must come from actual process/input observations; a rule-engine test cannot
establish an official CLI's input-idle state or readiness to receive a prompt.
