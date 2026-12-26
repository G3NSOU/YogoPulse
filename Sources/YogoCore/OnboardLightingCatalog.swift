import Foundation

/// Metadata for all 22+1 ATK YOGO 75 PRO (`1.26`) onboard main backlight modes
/// (`0` off, `1...20` factory presets, `253` custom per-key, `254` host music rhythm).
public struct OnboardBacklightModeInfo: Identifiable, Equatable, Sendable {
    public let id: UInt8
    public let name: String
    public let category: String
    public let supportsBrightness: Bool
    public let supportsSpeed: Bool
    public let supportsColorful: Bool
    public let supportsColorPicker: Bool
    public let supportsDirection: Bool
    public let note: String?

    public var isOff: Bool { id == 0 }
    public var isCustom: Bool { id == 253 }
    public var isMusicRhythm: Bool { id == 254 }

    public static let all: [OnboardBacklightModeInfo] = [
        .init(id: 0, name: "全灭", category: "全部", supportsBrightness: false, supportsSpeed: false, supportsColorful: false, supportsColorPicker: false, supportsDirection: false, note: nil),
        .init(id: 1, name: "彩虹流光1", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: true, supportsColorPicker: true, supportsDirection: false, note: nil),
        .init(id: 2, name: "彩色呼吸", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: false, supportsColorPicker: false, supportsDirection: false, note: nil),
        .init(id: 3, name: "单色呼吸", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: false, supportsColorPicker: true, supportsDirection: false, note: nil),
        .init(id: 4, name: "彩虹", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: false, supportsColorPicker: false, supportsDirection: false, note: nil),
        .init(id: 5, name: "单点亮", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: true, supportsColorPicker: true, supportsDirection: false, note: "按键触发点亮并随速度衰减"),
        .init(id: 6, name: "彩色漩涡1", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: true, supportsColorPicker: true, supportsDirection: false, note: nil),
        .init(id: 7, name: "彩虹流光2", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: true, supportsColorPicker: true, supportsDirection: false, note: nil),
        .init(id: 8, name: "彩虹流光4", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: true, supportsColorPicker: true, supportsDirection: false, note: nil),
        .init(id: 9, name: "光谱飘动1", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: true, supportsColorPicker: true, supportsDirection: false, note: nil),
        .init(id: 10, name: "光谱飘动2", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: true, supportsColorPicker: true, supportsDirection: false, note: nil),
        .init(id: 11, name: "光谱飘动3", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: true, supportsColorPicker: true, supportsDirection: false, note: nil),
        .init(id: 12, name: "霓虹", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: false, supportsColorPicker: false, supportsDirection: false, note: nil),
        .init(id: 13, name: "彩虹雨滴", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: true, supportsColorPicker: true, supportsDirection: false, note: nil),
        .init(id: 14, name: "彩色漩涡2", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: true, supportsColorPicker: true, supportsDirection: false, note: nil),
        .init(id: 15, name: "彩带飘动1", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: true, supportsColorPicker: true, supportsDirection: false, note: nil),
        .init(id: 16, name: "光谱扩散1", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: true, supportsColorPicker: true, supportsDirection: false, note: nil),
        .init(id: 17, name: "彩虹雨滴", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: true, supportsColorPicker: true, supportsDirection: false, note: "硬件模式 17（官方同名）"),
        .init(id: 18, name: "光谱扩散2", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: true, supportsColorPicker: true, supportsDirection: false, note: nil),
        .init(id: 19, name: "彩虹流光3", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: true, supportsColorPicker: true, supportsDirection: false, note: nil),
        .init(id: 20, name: "动态彩虹", category: "全部", supportsBrightness: true, supportsSpeed: true, supportsColorful: false, supportsColorPicker: false, supportsDirection: false, note: nil),
        .init(id: 253, name: "自定义", category: "全部", supportsBrightness: true, supportsSpeed: false, supportsColorful: false, supportsColorPicker: false, supportsDirection: false, note: "支持在顶部 84 键画板逐键涂色，并通过 0x23 烧录到板载槽 1"),
        .init(id: 254, name: "音乐律动", category: "全部", supportsBrightness: true, supportsSpeed: false, supportsColorful: false, supportsColorPicker: false, supportsDirection: false, note: "该模式需由主机实时音频采样并通过 0x2E 持续推流；当前仅保留协议兼容。")
    ]

    /// Selectable modes in exact official ATK HUB order (`0 全灭` is controlled by the header switch; `254` is excluded).
    public static var selectableModes: [OnboardBacklightModeInfo] {
        let order: [UInt8] = Array(1...20) + [253]
        return order.map { info(for: $0) }
    }

    public static func info(for mode: UInt8) -> OnboardBacklightModeInfo {
        all.first { $0.id == mode }
            ?? .init(id: mode, name: "模式 \(mode)", category: "其他", supportsBrightness: true, supportsSpeed: true, supportsColorful: true, supportsColorPicker: true, supportsDirection: false, note: nil)
    }

    public static let directionOptions: [(value: UInt8, label: String)] = [
        (0, "向右 / 顺时针"),
        (1, "向左 / 逆时针")
    ]
}

