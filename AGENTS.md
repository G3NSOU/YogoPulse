# YOGO 75 PRO 开发协作与执行规范

主仓库：`/Volumes/PS2000-2T/AI-Workspaces/Antigravity/Yogo75Driver`（原 Codex 移交快照位于 `/Users/g3nsou/Documents/Codex/Yogo75Driver`，仅作历史归档，禁止修改或删除）。

自 2026-12-20 起，本项目由 Antigravity（AGY）全权负责开发、测试、集成与交付。Codex 停止主动开发，除非用户另行指派。

## 文档入口（每轮必读与必同步）

- 实时执行总纲：`/Volumes/AI-WorkSpace/Obsidian/Obsidian Vault/01-项目/ATK YOGO 75 PRO 自定义驱动/03_执行/开发执行总纲.md`
- 项目首页：`/Volumes/AI-WorkSpace/Obsidian/Obsidian Vault/01-项目/ATK YOGO 75 PRO 自定义驱动/00_项目首页.md`
- 完整交接快照（只读参考）：`/Volumes/AI-WorkSpace/Obsidian/Obsidian Vault/01-项目/ATK YOGO 75 PRO 自定义驱动/03_执行/AGY_完整项目交接.md`

每轮开始前先读总纲，结束前同步更新总纲的阶段状态、执行记录、改动文件、验证命令与结果、待核验项及下一步，并将验收日志归档到同项目 `90_资料/实机协议/`。

## 技术栈与安全红线

- **纯原生 Swift**：使用 Apple Swift 6.4 工具链、Swift 6 严格并发模式、SwiftPM、SwiftUI / AppKit / IOKit（macOS 14+ target），**零第三方框架或外部运行时脚本依赖**（项目自带构建/测试脚本除外）。
- **硬件与固件边界**：仅适配有线 USB（`0x119B`）与 2.4G（`0x11FF`），蓝牙保持普通键盘功能；保留原厂 `1.26` 固件与板载配置/宏，不刷机、不盲写键位矩阵。键盘物理开关处于 2.4G 档位时有线接口仅充电。
- **零打扰发现原则**：普通设备发现与启动读取不发送动态灯效或持久配置；长连接仅在 `idle → active` 时读一次 `0x14` 快照并写恢复记录，状态切换只换帧不写 `0x15`，全部结束或睡眠/退出前再统一恢复。
- **默认打扰策略（方案 A）与差异化帧率**：点阵显示 AI/小组件，全键背光保留原厂效果，仅 `awaitingUser` / `failed` 及显式预览/场景常驻可接管背光。2.4G 默认仅刷 6×6 点阵（保留背光同步能力不删除，用户切到背光同步时需提示动画可能掉帧）；有线 USB 放开高帧率上限（最高 15 FPS）。
- **签名与安装**：构建统一走 `scripts/build-app.sh`（优先使用本地证书 `YogoPulse Local Dev`，否则沿用已信任的 `YogoControl Local Dev`）；自 2026-12-21 起用户已常驻授权：每轮 L3 真机检查点交接前，由 AGY 先优雅退出旧版/开发版 `YogoPulse`，再运行 `scripts/install-app.sh debug --restart` 覆盖安装最新签名版 `/Applications/YogoPulse.app` 并启动（确保输入监控/辅助功能 TCC 授权稳定绑定在 `/Applications/YogoPulse.app`，Bundle ID 为 `local.yogopulse.app`，CLI 为 `yogopulse-cli`，配置目录为 `~/Library/Application Support/YogoPulse`）。未经授权不发送改变物理键盘灯效的真机报文，不发布远程仓库。
- **架构边界**：`probes/` 仅作历史参考；App 与 CLI 共用 `YogoCore` / `YogoHID`；正式视觉 UI 与 App Icon 统一留到 M5。

## 开发与真机同步验证机制（Checkpoint 驱动）

坚持「先核实真机事实 → 离线开发与回归 → 到达检查点即刻真机核验」，避免沿错误假设一路写到底或收尾漏验：

1. **L1 离线回归（每次必跑）**：`swift --version`、`swift build`、`swift test`、`scripts/build-app.sh`、`codesign --verify --strict build/YogoPulse.app`。
2. **L2 只读真机检查（开发期自动跑）**：`swift run yogopulse-cli diagnostics`、`list`、`info wireless`（仅当不修改灯效/配置时）。
3. **L3 互动真机检查点（同步停靠）**：每个阶段按 2–3 个小切片推进；每次交接 L3 检查点前，AGY 必须先优雅退出运行中的旧版/开发版 `YogoPulse`，执行 `scripts/install-app.sh debug --restart` 覆盖更新 `/Applications/YogoPulse.app`，确认不存在 `pending-lighting-recovery.json`，并启动 `/Applications/YogoPulse.app`；凡涉及未知硬件键值、真实日志/Hook 字段、系统权限弹窗或肉眼核验点阵/背光时，停在检查点并向用户提供 **1–3 步极简核验清单**，用户配合确认后再推进下一切片。

## 阶段完成标准（默认适用全部里程碑）

1. 当前阶段（或切片）计划内的全部核心模块、服务与验证界面均已实现并跑通，无语法错误和明显控制台报错。
2. L1 全部构建/测试/验签命令与 L2 只读检查全部通过；若本切片包含 L3 检查点，已完成用户配合实机核验并留存证据。
3. 改动在 `main` 分支干净提交（并行协作者使用独立工作树，避免并发占用 HID）。
4. 已同步更新 Obsidian `开发执行总纲.md` 与 `00_项目首页.md`。

## 自主推进与停止规则

- **自主推进**：遇到非致命小问题（工具函数缺失、布局微调、测试样例补全等），按最佳实践自行决策并继续推进，不要打断用户。
- **必须暂停汇报**：
  1. 到达 L3 真机检查点（AGY 完成旧版退出与 `/Applications/YogoPulse.app` 更新启动后），或需要用户提供外部 Key/账号、授予系统权限（输入监控/辅助功能）、配合按键/目视灯效；
  2. 需要删除或大范围重构已验证的 `YogoCore` / `YogoHID` 核心文件；
  3. 同一报错连续修复 3 次仍未解决。

## 收尾交付格式

完成后输出简洁汇报：改动清单（含 commit SHA）→ 实跑验证命令与结果 → 待真机核验项 / 检查点清单 → 下一步建议。
