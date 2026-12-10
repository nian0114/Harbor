# CLI 等待人工处理提醒

此前的监控区分任务结果、空闲推断和通用终端通知，没有独立的阻塞交互状态。Codex 仍在运行、正等待批准或回答时，不能把“尚未退出”当作没有事情发生，也不能将其标成任务成功或失败。

## 信号与投递

共享引擎新增 `HB_WATCH_SIG_INPUT = 32`；默认信号是55（EOF、OSC133、RULES、TERMNOTIFY、INPUT），空闲信号8仍默认关闭。`hb_watch_hit` 布局和既有信号值不变。INPUT 的 `exit_code` 为−1、`ok` 为false表示没有任务结果，消费者须先按signal分类，不能把它解释为任务失败。

等待信号独立于任务武装及 `min_duration_ms`，监控中途接入或刚输入后很快出现的审批也可提醒。原有会话监控总开关仍生效；新Local会话是否默认监控仍由原设置决定，不因新增信号强行开启。

macOS和Linux的监控设置增加“等待人工处理”开关。通知与规则测试器使用待处理状态；macOS为琥珀色角标，标题为“等待人工处理”，正文区分确认/授权与回答问题。提醒经过原有通知中心、角标和系统通知路由，保留通知目标、聚焦免打扰、勿扰时段、声音及仅主机名策略。

## 检测依据

核对的实现为 Codex CLI `rust-v0.163.0`：

- [审批标题、选项和页脚](https://github.com/openai/codex/blob/rust-v0.163.0/codex-rs/tui/src/bottom_pane/approval_overlay.rs)
- [提问状态及提交提示](https://github.com/openai/codex/blob/rust-v0.163.0/codex-rs/tui/src/bottom_pane/request_user_input/mod.rs)、[实际绘制](https://github.com/openai/codex/blob/rust-v0.163.0/codex-rs/tui/src/bottom_pane/request_user_input/render.rs)
- [原生通知正文](https://github.com/openai/codex/blob/rust-v0.163.0/codex-rs/tui/src/chatwidget/notifications.rs)

| 路径 | 判定 |
|---|---|
| 原生通知 | `Approval requested: …`、`Codex wants to edit …`、`Approval requested by …`、`Question: …`、`Plan mode prompt: …`；兼容旧版 `Approval needed in …` |
| 审批面板 | 已知命令/编辑/权限/网络/终端输入/MCP标题，编号的肯定选项，以及原生确认/取消页脚；三者须出现在有界文本上下文中 |
| 提问面板 | 合法的 `Question N/M` 进度标题和原生 `to submit answer` / `to submit all` 页脚；允许未回答计数及同一行上的自动处理倒计时 |

PTY字节流仍经过既有ANSI行解析器，普通屏、备用屏、坐标重绘、拆包及无末尾换行共用路径。UI签名确认后用独立300ms截止时间投递；不要求整个TUI停止光标/控制序列重绘。部分行先等既有300ms行确认，再进入该截止时间。

用面板上下文指纹和交互状态合并重绘与原生通知。选项按键不直接解除已提醒的面板锁存；恢复工作、后续任务结果或新的有证据的交互上下文再切换状态。任务完成元数据的历史重绘不能把同一请求重新武装。用户在投递前响应、退出备用屏或会话结束时撤销未发出的等待提醒。

等待期间抑制完成规则和低置信度空闲推断的重复投递，同时撤销这些已不再适用的空闲定时器，避免过期截止时间让会话线程持续轮询。真正恢复工作后的完成结果继续走原有链路。

没有完整的已知UI格式或显式终端通知时，不用任意问号、自然语言问题、shell提示符或单纯输出静默猜测阻塞。未来CLI界面格式变化需要新增经过验证的签名；原生通知仍可走其原有通道。

## 验证

`core/tests/test_watch.c` 覆盖审批与提问、普通屏/备用屏、逐字节拆包、坐标重绘、无换行、短任务、监控中途接入、倒计时、按键/历史重绘去重、恢复工作后的新请求及最终结果、误报负样本、信号关闭、BEL/原生通知两种顺序、长正文截断和等待期间空闲定时器停用。

`core/tests/test_session.c` 使用真实PTY子进程：打印审批面板后阻塞在读取用户输入，等待事件必须在进程仍存活时到达；写入回答后进程继续，后续原生结果通知仍须送达。该测试无需模型服务。

macOS的 `WatchInputTests` 用真实引擎命中验证待处理文案、隐私、角标、通知目标、后台投递及规则测试器颜色；监控开关测试覆盖新的bit32。共43项相关功能控制器回归通过，既有完成/输入/通知路由行为一并验证。补跑布局组2项后总计45项，44通过、1失败；失败仍是原有的540/520弹窗宽度、开关横坐标及输入框焦点表面断言（修改前日志在 `.cache/ui-idle-audit/confirm/WatchDialogLayoutTests.log`）。新增开关后的10控件数量与bit32操作检查通过，未将该布局用例计为通过。核心watch的782条检查和session的10847条检查通过，i18n校验通过。Linux路由与设置已更新，共享核心经过验证；本机macOS未执行GTK界面测试。

验证日志位于 `.cache/watch-input-core-tests.log`、`.cache/macos-build/arm64/meson-logs/testlog.txt` 和 `.cache/watch-input-macos/build-tests-final.log`；控制器日志位于 `.cache/ui-idle-audit/watch-input/`。签名debug应用为 `.cache/watch-input-macos/Harbor.app`。下载的参考源码、临时脚本及构建产物不入库。