/// Metadata for all 14 ATK YOGO 75 PRO (`1.26`) onboard 6×6 dot-matrix presets
/// (`0...12` including `6` custom + `0xFF` all-off).
public struct OnboardDotMatrixModeInfo: Identifiable, Equatable, Sendable {
    public let id: UInt8
    public let name: String
    public let supportsBrightness: Bool
    public let supportsSpeed: Bool
    public let supportsColorful: Bool
    public let supportsColorPicker: Bool
    public let note: String?

    public var isCustom: Bool { id == 6 }
    public var isAllOff: Bool { id == 0xFF }

    public static let all: [OnboardDotMatrixModeInfo] = [
        .init(id: 0, name: "恒星", supportsBrightness: true, supportsSpeed: true, supportsColorful: false, supportsColorPicker: true, note: nil),
        .init(id: 1, name: "幽灵", supportsBrightness: true, supportsSpeed: true, supportsColorful: false, supportsColorPicker: true, note: nil),
        .init(id: 2, name: "扫描", supportsBrightness: true, supportsSpeed: true, supportsColorful: false, supportsColorPicker: true, note: nil),
        .init(id: 3, name: "光芒四射", supportsBrightness: true, supportsSpeed: true, supportsColorful: false, supportsColorPicker: true, note: nil),
        .init(id: 4, name: "雨滴", supportsBrightness: true, supportsSpeed: true, supportsColorful: false, supportsColorPicker: true, note: nil),
        .init(id: 5, name: "终端", supportsBrightness: true, supportsSpeed: true, supportsColorful: false, supportsColorPicker: true, note: "默认反应式模式，按键/旋钮输入时自动点亮"),
        .init(id: 6, name: "自定义", supportsBrightness: true, supportsSpeed: false, supportsColorful: false, supportsColorPicker: false, note: "硬件仅存 1 张 108B 静态图；本地提供 5 槽位管理并可一键写入 0x3B"),
        .init(id: 7, name: "打字", supportsBrightness: true, supportsSpeed: true, supportsColorful: false, supportsColorPicker: true, note: "反应式模式，按下任意按键在点阵屏上显示对应字符"),
        .init(id: 8, name: "暗夜烟花", supportsBrightness: true, supportsSpeed: true, supportsColorful: false, supportsColorPicker: false, note: "内置固定多色烟花动画，不支持更改单色"),
        .init(id: 9, name: "爱心", supportsBrightness: true, supportsSpeed: true, supportsColorful: false, supportsColorPicker: true, note: nil),
        .init(id: 10, name: "今日心情", supportsBrightness: true, supportsSpeed: true, supportsColorful: false, supportsColorPicker: true, note: nil),
        .init(id: 11, name: "数据穿梭", supportsBrightness: true, supportsSpeed: true, supportsColorful: false, supportsColorPicker: true, note: nil),
        .init(id: 12, name: "YOGO", supportsBrightness: true, supportsSpeed: true, supportsColorful: false, supportsColorPicker: false, note: "内置固定橙黄品牌动画，不支持更改单色"),
        .init(id: 0xFF, name: "全灭", supportsBrightness: false, supportsSpeed: false, supportsColorful: false, supportsColorPicker: false, note: "关闭点阵显示（raw = 0xFF）")
    ]

    /// Selectable modes in exact numeric order `0...12` (`6 · 自定义` between `5 · 终端` and `7 · 打字`; `0xFF 全灭` is controlled by the header switch).
    public static var selectableModes: [OnboardDotMatrixModeInfo] {
        let order: [UInt8] = Array(0...12)
        return order.map { info(for: $0) }
    }

    public static func info(for mode: UInt8) -> OnboardDotMatrixModeInfo {
        all.first { $0.id == mode }
            ?? .init(id: mode, name: "模式 \(mode)", supportsBrightness: true, supportsSpeed: true, supportsColorful: true, supportsColorPicker: true, note: nil)
    }
}

/// Standard color-index swatches mapped by ATK HUB EVISION_V2 (offsets 6 and 34).
public enum OnboardColorPalette {
    public static let swatches: [(index: UInt8, name: String, color: RGBColor)] = [
        (0, "红色", RGBColor(red: 255, green: 32, blue: 32)),
        (1, "橙色", RGBColor(red: 255, green: 120, blue: 0)),
        (2, "黄色", RGBColor(red: 255, green: 215, blue: 0)),
        (3, "翠绿", RGBColor(red: 0, green: 225, blue: 90)),
        (4, "青色", RGBColor(red: 0, green: 215, blue: 235)),
        (5, "海蓝", RGBColor(red: 20, green: 110, blue: 255)),
        (6, "紫罗兰", RGBColor(red: 175, green: 45, blue: 255)),
        (7, "柔白", RGBColor(red: 245, green: 248, blue: 255))
    ]
}

/// Codec for `0x22 / 0x23` custom per-key backlight memory (384B total).
/// Only the first 252B (`84 × RGB888`) are modified; trailing bytes `252..<384` stay verbatim.
public enum OnboardCustomBacklightCodec {
    public static let blockByteCount = 384
    public static let activeKeyByteCount = YogoKeyLayout.keyCount * 3 // 252 bytes

