# YogoPulse

**专为 ATK YOGO 75 PRO 打造的原生 macOS 自定义驱动、原厂板载控制台、AI Agent 桌面信号灯与灯效工作室。**

![Version](https://img.shields.io/badge/Release-v1.4.1-0A84FF)
![macOS](https://img.shields.io/badge/macOS-15%2B-000000?logo=apple)
![Swift](https://img.shields.io/badge/Swift-6.4%20Strict%20Concurrency-F05138?logo=swift)
![Dependencies](https://img.shields.io/badge/Dependencies-Zero-34C759)
![License](https://img.shields.io/badge/License-MIT-blue)
![Hardware](https://img.shields.io/badge/Hardware-ATK%20YOGO%2075%20PRO%20(FW%201.26)-7A5AF8)

> **下载安装（macOS 15.0+ · Apple Silicon）**：前往 **[GitHub Releases](https://github.com/G3NSOU/YogoPulse/releases)** 下载最新版 `YogoPulse-v1.4.1-macOS-arm64.dmg`（或 `.zip`），拖入「应用程序」即可使用（同步归档历史版本 `v1.4.0` / `v1.3.0` / `v1.2.2` / `v1.2.1` / `v1.2.0` / `v1.1.0` / `v1.0.0`；完整历史变更见 **[CHANGELOG.md](CHANGELOG.md)**）。开源构建采用 ad-hoc 签名（未走 Apple 公证），如首次打开提示“无法验证开发者”，在终端执行 `xattr -cr /Applications/YogoPulse.app` 即可解除隔离；如需自建本地证书并固定 TCC 权限，请参考下方 [本地签名证书说明](#关于本地签名证书与-tcc-权限)。  
> **作者 / 出品**：**G3NSOU** · **杭州九宸幻映文化传媒有限公司**（Hangzhou Jiuchen Huanying Culture Media Co., Ltd.）  
> **开源协议**：MIT License — **非常欢迎 Fork 本仓库，自由拓展、优化功能、适配更多硬件或 AI Agent，与社区共同维护。**

<p align="center">
  <img src="docs/screenshots/04-overview.png" alt="YogoPulse v1.4.0 主控制台概览" width="92%" />
</p>

<p align="center">
  <img src="docs/screenshots/01-welcome.png" alt="YogoPulse v1.4.0 首次使用欢迎页（8 步引导）" width="59%" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/03-menubar-control-center.png" alt="YogoPulse v1.4.0 菜单栏液态玻璃控制中心" width="31%" />
</p>

---

## 当前版本亮点（v1.4.1）

以 **v1.4.1** 为基线，YogoPulse 已全面接管 ATK YOGO 75 PRO（固件 `1.26`）的日常灯光、**Base / Fn 双层板载改键**、**完整板载宏录制与 `0x2D` 写入管理**、性能休眠、电池电量与无线流畅体验，无需再常驻官方网页驱动：

- **完整板载宏录制、步骤编辑与 `0x2D` 安全写入**：「按键与场景」升级为 3 项胶囊 **`主机动作与场景`｜`板载改键`｜`宏管理`**，零额外权限实时录制标准键与左右 8 修饰键（自动补齐未松开防卡键），支持固定/真实延迟、`ShortcutRecorderField` 快捷插入组合、模板创建、30 份备份轮转、`1024 B` 边界校验与 Flash 回读不一致自动回滚。
- **Codex Hook 临时线程抑制 & `workingTimeout` 保护**：精准过滤 Codex 内部 `thread/sample` 等无 `transcript_path` 临时后台线程（消除任务 `Stop` 后误报「取消」与后台静默退出导致的卡死「进行中」），补齐 `Interrupt` 与迟到 `PostToolUse` / `SubagentStop` 终态门控，并将 `.working` 超时独立缩短至 **10 分钟**（`.awaitingUser` 维持 60 分钟）。
- **原生板载改键工作台 & `F16–F20` 自动同步**：支持 Base（`0x1A/0x1B`）/ Fn（`0x1C/0x1D`）双层 **89 个物理槽位**编辑（标准/组合键、多媒体、火力连发、宏绑定与重置/禁用），侧键与旋钮默认升级为 macOS 安全的 **`F16–F20`** 并自动同步主机劫持配置。
- **原厂灯光全功能接管 & 双模式灯效工作室**：通过 `OnboardSettingsTransaction` 安全管理 `0x14 / 0x15`（64B 全量写前备份、逐字节校验与自动回滚），支持主背光 21 预设分类与 `253` 自定义 200ms 实时同步 / 本地 5 槽、点阵屏 12 预设实拍对齐预览与 `6` 自定义 5 槽（`0x3A / 0x3B`），以及「存入原厂静态槽」双向互通。
- **板载性能与休眠管理 & 2.4G 自适应 `6–20 FPS`**：支持 NKRO / 6 键无冲、Mac / Win、锁 Win、WASD 互换、低延迟与休眠时长控制；基于 `0x3C / 0x2E` 最小脏区间差分发包（点阵减包 **62%–64%**、背光减包 **78%–82%**），配合闭环打字 400ms 避让与有线优先双模自动切换。
- **工程质量**：零第三方依赖，Swift 6.4 严格并发，最低 `macOS 15.0+`，Debug & Release 离线测试 **`223/223` 全绿零警告**。历史版本变更请见 **[CHANGELOG.md](CHANGELOG.md)**。

---

## 目录

- [当前版本亮点（v1.4.1）](#当前版本亮点v141)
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

YogoPulse 是零第三方依赖、纯原生 Swift 6.4（AppKit + SwiftUI + Metal + IOKit HID + Carbon HIToolbox + CoreGraphics + CoreAudio）编写的 macOS 驱动与桌面状态伴侣。无需常驻网页驱动，即可精细协同 ATK YOGO 75 PRO 的 **右上角 6×6 点阵屏、84 键全键背光、旋转编码器（旋钮）与黑白双侧键**。

### 目标硬件与三层设备隔离机制

| 项目 | 规格 |
| :--- | :--- |
| 目标型号 | **ATK YOGO 75 PRO**（固件 `1.26`，84 键 + 6×6 点阵 + 旋钮 + 双侧键） |
| USB VID | `0x373B` |
| PID（有线 USB / 2.4G 接收器） | 有线：`0x119B` · 2.4G Dongle：`0x11FF` |
| 厂商 HID 接口 | `usagePage = 0xFF60`, `usage = 0x61` |
| 非 PRO / 减配型号处理 | **严格拒绝接管** |

为防止误向他牌键盘或 YOGO 75 减配版（无 6×6 点阵屏 / 旋钮版本）发送厂商控制报文，驱动在三层实施硬隔离：

1. **VID / PID / Usage 过滤**：仅枚举 `0x373B` 且暴露 `0xFF60 / 0x61` 的目标接口；
2. **`0x12` 硬件能力探针校验（`YogoDeviceInfo`）**：必须同时满足 `productID ∈ {0x119B, 0x11FF}`、`dotMatrixRows == 6`、`dotMatrixColumns == 6` 且 `payload[37] == 1`；通过 2.4G 接收器通信时，校验 `0x12` 返回的真实键盘有线 PID（`0x119B`）与 6×6 能力位；
3. **UI 空态与不兼容提示**：当只检测到不具备完整能力的 ATK 设备时，`DeviceTransportMonitor.detectedUnsupportedATKDevices()` 会在概览页与菜单栏控制中心友好提示，绝不写入任何 HID 报文。

---

## 完整功能矩阵

### 1. 菜单栏液态玻璃控制中心（Control Center）

- 启动默认为无 Dock 图标的 `.accessory` 菜单栏常驻应用；使用等宽 `NSStatusItem.squareLength` 缓存化纯单色 Template 图标（绝不显示电量数字、零 `effectiveAppearance` KVO 死循环）；未充电且电量 **≤ 15%** 时，在圆角矩形图标底部内缘渲染醒目的红色见底指示条。
- 弹出面板采用 macOS **Liquid Glass** 质感（宽 **332pt**，同心连续圆角 `26pt / 16pt`）：
  - **顶部状态头**：实时 6×6 点阵微缩镜像、有线 / 2.4G 通道切换胶囊、紧凑电量胶囊（动态电池图标 + 百分比 + 充电态）与光学居中的无底板 `arrow.clockwise` 手动刷新图标（2s 防抖），以及橙色 **停止 / 继续推流** 按钮；
  - **2×2 控制中心磁贴**：AI 监控（含任务数角标）、按键动作（含权限状态小点）、输入法角标、打扰策略快切；
  - **点阵屏亮度滑块**：与原厂 `0...255` 亮度双向同步（对齐 ATK HUB 向上取整公式）；
  - **动态焦点条**：有活跃 AI 任务时显示焦点任务与一键跳窗/消警；空闲时支持快速切换场景；仅在 `recoveryPending` 异常时浮出待恢复告警。
- 底部极简操作栏支持一键打开控制台（`⌘,`）与优雅退出（退出前自动恢复原厂配置）。

<p align="center">
  <img src="docs/screenshots/03-menubar-control-center.png" alt="菜单栏 332pt 液态玻璃控制中心实机截图" width="336" />
  <br />
  <sub>菜单栏 332pt 液态玻璃控制中心：实时 6×6 微缩镜像、电量胶囊与光学居中刷新按钮、2×2 磁贴、点阵亮度滑块与 AI 焦点动态条</sub>
</p>

### 2. 主控制台五大分区与 8 步首次使用图文引导

主窗口采用 `NavigationSplitView` 固定禁滚侧边栏（最小窗口 `960×640`，最大阅读宽度 `1080pt`，全面适配浅色/深色模式，支持 `⌘1`–`⌘5` 切换）：

1. **概览（Overview）**：顶部实时图层 / 2.4G 自适应帧率 / 电量芯片与推流开关；固定采用**三层正交实景键盘画布**（CNC 银色外壳层 + 键井硬裁剪的实时 RGB 键缝发光层 + 透明缝隙 PBT 键帽层，外轮廓阴影严格限定在静态外壳单层，配共享 Metal 24 棱乳白磨砂长虹玻璃点阵屏）；下方为点阵亮度快捷条与三列状态卡片（「设备与固件」展示中文背光/点阵模式与实时电量）。
2. **按键与场景（Controls & Scenes）**：固定使用实景键盘画布（含固定 `22pt` 的 `↺ / ↻` 旋钮按钮），顶部与概览等高对齐双权限条，内置可折叠的侧边双键与旋钮图文映射指引、一键配置/还原与动作/场景编辑器。
3. **灯效工作室（Lighting Studio）**：顶部 `.primaryNav` 胶囊双模式导航——**「原厂板载」**（全宽接管原厂 84 键背光与 6×6 点阵）与 **「自定义动画」**（保留左侧素材库、关键帧时间轴与 84 键扫灯工具，并支持「存入原厂静态槽」）。两模式均默认使用 **画板** 并保留零跳动的 `画板 / 实景` 切换。
4. **AI 与小组件（AI & Widgets）**：合并为顶部唯一 **`176×176`「点阵屏预览」工作台**（固定九宫格图标 `square.grid.3x3`），右上角强调色胶囊主导航 **`实时 / AI 样式 / 输入法`**，状态胶囊与 `画板 / 实景` 位于点阵下方；下配对称 `3×3` 配色网格及等高对齐的「旋钮 AI 联动规则」与「Hooks管理」。
5. **设置与诊断（Settings）**：默认打扰策略（Plan A / 全通道 / 仅点阵）、点阵屏亮度与全局快捷键、全键七色分色白平衡校准（含 15s 实测阵）、开机启动与 2.4G 流畅度档位及通俗说明、「板载性能与休眠管理」可读写控制卡、结构化日志与诊断 JSON 导出、以及「关于 YogoPulse」与重开引导入口。

**首次使用引导（`OnboardingView.swift`，共 8 步）**：全新安装时自动弹出（可随时点击步骤点跳转、跳过或在设置页重开），依次覆盖：① 欢迎与开源署名 ② 官方 VIA 硬件四大超能力（含粉孤岛轴 `1.00 / 0.35 / 0.35` 与 2.4G `6–20 FPS`）③ AI 信号灯实时预览 ④ 灯效工作室/输入法/优先级阶梯 ⑤ **2.4G 无线自适应与打字避让**（通俗说明）⑥ 交互式双权限授权 ⑦ **侧边双键与旋钮映射指引（支持一键配置与还原）** ⑧ 完成与菜单栏常驻。

<p align="center">
  <img src="docs/screenshots/01-welcome.png" alt="首次使用引导第 1/8 步欢迎页" width="48%" />
  &nbsp;
  <img src="docs/screenshots/02-onboarding-hardware.png" alt="首次使用引导第 2/8 步硬件能力总览" width="48%" />
  <br />
  <sub>左：第 1/8 步对称 Hero 展示台与 3 列磨砂特性条 · 右：第 2/8 步官方 VIA 物理键位四大超能力总览</sub>
</p>

<p align="center">
  <img src="docs/screenshots/18-v130-onboarding-wireless-adaptive.png" alt="首次使用引导第 5/8 步：2.4G 无线自适应与打字避让" width="48%" />
  &nbsp;
  <img src="docs/screenshots/12-v120-onboarding-sidekey-guide.png" alt="首次使用引导第 7/8 步：侧键与旋钮映射图文指引" width="48%" />
  <br />
  <sub>左：第 5/8 步「2.4G 无线自适应与打字避让」通俗说明 · 右：第 7/8 步侧边双键与旋钮映射指引及一键配置/还原</sub>
</p>

<p align="center">
  <img src="docs/screenshots/04-overview.png" alt="YogoPulse 概览页实机截图" width="88%" />
  <br />
  <sub>概览页：2.4G 自适应帧率与电量芯片、三层正交 V3 实景键盘（键井硬裁剪背光 + 共享 Metal 乳白长虹玻璃）、点阵亮度条与三列状态卡</sub>
</p>

### 3. 双模式灯效工作室：原厂板载全接管 + 自定义动画库

- **原厂板载模式（`OnboardLightingStudioView`）**：
  - 全宽 `2000/760` 零跳动整机画布 + 共享 Metal 24 棱乳白磨砂长虹玻璃点阵预览；若 App 实时动画/AI 看板正在推流，提供非阻塞提示条与一键 **「暂停推流以实机查看原厂效果」**。
  - **主背光（84 键）**：右上角开关遵循固件 **Active-Low** 语义（`0` 开 / `1` 关）；内置官方中文模式名（去编号前缀）、交互/默认全彩分类与官方 **7 档速度滑块**（`0 / 17 / 34 / 50 / 67 / 84 / 100`）；选中 **自定义（`253`）** 时展开画笔/吸管/擦除逐键涂色、200ms 防抖 **实时同步**（`0x22 / 0x23`，会话内首次写入自动备份）与本机软件保存的 **5 槽静态背光（`#1`–`#5`，`onboard-backlight-slots.json`）**。
  - **点阵屏（6×6）**：内置 12 种官方预设实拍对齐高帧率动画预览；选中 **自定义（`6`）** 时展开本地 **5 槽静态点阵（`#1`–`#5`，`onboard-dot-slots.json`）** 与 `0x3A / 0x3B` 读写（含 Flash 落盘校验重试与一键还原原图）。
  - **持久化安全事务（`OnboardSettingsTransaction`）**：所有 `0x14 / 0x15` 64B 写操作强制执行「暂停推流并恢复 → 获取跨进程锁 → 读取最新 64B 并原子备份至 `backups/`（最多保留 30 份自动轮转）→ 保留 Logo / 侧灯 / 深睡眠 / LCD / 未知尾字节 → 写入 → 逐字节校验（不一致自动回滚）→ 刷新引擎基线」；拖动滑块仅本地预览，松手 **400ms** 防抖合并写 `0x15`。
- **自定义动画模式（`LightingStudioView`）**：
  - `LightingLibrary` 支持多作品稳定 UUID、增删改查、复制、单作品与整库 JSON 导入导出、几何/ID 冲突校验、原子写入与损坏回滚（自动无损迁移旧版单文件 `actions.json` / `lighting-animation.json`）；
  - 全部背光动画统一为全黑起止平滑淡入淡出，工具栏新增 **「存入原厂静态槽」** 下拉菜单，可将当前帧 6×6 点阵或 84 键配色一键送入原厂自定义槽位；
  - 内置折叠式 `KeyLayoutScanner`：对照固件 `1.26`（`0x24896`）6×16 矩阵与官方 VIA 布局逐行/逐键扫灯核对全部 84 颗 LED，并在 UI 明确提示旋钮与双侧键不在 `0..<84` 背光矩阵内。

<p align="center">
  <img src="docs/screenshots/16-v130-onboard-lighting-studio.png" alt="灯效工作室 · 原厂板载模式（自定义 253 实时同步与点阵 5 槽）" width="88%" />
  <br />
  <sub>灯效工作室 · 原厂板载：全宽 84 键画板（自定义 253 实时同步与 5 槽本地静态图）+ 点阵 5 槽与共享 Metal 24 棱乳白长虹玻璃预览</sub>
</p>

<p align="center">
  <img src="docs/screenshots/06-lighting-studio.png" alt="灯效工作室 · 自定义动画模式" width="88%" />
  <br />
  <sub>灯效工作室 · 自定义动画：左侧素材库、V3 2D 画板（单图 YOGO 75 标志）、关键帧时间轴与「存入原厂静态槽」互通入口</sub>
</p>

### 4. 按键、旋钮、板载改键与场景自动化

- **一键板载配置为 `F16–F20`（零误输数字）**：引导第 7 步与「按键与场景」内置图文指引卡片，支持二次确认的 **「一键配置为 F16–F20」** 与 **「一键还原原厂侧键与旋钮」**（基于 `0x1A / 0x1B` 384B 普通层，先停灯恢复 → 备份至 `backups/` → 仅改写槽 `46 / 47 / 112 / 114 / 113` 为 macOS 安全无字符输出的 **`F16 / F17 / F18 / F19 / F20`**，避开 `F14/F15` 亮度键，即使退出或异常宕机也不再误输数字 → `0x1A` 回读校验与异常回滚 → 同步主机绑定）。
- **原生「板载改键」与「宏管理」工作台（Base / Fn 双层 89 物理槽 + `0x2C / 0x2D` 完整宏录制与写入）**：
  - 顶部 `.primaryNav` 三胶囊自由切换 **`主机动作与场景`｜`板载改键`｜`宏管理`**；进入页面**自动读取**当前硬件键位与宏数据并记录会话基线，顶栏精简为 **`刷新` / `写入键盘` / `还原`**（仅还原至进入页面时配置，离开页面清除缓存）；
  - **全宽键位编辑卡**：支持 `标准 / 组合键`（录制键位、`⌃⌥⇧⌘`、推荐 `F16–F20`、显示已选名称的「常用预设」与默认 **`未启用`** 的「特殊 / 功能键」均实时入草稿，一次点击写入）、`多媒体与办公`（快捷胶囊 + 全分类实时入草稿）、`火力连发键`（平滑单线滑块 + 单槽直写）、`板载宏绑定`（单槽直写 + 自定义宏名选择 + 仅在此页签显示的 **`板载宏预览（0x2C）`**，支持一键跳转编辑）与 `重置 / 禁用`，同时保护槽 `#90` Fn 键并在替换板载宏时给出宽敞预警；
  - **完整「宏管理」工作台（`0x2C / 0x2D`）**：零额外权限实时录制本窗口 `keyDown` / `keyUp` 与左右 8 修饰键（停止自动补齐未松开动作防卡键），支持固定/真实延迟、`ShortcutRecorderField` 快捷追加组合、常用模板（区域截屏/复制粘贴/全选复制）、内联步骤延迟与排序编辑、容量上限 `1024 B` 硬校验、本地自定义宏名持久化与删宏重排、以及停流→30 份备份→`0x2D` 写入→Flash 回读校验→不一致自动回滚；
  - **主机劫持自动同步**：选中已绑定 `M1/M2`/旋钮控件时清晰提示劫持状态，修改为其他独立按键并写入后自动同步更新 `configuration.triggers` 与抑制列表；修改为多媒体/组合键则自动解除旧劫持。
- **多手势与零分配键位抑制**：`InputActionPipeline` + `GestureRecognizer` 识别单击、双击与长按并支持按前台应用 `bundleIdentifier` 自动切场景；`BoundTriggerKeySuppressor` 运行于 `.userInteractive` 独立线程，使用 `UInt64` 位掩码零堆分配精确拦截已绑定的 `F13–F20` / 兼容旧版小键盘 / PrtSc / Insert / Menu 触发键，高负载打字不卡顿。
- **动作类型排序与原生编辑体验**：统一排序为 **`打开应用 → 系统指令 → 快捷键 → 切换场景 → 点阵亮度`**：
  - **系统指令**：分组原生下拉框提供 4 大分组 13 项原生指令（桌面与窗口：调度中心 / 当前应用所有窗口 / 显示桌面 / 打开 App 应用中心；效率与工具：截图与录屏工具栏 / CoreAudio 静音切换 / 打开系统设置；文件夹与路径：下载 / 桌面 / 文稿 + 自定义 `KeyboardAction.openPath` `NSOpenPanel`；电源与锁屏：立即息屏 / 锁定屏幕 / Mac 休眠）。
  - **快捷键**：原生按键采集框 `ShortcutRecorderField` 支持点击直录任意单键或组合键（底层 `MacKeyCodeCatalog` 提供双向 `virtualKeyCode ↔ HID Usage` 映射），并内置 5 大类常用快捷键二级菜单（macOS 系统 / 办公与通用 / Photoshop / Final Cut Pro / 开发与效率）。

<p align="center">
  <img src="docs/screenshots/21-v141-onboard-macro-manager.png" alt="宏管理工作台（实时录制、步骤时间轴与 0x2D 写入）" width="90%" />
  <br />
  <sub>宏管理工作台（v1.4.1）：1024 B 容量徽章、常用模板与槽位绑定胶囊、零权限实时录制、步骤延迟时间轴与安全写入 0x2D</sub>
</p>

<p align="center">
  <img src="docs/screenshots/19-v140-onboard-keymap-standard.png" alt="板载改键工作台（标准 / 组合键与 F16–F20 自动同步）" width="49%" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/20-v140-onboard-keymap-macro.png" alt="板载改键工作台（板载宏绑定与 0x2C 预览）" width="49%" />
  <br />
  <sub>左：板载改键（标准 / 组合键）：自动读取、精简 3 按钮顶栏、劫持提示与推荐 F16–F20 · 右：板载宏绑定页签与 0x2C 8 步宏预览（仅此页签显示）</sub>
</p>

<p align="center">
  <img src="docs/screenshots/05-controls-scenes.png" alt="按键与场景页面实机截图" width="88%" />
  <br />
  <sub>按键与场景：顶部双胶囊导航、实景 V3 键盘画布、22pt ↺/↻ 旋钮按钮与统一 F16–F20 侧键/旋钮一键配置指引卡</sub>
</p>

<p align="center">
  <img src="docs/screenshots/13-v121-system-command-dropdown.png" alt="系统指令 4 大分组原生下拉菜单" width="48%" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/14-v121-shortcut-presets-submenu.png" alt="原生按键采集框与 Final Cut Pro 二级预设菜单" width="48%" />
  <br />
  <sub>左：「系统指令」4 大分组原生下拉框（13 项原生指令 + 打开指定文件夹/文件） · 右：按键采集框与 5 大类常用快捷键二级菜单（展开 Final Cut Pro 示例）</sub>
</p>

### 5. 双源 AI Agent 状态联动与「Hooks管理」

- **双通道事件摄入与隐私边界**：
  - **Antigravity Hooks**：写入 `~/.gemini/config/hooks.json` 独立命名空间 `"yogo-pulse"`，逐字段断言保留 `orca-status` 等第三方条目；
  - **Codex Hooks & JSONL Watcher**：同时支持 `~/.codex/hooks.json` 独立 `yogopulse-cli event` 条目与 `CodexSessionWatcher` 增量读取，严格保留已有非 Yogo 条目；
  - **Codex `[hooks.state]` 信任检测与终端指引**：「Hooks管理」Codex 卡片只读解析 `~/.codex/config.toml` 中 10 条规则的 `trusted_hash` 白名单（绝不自动伪造），未信任时自动展开纯原生 SwiftUI 组件 **`CodexHookTrustGuideView`**（3 步流程、固定深色 Terminal `/hooks` 示意图、`复制 codex` 与 `打开终端` 按钮）；
  - **原子事件总线（`ai-events.ndjson`）**：默认上限 **2 MB**，通过 `Darwin.rename` 原子轮转并按 inode 无缝排空尾部。
- **生命周期收敛与精细化视觉语义**：
  - **同一对话单槽收敛**：同会话新 `turn_id` / `#run-N` 自动取代旧轮次并拒绝过期乱序回放，不同对话独立并发显示；
  - **Plan 模式与子代理修复**：正确识别 Codex / Antigravity Plan 模式停下询问用户时的 `awaitingUser` 等待态，修复 `SubagentStop` 误收口与 `Stop(continuationActive)` 未收口问题；
  - **默认居中图标（`centeredIcon`）6×5 赛博波纹**：有线 USB 推荐 **30 FPS**（AGY 蓝白 / Codex 紫白 / 支持自定义主色）；等待确认（含 AGY `BypassSandbox: true` 1.5s 防抖升级）为暖琥珀提醒；失败/取消默认为纯红 **`RGB(255, 0, 0)`** 避免 RGB565 呼吸偏色；完成为右→左青绿波纹（`RGB(0, 235, 175)`）。同样支持多任务逐行看板（6 任务）与 3×3 九宫格角标（9 任务）。

<p align="center">
  <img src="docs/screenshots/07-ai-widgets.png" alt="AI 与小组件页面实机截图（实时通道）" width="49%" />
  &nbsp;
  <img src="docs/screenshots/07b-ai-style-fluted.png" alt="AI 与小组件页面实机截图（AI 样式 + 实景长虹玻璃）" width="49%" />
  <br />
  <sub>左：单点阵工作台（实时通道 + 3×3 配色网格 + 旋钮规则 + Hooks管理） · 右：AI 样式通道开启共享 Metal 乳白长虹玻璃预览</sub>
</p>

<p align="center">
  <img src="docs/screenshots/15-v122-hooks-codex-trust-guide.png" alt="Hooks管理 Codex 终端信任图文引导（待信任 / 已信任双态）" width="88%" />
  <br />
  <sub>「Hooks管理」Codex 卡片内置原生 SwiftUI 三步流程与 macOS Terminal `/hooks` 示意图（左：待信任自动展开态 · 右：已信任 `10/10`）</sub>
</p>

### 6. 6×6 输入法状态指示小组件

- 纯 Apple **Carbon HIToolbox** 实现（`TISCopyCurrentKeyboardInputSource` + `kTISNotifySelectedKeyboardInputSourceChanged`），**零击键记录、零输入监控依赖**；
- `InputMethodClassifier` 精准识别简体/繁体中文（含英文子模式）、英文/ABC 与其他语言，渲染高对比度 6×6 「**中**」/「**A**」/「**?**」角标；
- 支持「切换时瞬时提示 **1.5s** 后自动恢复（默认）」与「常驻显示」两种模式，位于 `LightingLayerPriority.widget` 层级，自动让位给旋钮反馈与 AI 看板。

### 7. 白平衡校准、2.4G 自适应引擎、板载性能管理与电量采集

- **粉孤岛轴七色分色白平衡校准（`BacklightColorCalibration`）**：
  - 同时作用于实时背光（`0x2E`）与灯效工作室下发原厂背光（`0x15 / 0x23`），读取与画板始终展示干净原色（点阵屏 `0x3C` 保持独立不受影响）；
  - 内置预设：**标准直出**（`1.00 / 1.00 / 1.00`）、**粉孤岛轴**（实调 **`1.00 / 0.35 / 0.35`**）、**茶灰/深色键帽**（`1.00 / 0.72 / 0.65`）与自定义滑块；
  - 新增 **15 秒「全键七色分色测色」**（F 行白 · 数字红 · Q 黄 · A 绿 · Z 青 · Space 蓝 · 最右列紫），支持点击任一色块单独在整把键盘上预览对比（上：逻辑原色 / 下：校准下发色）。
- **点阵屏亮度双向对齐与 Mac mini 快捷键**：
  - 点阵亮度统一为 `0...255` 并对齐 ATK HUB 向上取整公式 `(raw * 100 + 254) / 255`；修复 1%–3% 低亮度 RGB565 发黑截断并保持中性灰白不偏色；
  - `DotMatrixBrightnessShortcutConfig` 支持无内建屏幕 Mac mini 将闲置 `F1 / F2`、系统亮度键或自定义组合键绑定为点阵亮度调节。
- **2.4G 自适应 `6–20 FPS` 流畅引擎 & 有线优先双模自动切换**：
  - `WirelessAdaptiveFPSController` 根据帧耗时与调度滞后闭环动态调节：**轻载纯点阵平滑升至 20 FPS**（含背光 6 FPS），**打字 400ms 内即刻让位**，高负载或瞬时丢包自动退回 **6 / 3 FPS**（附 2s 冷却），彻底根治 2.4G 高负载卡顿、失步与卡键；提供 `自适应 / 保守 / 均衡 / 固定高速` 四档，并在引导第 5 页与设置页配有通俗说明；
  - 实机消除每帧磁盘恢复文件读取与高频主线程日志刷新风暴、隐藏主窗口时暂停 UI 镜像、无线单包超时收紧至 180ms（流中允许 3 次瞬时超时不断流）；
  - `WiredPreferredTransportPolicy` 采用渐进退避重连，解决有线切 2.4G 后偶发停留「有线未连接」的问题，始终保持有线优先与无线自动回落。

**实机 `wireless-bench` 基准对照（固件 `1.26`）**：

| 通道与模式 | 负载场景 | 包数 / 帧 | RTT `p50` | RTT `p95` | 实测帧率 |
| :--- | :--- | :---: | :---: | :---: | :---: |
| **有线 USB** | 单包 `0x10` | — | `2.00 ms` | `2.03 ms` | — |
| **有线 USB** | 点阵差分 `0x3C`（10/20/30 FPS） | `1.02–1.07` | `2.33–2.40 ms` | — | 达标 |
| **2.4G 接收器** | 单包 `0x10` | — | `4.01 ms` | `6.01 ms` | — |
| **2.4G 接收器** | 点阵全量 vs 差分（10/15/20 FPS） | `3.00` → **`1.07–1.13`**（**-62%–64%**） | `14.45–15.37` → **`5.13–5.43 ms`** | `17.04–17.77` → `9.14–11.94 ms` | `9.98 / 14.96 / 19.94 FPS` |
| **2.4G 接收器** | 背光全量 vs 差分（6/10 FPS） | `8.00` → **`1.47–1.78`**（**-78%–82%**） | `37.32–38.26` → **`5.42–5.67 ms`** | `10 FPS`: `6.74 ms` | 达标 |

- **板载性能与休眠管理（可读写控制卡）**：支持全键 NKRO / 6 键无冲（offset 38）、Mac / Windows 档位（39）、锁 Win（40）、WASD 互换（41）、Smart SpeedX 低延迟扫描（42：`0`=开 / `2`=关）、无线休眠时间（46–48 uint24 LE 秒数）以及一键读取 64B 与还原备份。
- **零断流 `0x30` 电量与配置同步**：活跃推流期直接复用已打开 `HIDSession` 串行读电量（不断流、零闪灯、不抢锁），空闲态短连释放，遇忙/休眠/待恢复自动跳过；按 **上线/切通道/唤醒 1.5s → 后台每 15 分钟（900s）→ 控制中心无缓存补采 → 手动刷新 2s 防抖** 运行，每次轮询与手动刷新同步拉取最新 64B 原厂配置。

<p align="center">
  <img src="docs/screenshots/08-settings.png" alt="设置与诊断上半区（打扰策略、亮度快捷键与七色校准）" width="49%" />
  &nbsp;
  <img src="docs/screenshots/17-v130-settings-calibration-wireless-onboard.png" alt="设置与诊断核心卡（七色校准、2.4G 自适应说明与板载性能休眠管理）" width="49%" />
  <br />
  <sub>左：Plan A 打扰策略、双向同步点阵亮度与粉孤岛轴 1.00/0.35/0.35 校准 · 右：2.4G 自适应 6–20 FPS 说明与「板载性能与休眠管理」可读写卡片</sub>
</p>

### 8. 防板载 Flash 磨损长生命周期会话、跨通道恢复与安全卸载

- `LightingSessionStateMachine` 仅在 `idle → active` 时读取一次 `0x14` 快照并写入 `pending-lighting-recovery.json`；动态动画全程走纯 RAM 视频流（`0x3C` / `0x2E`），**绝不由 AI Hook 或实时流调用 `0x15` 写 Flash**；静态帧以单包 2B 看门狗保活与 `0x10` 心跳维系常亮。
- 启动点阵流时若原厂 `dotDisplayMode != 0`，自动发一次纯 RAM `0x3D` 静默原厂底图并重绘 `0x3C`；同非空序列号下支持 **有线 `56B` ↔ 2.4G `64B`** 安全跨通道恢复（保留 2.4G 尾部 `56..<64` 字节）；退出、拔插、睡眠唤醒与 `SIGKILL` 崩溃后自动识别恢复。
- `scripts/uninstall-app.sh` 提供 `--dry-run`（仅预览）、`--keep-config`（默认保留配置与备份）、`--purge-data`（清理 Application Support，永不删除宿主 `hooks.json`）及 `--force-pending-recovery` 显式覆盖，并同步清理 `~/.local/bin/yogopulse-cli` 软链。

---

## 系统架构与模块划分

```mermaid
flowchart TD
    subgraph UI["YogoControl (YogoPulse.app)"]
        AppDelegate["YogoAppDelegate<br/>(Accessory / Dock 切换 & About & Onboarding)"]
        Onboarding["OnboardingView<br/>(8 步图文引导 · 2.4G 说明 · 一键侧键配置)"]
        MenuBar["MenuBarControlCenterView<br/>(332pt Liquid Glass · 电量 · 亮度 · 推流开关)"]
        Console["MainConsoleView<br/>(5 大分区 · 双模式灯效工作室 · 实景/画板)"]
        Coord["AppCoordinator (@Observable)<br/>(有线优先自动切换 · 15min 同步 · 事务调度)"]
    end

    subgraph CLI["YogoCLI (yogopulse-cli)"]
        CLIMain["event / hooks / battery / onboard-dump /<br/>wireless-bench / diagnostics / recover"]
    end

    subgraph HID["YogoHID (系统与硬件桥接)"]
        Engine["LightingEngine & Controller<br/>(差分推流 · 零断流 0x30 · 2.4G 自适应)"]
        Tx["OnboardSettings / Keymap /<br/>CustomLighting Transactions"]
        AIMon["AIMonitorService (同对话单槽收敛)"]
        IMMon["InputMethodIndicatorService<br/>(Carbon HIToolbox)"]
        InputPipe["InputActionPipeline &<br/>BoundTriggerKeySuppressor (.userInteractive)"]
        Transport["DeviceTransportMonitor &<br/>HIDDeviceReader & Lifecycle"]
    end

    subgraph Core["YogoCore (纯 Swift 领域逻辑 · 无平台 UI 依赖)"]
        Protocol["HIDProtocol & DeviceInfo &<br/>OnboardHardwareModels & WiredPreferredPolicy"]
        Adaptive["WirelessAdaptiveFPSController &<br/>LightingLayerStack / Animation"]
        Catalog["OnboardLightingCatalog & SlotStores &<br/>LightingLibrary & BacklightCalibrationTestPattern"]
        Adapters["Codex/AGY Adapters & HookConfigManager<br/>(含 config.toml 只读信任解析)"]
        Renderers["AIMultiTaskMatrixRenderer &<br/>InputMethodIndicatorRenderer & YogoKeyLayout"]
    end

    AppDelegate --> Coord
    Onboarding --> Coord
    MenuBar --> Coord
    Console --> Coord
    Coord --> Engine
    Coord --> Tx
    Coord --> AIMon
    Coord --> IMMon
    Coord --> InputPipe
    Coord --> Transport
    CLIMain --> Adapters
    CLIMain --> Engine
    CLIMain --> Tx
    Engine --> Protocol
    Engine --> Adaptive
    Tx --> Protocol
    Tx --> Catalog
    AIMon --> Adapters
    AIMon --> Renderers
    IMMon --> Renderers
    InputPipe --> Catalog
```

### 七层灯效合成优先级（`LightingLayerPriority`）

每个通道（`6×6 pixels` 与 `84 keys`）独立按优先级仲裁，再经过 `LightingDisturbancePolicy` 过滤决定是否接管全键背光：

| 优先级值 | 图层枚举 | 典型来源 | Plan A（默认）是否允许背光 |
| :---: | :--- | :--- | :---: |
| `60` | `.urgentAlert` | AI 等待确认 / 失败纯红提醒 | ✅ 允许 |
| `50` | `.transientFeedback` | 旋钮调节、点阵亮度反馈 | ❌ 仅点阵 |
| `40` | `.manualPreview` | 灯效工作室预览、扫灯校对、七色测色 | ✅ 允许 |
| `35` | `.aiCompletion` | AI 任务完成右→左青绿波纹 | ✅ 允许 |
| `30` | `.aiWorking` | AI 任务运行中看板 / 6×5 赛博波纹 | ❌ 仅点阵 |
| `20` | `.widget` | 输入法「中/A」角标 | ❌ 仅点阵 |
| `10` | `.sceneAmbient` | 当前场景常驻氛围动画 | ✅ 允许 |

### 目录结构速览

```text
Yogo75Driver/
├── Package.swift                 # Swift 6.4 Package（零第三方依赖 · macOS 15.0+）
├── LICENSE                       # MIT License
├── CHANGELOG.md                  # Keep a Changelog 版本变更记录
├── README.md                     # 本开发者文档（v1.4.1 基线）
├── Resources/
│   ├── Info.plist                # Bundle 元信息与版权署名（v1.4.1 Build 5）
│   ├── AppIcon.xcassets / .icns  # G1 液态玻璃应用图标
│   └── KeyboardAssets/           # V3 正交分层贴图、closeup-bezel 与单图 yogo75-badge.png
├── scripts/
│   ├── build-app.sh              # 编译、组装与代码签名 YogoPulse.app
│   ├── install-app.sh            # 优雅退出旧进程、覆盖安装、软链 yogopulse-cli 并刷新 LaunchServices
│   ├── uninstall-app.sh          # --dry-run / --keep-config / --purge-data 安全卸载
│   └── export-keyboard-assets.py # 从 V3 Blender 只读导出分层贴图、银框特写与单图标志
├── Sources/
│   ├── YogoCore/                 # 协议、差分分片、自适应帧率、板载模型/目录/槽位、适配器、配置模型
│   ├── YogoHID/                  # IOKit HID 会话、持久化写事务、零分配抑制器、Carbon TIS、AI 监控服务
│   ├── YogoCLI/                  # yogopulse-cli（event/hooks/battery/onboard-dump/wireless-bench/recover）
│   └── YogoControl/              # YogoPulse.app（双模式灯效工作室、实景/画板、Metal 长虹玻璃、Hooks 引导）
└── Tests/
    ├── YogoCoreTests/            # 149 项离线单测（协议、键位模型/宏解析与同步策略、自动同步、差分、自适应、适配器）
    └── YogoHIDTests/             # 74 项集成回归单测（状态机、Base/Fn 与 0x2D 宏事务回滚、AI 样式预览、电量复用、暂停恢复 · 共 223/223）
```

---

## 底层 HID 1.26 厂商协议参考

- **帧头格式**：`[0xAA, cmd, offset_lo, offset_hi, length, seq, 0x00, status/0x00, payload...]`
  - 有线 USB（`0x119B`）：Report Size = **64B**，单包 Payload 上限 = **56B**，配置区 `56B + 偏移 56 尾 8B` = **64B**；
  - 2.4G 接收器（`0x11FF`）：Report Size = **32B**，单包 Payload 上限 = **24B**，配置区 `24+24+16` = **64B**（尾部 `56..<64` 原样保留）；
  - 成功回包 `bytes[7] == 0x55`。

| 指令 | 方向 | 作用 | 说明 |
| :---: | :---: | :--- | :--- |
| `0x10` | Host → Dev | 开启厂商会话 / 心跳保活 | 会话期间每 `2s` 发送一次 |
| `0x11` | Host → Dev | 结束厂商会话 | 清理与退出时调用 |
| `0x12` | Host ← Dev | 读取设备信息（39B） | 头部 `0xAA 0xBB`；`[2..3]` VID、`[4..5]` PID、`[6..7]` FW、`[33]`/`[34]` 点阵行列、`[37]` 点阵启用位 |
| `0x14` | Host ← Dev | 读取板载配置（64B） | `[1]` 背光 Active-Low、`[2]` 背光模式、`[29]` 点阵 Active-Low、`[30]` 点阵模式、`[31]` 点阵亮度 `0..255`、`[38..42]` 性能 switches、`[46..48]` 休眠秒数 |
| `0x15` | Host → Dev | 写回板载配置（写 Flash） | 仅由用户显式事务/恢复触发；写前停流备份、保留未知尾字节、回读逐字节校验 |
| `0x16` / `0x17` | Host ← Dev | 读取出厂默认键位表（384B） | 只读对照 Base（`0x16`）/ Fn（`0x17`）默认键位（不调用 `0x31` 整机重置） |
| `0x1A` / `0x1B` | 双工 | 读/写 Base 普通层键位（384B） | 128 槽 × 3B（84 键 + 旋钮 3 向 + 侧键 M1/M2 + 39 保留）；写前备份、6 轮 Flash 校验回滚 |
| `0x1C` / `0x1D` | 双工 | 读/写 Fn 组合层键位（384B） | 同上，独立 `onboard-fn-layer` 30 份备份轮转 |
| `0x22` / `0x23` | 双工 | 读/写自定义背光（384B） | 模式 `253` 逐键 RGB（84 键主区 + 保留尾字节；写前自动备份） |
| `0x2C` | Host ← Dev | 只读板载宏区（≤ 1024B） | `AA 55` 头；FW `1.26` 实测 `bit7 == 1` 为按下、`bit7 == 0` 为释放 |
| `0x2E` | Host → Dev | 84 键背光流（纯 RAM） | 支持按 `offset` 最小脏区间差分更新，每包清零看门狗 |
| `0x2F` | Host → Dev | 停止 84 键背光流 | 释放背光通道回原厂 |
| `0x30` | Host ← Dev | 读取电池电量与充电状态 | 请求 `length = 0`；响应体 `bytes[8..9]`：`min(100, rawLevel)` 与 `rawCharge == 2`（充电中） |
| `0x3A` / `0x3B` | 双工 | 读/写自定义静态点阵（108B） | 模式 `6` 36 像素 RGB；写入后带 Flash 落盘校验重试 |
| `0x3C` | Host → Dev | 6×6 点阵屏流（纯 RAM） | 36 像素 RGB565；支持按 `offset` 局部差分更新与单包 2B 看门狗保活 |
| `0x3D` | Host → Dev | 静默/退出点阵模式（纯 RAM） | 将 RAM 中 `dotDisplayMode` 置 `0` 防止原厂互动模式抢画，不写 Flash |

---

## 构建、签名、测试与安装

### 环境要求

- **macOS 15.0+**
- **Apple Swift 6.4+**（Xcode / Command Line Tools）

### 常用命令

```bash
# 1. 运行全量离线单元测试（Debug / Release · 223/223）
swift test
swift build -c release
swift test -c release

# 2. 构建并覆盖安装 Release 包（自动优雅退出旧进程、软链 ~/.local/bin/yogopulse-cli 并刷新 LaunchServices）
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

使用固定证书签名可避免每次重新编译后 macOS「输入监控」与「辅助功能」授权失效；若钥匙串中未找到证书，脚本会回退到 `ad-hoc (-)` 签名（公开 GitHub Release 产物统一使用 ad-hoc 签名）。

---

## CLI 工具 `yogopulse-cli`

安装脚本会自动将其软链至 `~/.local/bin/yogopulse-cli`（指向 `/Applications/YogoPulse.app/Contents/MacOS/yogopulse-cli`，避免大小写不敏感 APFS 下与 GUI 主程序 `YogoPulse` 冲突）：

```bash
# 只读查看设备列表、恢复快照与结构化诊断 JSON
yogopulse-cli list
yogopulse-cli diagnostics
yogopulse-cli input-status

# 只读查询硬件信息、电量与 64B/384B 全块快照
yogopulse-cli info wired
yogopulse-cli info wireless
yogopulse-cli battery wireless
yogopulse-cli onboard-dump wireless --out ~/Desktop/yogo-dump.json

# 受控实机基准：对比全量与差分吞吐（存在待恢复快照时自动拒跑保护现场）
yogopulse-cli wireless-bench wireless

# 管理 Antigravity / Codex 双源 Hooks（含 Codex [hooks.state] 只读信任检测）
yogopulse-cli hooks status
yogopulse-cli hooks status --codex-config ~/.codex/config.toml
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
   - 或直接调用 `yogopulse-cli event --source custom --event <name> --task-id <id> --title <text>` 零代码接入任意脚本 / CI / 本地大模型！
2. **新增 6×6 点阵屏桌面小组件**（如番茄钟、音频频谱、构建状态）：
   - 实现一个返回 `LightingFrame(pixels: ..., keys: nil)` 的纯渲染器；
   - 在 `LightingEngine` 中以 `LightingLayerPriority.widget`（`20`）注册图层，自动享受让位仲裁、亮度同步与 2.4G 自适应帧率。
3. **扩展按键 / 旋钮动作**：
   - 在 `ActionMapping.swift` 扩展 `KeyboardAction` 枚举并在 `SystemActionExecutor.swift` 实现执行逻辑；
   - 在 `ControlsAndScenesView.swift` 与 `AppCoordinator.actionLabel(_:)` 补齐 UI 描述即可。
4. **适配其他 ATK / QMK / VIA 键盘型号**：
   - 更新 `YogoTransport` 的 VID/PID、帧长与容量定义；
   - 核对 `YogoDeviceInfo`（`0x12`）与 `YogoOnboardSettings`（`0x14`）字段偏移；
   - 用新键盘的 VIA JSON 替换 `YogoKeyLayout.viaRowWidths` 与物理几何矩形（`dotMatrixFrame`、`rotaryEncoderFrame` 等），即可复用整套等比画布、扫灯工具、灯效工作室和状态机。

---

## 隐私、安全与数据边界

- **100% 本地运行**：无云端服务器、无遥测上报、无第三方 SDK。
- **零击键记录**：输入法角标仅通过 Apple Carbon `TIS` 读取当前输入源元数据；`DeviceInputMonitor` / `BoundTriggerKeySuppressor` 仅响应用户显式绑定的触发键与亮度快捷键，绝不记录或持久化普通输入。
- **配置与备份路径**：全部存于 `~/Library/Application Support/YogoPulse/`（含 `config.json`、`onboard-backlight-slots.json`、`onboard-dot-slots.json`、`ai-events.ndjson`、`pending-lighting-recovery.json`、`backups/`——时间戳备份最多自动保留 30 份）。
- **第三方 Hook 零破坏**：`HookConfigManager` 每次修改前后均校验备份并逐字段断言 `orca-status` 及其他既有 Hook 条目原样保留，绝不伪造 Codex `trusted_hash`。

---

## 开源协议与版权署名

本项目采用 **[MIT License](./LICENSE)** 开源发布。

- **作者 / 出品**：**G3NSOU** · **杭州九宸幻映文化传媒有限公司**（Hangzhou Jiuchen Huanying Culture Media Co., Ltd.）
- 欢迎通过 Fork、Issue 与 Pull Request 自由拓展、优化功能、分享创意灯效作品，共同维护！
