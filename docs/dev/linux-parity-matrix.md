# Linux 对标矩阵入口

> 2026-12-28 · Windows 与 Linux 已在集成分支汇合，基线为最新本地 `main`（`12622933`）。V7 增量 FR-22（Markdown 阅读）、FR-23（多 Agent 协作）、FR-24（会话恢复）和 FR-25（跨协议文件拖拽与路径插入）留待下一阶段跟进，本轮仅验收合流范围。

需求状态的唯一事实源为 [linux-parity-tracker.md](linux-parity-tracker.md)。
沿用现有 FR 与 LIN ID，不复制第二份状态表。执行顺序按本次已接受计划：

1. 修正验收工具与证据基线，逐项展开适用 PRD 验收条件。
2. 主机、认证、Sessions 与公共 UI 闭环。
3. 终端快照/渲染、Workspace、真实网络恢复与输入法验收。
4. SFTP、三类转发、VNC/RDP、PulseAudio 音频。
5. TLS/Pinning、同步、共享、监控、效率工具。
6. 原型视觉、X11/Wayland 环境矩阵、deb/AppImage 发布验收。

范围包括 FR-01～13、FR-15～16 的 Linux 部分、FR-18～21 及桌面增量。
FIDO2 纳入本期；音频采用 PulseAudio（兼容 PipeWire PulseAudio 服务）；不新增 RPM。
Android、Windows、串口、团队 Vault及录制回放不在本轮范围内。Linux 保留远端持久会话控件，按 PRD 区分恢复原进程和标准 SSH 重连。

每项通过需要实现、错误路径测试和适用平台运行/原型证据；PNG 产出和共享 core
单元测试不能替代完整 Linux 验收。当前各阶段均未整体验收完成。