    public static func decodeKeys(from bytes384: [UInt8]) throws -> [RGBColor] {
        guard bytes384.count >= activeKeyByteCount else {
            throw OnboardSettingsError.invalidLength(expected: blockByteCount, actual: bytes384.count)
        }
        return (0..<YogoKeyLayout.keyCount).map { idx in
            let offset = idx * 3
            return RGBColor(red: bytes384[offset], green: bytes384[offset + 1], blue: bytes384[offset + 2])
        }
    }

    public static func encodeKeys(_ keys: [RGBColor], preserving existing384: [UInt8]?) throws -> [UInt8] {
        guard keys.count == YogoKeyLayout.keyCount else {
            throw OnboardSettingsError.invalidLength(expected: YogoKeyLayout.keyCount, actual: keys.count)
        }
        var output: [UInt8]
        if let existing384, existing384.count == blockByteCount {
            output = existing384
        } else {
            output = [UInt8](repeating: 0, count: blockByteCount)
        }
        for (idx, color) in keys.enumerated() {
            let offset = idx * 3
            output[offset] = color.red
            output[offset + 1] = color.green
            output[offset + 2] = color.blue
        }
        return output
    }
}

public struct OnboardStaticDotSlot: Codable, Equatable, Identifiable, Sendable {
    public static let slotRange = 1...5
    public static let byteCount = 36 * 3 // 108 bytes RGB888

    public let index: Int
    public var name: String
    public var pixels: [RGBColor]
    public var updatedAt: Date
    public var importedFromHardware: Bool

    public var id: Int { index }

    public init(
        index: Int,
        name: String,
        pixels: [RGBColor],
        updatedAt: Date = Date(),
        importedFromHardware: Bool = false
    ) {
        self.index = min(5, max(1, index))
        self.name = name
        if pixels.count == 36 {
            self.pixels = pixels
        } else {
            var padded = Array(pixels.prefix(36))
            while padded.count < 36 {
                padded.append(RGBColor(red: 0, green: 0, blue: 0))
            }
            self.pixels = padded
        }
        self.updatedAt = updatedAt
        self.importedFromHardware = importedFromHardware
    }

    public static func encode108Bytes(from pixels: [RGBColor]) throws -> [UInt8] {
        guard pixels.count == 36 else {
            throw OnboardSettingsError.invalidLength(expected: 36, actual: pixels.count)
        }
        var bytes = [UInt8]()
        bytes.reserveCapacity(byteCount)
        for p in pixels {
            bytes.append(p.red)
            bytes.append(p.green)
            bytes.append(p.blue)
        }
        return bytes
    }

    public static func decode108Bytes(_ bytes: [UInt8]) throws -> [RGBColor] {
        guard bytes.count == byteCount else {
            throw OnboardSettingsError.invalidLength(expected: byteCount, actual: bytes.count)
        }
        return (0..<36).map { idx in
            let offset = idx * 3
            return RGBColor(red: bytes[offset], green: bytes[offset + 1], blue: bytes[offset + 2])
        }
    }
}

public struct OnboardDotMatrixSlotStore: Sendable {
    public static let fileName = "onboard-dot-slots.json"
    public let fileURL: URL

    public init(supportDirectoryURL: URL = HookEventIngestion.defaultSupportDirectoryURL()) {
        self.fileURL = supportDirectoryURL.appendingPathComponent(Self.fileName)
    }

    public static func defaultSlots(now: Date = Date()) -> [OnboardStaticDotSlot] {
        let black = RGBColor(red: 0, green: 0, blue: 0)
        let gold = RGBColor(red: 255, green: 196, blue: 28)
        let cyan = RGBColor(red: 0, green: 215, blue: 235)
        let pink = RGBColor(red: 255, green: 82, blue: 145)
        let mint = RGBColor(red: 40, green: 225, blue: 145)
        let white = RGBColor(red: 235, green: 245, blue: 255)

        func paint(_ coords: [(Int, Int)], color: RGBColor) -> [RGBColor] {
            var grid = [RGBColor](repeating: black, count: 36)
            for (r, c) in coords where (0..<6).contains(r) && (0..<6).contains(c) {
                grid[r * 6 + c] = color
            }
            return grid
        }

        let bolt = paint([(0,3),(1,2),(1,3),(2,1),(2,2),(2,3),(2,4),(3,2),(3,3),(4,2),(5,1)], color: gold)
        let smile = paint([(1,1),(1,4),(3,0),(4,1),(4,2),(4,3),(4,4),(3,5)], color: cyan)
        let heart = paint([(1,1),(1,4),(2,0),(2,1),(2,2),(2,3),(2,4),(2,5),(3,1),(3,2),(3,3),(3,4),(4,2),(4,3)], color: pink)
        let wave = paint([(3,0),(2,1),(1,2),(2,3),(3,4),(4,5)], color: mint)
        let frame = paint((0..<6).flatMap { i in [(0,i),(5,i),(i,0),(i,5)] }, color: white)

        return [
            OnboardStaticDotSlot(index: 1, name: "槽位 1 · 闪电", pixels: bolt, updatedAt: now),
            OnboardStaticDotSlot(index: 2, name: "槽位 2 · 微笑", pixels: smile, updatedAt: now),
            OnboardStaticDotSlot(index: 3, name: "槽位 3 · 心跳", pixels: heart, updatedAt: now),
            OnboardStaticDotSlot(index: 4, name: "槽位 4 · 波纹", pixels: wave, updatedAt: now),
            OnboardStaticDotSlot(index: 5, name: "槽位 5 · 边框", pixels: frame, updatedAt: now)
        ]
    }

