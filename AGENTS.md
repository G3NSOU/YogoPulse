# YOGO 75 PRO 开发协作

主仓库：`/Volumes/PS2000-2T/AI-Workspaces/Antigravity/Yogo75Driver`（原 Codex 移交快照位于 `/Users/g3nsou/Documents/Codex/Yogo75Driver`）。

自 2026-12-20 起，用户已将本项目完整交由 Antigravity（AGY）负责。AGY 从主仓库 `main` 的最新提交继续开发、测试、集成及最终交付。Codex 已停止主动开发，除非用户另行指派。

## 接手入口

- 完整接手文档：`/Volumes/AI-WorkSpace/Obsidian/Obsidian Vault/01-项目/ATK YOGO 75 PRO 自定义驱动/03_执行/AGY_完整项目交接.md`
- 实时执行总纲：`/Volumes/AI-WorkSpace/Obsidian/Obsidian Vault/01-项目/ATK YOGO 75 PRO 自定义驱动/03_执行/开发执行总纲.md`

接手时先读完整交接文档及总纲。总纲中的旧分工仅为历史记录；AGY 负责后续所有阶段和更新。每轮更新总纲的实际改动、测试证据、未完成项和下一步。证据及可阅读项目文档归入同一 Vault 项目。

- 使用 Apple Swift 6.4 工具链、Swift 6 语言模式、SwiftUI/AppKit、SwiftPM；运行 `swift --version`、`swift build`、`swift test`。
- 普通设备发现与读取不启动动态灯光或写入配置。原厂固件保留，蓝牙不做控制。2.4G 1.26/协议 3 已实测双通道及恢复；长期可靠性和物理断连仍需验证。
- 任何并行协作者按总纲明确任务、基线和允许编辑路径使用独立工作树；避免同时占用 HID 写入。AGY 统一复核、真机验收、集成。
- `probes/` 是历史硬件验证入口；应用代码和 CLI 共用核心与 HID 适配库。
- 功能、稳定性与实机验收通过再进行正式 UI 和 App 图标设计；现有原生界面仅作为开发验证版。未经用户授权不发布远程仓库。
