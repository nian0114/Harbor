# 多 Agent 协作端到端验收

## 边界

本轮使用真实 Claude Code 可执行文件、真实 PTY、真实 board 状态机与本机隔离 sshd。模型响应由测试内置的 `127.0.0.1` 模拟 Anthropic SSE 服务产生，任务领取、消息读取、工具调用和提交均由测试驱动。因此本轮证明的是 Harbor 的进程、调度、投递、恢复与人工门控链路，不证明真实外部模型能够自主规划或自主决策。

远端自动输入保持关闭。隔离 sshd 运行在本机 `127.0.0.1`，只能证明同机隔离环境，不等同跨物理机网络验收。Claude 登录凭据、用户工程、收费外部 API 和真实终端正文均不进入测试。

## 环境

- macOS arm64，已登录的窗口会话。
- Claude Code 2.1.197。
- 调试构建目录 `.cache/macos-dev`。
- `HARBOR_TEST_CLAUDE` 指向真实 `claude` 可执行文件。
- `HARBOR_TEST_EXECUTABLE` 指向同次构建的 `Harbor`。
- `HARBOR_TEST_SSH_CLAUDE` 指向真实 `claude`，用于隔离 sshd 远端成员。
- 隔离 HOME、`CLAUDE_CONFIG_DIR`、board 文件与 sshd 目录均为本次运行创建并清理。

## 复现命令

```sh
source scripts/env-macos.sh
python3 scripts/build-macos-dev.py --build-dir .cache/macos-dev

export HARBOR_TEST_CLAUDE="$(command -v claude)"
export HARBOR_TEST_SSH_CLAUDE="$HARBOR_TEST_CLAUDE"
export HARBOR_TEST_EXECUTABLE="$PWD/.cache/macos-dev/swift/out/Products/Debug/Harbor"

python3 scripts/test-macos-controllers.py --build-dir .cache/macos-dev \
  --filter 'WorkspaceBoardRuntimeTests/testInteractiveWorkspace'

python3 scripts/test-macos-controllers.py --build-dir .cache/macos-dev \
  --filter 'CollaborationCanvasTests/testAdoptingRenamedSSH'
```

Claude Hook 的 14 项使用普通 XCTest target；同样设置上述三个环境变量后，以 `--filter 'HarborTests\.ClaudeHookTests/'` 运行。控制器用例必须使用 `scripts/test-macos-controllers.py`，普通 `swift test` 会跳过其 AppKit 宿主。

## 覆盖场景

| 层级 | 场景 | 关键断言 |
|---|---|---|
| 本地工作区 | 真实 Claude PTY 收到人工确认票据并完成一轮交付；权限等待阻止自动投递；429 后同轮交给备用成员 | 原进程/票据身份、输入代次、无越权输入、备用成员只交付一次 |
| Claude Hook | 启动、Stop、工具活动、权限、空闲、通知、限流、结束、board 消息读取与回执、人工审查返工 | Hook 只同步事实，不代替人工批准；旧进程迟到事件不能改变当前票据 |
| 隔离 SSH | 本地执行成员 + 本机远端交付成员 + 本地检查成员 | 三轮真实 CLI 交付、检查 fail、返工证据、人工退回原因共享、最终 pass、失败计数归零 |
| 断线与恢复 | board 助手退出、主动断开、TCP 中继中断、新 SSH 会话重建 | 原 PTY/CWD 保持，离线消息排队，重连重新 hello，按 ID 去重补收，旧凭据失效 |

## 三轮结果

日志：`.cache/d16-implementation/collaboration-e2e-2026-12-15.log`。

| 轮次 | 本地交互 | Claude Hook | 隔离 SSH | 结果 |
|---:|---:|---:|---:|---|
| 1 | 3/3 | 14/14 | 1/1 | 约 263.1 秒、204.9 秒、24.5 秒，全部通过 |
| 2 | 3/3 | 14/14 | 1/1 | 约 260.5 秒、205.2 秒、约 25 秒，全部通过 |
| 3 | 3/3 | 14/14 | 1/1 | 约 260.5 秒、204.9 秒、约 25 秒，全部通过 |

每轮均从本地交互、隔离 SSH、Claude Hook 顺序执行；任一步失败会终止该轮。三轮分别覆盖同一组交互、返工、限流、断线与恢复路径。完整日志仅保存在本地缓存，未记录凭据、用户工程或终端正文。

## 未关闭项

- 真实模型是否会根据任务自主选择工具和交付内容。
- 两台不同物理机之间的 SSH 协作、网络延迟与重连。
- 远端 CLI 输入是否真正空闲及输入归属；当前只允许用户确认 `task` 命令。
- 长时间高并发稳定性、真实服务端额度恢复和多模型供应商矩阵。