    public func load() -> [OnboardStaticDotSlot] {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else {
            return Self.defaultSlots()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode([OnboardStaticDotSlot].self, from: data),
              !decoded.isEmpty else {
            // Preserve corrupt file for diagnostics before returning safe defaults.
            let backupURL = fileURL.deletingLastPathComponent()
                .appendingPathComponent("onboard-dot-slots.corrupt.json")
            try? FileManager.default.removeItem(at: backupURL)
            try? data.write(to: backupURL, options: .atomic)
            return Self.defaultSlots()
        }
        let defaults = Self.defaultSlots()
        return (1...5).map { idx in
            decoded.first { $0.index == idx } ?? defaults[idx - 1]
        }
    }

    public func save(_ slots: [OnboardStaticDotSlot]) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let normalized = (1...5).map { idx in
            slots.first { $0.index == idx } ?? Self.defaultSlots()[idx - 1]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(normalized)
        try data.write(to: fileURL, options: .atomic)
    }
}

/// Pure deterministic software preview renderer simulating all onboard main-backlight
/// and 6×6 dot-matrix presets on the Lighting Studio canvases (zero HID traffic).
public enum OnboardEffectPreviewRenderer {
    public static func frame(
        settings: YogoOnboardSettings,
        customBacklightKeys: [RGBColor],
        customDotPixels: [RGBColor],
        phase: TimeInterval
    ) -> LightingFrame {
        let keys = renderBacklightKeys(
            settings: settings,
            customKeys: customBacklightKeys,
            phase: phase
        )
        let pixels = renderDotMatrixPixels(
            settings: settings,
            customPixels: customDotPixels,
            phase: phase
        )
        return (try? LightingFrame(pixels: pixels, keys: keys))
            ?? (try! LightingFrame(
                pixels: [RGBColor](repeating: RGBColor(red: 0, green: 0, blue: 0), count: 36),
                keys: [RGBColor](repeating: RGBColor(red: 0, green: 0, blue: 0), count: YogoKeyLayout.keyCount)
            ))
    }

    public static func renderBacklightKeys(
        settings: YogoOnboardSettings,
        customKeys: [RGBColor],
        phase: TimeInterval
    ) -> [RGBColor] {
        let black = RGBColor(red: 0, green: 0, blue: 0)
        guard settings.backlightEnabled, settings.backlightMode != 0 else {
            return [RGBColor](repeating: black, count: YogoKeyLayout.keyCount)
        }
        let brightness = Double(min(90, Int(settings.backlightBrightness))) / 90.0
        guard brightness > 0.001 else {
            return [RGBColor](repeating: black, count: YogoKeyLayout.keyCount)
        }

        let speedFactor = 0.35 + Double(settings.backlightSpeedDisplay - 1) * 0.25
        let t = phase * speedFactor
        let dir: Double = settings.backlightDirection == 1 ? -1.0 : 1.0
        let base = settings.backlightColor

        if settings.backlightMode == 253 {
            return (0..<YogoKeyLayout.keyCount).map { idx in
                let raw = idx < customKeys.count ? customKeys[idx] : black
                return scale(raw, by: brightness)
            }
        }

        return YogoKeyLayout.positions.map { pos in
            let nx = pos.x
            let ny = pos.y
            let waveArg: Double
            let color: RGBColor
            let intensity: Double

            switch settings.backlightMode {
            case 1, 4, 7, 8, 19, 20: // Flowing / rainbow variants
                let freq = settings.backlightMode == 20 ? 1.8 : 1.0 + Double(settings.backlightMode % 4) * 0.25
                let hue = wrap01(nx * freq * dir - t * 0.35 + (settings.backlightMode == 19 ? ny * 0.25 : 0))
                color = settings.backlightColorful || [4, 20].contains(settings.backlightMode) ? hsv(hue, 0.92, 1.0) : base
                intensity = settings.backlightColorful ? 1.0 : (0.35 + 0.65 * (0.5 + 0.5 * sin((nx * 3.0 * dir - t * 2.0) * .pi)))
            case 2, 3: // Color breathing / breathing
                let hue = wrap01(t * 0.14)
                color = (settings.backlightMode == 2 && settings.backlightColorful) ? hsv(hue, 0.90, 1.0) : base
                intensity = 0.18 + 0.82 * (0.5 + 0.5 * sin(t * 2.1))
            case 5, 13: // Reactive single-key / cloud burst
                let dx = nx - wrap01(t * 0.35)
                let dy = ny - 0.5
                let dist = hypot(dx, dy)
                let ring = exp(-pow(dist * 3.8, 2.0))
                color = settings.backlightColorful ? hsv(wrap01(nx + t * 0.2), 0.9, 1.0) : base
                intensity = 0.08 + 0.92 * ring
            case 6, 14: // Colorful vortex
                let angle = atan2(ny - 0.5, nx - 0.5)
                let radius = hypot(nx - 0.5, ny - 0.5)
                let hue = wrap01(angle / (2 * .pi) + radius * 0.6 - t * 0.4 * dir)
                color = settings.backlightColorful ? hsv(hue, 0.95, 1.0) : base
                intensity = 0.45 + 0.55 * (0.5 + 0.5 * sin(angle * 2.0 - t * 2.8 * dir))
            case 9, 10, 11, 16, 18: // Spectral wave / diffusion
                waveArg = hypot(nx - 0.5, ny - 0.5) * 3.2 - t * 0.9 * dir
                let w = 0.5 + 0.5 * sin(waveArg * .pi)
                let hue = wrap01(waveArg * 0.25 + Double(settings.backlightMode) * 0.09)
                color = settings.backlightColorful ? hsv(hue, 0.92, 1.0) : base
                intensity = 0.2 + 0.8 * w
            case 12: // Neon
                color = hsv(wrap01(t * 0.18), 0.95, 1.0)
                intensity = 0.95
            case 15, 17: // Ribbon / Rainbow intersection
                let diag = settings.backlightMode == 17 ? (nx + ny * 0.6 * (pos.row % 2 == 0 ? 1 : -1)) : (nx - ny * 0.45)
                let hue = wrap01(diag * 1.1 - t * 0.45 * dir)
                color = settings.backlightColorful ? hsv(hue, 0.92, 1.0) : base
                intensity = 0.35 + 0.65 * (0.5 + 0.5 * cos((diag * 4.0 - t * 2.2 * dir) * .pi))
            case 254: // Music rhythm placeholder visualizer
                let bar = 0.5 + 0.5 * sin(nx * 10.0 + t * 4.2) * cos(t * 2.3)
                color = hsv(wrap01(nx * 0.7 + 0.5), 0.85, 1.0)
                intensity = (1.0 - ny) <= bar ? 0.95 : 0.10
            default:
                color = base
                intensity = 0.85
            }
            return scale(color, by: brightness * intensity)
        }
    }

