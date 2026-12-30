# 更新日志（Changelog）

本文件按 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/) 规范与 [语义化版本（SemVer）](https://semver.org/lang/zh-CN/) 记录 **YogoPulse** 的所有重要变更。

## [1.4.1] - 2026-12-30

### 新增（Added）
- **完整板载宏管理工作台（`OnboardMacroManagerView`）与 `0x2D` 安全写入**：
  - 「按键与场景」顶部导航升级为 3 项胶囊：**`主机动作与场景`｜`板载改键`｜`宏管理`**，支持与「板载改键 → 板载宏绑定」双向一键跳转并同步展示宏自定义名称与绑定槽位引用（如 `Base · PrtSc`）。
  - **实时录制与步骤时间轴编辑**：零额外权限捕获本窗口内 `keyDown` / `keyUp` 与左右 8 个修饰键 `flagsChanged` 事件（过滤 `isARepeat`，停止录制自动补齐未松开的键/修饰键）；支持固定延迟（默认 20ms）与真实延迟录制、复用 `ShortcutRecorderField` 快速插入按键组合 `↓+↑`、批量延迟（`10/20/50ms`）、步骤上移/下移/删除/内联毫秒编辑、常用模板（区域截屏 / 复制粘贴 / 全选复制），以及宏新建/复制/删除（含索引前移警告与「仅清空步骤」安全选项）。
  - **防卡键与 `1024 B` 边界校验**：新增 `OnboardMacroCodec.encode`（与实机 FW `1.26` 46B M1 黄金样本逐字节对齐）、`unreleasedPresses` / `closingReleaseActions` 未松开检测与一键补齐、`OnboardMacroBackupStore`（30 份轮转原子备份）及 `OnboardMacroNameStore`（本地自定义名称持久化与删宏重排）。
  - **`OnboardMacroTransaction` 事务引擎**：严格遵循 `offset + length <= 1024` 固件限制，禁止盲写无法识别的既有 `0x2C` 宏数据；写入 `0x2D` 前自动备份并停流，经 Flash 稳定轮询回读校验，不一致时自动回滚原始宏库。

### 完善与优化（Improved）
- **AI 样式 1:1 实时「实机预览」开关**：抽出共享样本 `AIStylePreviewSample`，在「AI 与小组件 → AI 样式」来源胶囊右侧提供单个 **「实机预览」** 开关，开启后通过专用 `.manualPreview` 纯点阵图层与左侧 `176×176` 画板像素级实时同步（`keys == nil`，不改背光、不受监控开关影响，切离页签或断连自动关闭）。
- **「板载改键」与「原厂板载」双页流畅度优化**：拆分轻量 `enginePhase` / `engineHasPendingRecovery` 并增加相等守卫，消除 30 Hz 推流触发主窗口整树重建；`ConsolePage` 滚动偏移夹紧量化至 `0...18pt`；抽离 `OnboardRemapKeyboardStage` / `OnboardLightingHeroStage` 隔离悬停状态并缓存键帽标签；移除巨型 `Menu` / `Picker` 双树 `ViewThatFits`；将整板阴影移至静态底板、短键帽刻字跳过 CoreText 宽测、`DotMatrix6x6View` 改为单次 `Canvas` 绘制；静止点阵 0 FPS 停表、动态降至 16 FPS 并跳过全黑背光 GPU 模糊；节流点阵亮度滑块整数百分比更新。
- **2D 键盘画板浅色温和中灰无描边主题**：为 `YogoKeyboardCanvasView` 新增 `YogoBoardTheme`，深色模式逐值保持不变，浅色模式采用温和中灰外壳并去除外壳描边，仅靠轻投影与浅灰背景清晰分离。

### 修复（Fixed）
- **修复「宏管理」写入键盘后重进仍误报「有未写入改动」**：`clearOnboardRemapSessionCache()` 不再清空共享 `onboardMacroLibrary`；新增 `OnboardMacroSyncPolicy` 确保 `refreshOnboardKeymap` 先判草稿状态再更新基线并正确处理空/全零 `0x2C` 块，重进时自动对齐会话基线快照。
- **修复 Codex 任务完成后误报「取消（`cancelled`）」与静默退出卡在「进行中（`working`）」动画**：
  - 在 `CodexEventAdapter` 与 `HookEventIngestion` 中识别并全程抑制 Codex 内部临时后台线程（`ephemeral: true`、显式 `transcript_path: null` 或无 `transcript_path` 的 `SessionStart`），彻底消除任务 `Stop` 后 `thread/sample` 强行关闭触发的假 `Interrupt` 取消提醒及后台静默退出导致的卡死 `working`。
  - 为 Codex `Interrupt` 补齐 `hasInvocation && !isTurnTerminal` 与 `turn_id` 匹配门控；拦截终态后的迟到 `PostToolUse` 与 `SubagentStop`。
  - `AIEventDisplayPolicy` 新增 `workingTimeout`（默认 **10 分钟**，自动夹紧不超过 `activeTimeout`），使异常失联的 `working` 任务及时退出，同时保留 `.awaitingUser` 60 分钟审批提醒窗口。

### 测试（Tests）
- Debug & Release 离线回归测试升至 **`223/223` 全绿零警告**（`YogoCoreTests` 149 + `YogoHIDTests` 74），覆盖宏编码黄金样本对齐、超容量拒绝、未松开检测、备份轮转、宏同步策略、`AIStylePreviewSample` 1:1 对齐、原厂动态判定、双通道 `0x2D` 写入回滚、Codex 临时线程抑制与 `workingTimeout` 分离策略。

## [1.4.0] - 2026-12-28

### 新增（Added）
- **原厂板载改键工作台（`OnboardKeyRemapView`）**：在「按键与场景」顶部新增 `.primaryNav` 双胶囊切换（`主机动作与场景`｜`板载改键`），支持 **Base 基础层（`0x1A / 0x1B`）与 Fn 层（`0x1C / 0x1D`）** 全部 **89 个物理槽位**（84 颗键 + 旋钮 3 向 + M1/M2）的无损编辑与出厂层对照（`0x16 / 0x17`），含 `画板 / 实景` 零跳动切换、槽位 `#90` Fn 锁保护、宏覆盖预警及每层 30 份备份自动轮转。
- **`0x2C` 板载宏只读解码与预览**：经真机 FW `1.26` 46B M1 黄金样本核实动作极性（**`bit7 == 1` 为按下、`bit7 == 0` 为释放**），落地 `OnboardMacroCodec` 严格边界校验，并在「板载宏绑定」页签内展示 **`板载宏只读预览（0x2C）`**（其余页签保持全宽改动清单，留待后续版本补齐宏录制与 `0x2D` 写入）。
- **主机触发键自动同步（`OnboardHostTriggerSyncPlan`）**：修改 Base 层侧键或旋钮为其他独立功能键并写入通过后，自动同步更新 `configuration.triggers`、后台 `inputPipeline` 与 `CGEventTap` 抑制列表（支持升级、绑定、解绑与两键对调免冲突报错）；修改为多媒体/组合键时自动解除旧劫持并给出明确提示。
- **扩展 `OnboardKeymapModels` 与离线回归**：新增精确 128 槽目录、8 类三元组无损编解码、`CapsLock` 及双向标签、`verifyWithFlashSettle` 6 轮 × 50ms Flash 落盘校验与自动回滚；Debug & Release 测试升至 **`210/210` 全绿零警告**（`YogoCoreTests` 139 + `YogoHIDTests` 71）。

### 变更（Changed）
- **默认侧键与旋钮预设全面升级为 `F16–F20`**：槽 `46/47/112/114/113` 默认预设由小键盘 `Num 0/1/4/5/6` 切换为 macOS 安全的 **`F16 / F17 / F18 / F19 / F20`**（避开 `F14/F15` 系统亮度键，退出或异常宕机绝不误输数字）；补齐 `F13–F20` 的 `macOSVirtualKeyCodeToSuppress` 抑制映射并保持对旧版小键盘触发键 100% 兼容；引导卡与按钮文案统一为 **「一键配置为 F16–F20」**，不再要求前往官方驱动改键。
- **板载改键交互流程大幅精简**：进入页面自动读取当前硬件配置并记录会话基线（顶栏精简为 **`刷新` / `写入键盘` / `还原`**，`还原` 仅恢复至进入页面时的配置，离开页面清除缓存）；移除「应用到草稿 / 设为该键」按钮，「标准 / 组合键」与「多媒体与办公」任意调整实时入草稿，「常用预设」直接显示已选名称，「特殊 / 功能键」默认 **`未启用`** 且改录标准/组合键或预设时自动重置；「火力连发键」与「板载宏绑定」调好参数后单槽直接备份校验写入，3 处滑动条改为无刻度平滑单线。

### 移除（Removed）
- 移除「设置与诊断 → 默认打扰策略」卡片内遗留的旧 2.4G 橙色提示条。

## [1.3.0] - 2026-12-27

### 新增（Added）
- **原厂灯光持久化写事务引擎（`OnboardSettingsTransaction`）**：支持 `0x14 / 0x15` 64B 全量读写（有线 56+8、无线 24+24+16）与 `0x22 / 0x23`、`0x3A / 0x3B` 事务；严格保留 Logo / 侧灯 / 深睡眠 / LCD / 未知尾字节，强制执行「停流恢复 → 备份至 `backups/`（最多保留 30 份自动轮转）→ 写入 → 逐字节校验（不一致自动回滚）→ 刷新引擎基线快照」，并以 400ms 防抖合并拖动写入。
- **双模式「灯效工作室」（原厂板载 / 自定义动画）**：
  - 顶部新增 `.primaryNav` 胶囊切换；**「原厂板载」** 提供全宽 `2000/760` 键盘画布与共享 Metal 24 棱乳白长虹玻璃预览，完整接管主背光（21 预设分类、自定义 `253` 200ms 实时同步逐键涂色、软件本地 5 槽持久化 `OnboardBacklightSlotStore`）与点阵屏（12 预设实拍对齐高帧率动画预览、自定义 `6` 本地 5 槽静态图及 `0x3A/0x3B` 读写重试）。
  - **「自定义动画」** 新增「存入原厂静态槽」菜单，一键将当前帧 6×6 点阵或 84 键配色送入原厂自定义槽位。
- **「板载性能与休眠管理」可读写控制卡**：设置页支持全键 NKRO / 6 键无冲、Mac / Windows 档位、锁 Win 键、WASD 与方向键互换、Smart SpeedX 低延迟扫描（0ms / 2ms）、无线休眠时长与一键还原备份。
- **2.4G 差分推流引擎与闭环自适应 `6–20 FPS` 控制器**：新增最小脏区间差分分片、单包 2B 看门狗保活与 `WirelessAdaptiveFPSController`（轻载升至 20 FPS / 含背光 6 FPS，打字 400ms 自动让位、高负载降回 6/3 FPS 并附 2s 冷却），以及 `yogopulse-cli wireless-bench` 实机基准命令（含 `recoveryPending` 守卫）和 `onboard-dump` 扩展槽 `0x24/0x26/0x28/0x2A` 只读探针。
- **有线优先双模自动切换**：新增 `WiredPreferredTransportPolicy` 与渐进退避重试（无线回落与有线重连），解决切换 2.4G 后偶发停留「有线未连接」的问题。
- **全键七色分色白平衡校准**：新增 `BacklightCalibrationTestPattern`（F 行白 / 数字红 / Q 黄 / A 绿 / Z 青 / Space 蓝 / 最右列紫）及 15 秒全键七色实时测色阵，原厂 `0x15 / 0x23` 下发自动应用校色并在读取/画板显示时逆向还原干净原色。
- **通俗化 2.4G 引导与终端 CLI 软链**：首次使用引导扩充为 8 步（新增第 5 页「2.4G 无线自适应与打字避让」），设置页补充 4 条通俗说明；`scripts/install-app.sh` 自动建立 `~/.local/bin/yogopulse-cli` 软链（`uninstall-app.sh` 安全清理）。
- **回归单测扩展**：Debug & Release 全量测试升至 **200/200** 全绿零警告（`YogoCoreTests` 132 + `YogoHIDTests` 68）。

### 变更（Changed）
- **原厂开关与官方参数口径对齐**：主背光与点阵屏右上角开关遵循固件 Active-Low 语义（`0` 开 / `1` 关），移除预设列表数字编号前缀与无用的方向/点阵全彩控件；背光速度校准为官方 7 档（1–7）；点阵屏亮度统一为 `0...255` 并对齐 ATK HUB 向上取整公式 `(raw * 100 + 254) / 255`，双向联动 App 与原厂亮度；每 15 分钟电量采集与手动刷新同步拉取最新 64B 原厂配置。
- **锁定「粉孤岛轴」实调预设**：更新为实机七色校准结果 **`1.00 / 0.35 / 0.35`**。
- **控制中心与概览交互优化**：移除控制中心 2.4G 冗余提示条；停止推流按钮点击后切换为橙色「开始/继续」按钮，概览页同步提供推流开关。

### 修复（Fixed）
- 修复 2.4G 高负载下卡顿、失步与卡键吞键（移除每帧磁盘恢复文件读取与 20×/s `refreshLogs()` 主线程风暴、隐藏主窗口暂停 UI 镜像、`.userInteractive` + `UInt64` 位掩码零分配键位抑制、无线单包 180ms 快速超时与流中 3 次瞬时超时容错）。
- 修复 1%–3% 低亮度 `0x3C` RGB565 发黑截断问题（保留中性灰白不偏色），并将默认失败/取消告警改为纯红 `RGB(255, 0, 0)` 避免呼吸偏粉/偏橙。
- 修复 `0x3A / 0x3B` 写入后立即回读偶发失败的问题（增加 Flash 落盘校验重试）。
- 修复 Codex 与 Antigravity Plan 模式停下询问用户时被 Hook 误收口为完成的问题，正确保持 `awaitingUser` 等待态。

## [1.2.2] - 2026-12-25

### 新增（Added）
- **Codex `[hooks.state]` 信任状态只读检测**：新增 `HookConfigManager.parseCodexHookTrustEntries(at:)` 与 `CodexHookInstallState.pendingTrust(trustedCount:installedCount:)`（严守 Codex 人工审阅安全边界，绝不自动写入或伪造 `trusted_hash`）；`yogopulse-cli hooks status` 支持 `--codex-config <path>`，UI 在未信任时以橙色状态胶囊与 `/hooks` 指引清晰提示。
- **Codex 信任图文引导与原生 Terminal 示意图**：新增零外部图片、纯原生 SwiftUI 组件 `CodexHookTrustGuideView`，内嵌 3 步流程、固定深色 macOS Terminal `/hooks` 示意图（含红黄绿交通灯、动态 `待信任 / 已信任` 胶囊、`Trust all pending hooks` 高亮选中条）以及一键「复制 codex」「打开终端」按钮；`pendingTrust` 态自动展开，`enabled` 态默认收起并可通过「信任指引」按钮随时展开。
- **回归单测扩展**：新增 5 项离线单测覆盖 `config.toml` 信任态解析、AGY `Stop(continuationActive)` 与迟到 `PostToolUse` 去噪、Codex `SubagentStop` 状态保持及同对话单槽收敛（Debug & Release 共 **179/179** 全绿，零编译警告）。

### 变更（Changed）
- **「Hooks管理」卡片命名升级**：将「AI 与小组件」页中的「双源 Hook 安全管理」更名为「Hooks管理」，为后续扩展更多 Agent Hook 预留统一入口。
- **同一对话单槽收敛**：在 `AIMonitorService` 中新增 `sessionGroupKey(for:)` 与 `supersedePriorTurnsInSameSession(for:now:)`，同一 Codex 会话新 `turn_id` 或同一 Antigravity 会话新 `#run-N` 到达时自动清理该会话旧轮次（含残留 `working` / `.failed` / `.completed`），并拒绝过期乱序回放，彻底解决单对话多轮次亮起一排灯的问题（不同对话并发完全独立保留）。

### 修复（Fixed）
- 修复 Codex `SubagentStop` 误将主轮次标记为 `.completed` 并提前锁死终态的问题，现保持 `.working` 直至真正的 `Stop`。
- 修复 Antigravity `Stop` 在 `continuationActive == true` 时被误判为 `.working` 导致 `/goal` 等续跑会话无法收口的问题，统一按 `terminationReason` 与错误字段闭合。
- 修复 Antigravity 终态后迟到的 `PostToolUse` 再次写入冗余 `working` 事件，以及续跑后非零 `invocationNum` 的 `PreInvocation` 未递增轮次编号的问题。

## [1.2.1] - 2026-12-25

### 新增（Added）
- **「系统指令」拓展至 4 大分组 13 项原生指令**：覆盖桌面与窗口（调度中心、当前应用所有窗口、显示桌面、打开 App 应用中心）、效率与工具（截图与录屏工具栏、CoreAudio 静音/取消静音、打开系统设置）、文件夹与路径（下载 / 桌面 / 文稿）及电源与锁屏（立即息屏、锁定屏幕、Mac 休眠）。
- **自定义路径动作**：新增 `KeyboardAction.openPath(path:)`，支持 `~` 缩写与原生 `NSOpenPanel` 选择任意文件夹/文件。

### 变更（Changed）
- 将「系统指令」由胶囊滑块改回带 `Section` 分组的原生 `Picker` 下拉框，并完善 5 大类常用快捷键二级菜单预设（Debug & Release 测试 **174/174** 全绿零警告）。

## [1.2.0] - 2026-12-25

### 新增（Added）
- **零断流 `0x30` 电量读取与 15 分钟低频采集**：新增 `HIDRequest.responseBody(from:minimumPayloadCount:)` 解析 `0x30 power_info`；推流期直接复用已打开 `HIDSession` 串行读电量（不断流、零闪灯、不抢锁），空闲态经 `DeviceOperationLock` 短连释放，按上线/切通道/唤醒 1.5s → 后台 900s → 控制中心仅无缓存补采 → 手动刷新 2s 防抖运行。
- **菜单栏低电量红底图标与光学居中刷新按钮**：维持 `NSStatusItem.squareLength` 等宽图标，未充电且 ≤ 15% 时绘制红色见底指示条；控制中心与概览页新增去底板的纯 `arrow.clockwise` 刷新按钮并按回环圆心垂直光学居中。
- **58 字段板载硬件只读状态卡片**：「设置与诊断」新增板载硬件只读解码视图与中文模式名，「概览 → 设备与固件」同步中文化。
- **侧键/旋钮图文引导与实机验证的一键板载配置**：首次引导升级至 7 步，新增 M1/M2 与旋钮 → `Num 0/1/4/5/6` 图文指引；支持备份 384B、分片写 `0x1B`、`0x1A` 回读校验与异常自动回滚的一键配置与一键还原原厂（已实机验证通过）。
- **原生按键采集框与分类快捷键预设**：新增 `ShortcutRecorderField`、`MacKeyCodeCatalog`（双向 `virtualKeyCode ↔ HID Usage`）及 5 大类 `ShortcutPresetCatalog`（macOS 系统、办公与通用、Photoshop、Final Cut Pro、开发与效率）。
- **CLI 只读探针与跨机 Hook 路径解析**：`yogopulse-cli` 新增 `battery` 与 `onboard-dump`；`HookConfigManager` 优先解析当前 `Bundle.main` 内 `yogopulse-cli`（Debug & Release 测试 **173/173** 全绿零警告）。

### 变更（Changed）
- 移除动作编辑区常驻快捷预设行，动作类型排序调整为「打开应用 → 系统指令 → 快捷键 → 切换场景 → 点阵亮度」。

## [1.1.0] - 2026-12-23

### 新增（Added）
- **三层正交 V3 实景键盘与共享 Metal 24 棱乳白长虹玻璃**：概览页与按键与场景页固定采用实景键盘，键井硬裁剪实时 RGB 发光层消除移动黑影，右上角内嵌原生 `MTKView` 长虹玻璃折射着色器，深浅色外观切换自动释放另一套贴图缓存。
- **V3 比例 2D 画板与单图 `YOGO 75` 标志**：对齐官方 V3 建模几何重绘右侧控件列，右下角使用纯白透明底单图 `yogo75-badge.png`。
- **单点阵「AI 与小组件」工作台**：整合为唯一 `176×176` 点阵屏预览，主导航「实时 / AI 样式 / 输入法」提至右上角强调色胶囊，配色块对称排布为 `3×3`。
- **统一液态玻璃胶囊滑块**：新增 `CapsuleSegmentedControl`（`.primaryNav` / `.regular` / `.compact`），清零全应用 12 处旧分段控件。

### 变更（Changed）
- 灯效工作室顶部整机画布锁定 `2000/760` 固定宽高比与常驻 `24pt` 状态栏，下方点阵内框锁定 `196×196`，切换 `画板 ↔ 实景` 零像素位移。
- 全部背光动画统一为全黑起止平滑淡入淡出（测试 **162/162** 全绿）。

## [1.0.0] - 2026-12-23

### 新增（Added）
- 首个开源正式版：**YogoPulse**（原 YogoControl 全面重命名，零第三方依赖，Swift 6.4 严格并发，macOS 15.0+ Apple Silicon）。
- **三层设备隔离**：严格校验 VID `0x373B` / PID `0x119B` & `0x11FF` / `0xFF60:0x61` 与 `0x12` 6×6 点阵能力位，拒绝接管非 PRO / 减配型号。
- **实时灯光引擎与跨通道恢复**：支持有线 USB / 2.4G 双通道原子切换与 `56B ↔ 64B` 恢复快照保护、粉孤岛轴背光白平衡校准、6×6 点阵与 84 键动画工作室及素材库。
- **AI Agent 状态联动与输入法角标**：内置 Codex / Antigravity 双源状态聚合、`centeredIcon` 6×5 赛博波纹（30 FPS）、`ai-events.ndjson` 2 MB 原子轮转、旋钮 AI 联动及 Carbon HIToolbox 输入法「中/英」角标。
- **体验与交付基础设施**：菜单栏液态玻璃控制中心、5 大固定分区主控制台、6 页首次使用图文引导、MIT 开源署名及 `scripts/uninstall-app.sh` 安全卸载脚本。

[1.3.0]: https://github.com/G3NSOU/YogoPulse/compare/v1.2.2...v1.3.0
[1.2.2]: https://github.com/G3NSOU/YogoPulse/compare/v1.2.1...v1.2.2
[1.2.1]: https://github.com/G3NSOU/YogoPulse/compare/v1.2.0...v1.2.1
[1.2.0]: https://github.com/G3NSOU/YogoPulse/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/G3NSOU/YogoPulse/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/G3NSOU/YogoPulse/releases/tag/v1.0.0
