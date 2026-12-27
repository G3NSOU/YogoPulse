# YogoPulse

**专为 ATK YOGO 75 PRO 打造的原生 macOS 自定义驱动、AI Agent 桌面信号灯与灯效工作室。**

![Version](https://img.shields.io/badge/Release-v1.3.0-0A84FF)
![macOS](https://img.shields.io/badge/macOS-15%2B-000000?logo=apple)
![Swift](https://img.shields.io/badge/Swift-6.4%20Strict%20Concurrency-F05138?logo=swift)
![Dependencies](https://img.shields.io/badge/Dependencies-Zero-34C759)
![License](https://img.shields.io/badge/License-MIT-blue)
![Hardware](https://img.shields.io/badge/Hardware-ATK%20YOGO%2075%20PRO%20(FW%201.26)-7A5AF8)

> **下载安装（macOS 15.0+ · Apple Silicon）**：前往 **[GitHub Releases](https://github.com/G3NSOU/YogoPulse/releases)** 下载最新版 `YogoPulse-v1.3.0-macOS-arm64.dmg`（或 `.zip`），拖入「应用程序」即可使用（同步归档历史版本 `v1.2.2` / `v1.2.1` / `v1.2.0` / `v1.1.0` / `v1.0.0`；完整变更见 **[CHANGELOG.md](CHANGELOG.md)**）。开源版本未走 Apple 公证，如首次打开提示“无法验证开发者”，在终端执行 `xattr -cr /Applications/YogoPulse.app` 即可解除隔离；如需自建并固定 TCC 权限，请参考下方 [本地签名证书说明](#关于本地签名证书与-tcc-权限)。  
> **作者 / 出品**：**G3NSOU** · **杭州九宸幻映文化传媒有限公司**（Hangzhou Jiuchen Huanying Culture Media Co., Ltd.）  
> **开源协议**：MIT License — **非常欢迎 Fork 本仓库，自由拓展、优化功能、适配更多硬件或 AI Agent，与社区共同维护。**

<p align="center">
  <img src="docs/screenshots/04-overview.png" alt="YogoPulse 主控制台概览" width="92%" />
</p>

<p align="center">
  <img src="docs/screenshots/01-welcome.png" alt="YogoPulse 首次使用欢迎页" width="59%" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/03-menubar-control-center.png" alt="YogoPulse 菜单栏液态玻璃控制中心" width="31%" />
</p>

---

## v1.3.0 核心更新

- **原厂灯光全功能接管 & 双模式「灯效工作室」**：
  - 落地 `0x14 / 0x15` 64B 全量持久化写事务引擎 `OnboardSettingsTransaction`（严格保留 Logo / 侧灯 / 深睡眠 / LCD / 未知尾字节；强制「停流 → 备份至 `backups/`（最多保留 30 份自动轮转）→ 写入 → 逐字节校验（不一致自动回滚）→ 刷新引擎基线」；拖动滑块实时预览、松手 400ms 防抖合并写 `0x15`，严禁连续刷写 Flash）。
  - 「灯效工作室」顶部引入 `.primaryNav` 胶囊主导航 **「原厂板载 / 自定义动画」**：
    - **主背光（84 键）**：支持官方中文名与交互/全彩分类（21 种预设 + 自定义 `253` + 音乐律动说明）、Active-Low 右上角开关与 7 档官方速度滑块；`253` 自定义模式支持画笔/吸管/擦除逐键涂色、200ms 防抖 **实时同步**（`0x22 / 0x23`）以及本机软件保存的 **5 槽静态背光（`#1`–`#5`）**。
    - **点阵屏（6×6）**：支持 12 种预设实拍对齐预览与共享 Metal 24 棱乳白长虹玻璃预览；自定义模式 `6` 内置 **5 槽静态点阵（`#1`–`#5`）** 及 `0x3A / 0x3B` 读写（含 Flash 落盘校验重试）；双向对齐 ATK HUB 点阵亮度公式（`0...255` 向上取整）并修复 1%–3% 低亮度 RGB565 发黑截断。
  - 「自定义动画」模式新增 **「存入原厂静态槽」** 互通菜单，可将当前帧 6×6 点阵或 84 键配色一键送入原厂自定义槽位。
- **「板载性能与休眠管理」可读写控制卡 & 同步刷新**：设置页升级为可读写控制卡，支持全键 NKRO / 6 键无冲、Mac / Windows 档位、锁 Win 键、WASD 与方向键互换、Smart SpeedX 低延迟扫描（0ms / 2ms）、无线休眠时长与一键还原备份；每 15 分钟电量采集与手动刷新同步拉取最新 64B 原厂配置。
- **2.4G 自适应 `6–20 FPS` 流畅引擎 & 根治高负载卡顿/卡键**：
  - 基于固件 `1.26` `0x3C / 0x2E` 原生按偏移量局部更新显存，落地最小脏区间差分发包与单包 2B 看门狗保活——实机 `wireless-bench` 证明 2.4G 下 **点阵减包 62%–64%、背光减包 78%–82%，单帧 RTT 提速 3×–7×**（2.4G 点阵 20 FPS 实测 `19.94 FPS`，`p50 = 5.43ms`；有线 USB `p50 = 2.00ms`）。
  - 根治主机侧瓶颈：移除每帧 `pending-lighting-recovery.json` 磁盘读与高频 `refreshLogs()` 主线程风暴、隐藏主窗口时暂停 UI 镜像、升级 `.userInteractive` 零分配位掩码键位抑制，并将无线单包超时收紧至 180ms（流中 3 次瞬时超时容错不断流）。
  - 新增闭环 **`WirelessAdaptiveFPSController`**：低负载平滑升至 20 FPS，打字时 400ms 即刻让位、高负载自动退回 6/3 FPS 防吞键卡键；精简控制中心 2.4G 提示条，并在 8 步首次引导第 5 页与设置页补充通俗易懂的说明。
- **有线优先双模自动切换**：新增 `WiredPreferredTransportPolicy` 渐进退避重连，解决切换 2.4G 后偶发停留在「有线未连接」的问题，始终保持有线优先与无线自动回落。
- **全键七色分色白平衡校准 & 原厂下发校色**：锁定实调 **「粉孤岛轴」** 预设（`1.00 / 0.35 / 0.35`）；设置页升级 7 色分色预览（F 行白 · 数字红 · Q 黄 · A 绿 · Z 青 · Space 蓝 · 最右列紫）与 15 秒「全键七色分色测色」，原厂 `0x15 / 0x23` 下发自动应用校准、画板始终显示干净原色。
- **体验与工具完善**：控制中心与概览页新增橙色暂停/继续推流按钮、修复 Codex/AGY Plan 模式 `awaitingUser` Hook 误收口、默认失败/取消告警改为纯红 `RGB(255, 0, 0)` 防 RGB565 偏色、`install-app.sh` 自动建立 `~/.local/bin/yogopulse-cli` 终端软链、`yogopulse-cli` 新增 `wireless-bench` 实机基准（含 `recoveryPending` 安全守卫）；Debug & Release 测试 **`200/200` 全绿零警告**。

<p align="center">
  <img src="docs/screenshots/16-v130-onboard-lighting-studio.png" alt="YogoPulse v1.3.0 原厂板载灯效工作室（253 自定义背光、6 点阵 5 槽与 Metal 乳白长虹玻璃预览）" width="92%" />
  <br />
  <sub>「灯效工作室 · 原厂板载」：全宽 84 键画板（自定义 253 实时同步与 5 槽本地静态图）+ 右下点阵屏 5 槽编辑器与共享 Metal 24 棱乳白长虹玻璃预览</sub>
</p>

<p align="center">
  <img src="docs/screenshots/17-v130-settings-calibration-wireless-onboard.png" alt="YogoPulse v1.3.0 设置与诊断：七色白平衡校准、2.4G 自适应说明与板载性能休眠管理" width="56%" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/18-v130-onboarding-wireless-adaptive.png" alt="YogoPulse v1.3.0 首次引导第 5 页：2.4G 无线自适应与打字避让" width="38%" />
  <br />
  <sub>左：粉孤岛轴 7 色分色白平衡校准、2.4G 自适应 6–20 FPS 档位说明与「板载性能与休眠管理」可读写卡片 · 右：8 步引导新增第 5 页「2.4G 无线自适应与打字避让」</sub>
</p>

---

## v1.2.2 核心更新

- **Codex Hook 信任状态只读检测 & 「Hooks管理」原生 Terminal 图文引导**：
  - 适配新版 Codex 的 `~/.codex/config.toml` `[hooks.state]` 逐条 `trusted_hash` 安全白名单机制，只读检测 10 条 YogoPulse 规则的信任状态（严守安全边界，绝不伪造 `trusted_hash`）；`yogopulse-cli hooks status` 新增 `--codex-config <path>`，未放行时以橙色状态胶囊明确提醒。
  - 将「双源 Hook 安全管理」更名为 **「Hooks管理」**（便于后续扩展更多 Agent Hook），并在 Codex 卡片内置原生 SwiftUI 组件 `CodexHookTrustGuideView`（3 步流程、固定深色 macOS Terminal `/hooks` 示意图、`待信任 / 已信任` 动态状态及一键「复制 codex」「打开终端」按钮）。
- **同一对话单槽收敛（根治单对话亮起一排）**：在 `AIMonitorService` 中，同一 Codex 会话新 `turn_id` 或同一 Antigravity 会话新 `#run-N` 到来时自动取代并清理该会话旧轮次（含残留 `working` / `.failed` / `.completed`），同时拒绝过期乱序回放；不同对话仍完全独立并发显示。
- **Antigravity & Codex Hook 生命周期修复**：修复 Codex `SubagentStop` 误将主轮次标为 `.completed` 锁死终态、修复 Antigravity `Stop` 在 `continuationActive == true` 时误判 `.working` 导致 `/goal` 会话永不收口，并丢弃终态后迟到的 `PostToolUse`、确保续跑 `PreInvocation` 正常递增轮次；Debug & Release 测试 **`179/179` 全绿零警告**。

<p align="center">
  <img src="docs/screenshots/15-v122-hooks-codex-trust-guide.png" alt="YogoPulse v1.2.2 Hooks管理与 Codex 终端信任图文引导（待信任 / 已信任双态）" width="90%" />
  <br />
  <sub>「Hooks管理」Codex 卡片内置原生 SwiftUI 三步流程与 macOS Terminal `/hooks` 示意图（左：待信任 `0/10` 自动展开态 · 右：已信任 `10/10` 可按需展开核查）</sub>
</p>

---

## v1.2.1 核心更新

- **「系统指令」拓展至 4 大分组 13 项原生指令 + 自定义路径动作**：保留原有 `Mac 休眠` 与 `打开 App 应用中心` 100% 向后兼容，新增：
  - **桌面与窗口**：`调度中心`、`当前应用所有窗口`、`显示桌面`（原生调用 `Mission Control.app`，免额外快捷键权限）、`打开 App 应用中心`。
  - **效率与工具**：`截图与录屏工具栏`（`Screenshot.app`）、`静音 / 取消静音`（原生 CoreAudio 切换默认输出设备）、`打开系统设置`。
  - **文件夹与路径**：`下载 / 桌面 / 文稿` 常用目录，以及全新 `KeyboardAction.openPath(path:)`（支持 `~` 路径缩写与原生 `NSOpenPanel` 选择任意文件夹/文件）。
  - **电源与锁屏**：`立即息屏`、`锁定屏幕`（已授权辅助功能发送 `⌃⌘Q`，否则安全回退立即息屏）、`Mac 休眠`。
- **「系统指令」改回分组原生下拉框 & 快捷键菜单体验精修**：将「系统指令」由胶囊滑块改回带 `Section` 分组的原生 `Picker` 下拉框（选中「打开指定文件夹 / 文件…」后展开常用目录快捷按钮与路径选择器）；搭配原生按键采集框 `ShortcutRecorderField` 与 5 大类常用快捷键二级菜单预设（macOS 系统 / 办公与通用 / Photoshop / Final Cut Pro / 开发与效率），Debug & Release 测试 **`174/174` 全绿零警告**。

<p align="center">
  <img src="docs/screenshots/13-v121-system-command-dropdown.png" alt="YogoPulse v1.2.1 系统指令 4 大分组下拉菜单" width="48%" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/14-v121-shortcut-presets-submenu.png" alt="YogoPulse v1.2.1 快捷键采集框与 Final Cut Pro 二级预设菜单" width="48%" />
  <br />
  <sub>左：「系统指令」改回分组原生下拉框（13 项原生指令 + 打开指定文件夹/文件） · 右：按键采集框与 5 大类常用快捷键分级二级菜单（展开 Final Cut Pro 示例）</sub>
</p>

---

## v1.2.0 核心更新

- **零断流 `0x30` 电量读取与 15 分钟低频节能采集**：针对固件 `1.26` 新增 `HIDRequest.responseBody(from:minimumPayloadCount:)` 专门解析 `0x30 power_info`；活跃灯效推流期直接复用已打开 `HIDSession` 串行读电量（不断流、零闪灯、不抢锁），空闲态经 `DeviceOperationLock` 短连释放，遇忙/休眠/待恢复自动跳过不重试。按 **上线/切通道/唤醒延迟 1.5s → 后台每 15 分钟（900s）→ 打开控制中心仅无缓存补采 → 手动刷新 2s 防抖** 运行。
- **等宽菜单栏低电量红底图标 & 无底板光学居中刷新按钮**：顶部菜单栏维持 `NSStatusItem.squareLength`（不显示数字、不增加宽度），未充电且电量 ≤ 15% 时在圆角矩形底部内缘绘制醒目的红色见底指示条（外观缓存，零 KVO）。控制中心头部与概览顶部新增电量状态与去底板的纯 `arrow.clockwise` 手动刷新按钮，并按回环圆心垂直光学居中（10pt `y: -1.0` / 11pt `y: -1.1`）。
- **58 字段板载硬件只读状态 & 中文模式名**：「设置与诊断」新增「板载硬件状态（只读）」卡片，展示档位、电量、背光/点阵开关与中文模式名、亮度/速度、全键无冲 (NKRO)、低延迟扫描、系统模式、锁 Win / WASD 互换与无线休眠时长；「概览 → 设备与固件」同步中文化。
- **侧键与旋钮图文引导 & 实机已验证的一键板载配置**：首次使用引导升级为 **7 步**（第 6 步新增 M1/M2 与旋钮 → `Num 0/1/4/5/6` 图文指引），「按键与场景」同步内置可折叠指引卡片；支持二次确认的一键配置与一键还原原厂（先停灯恢复 → 备份 384B 普通层至 `backups/` → 分片写 `0x1B` → `0x1A` 回读校验 → 异常自动回滚 → 同步主机绑定），已实测通过并撤掉「实验性 / 候选」标注。
- **动作编辑重排、系统指令、按键采集框与分类快捷键预设**：
  - 移除常驻快捷预设行，动作类型排序调整为 **`打开应用 → 系统指令 → 快捷键 → 切换场景 → 点阵亮度`**；新增 `Mac 休眠`（`pmset sleepnow`）与 `打开 App 应用中心`（优先 macOS 26 `Apps.app`，兼容回退 macOS 15 `Launchpad.app`）。
  - 用原生 **按键采集框（`ShortcutRecorderField`）** 替代原下拉框，点击即可录入任意单键（如 `[` `]` `←` `→` `Space` `Esc`）或组合键并防误触发（底层 `MacKeyCodeCatalog` 提供双向 `virtualKeyCode ↔ HID Usage` 映射，预留 `v1.4` 板载改键复用）。
  - 新增 5 大类 **`ShortcutPresetCatalog` 常用快捷键预设**：**macOS 系统**、**办公与通用**、**Photoshop**（画笔大小/硬度、画布旋转/抓手/缩放、新建图层、自由变换）、**Final Cut Pro**（播放/暂停、指针 ±1/±10 帧、时间轴缩放/适合窗口、剪切、刀片/选择/标记）与 **开发与效率**。
- **只读 CLI 探针与跨机 Hook 路径解析**：`yogopulse-cli` 新增 `battery [wired|wireless]` 与 `onboard-dump [wired|wireless] [--out <file.json>]`（单会话容错导出全块只读数据与槽 `46/47/112–114` 巡检），优化 `HookConfigManager` 优先解析当前 `Bundle.main` 内 `yogopulse-cli` 路径。Debug & Release 测试 **`173/173` 全绿零警告**。

<p align="center">
  <img src="docs/screenshots/09-v120-menubar-battery.png" alt="YogoPulse v1.2.0 菜单栏控制中心电量与光学居中刷新按钮" width="32%" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/12-v120-onboarding-sidekey-guide.png" alt="YogoPulse v1.2.0 首次使用引导第 6 步：侧键与旋钮映射图文指引" width="60%" />
  <br />
  <sub>左：332pt 液态玻璃控制中心新增电量胶囊与无底板光学居中刷新按钮 · 右：7 步引导新增侧边双键与旋钮（Num 0/1/4/5/6）图文指引及一键配置/还原</sub>
</p>

<p align="center">
  <img src="docs/screenshots/10-v120-controls-shortcut-recorder.png" alt="YogoPulse v1.2.0 按键与场景：动作类型重排、按键采集框与分类快捷键预设" width="49%" />
  &nbsp;
  <img src="docs/screenshots/11-v120-settings-onboard-readonly.png" alt="YogoPulse v1.2.0 设置与诊断：板载硬件状态只读卡片与实时电量采集" width="49%" />
  <br />
  <sub>左：按键动作编辑重排、原生按键采集框与 5 大类常用快捷键预设菜单 · 右：设置页「板载硬件状态（只读）」卡片、实时充电电量与结构化低频采集日志</sub>
</p>

---

## v1.1.0 核心更新

- **三层正交实景键盘 & 共享 Metal 24 棱乳白长虹玻璃**：概览页与按键与场景页固定采用实景键盘（CNC 银色外壳层 + 键井硬裁剪的实时 RGB 键缝发光层 + 透明缝隙 PBT 键帽层，外轮廓阴影严格限定至静态外壳单层杜绝移动黑影），右上角点阵屏内嵌共享原生 Metal (`MTKView`) 24 棱乳白磨砂长虹玻璃折射着色器（静态开窗 `~0%` CPU、30 FPS 动态 `~6%` CPU、深浅色外观切换自动释放另一套贴图缓存）。
- **V3 比例 2D 画板与单图 `YOGO 75` 标志**：对齐官方 V3 建模几何重绘右侧控件列（同心旋钮环、放大固定 `22pt` 的 `↺ / ↻` 按钮、黑白双侧键与四角螺丝 6×6 点阵），右下角导出纯白透明底单图 `yogo75-badge.png`（`512×84`），任意窗口缩放零文字漂移。
- **单点阵「AI 与小组件」工作台**：将原有 3 个分散的点阵窗合为唯一 **`176×176`「点阵屏预览」**，主导航 **`实时 / AI 样式 / 输入法`** 提至卡片右上角强调色胶囊，状态胶囊与 **`画板 / 实景`** 下沉至点阵下方，9 个配色块对称排布为 `3×3` 语义分组；仅 `AI 样式` 开启 30 FPS 预览。
- **全应用统一液态玻璃胶囊滑块**：新增纯 SwiftUI 三档 `CapsuleSegmentedControl`（`.primaryNav` / `.regular` / `.compact`，带 `matchedGeometryEffect` 弹性滑块），全应用 12 处旧分段控件清零；两页「点阵屏预览」与点阵悬停图标统一固定为九宫格 `square.grid.3x3`。
- **灯效工作室零跳动切换 & 全黑起止背光**：顶部整机画布锁死 `2000/760` 固定宽高比与常驻 `24pt` 状态栏+滑块，下方点阵内框锁死 `196×196`，切换 `画板 ↔ 实景` 零像素位移；全部背光动画统一全黑起止平滑淡入淡出（单测覆盖，**`162/162` 全绿**）。

---

## 目录

- [v1.3.0 核心更新](#v130-核心更新)
- [v1.2.2 核心更新](#v122-核心更新)
- [v1.2.1 核心更新](#v121-核心更新)
- [v1.2.0 核心更新](#v120-核心更新)
- [v1.1.0 核心更新](#v110-核心更新)
- [更新日志 (CHANGELOG.md)](CHANGELOG.md)
- [项目定位与硬件边界](#项目定位与硬件边界)
- [完整功能矩阵](#完整功能矩阵)
- [系统架构与模块划分](#系统架构与模块划分)
- [底层 HID 1.26 厂商协议参考](#底层-hid-126-厂商协议参考)
- [构建、签名、测试与安装](#构建签名测试与安装)
- [CLI 工具 `yogopulse-cli`](#cli-工具-yogopulse-cli)
- [开发者二次开发与 Fork 扩展指南](#开发者二次开发与-fork-扩展指南)
- [隐私、安全与数据边界](#隐私安全与数据边界)
- [开源协议与版权署名](#开源协议与版权署名)

---

## 项目定位与硬件边界

YogoPulse 是零第三方依赖、纯原生 Swift 6.4（AppKit + SwiftUI + Metal + IOKit HID + Carbon HIToolbox + CoreGraphics）编写的 macOS 驱动与桌面状态伴侣。无需打开网页驱动，即可精细协同 ATK YOGO 75 PRO 的 **右上角 6×6 点阵屏、84 键全键背光、旋转编码器（旋钮）与黑白双侧键**。

### 目标硬件与三层设备隔离机制

| 项目 | 规格 |
| :--- | :--- |
| 目标型号 | **ATK YOGO 75 PRO**（含固件 `1.26`，84 键 + 6×6 点阵 + 旋钮 + 双侧键） |
| USB VID | `0x373B` |
| PID（有线 USB / 2.4G 接收器） | 有线：`0x119B` · 2.4G Dongle：`0x11FF` |
| 厂商 HID 接口 | `usagePage = 0xFF60`, `usage = 0x61` |
| 非 PRO / 减配型号处理 | **严格拒绝接管** |

为防止误向他牌键盘或 YOGO 75 减配版（无 6×6 点阵屏/旋钮版本）发送厂商控制报文，驱动在三层实施硬隔离：

1. **VID / PID / Usage 过滤**：仅枚举 `0x373B` 且暴露 `0xFF60 / 0x61` 的目标接口；
2. **`0x12` 硬件能力探针校验（`YogoDeviceInfo`）**：必须同时满足 `productID ∈ {0x119B, 0x11FF}`、`dotMatrixRows == 6`、`dotMatrixColumns == 6` 且 `payload[37] == 1`；通过 2.4G 接收器通信时，校验 `0x12` 返回的真实键盘有线 PID（`0x119B`）与 6×6 能力位；
3. **UI 空态与不兼容提示**：当只检测到不具备完整能力的 ATK 设备时，`DeviceTransportMonitor.detectedUnsupportedATKDevices()` 会在概览页与菜单栏控制中心友好提示，绝不写入任何 HID 报文。

---

## 完整功能矩阵

### 1. 菜单栏液态玻璃控制中心（Control Center）

- 启动默认为无 Dock 图标的 `.accessory` 菜单栏常驻应用；使用缓存化的纯单色 6×6 Template 图标（避免 `NSStatusItem` `effectiveAppearance` KVO 引起的 CPU 死循环），并在有活跃 AI 任务或待确认状态时给出轻量微指示。
- 弹出面板采用 macOS **Liquid Glass** 质感（宽约 300–320pt）：
  - **顶部状态头**：实时 6×6 点阵微缩镜像、有线 / 2.4G 连接胶囊、会话活跃或存在待恢复快照时出现一键停止/恢复按钮；
  - **点阵屏亮度滑块**：拖动 60fps 实时预览、松手落盘，左侧按钮一键静音/恢复亮度；
  - **2×2 控制中心磁贴**：AI 监控（含任务数角标）、按键动作（含权限状态小点）、输入法角标、打扰策略快切；
  - **动态焦点条**：有活跃 AI 任务时显示焦点任务与一键跳窗/消警；空闲时支持快速切换场景；异常时才浮出待恢复告警。
- 底部极简操作栏支持一键打开控制台（`⌘,`）与优雅退出（退出前自动恢复原厂配置）。

<p align="center">
  <img src="docs/screenshots/03-menubar-control-center.png" alt="菜单栏液态玻璃控制中心实机截图" width="360" />
  <br />
  <sub>菜单栏 332pt 液态玻璃控制中心：实时 6×6 微缩镜像、2×2 功能磁贴、点阵亮度滑块与 AI 焦点动态条</sub>
</p>

### 2. 主控制台五大分区与首次使用 6 页图文引导

主窗口采用 `NavigationSplitView` 固定侧边栏布局（最小窗口 `960×640`，最大阅读宽度 `1080pt`，全面适配浅色/深色模式），包含：

1. **概览（Overview）**：固定采用**三层正交实景键盘画布**（CNC 银色外壳层 + 键井硬遮罩裁剪的实时 84 键缝 RGB 叠加发光层 + 透明缝隙 PBT 键帽层，配共享 Metal 乳白磨砂 24 棱长虹玻璃点阵屏、独立旋转旋钮与 2.5D 按压反馈的黑白双侧键）。
2. **按键与场景（Controls & Scenes）**：固定在实景键盘画布上点选控件配置单击/双击/长按动作、学习触发键、管理前台 App 自动场景切换，以及与概览页等高对齐的输入监控/辅助功能双权限状态条。
3. **灯效工作室（Lighting Studio）**：顶部全宽无框整机画布（默认**画板**，固定 `2000/760` 宽高比与常驻 `24pt` 状态栏，右下角 `画板 / 实景` 胶囊切换零跳动），第二行并排固定 `196×196` **「点阵屏预览」**（固定九宫格图标 `square.grid.3x3`，默认**画板**，支持切换乳白磨砂长虹玻璃**实景**）与通道/画笔工具卡，底部配备关键帧时间轴、多作品素材库 CRUD 与导入导出、84 键扫灯校对及与实体键盘实时同步的预览模式。
4. **AI 与小组件（AI & Widgets）**：合并为顶部唯一 **`176×176`「点阵屏预览」工作台**，右上角强调色胶囊主导航 **`实时 / AI 样式 / 输入法`**，点阵下方显示状态胶囊与 `画板 / 实景` 切换（默认**画板**）；下方配备对称 `3×3` 来源与状态配色网格、折叠式自定义动画绑定，以及等高对齐的「旋钮 AI 联动规则」与「Hooks管理」。
5. **设置与诊断（Settings）**：默认打扰策略（Plan A / 双通道 / 纯点阵）、点阵屏亮度与全局快捷键绑定、粉孤岛轴背光 RGB 白平衡校色、开机启动（`SMAppService`）、结构化日志筛选与诊断 JSON 导出、以及「关于 YogoPulse」与重开引导入口。

**首次打开引导（`OnboardingView.swift`）**：全新安装或首次升级到含 `hasCompletedOnboarding` 字段的版本时自动弹出 6 页图文并茂教程（欢迎、四大核心硬件能力、AI 信号灯实时预览、工作室/输入法角标与优先级阶梯、交互式双权限授权、菜单栏常驻与开源署名），支持点击步骤点跳转、随时「跳过引导」，完成后自动落盘不再打扰。

<p align="center">
  <img src="docs/screenshots/01-welcome.png" alt="首次使用引导欢迎页" width="48%" />
  &nbsp;
  <img src="docs/screenshots/02-onboarding-hardware.png" alt="首次使用引导硬件能力总览" width="48%" />
  <br />
  <sub>左：新版对称 Hero 展示台与 3 列磨砂特性条 · 右：官方 VIA 物理键位四大超能力总览</sub>
</p>

<p align="center">
  <img src="docs/screenshots/04-overview.png" alt="YogoPulse 概览页实机截图" width="88%" />
  <br />
  <sub>概览页：三层正交 V3 实景键盘（键井硬裁剪背光发光 + 共享 Metal 24 棱乳白长虹玻璃点阵）、点阵亮度快捷条与三列状态卡片</sub>
</p>

### 3. 双源 AI Agent 状态联动（Codex & Antigravity）

- **双通道事件摄入**：
  - **Antigravity Hooks**：写入 `~/.gemini/config/hooks.json` 的独立命名空间 `"yogo-pulse"`，严格备份并逐字段保留 `orca-status` / `Memmy` 等第三方条目；
  - **Codex Hooks & JSONL Watcher**：同时支持 `~/.codex/hooks.json` 独立 `yogopulse-cli event` 条目与 `CodexSessionWatcher` 增量日志读取，严格保留全部已有非 Yogo 条目；
  - **原子事件总线（`ai-events.ndjson`）**：默认上限 **2 MB**（`HookEventIngestion.defaultMaxNDJSONBytes`），超限通过 `Darwin.rename` 原子轮转；`AIEventStreamWatcher` 通过 `systemFileNumber` (inode) 追踪无缝排空旧文件尾部再切入新文件，杜绝事件丢失。
- **精细化视觉语义（`AIMultiTaskMatrixRenderer`）**：
  - 默认 **居中图标（`centeredIcon`）6×5 赛博波纹**，有线 USB 下推荐帧率 **30 FPS** 丝滑流畅；
  - **Antigravity 运行中**：蓝白赛博波纹；**Codex 运行中**：紫白赛博波纹；支持在控制台自定义主色（`centeredRippleCustomColor`）；
  - **等待确认（`awaitingUser`）**：支持 `awaitingApprovalAfter`（如 Antigravity `BypassSandbox: true` 工具调用触发 **1.5s** 防抖升级为暖琥珀提醒），按下旋钮可一键跳窗并消警；
  - **配额 / 失败（`failed`）**：识别 `quota_exceeded` / `insufficient_quota` 等状态，切为高醒目红灯；
  - **完成（`completed`）**：右→左青绿波纹（`RGB(0, 235, 175)`）扫过并自动退回下层或原厂；
  - 同样支持 **多任务按行看板（6 任务）** 与 **3×3 九宫格角标（9 任务）** 布局。

<p align="center">
  <img src="docs/screenshots/07-ai-widgets.png" alt="AI 与小组件页面实机截图（实时通道）" width="49%" />
  &nbsp;
  <img src="docs/screenshots/07b-ai-style-fluted.png" alt="AI 与小组件页面实机截图（AI 样式 + 实景长虹玻璃）" width="49%" />
  <br />
  <sub>左：统一单点阵工作台（实时通道 + 3×3 语义配色网格 + 等高工具卡） · 右：AI 样式通道开启「实景」共享 Metal 乳白长虹玻璃预览</sub>
</p>

### 4. 旋钮与双侧键多手势引擎

- 使用 `InputActionPipeline` + `GestureRecognizer` 识别单击（`singlePress`）、双击（`doublePress`）与长按（`longPress`）；
- 支持 `openApplication`、自定义快捷键（`shortcut`）、切换场景（`switchScene`）与点阵屏亮度步进调节（`adjustDotMatrixBrightness`）；
- 支持按前台应用 `bundleIdentifier` 自动切换 `SceneProfile`，并允许用户通过 `BoundTriggerKeySuppressor`（`CGEventTap`）精确抑制已绑定的小键盘 / F13–F24 / PrtSc / Insert / Menu 触发键，避免按键字符误输入到编辑器或聊天框。

<p align="center">
  <img src="docs/screenshots/05-controls-scenes.png" alt="按键与场景页面实机截图" width="88%" />
  <br />
  <sub>按键与场景：实景 V3 键盘画布、放大固定 22pt 的 ↺/↻ 旋钮按钮、对齐权限条与统一胶囊滑块</sub>
</p>

### 5. 灯效工作室与多动画素材库

- `LightingLibrary` 复用 `LightingAnimation` / `LightingFrame` / `YogoConfiguration` 统一契约，支持多作品稳定 UUID、增删改查、复制、单作品与整库 JSON 导入导出、几何/ID 冲突校验、原子写入与损坏备份回滚；
- 支持自动无损迁移旧版单文件 `actions.json` 与 `lighting-animation.json`；
- 内置 `KeyLayoutScanner`：对照固件 `1.26`（`0x24896`）6×16 矩阵与官方 VIA 布局，逐行/逐键扫描核验全部 84 颗 LED，并在 UI 显式提示旋钮（5,6）与双侧键（2,14 / 2,15）在固件矩阵中为 `255`（不在 `0..<84` 索引内）；
- 速率自适应限流：**有线 USB 最高 30 FPS**，**2.4G 纯点阵最高 6 FPS**，**2.4G 含背光联动限幅 3 FPS**。

<p align="center">
  <img src="docs/screenshots/06-lighting-studio.png" alt="灯效工作室页面实机截图" width="88%" />
  <br />
  <sub>灯效工作室：V3 比例 2D 画板（单图 YOGO 75 标志）、零跳动画板/实景切换、固定九宫格「点阵屏预览」与胶囊画笔工具</sub>
</p>

### 6. 6×6 输入法状态指示小组件

- 纯 Apple **Carbon HIToolbox** 实现（`TISCopyCurrentKeyboardInputSource` + `kTISNotifySelectedKeyboardInputSourceChanged`），**零击键记录、零输入监控依赖**；
- `InputMethodClassifier` 精准识别简体/繁体中文输入法（包含英文子模式判断）、英文/ABC 与其他语言，渲染高对比度 6×6 「**中**」（红）/「**A**」（青蓝）/「**?**」（浅紫灰）角标；
- 支持「切换时瞬时提示 **1.5s** 后自动恢复（默认）」与「常驻显示」两种模式，位于 `LightingLayerPriority.widget` 层级，自动让位给旋钮反馈与 AI 看板。

### 7. 粉孤岛轴 RGB 白平衡校色 & 点阵屏亮度快捷键

- `BacklightColorCalibration` **仅作用于 84 键全键背光（`0x2E`）**，绝不影响无遮挡的 6×6 点阵屏（`0x3C`）；
- 内置实测校准预设：
  - **标准直出**（`1.00 / 1.00 / 1.00`）
  - **粉孤岛轴**（`1.00 / 0.27 / 0.27`，修正半透轴体导光偏蓝紫问题）
  - **茶灰/深色键帽**（`1.00 / 0.72 / 0.65`）
  - **自定义滑块**（拖动 60fps 实时上机，松手持久化）
- `DotMatrixBrightness` 仅缩放 `0x3C` 点阵像素，不影响全键背光；`DotMatrixBrightnessShortcutConfig` 支持 **Mac mini 无内建显示器场景**将闲置 `F1 / F2`、系统亮度键或自定义组合键绑定为点阵屏亮度调节。

<p align="center">
  <img src="docs/screenshots/08-settings.png" alt="设置与诊断页面实机截图" width="88%" />
  <br />
  <sub>设置与诊断：Plan A 打扰策略、点阵亮度与快捷键映射、统一胶囊预设的粉孤岛轴 RGB 白平衡校色（1.00 / 0.27 / 0.27）</sub>
</p>

### 8. 防板载 Flash 磨损长生命周期会话与跨通道恢复

- `LightingSessionStateMachine` 仅在 `idle → active` 时读取一次 `0x14` 快照并写入 `pending-lighting-recovery.json`；
- 动画期间全程走纯 RAM 视频流指令（`0x3C` / `0x2E`），**绝不频繁写 `0x15` 闪存**；静态帧自动去重，仅按 `0.25s` 刷新间隔喂看门狗（低于固件 `1.26` 约 `0.5s` 的熄屏看门狗）并每 `2s` 发送 `0x10` 心跳保活；
- 启动点阵流时若原厂 `dotDisplayMode != 0`（如固件 `1.26` 交互模式），自动发一次纯 RAM `0x3D` 静默原厂底图并重绘 `0x3C`；
- **有线 ↔ 2.4G 同序列号跨通道恢复**：当用户在灯效会话期间从有线切换到 2.4G（或反向），支持在序列号匹配前提下执行 **`56B ↔ 64B`** 安全恢复，保留 2.4G 独有的尾部 `56..<64` 字节；退出、拔插、睡眠唤醒与 `SIGKILL` 崩溃后均能自动识别恢复。

### 9. 安全卸载脚本

`scripts/uninstall-app.sh` 提供安全可控的卸载路径：

- `--dry-run`：仅预览操作，不退出进程、不改 Hooks、不删文件；
- `--keep-config`（默认）：移除 `/Applications/YogoPulse.app` 并刷新 LaunchServices，安全卸载 YogoPulse 专属 Hook 条目，保留用户配置与备份；
- `--purge-data`：额外清空 `~/Library/Application Support/YogoPulse`（仍永不删除宿主 `hooks.json` 文件）；
- 若检测到 `pending-lighting-recovery.json` 未恢复，会主动阻断提示（可通过 `--force-pending-recovery` 显式覆盖）。

---

## 系统架构与模块划分

```mermaid
flowchart TD
    subgraph UI["YogoControl (YogoPulse.app)"]
        AppDelegate["YogoAppDelegate<br/>(Accessory / Dock 切换 & About & Onboarding)"]
        Onboarding["OnboardingView<br/>(6 页图文引导 & 权限交互)"]
        MenuBar["MenuBarControlCenterView<br/>(Liquid Glass 控制中心)"]
        Console["MainConsoleView<br/>(5 大分区 & 84键/6×6画布)"]
        Coord["AppCoordinator (@Observable)"]
    end

    subgraph CLI["YogoCLI (yogopulse-cli)"]
        CLIMain["event / hooks / diagnostics / recover"]
    end

    subgraph HID["YogoHID (系统与硬件桥接)"]
        Engine["LightingEngine & Controller"]
        AIMon["AIMonitorService"]
        IMMon["InputMethodIndicatorService<br/>(Carbon HIToolbox)"]
        InputPipe["InputActionPipeline &<br/>BoundTriggerKeySuppressor"]
        Transport["DeviceTransportMonitor &<br/>HIDDeviceReader & Lifecycle"]
    end

    subgraph Core["YogoCore (纯 Swift 领域逻辑 · 无平台 UI 依赖)"]
        Protocol["HIDProtocol & DeviceInfo &<br/>HIDTransportSession"]
        Compositor["LightingLayerStack &<br/>LightingFrame / Animation"]
        Library["LightingLibrary &<br/>UnifiedConfiguration"]
        Adapters["Codex/AGY Adapters &<br/>HookEventIngestion & HookConfigManager"]
        Renderers["AIMultiTaskMatrixRenderer &<br/>InputMethodIndicatorRenderer &<br/>YogoKeyLayout & KeyLayoutScanner"]
    end

    AppDelegate --> Coord
    Onboarding --> Coord
    MenuBar --> Coord
    Console --> Coord
    Coord --> Engine
    Coord --> AIMon
    Coord --> IMMon
    Coord --> InputPipe
    Coord --> Transport
    CLIMain --> Adapters
    CLIMain --> Engine
    Engine --> Protocol
    Engine --> Compositor
    AIMon --> Adapters
    AIMon --> Renderers
    IMMon --> Renderers
    InputPipe --> Library
```

### 六层灯效合成优先级（`LightingLayerPriority`）

每个通道（`6×6 pixels` 与 `84 keys`）独立按优先级仲裁，再经过 `LightingDisturbancePolicy` 过滤决定是否接管全键背光：

| 优先级值 | 图层枚举 | 典型来源 | Plan A（默认）是否允许背光 |
| :---: | :--- | :--- | :---: |
| `60` | `.urgentAlert` | AI 等待确认 / 失败红灯 | ✅ 允许 |
| `50` | `.transientFeedback` | 旋钮调节、点阵亮度反馈 | ❌ 仅点阵 |
| `40` | `.manualPreview` | 灯效工作室预览、扫灯校对 | ✅ 允许 |
| `35` | `.aiCompletion` | AI 任务完成青绿波纹 | ✅ 允许 |
| `30` | `.aiWorking` | AI 任务运行中看板/赛博波纹 | ❌ 仅点阵 |
| `20` | `.widget` | 输入法「中/A」角标 | ❌ 仅点阵 |
| `10` | `.sceneAmbient` | 当前场景常驻氛围动画 | ✅ 允许 |

### 目录结构速览

```text
Yogo75Driver/
├── Package.swift                 # Swift 6.4 Package（零第三方依赖）
├── LICENSE                       # MIT License
├── README.md                     # 本开发者文档
├── Resources/
│   ├── Info.plist                # Bundle 元信息与版权署名（v1.1.0 Build 11）
│   ├── AppIcon.xcassets / .icns  # G1 液态玻璃应用图标
│   └── KeyboardAssets/           # V3 正交分层贴图、closeup-bezel 与单图 yogo75-badge.png
├── scripts/
│   ├── build-app.sh              # 编译、组装与代码签名 YogoPulse.app
│   ├── install-app.sh            # 优雅退出旧实例、覆盖安装并刷新 LaunchServices
│   ├── uninstall-app.sh          # --dry-run / --keep-config / --purge-data 安全卸载
│   └── export-keyboard-assets.py # 从 V3 Blender 只读导出分层贴图、银框特写与单图标志
├── Sources/
│   ├── YogoCore/                 # 协议、状态机、合成器、素材库、渲染器、适配器、配置模型
│   ├── YogoHID/                  # IOKit HID 会话、输入监听、Carbon TIS、AI 监控服务
│   ├── YogoCLI/                  # yogopulse-cli（因 APFS 大小写不敏感，与 GUI YogoPulse 区分）
│   └── YogoControl/              # YogoPulse.app（含 RealisticKeyboardCanvasView、FlutedGlassDotMatrixView、CapsuleSegmentedControl）
└── Tests/
    ├── YogoCoreTests/            # 协议、配置、迁移、素材库、渲染器、全黑起止、轮转等单测
    └── YogoHIDTests/             # 会话状态机、恢复、隔离、稳定性回归测试（共 162/162 全绿）
```

---

## 底层 HID 1.26 厂商协议参考

- **帧头格式**：`[0xAA, cmd, offset_lo, offset_hi, length, seq, 0x00, status/0x00, payload...]`
  - 有线 USB（`0x119B`）：Report Size = **64B**，单包 Payload 上限 = **56B**，配置区长度 = **56B**；
  - 2.4G 接收器（`0x11FF`）：Report Size = **32B**，单包 Payload 上限 = **24B**，配置区长度 = **64B**（尾部 `56..<64` 为无线独有字节，跨通道恢复时务必原样保留）；
  - 成功回包 `bytes[7] == 0x55`。

| 指令 | 方向 | 作用 | 说明 |
| :---: | :---: | :--- | :--- |
| `0x10` | Host → Dev | 开启厂商会话 / 心跳保活 | 会话期间每 `2s` 发送一次 |
| `0x11` | Host → Dev | 结束厂商会话 | 清理与退出时调用 |
| `0x12` | Host ← Dev | 读取设备信息（39B） | 头部 `0xAA 0xBB`；`[2..3]` VID、`[4..5]` PID、`[6..7]` FW、`[33]`/`[34]` 点阵行列、`[37]` 点阵启用位 |
| `0x14` | Host ← Dev | 读取灯效配置快照 | 有线 56B / 2.4G 64B；`[2]` 背光模式，`[30]` 点阵模式 |
| `0x15` | Host → Dev | 写回灯效配置（写 Flash） | **仅**在恢复或释放背光且固件改写了模式字节时最多写 1 次；有线需补发 offset `56` 的 8B 结束块 |
| `0x2E` | Host → Dev | 84 键背光流（纯 RAM） | 84 × RGB（按硬件索引 `0..<84` 排列） |
| `0x2F` | Host → Dev | 停止 84 键背光流 | 释放背光通道回原厂 |
| `0x3C` | Host → Dev | 6×6 点阵屏流（纯 RAM） | 36 像素 RGB565；固件 `1.26` 存在约 `0.5s` 熄屏看门狗，静态帧需按 `0.25s` 周期续刷 |
| `0x3D` | Host → Dev | 静默/退出点阵模式（纯 RAM） | 将 RAM 中 `dotDisplayMode` 置 `0` 防止原厂互动模式抢画，不写 Flash |

---

## 构建、签名、测试与安装

### 环境要求

- **macOS 15.0+**
- **Apple Swift 6.4+**（Xcode / Command Line Tools）

### 常用命令

```bash
# 1. 运行全量离线单元测试（Debug / Release）
swift test
swift build -c release
swift test -c release

# 2. 构建并覆盖安装 Release 包（自动优雅退出旧进程并刷新 LaunchServices）
./scripts/install-app.sh release --restart

# 如需开发调试包
./scripts/install-app.sh debug --restart

# 3. 严格验签
codesign --verify --deep --strict --verbose=2 /Applications/YogoPulse.app

# 4. 安全卸载（建议先 --dry-run 预览）
./scripts/uninstall-app.sh --dry-run
./scripts/uninstall-app.sh --keep-config     # 默认保留配置与备份
# ./scripts/uninstall-app.sh --purge-data    # 同时删除 Application Support 数据
```

### 关于本地签名证书与 TCC 权限

`scripts/build-app.sh` 会优先查找钥匙串中名为 `YogoPulse Local Dev` 或 `YogoControl Local Dev` 的本地代码签名证书，也支持通过环境变量显式指定：

```bash
YOGO_SIGN_IDENTITY="你的签名证书名或哈希" ./scripts/install-app.sh release --restart
```

使用固定证书签名可避免每次重新编译后 macOS「输入监控」与「辅助功能」授权失效；若钥匙串中未找到证书，脚本会回退到 `ad-hoc (-)` 签名。

---

## CLI 工具 `yogopulse-cli`

安装后位于 `/Applications/YogoPulse.app/Contents/MacOS/yogopulse-cli`（避免大小写不敏感 APFS 下与 GUI 主程序 `YogoPulse` 冲突）：

```bash
# 只读查看当前设备列表、恢复快照与结构化诊断 JSON
yogopulse-cli list
yogopulse-cli diagnostics
yogopulse-cli input-status

# 只读查询特定通道固件与配置字节
yogopulse-cli info wired
yogopulse-cli info wireless

# 管理 Antigravity / Codex 双源 Hooks（安全保留第三方条目）
yogopulse-cli hooks status
yogopulse-cli hooks enable --source all
yogopulse-cli hooks disable --source all
yogopulse-cli hooks uninstall --source all

# 若存在崩溃遗留快照，显式触发安全恢复
yogopulse-cli recover wired
yogopulse-cli recover wireless
```

---

## 开发者二次开发与 Fork 扩展指南

项目刻意将平台无关核心全部收口在 `YogoCore`，非常便于 Fork 后按模块扩展：

1. **接入新的 AI Agent 或工具事件源**：
   - 在 `Sources/YogoCore/AIEvent.swift` 扩展 `AIEventSource`；
   - 参考 `CodexEventAdapter.swift` / `AntigravityEventAdapter.swift` 实现幂等事件适配器（确保重放产生稳定 `id`）；
   - 在 `AIMultiTaskMatrixRenderer.swift` 与 `AILightingStyleConfig` 配置默认代表色；
   - 或直接向 `~/Library/Application Support/YogoPulse/ai-events.ndjson` 调用 `yogopulse-cli event --source custom --event <name> --task-id <id> --title <text>` 零代码接入任意脚本 / CI / 本地大模型！
2. **新增 6×6 点阵屏桌面小组件**（如番茄钟、音频频谱、构建状态）：
   - 实现一个返回 `LightingFrame(pixels: ..., keys: nil)` 的纯渲染器；
   - 在 `LightingEngine` 中以 `LightingLayerPriority.widget`（`20`）注册图层，自动享受与旋钮/AI 看板的让位仲裁及亮度缩放。
3. **扩展按键 / 旋钮动作**：
   - 在 `ActionMapping.swift` 扩展 `KeyboardAction` 枚举并在 `SystemActionExecutor.swift` 实现执行逻辑；
   - 在 `ControlsAndScenesView.swift` 与 `AppCoordinator.actionLabel(_:)` 补齐 UI 描述即可。
4. **适配其他 ATK / QMK / VIA 键盘型号**：
   - 更新 `YogoTransport` 的 VID/PID、帧长与容量定义；
   - 核对 `YogoDeviceInfo`（`0x12`）的能力校验位；
   - 用新键盘的 VIA JSON 替换 `YogoKeyLayout.viaRowWidths` 与物理几何矩形（`dotMatrixFrame`、`rotaryEncoderFrame` 等），即可复用整套等比画布、扫灯工具、灯效工作室和状态机。

---

## 隐私、安全与数据边界

- **100% 本地运行**：无云端服务器、无遥测上报、无第三方 SDK。
- **零击键记录**：输入法角标仅通过 Apple Carbon `TIS` 读取当前输入源元数据；`DeviceInputMonitor` / `BoundTriggerKeySuppressor` 仅响应用户显式绑定的触发键与亮度快捷键，绝不记录或持久化普通输入。
- **配置与数据路径**：全部存于 `~/Library/Application Support/YogoPulse/`（含 `config.json`、`ai-events.ndjson`、`pending-lighting-recovery.json`、`backups/`）。
- **第三方 Hook 零破坏**：`HookConfigManager` 在每次修改前后均校验备份并逐字段断言 `orca-status` 及其他既有 Hook 条目原样保留。

---

## 开源协议与版权署名

本项目采用 **[MIT License](./LICENSE)** 开源发布。

- **作者 / 出品**：**G3NSOU** · **杭州九宸幻映文化传媒有限公司**（Hangzhou Jiuchen Huanying Culture Media Co., Ltd.）
- 欢迎通过 Fork、Issue 与 Pull Request 自由拓展、优化功能、分享创意灯效作品，共同维护！
