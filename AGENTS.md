# YOGO 75 PRO 开发协作

主仓库：`/Users/g3nsou/Documents/Codex/Yogo75Driver`。

执行总纲：`/Volumes/AI-WorkSpace/Obsidian/Obsidian Vault/01-项目/ATK YOGO 75 PRO 自定义驱动/03_执行/开发执行总纲.md`。
每轮先读取总纲，完成后由主负责人更新实际改动、验收、未完成项和下一步。证据及可阅读项目文档归入同一 Vault 项目。

- 使用 Apple Swift 6.4 工具链、Swift 6 语言模式、SwiftUI/AppKit、SwiftPM；运行 `swift --version`、`swift build`、`swift test`。
- 普通设备发现与读取不启动动态灯光或写入配置。原厂固件保留，蓝牙不做控制。2.4G 1.26/协议 3 已实测双通道及恢复；长期可靠性和物理断连仍需验证。
- AGY 或其他协作者按总纲明确任务、基线和允许编辑路径使用独立工作树；避免同时占用 HID 写入。交回 diff/commit、验证命令、结果和未验证项，由 Codex 复核集成。
- `probes/` 是历史硬件验证入口；应用代码和 CLI 共用核心与 HID 适配库，不调用探针进程。