    public static func renderDotMatrixPixels(
        settings: YogoOnboardSettings,
        customPixels: [RGBColor],
        phase: TimeInterval
    ) -> [RGBColor] {
        let black = RGBColor(red: 0, green: 0, blue: 0)
        guard settings.dotMatrixEnabled, settings.dotMatrixMode != 0xFF else {
            return [RGBColor](repeating: black, count: 36)
        }
        let brightness = Double(min(90, Int(settings.dotMatrixBrightness))) / 90.0
        guard brightness > 0.001 else {
            return [RGBColor](repeating: black, count: 36)
        }

        if settings.dotMatrixMode == 6 {
            return (0..<36).map { idx in
                scale(idx < customPixels.count ? customPixels[idx] : black, by: brightness)
            }
        }

        // Tuned so level 4 (50%) closely matches real hardware cadence recorded in IMG_2499.MOV.
        let stepRate = 0.55 + Double(settings.dotMatrixSpeedDisplay - 1) * 0.28
        let t = phase * stepRate
        let base = settings.dotMatrixColor
        let rawGrid: [RGBColor]

        switch settings.dotMatrixMode {
        case 0: // 恒星: center 2x2 star + 1 planet orbiting clockwise around the 20-cell perimeter
            var grid = [RGBColor](repeating: black, count: 36)
            for (r, c) in [(2, 2), (2, 3), (3, 2), (3, 3)] {
                grid[r * 6 + c] = base
            }
            let orbit: [(Int, Int)] = [
                (0, 0), (0, 1), (0, 2), (0, 3), (0, 4), (0, 5),
                (1, 5), (2, 5), (3, 5), (4, 5), (5, 5),
                (5, 4), (5, 3), (5, 2), (5, 1), (5, 0),
                (4, 0), (3, 0), (2, 0), (1, 0)
            ]
            let idx = Int(floor(t * 0.72)) % orbit.count
            let (pr, pc) = orbit[idx >= 0 ? idx : idx + orbit.count]
            grid[pr * 6 + pc] = scale(base, by: 0.78)
            rawGrid = grid

        case 1: // 幽灵: full 6x6 Pac-Man ghost with moving eye cutouts and alternating wavy bottom legs
            let frames: [[String]] = [
                [".####.", "#.##.#", "#.##.#", "######", "######", "#.##.#"], // look right-center
                [".####.", "######", "#.##.#", "#.##.#", "######", "##..##"], // look down
                [".####.", "#.##.#", "#.##.#", "######", "######", "#.##.#"], // look left-center
                [".####.", "##..##", "##..##", "######", "######", "##..##"], // wide-center blink shift
                [".####.", ".#..#.", ".#..#.", "######", "######", "#.##.#"], // look up-wide
                [".####.", "######", ".#..#.", "######", "######", "##..##"]  // short blink
            ]
            let frameIdx = Int(floor(t * 0.9)) % frames.count
            rawGrid = parsePattern(frames[frameIdx >= 0 ? frameIdx : frameIdx + frames.count], color: base)

        case 2: // 扫描: 8-step clockwise rotating radar beam (2x4 edge bars + 3x3 corner quadrants)
            let frames: [[String]] = [
                [".####.", ".####.", "......", "......", "......", "......"], // top
                ["...###", "...###", "....##", "......", "......", "......"], // top-right
                ["......", "....##", "....##", "....##", "....##", "......"], // right
                ["......", "......", "......", "....##", "...###", "...###"], // bottom-right
                ["......", "......", "......", "......", ".####.", ".####."], // bottom
                ["......", "......", "......", "##....", "###...", "###..."], // bottom-left
                ["......", "##....", "##....", "##....", "##....", "......"], // left
                ["###...", "###...", "##....", "......", "......", "......"]  // top-left
            ]
            let frameIdx = Int(floor(t * 1.45)) % frames.count
            rawGrid = parsePattern(frames[frameIdx >= 0 ? frameIdx : frameIdx + frames.count], color: base)

        case 3: // 光芒四射: 14-frame geometric pinwheel / starburst sequence matching 01:07.5-01:21.5
            let frames: [[String]] = [
                ["####..", "####..", "......", "......", "......", "......"],
                ["####..", "###...", "...###", "...###", "...###", "...###"],
                ["####..", "####..", "...###", "...###", "...###", "......"],
                ["######", "######", "...###", "...###", "...###", "...###"],
                ["......", "......", "..##..", "..##..", "......", "......"],
                ["......", "..##..", ".####.", ".####.", "..##..", "......"],
                ["..##..", "..##..", "######", "######", "..##..", "..##.."],
                ["..##..", "..#...", "...#..", "..#...", "...##.", "..##.."],
                ["####..", "....##", "....##", "....##", "....##", "######"],
                ["######", "######", "......", "######", "######", "......"],
                ["##..##", "##..##", "##..##", "##..##", "##..##", "##..##"],
                ["######", "......", "##..##", "##..##", "......", "######"],
                ["......", "..##..", ".#..#.", ".#..#.", "..##..", "......"],
                ["..##..", "......", "#....#", "#....#", "......", "..##.."]
            ]
            let frameIdx = Int(floor(t * 1.15)) % frames.count
            rawGrid = parsePattern(frames[frameIdx >= 0 ? frameIdx : frameIdx + frames.count], color: base)

        case 4: // 雨滴: 6-column staggered falling raindrops (head 1.0, trail1 0.55, trail2 0.22)
            var grid = [RGBColor](repeating: black, count: 36)
            let offsets = [0.0, 2.3, 4.7, 1.4, 3.8, 5.5]
            let speeds = [2.4, 3.1, 2.0, 2.8, 3.4, 2.2]
            for c in 0..<6 {
                let y = (t * speeds[c] + offsets[c]).truncatingRemainder(dividingBy: 9.0)
                for r in 0..<6 {
                    let dist = y - Double(r)
                    if dist >= 0 && dist < 1.0 {
                        grid[r * 6 + c] = base
                    } else if dist >= 1.0 && dist < 2.0 {
                        grid[r * 6 + c] = scale(base, by: 0.55)
                    } else if dist >= 2.0 && dist < 3.0 {
                        grid[r * 6 + c] = scale(base, by: 0.22)
                    }
                }
            }
            rawGrid = grid

        case 5: // 终端: horizontal typing bars growing left-to-right with blinking cursor, scrolling line by line
            var grid = [RGBColor](repeating: black, count: 36)
            let lineTargets = [4, 6, 3, 5, 4, 6]
            let totalTick = Int(floor(t * 3.0))
            let maxLines = 18
            let progressLine = totalTick / 6
            let colStep = totalTick % 6
            let cursorOn = (totalTick % 2) == 0

            for row in 0..<6 {
                let logicalLine = max(0, progressLine - (5 - row))
                let targetLen = lineTargets[(logicalLine) % lineTargets.count]
                if row < 5 {
                    if progressLine >= (5 - row) {
                        for c in 0..<targetLen {
                            grid[row * 6 + c] = scale(base, by: 0.72)
                        }
                    }
                } else {
                    let filled = min(targetLen, colStep + 1)
                    for c in 0..<filled {
                        grid[row * 6 + c] = (c == filled - 1 && cursorOn) ? base : scale(base, by: 0.78)
                    }
                }
            }
            _ = maxLines
            rawGrid = grid

        case 7: // 打字: reactive mode preview cycling crisp 6x6 characters with brief dark keystroke gaps
            let glyphs: [[String]] = [
                [".####.", "##..##", "######", "##..##", "##..##", "##..##"], // A
                [".#####", "##....", ".####.", "....##", "#####.", "......"], // S
                ["#####.", "##..##", "##..##", "##..##", "#####.", "......"], // D
                ["######", "##....", "#####.", "##....", "##....", "##...."], // F
                ["....##", "....##", "....##", "##..##", ".####.", "......"], // J
                ["##..##", "##.##.", "####..", "##.##.", "##..##", "##..##"], // K
                [".#####", "##....", "##....", "##....", ".#####", "......"], // C
                [".####.", "....##", ".####.", "....##", ".####.", "......"], // 3
                ["##..##", "##..##", ".####.", "..##..", "..##..", "..##.."], // Y
                [".####.", "##..##", "##..##", "##..##", ".####.", "......"], // O
                [".#####", "##....", "##.###", "##..##", ".####.", "......"], // G
                ["######", "...##.", "..##..", ".##...", ".##...", ".##..."], // 7
                ["######", "##....", "#####.", "....##", "#####.", "......"]  // 5
            ]
            let sub = t * 1.15
            let idx = Int(floor(sub)) % glyphs.count
            let frac = sub - floor(sub)
            if frac > 0.78 {
                rawGrid = [RGBColor](repeating: black, count: 36)
            } else {
                rawGrid = parsePattern(glyphs[idx >= 0 ? idx : idx + glyphs.count], color: base)
            }

        case 8: // 暗夜烟花: fixed built-in multi-color 11-frame sequence (ignores dotMatrixColor)
            let fwPalette: [Character: RGBColor] = [
                "P": RGBColor(red: 176, green: 56, blue: 255),  // purple
                "B": RGBColor(red: 36, green: 112, blue: 255),  // blue
                "K": RGBColor(red: 255, green: 62, blue: 176),  // pink
                "G": RGBColor(red: 44, green: 235, blue: 108),  // green
                "O": RGBColor(red: 255, green: 142, blue: 24),  // orange
                "R": RGBColor(red: 255, green: 58, blue: 58)    // red
            ]
            let frames: [[String]] = [
                ["......", "..P...", ".PPP..", "..P...", "......", "......"],
                ["..P...", "..B...", "PBPBP.", "..B...", "..P...", "......"],
                ["..P..O", "..B...", "PBPBP.", "..B.G.", "R.P...", "......"],
                ["O.P...", "..B...", "PBPBP.", ".G.B..", "..P..R", "......"],
                ["O...P.", "..G...", "....B.", ".K..P.", "O....R", "..G..."],
                [".O..B.", "G....O", "..K...", "R...G.", ".B..P.", "......"],
                ["...B..", "..BBB.", ".K.B.O", "KKK...", ".K.G..", "......"],
                ["...PP.", "..PPPP", ".O.PP.", "...R..", "..G.B.", "......"],
                [".B...G", "BBB...", ".B..K.", "R..KKK", "....K.", "......"],
                [".K..O.", "KKK...", ".K..B.", "G..BBB", "....B.", "......"],
                ["O.K...", "...G..", ".R..B.", "....O.", ".P..K.", "...R.."]
            ]
            let idx = Int(floor(t * 1.1)) % frames.count
            rawGrid = parseColorPattern(frames[idx >= 0 ? idx : idx + frames.count], palette: fwPalette)

        case 9: // 爱心: 9-frame pulsing heart + orbiting spark + kawaii >_< + cat grin + U + big smile
            let frames: [[String]] = [
                [".#.#.#", "######", "######", ".####.", "..##..", "......"], // heart + spark (0,5)
                [".#.##.", "######", "######", ".####.", "..##..", "......"], // heart + spark (0,4)
                ["..##..", "######", "######", ".####.", "..##..", "......"], // heart + spark (0,2..3)
                [".#.#..", "######", "######", ".####.", "..##..", ".#...."], // heart + spark (5,1)
                ["..#.#.", ".#####", ".#####", "..###.", "...#..", "......"], // small pulse heart
                ["#....#", ".#..#.", "#.#.#.", ".####.", "......", "......"], // kawaii >_< face
                [".#..#.", "......", "#.##.#", ".#..#.", "......", "......"], // wide cat grin
                [".#..#.", "......", ".#..#.", ".#..#.", "..##..", "......"], // cute U face
                [".#..#.", ".#..#.", "......", "#....#", ".####.", "......"]  // big pixel smile
            ]
            let idx = Int(floor(t * 0.9)) % frames.count
            rawGrid = parsePattern(frames[idx >= 0 ? idx : idx + frames.count], color: base)

        case 10: // 今日心情: 5-frame inverted happy -> inverted sad -> normal happy -> normal sad -> normal neutral
            let frames: [[String]] = [
                ["######", "#.##.#", "######", "#.##.#", "##..##", "######"], // inverted happy
                ["######", "#.##.#", "######", "##..##", "#.##.#", "######"], // inverted sad
                ["......", ".#..#.", "......", "#....#", ".####.", "......"], // normal happy
                ["......", ".#..#.", "......", ".####.", "#....#", "......"], // normal sad
                ["......", ".#..#.", "......", "######", "......", "......"]  // normal neutral flat mouth
            ]
            let idx = Int(floor(t * 0.65)) % frames.count
            rawGrid = parsePattern(frames[idx >= 0 ? idx : idx + frames.count], color: base)

        case 11: // 数据穿梭: crisp 3x5 binary digits cycling 00 -> 10 -> 11 -> 01 -> 10 -> 00 -> 01 -> 11
            let digit0 = ["###", "#.#", "#.#", "#.#", "###"]
            let digit1 = [".#.", "##.", ".#.", ".#.", "###"]
            let pairs: [(Int, Int)] = [(0, 0), (1, 0), (1, 1), (0, 1), (1, 0), (0, 0), (0, 1), (1, 1)]
            let idx = Int(floor(t * 0.85)) % pairs.count
            let (left, right) = pairs[idx >= 0 ? idx : idx + pairs.count]
            let lRows = left == 0 ? digit0 : digit1
            let rRows = right == 0 ? digit0 : digit1
            var grid = [RGBColor](repeating: black, count: 36)
            for r in 0..<5 {
                for c in 0..<3 {
                    if lRows[r][lRows[r].index(lRows[r].startIndex, offsetBy: c)] == "#" {
                        grid[r * 6 + c] = base
                    }
                    if rRows[r][rRows[r].index(rRows[r].startIndex, offsetBy: c)] == "#" {
                        grid[r * 6 + (c + 3)] = base
                    }
                }
            }
            rawGrid = grid

        case 12: // YOGO: fixed warm orange + yellow 8-frame sequence (ignores dotMatrixColor)
            let yogoPalette: [Character: RGBColor] = [
                "O": RGBColor(red: 255, green: 118, blue: 12), // warm orange
                "Y": RGBColor(red: 255, green: 212, blue: 24)  // warm yellow
            ]
            let frames: [[String]] = [
                ["......", "OOOOOO", ".OOOO.", "..OO..", "......", "......"], // orange down triangle
                ["......", "..YY..", ".YYYY.", ".YYYY.", "..YY..", "......"], // yellow circle
                ["......", "..OO..", ".OOOO.", "OOOOOO", "......", "......"], // orange up triangle
                ["......", "..YY..", ".YYYY.", ".YYYY.", "..YY..", "......"], // yellow circle
                ["OO..YY", "OOO.YY", "OO..YY", "YY..OO", "YY.OOO", "YY..OO"], // 4-quadrant YOGO tile A
                ["YY..OO", "YY.OOO", "YY..OO", "OO..YY", "OOO.YY", "OO..YY"], // 4-quadrant tile B (mirrored)
                ["OO.YY.", "OO.YYY", "OO.YY.", ".YY.OO", "YYY.OO", ".YY.OO"], // 4-quadrant tile C (rotated)
                ["OO..OO", ".OOOO.", "..OO..", "..OO..", ".OOOO.", "OO..OO"]  // orange diagonal pinwheel/bowtie
            ]
            let idx = Int(floor(t * 0.85)) % frames.count
            rawGrid = parseColorPattern(frames[idx >= 0 ? idx : idx + frames.count], palette: yogoPalette)

        default:
            rawGrid = [RGBColor](repeating: black, count: 36)
        }

        return rawGrid.map { scale($0, by: brightness) }
    }

    private static func parsePattern(_ rows: [String], color: RGBColor, dimColor: RGBColor? = nil) -> [RGBColor] {
        let black = RGBColor(red: 0, green: 0, blue: 0)
        let dim = dimColor ?? scale(color, by: 0.45)
        var grid = [RGBColor](repeating: black, count: 36)
        for r in 0..<min(6, rows.count) {
            let chars = Array(rows[r])
            for c in 0..<min(6, chars.count) {
                switch chars[c] {
                case "#": grid[r * 6 + c] = color
                case "+": grid[r * 6 + c] = dim
                default: break
                }
            }
        }
        return grid
    }

    private static func parseColorPattern(_ rows: [String], palette: [Character: RGBColor]) -> [RGBColor] {
        let black = RGBColor(red: 0, green: 0, blue: 0)
        var grid = [RGBColor](repeating: black, count: 36)
        for r in 0..<min(6, rows.count) {
            let chars = Array(rows[r])
            for c in 0..<min(6, chars.count) {
                if let color = palette[chars[c]] {
                    grid[r * 6 + c] = color
                }
            }
        }
        return grid
    }

    private static func wrap01(_ value: Double) -> Double {
        let r = value.truncatingRemainder(dividingBy: 1.0)
        return r < 0 ? r + 1.0 : r
    }

    private static func scale(_ c: RGBColor, by factor: Double) -> RGBColor {
        let f = min(1.0, max(0.0, factor))
        return RGBColor(
            red: UInt8((Double(c.red) * f).rounded()),
            green: UInt8((Double(c.green) * f).rounded()),
            blue: UInt8((Double(c.blue) * f).rounded())
        )
    }

    private static func hsv(_ h: Double, _ s: Double, _ v: Double) -> RGBColor {
        let i = Int(floor(h * 6.0))
        let f = h * 6.0 - Double(i)
        let p = v * (1.0 - s)
        let q = v * (1.0 - f * s)
        let t = v * (1.0 - (1.0 - f) * s)
        let rgb: (Double, Double, Double) = switch i % 6 {
        case 0: (v, t, p)
        case 1: (q, v, p)
        case 2: (p, v, t)
        case 3: (p, q, v)
        case 4: (t, p, v)
        default: (v, p, q)
        }
        return RGBColor(
            red: UInt8((rgb.0 * 255.0).rounded()),
            green: UInt8((rgb.1 * 255.0).rounded()),
            blue: UInt8((rgb.2 * 255.0).rounded())
        )
    }
}
