import AppKit
import SwiftUI
import YogoCore

// MARK: - Native Elevated Surface & Liquid Glass Modifiers

/// Elevated content-layer card following macOS HIG:
/// crisp translucent white card with fine hairline border & soft ambient shadow in Light mode,
/// deep frosted charcoal surface with subtle top specular border in Dark mode.
/// (Full `.glassEffect` is reserved for floating chrome/pills so controls inside cards stay sharp.)
struct LiquidGlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isDark = (colorScheme == .dark)

        content
            .background {
                ZStack {
                    shape.fill(isDark ? Color(nsColor: .controlBackgroundColor).opacity(0.68) : Color(nsColor: .controlBackgroundColor).opacity(0.94))
                    if isDark {
                        shape.fill(.ultraThinMaterial.opacity(0.45))
                    }
                    if let tint {
                        shape.fill(tint.opacity(isDark ? 0.14 : 0.08))
                    }
                }
            }
            .overlay {
                shape.strokeBorder(
                    tint?.opacity(isDark ? 0.36 : 0.28)
                        ?? (isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)),
                    lineWidth: 0.75
                )
            }
            .shadow(
                color: isDark ? Color.black.opacity(0.26) : Color.black.opacity(0.055),
                radius: isDark ? 10 : 7,
                y: isDark ? 4 : 2
            )
    }
}

/// Interactive tile surface used in Control Center 2×2 tiles, policy pickers, and list rows.
struct LiquidGlassTileModifier: ViewModifier {
    let isActive: Bool
    let accentColor: Color
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isDark = (colorScheme == .dark)

        content
            .background(
                shape.fill(
                    isActive
                        ? accentColor.opacity(isDark ? 0.24 : 0.13)
                        : (isDark ? Color.white.opacity(0.055) : Color.black.opacity(0.038))
                )
            )
            .overlay(
                shape.strokeBorder(
                    isActive
                        ? accentColor.opacity(isDark ? 0.56 : 0.44)
                        : (isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.075)),
                    lineWidth: isActive ? 1.0 : 0.7
                )
            )
    }
}

/// Floating Liquid Glass pill for lightweight chrome overlays (macOS 26+ `.glassEffect`, macOS 14–15 `.ultraThinMaterial`).
struct LiquidGlassChromeCapsuleModifier: ViewModifier {
    let tint: Color?
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if let tint {
                content.glassEffect(.regular.tint(tint), in: Capsule())
            } else {
                content.glassEffect(.regular, in: Capsule())
            }
        } else {
            content
                .background(
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay(Capsule().fill(tint?.opacity(colorScheme == .dark ? 0.18 : 0.12) ?? Color.clear))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08), lineWidth: 0.75)
                )
        }
    }
}

extension View {
    func liquidGlassCard(cornerRadius: CGFloat = 14, tint: Color? = nil) -> some View {
        modifier(LiquidGlassCardModifier(cornerRadius: cornerRadius, tint: tint))
    }

    func liquidGlassTile(isActive: Bool, accent: Color = .accentColor, cornerRadius: CGFloat = 12) -> some View {
        modifier(LiquidGlassTileModifier(isActive: isActive, accentColor: accent, cornerRadius: cornerRadius))
    }

    func liquidGlassChromeCapsule(tint: Color? = nil) -> some View {
        modifier(LiquidGlassChromeCapsuleModifier(tint: tint))
    }
}

/// Matte anodized dark chamber that keeps LED colors crisp and accurate in both Light and Dark mode.
struct HardwareStageContainer<Content: View>: View {
    let cornerRadius: CGFloat
    @ViewBuilder let content: () -> Content

    init(cornerRadius: CGFloat = 18, @ViewBuilder content: @escaping () -> Content) {
        self.cornerRadius = cornerRadius
        self.content = content
    }

    var body: some View {
        content()
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.095, green: 0.105, blue: 0.132),
                                Color(red: 0.055, green: 0.062, blue: 0.078)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.16), Color.white.opacity(0.05)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
    }
}

// MARK: - Color Helpers

extension YogoCore.RGBColor {
    var swiftUIColor: Color {
        Color(red: Double(red) / 255.0, green: Double(green) / 255.0, blue: Double(blue) / 255.0)
    }

    static func fromSwiftUI(_ color: Color) -> YogoCore.RGBColor? {
        guard let nsColor = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        return YogoCore.RGBColor(
            red: UInt8(min(255, max(0, (nsColor.redComponent * 255.0).rounded()))),
            green: UInt8(min(255, max(0, (nsColor.greenComponent * 255.0).rounded()))),
            blue: UInt8(min(255, max(0, (nsColor.blueComponent * 255.0).rounded())))
        )
    }

    var isOff: Bool {
        red == 0 && green == 0 && blue == 0
    }
}

// MARK: - Battery Presentation Helpers

enum BatteryPresentation {
    static func symbolName(for battery: YogoBatteryStatus?) -> String {
        guard let battery else { return "battery.50percent" }
        if battery.isCharging {
            return "battery.100percent.bolt"
        }
        switch battery.percentage {
        case 88...100: return "battery.100percent"
        case 63..<88: return "battery.75percent"
        case 38..<63: return "battery.50percent"
        case 16..<38: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    static func tintColor(for battery: YogoBatteryStatus?) -> Color {
        guard let battery else { return .secondary }
        if battery.isCharging { return .green }
        if battery.isLowBattery { return .red }
        if battery.percentage <= 25 { return .orange }
        return .primary
    }
}

// MARK: - Menu Bar 3×3 Template Icon Renderer

enum MenuBarIconState: Equatable, Hashable, Sendable {
    case idle
    case active
    case awaitingUser
    case error
}

struct MenuBarIconCacheKey: Equatable, Hashable, Sendable {
    let state: MenuBarIconState
    let isLowBattery: Bool
}

enum MenuBarTemplateIconRenderer {
    @MainActor private static var cachedImages: [MenuBarIconCacheKey: NSImage] = [:]

    @MainActor
    static func image(for state: MenuBarIconState, isLowBattery: Bool = false) -> NSImage {
        let effectiveLowBattery = isLowBattery && state != .error
        let key = MenuBarIconCacheKey(state: state, isLowBattery: effectiveLowBattery)
        if let cached = cachedImages[key] {
            return cached
        }

        let size = NSSize(width: 18, height: 18)
        let image: NSImage
        if state == .awaitingUser || effectiveLowBattery {
            // Dynamically resolve light/dark ink per display via NSAppearance.currentDrawing()
            // without observing NSStatusBarButton.effectiveAppearance (avoids macOS 27.3 KVO loop).
            image = NSImage(size: size, flipped: false) { _ in
                guard let cg = NSGraphicsContext.current?.cgContext else { return false }
                let isDark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let inkColor = isDark
                    ? CGColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 1.0)
                    : CGColor(srgbRed: 0.08, green: 0.10, blue: 0.15, alpha: 1.0)
                drawIcon(into: cg, state: state, isLowBattery: effectiveLowBattery, inkColor: inkColor)
                return true
            }
            image.isTemplate = false
        } else {
            let pixelSize = 36 // 18pt @2x Retina
            image = NSImage(size: size)
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelSize,
                pixelsHigh: pixelSize,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )!
            rep.size = size

            NSGraphicsContext.saveGraphicsState()
            let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
            NSGraphicsContext.current = nsCtx
            drawIcon(
                into: nsCtx.cgContext,
                state: state,
                isLowBattery: false,
                inkColor: CGColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)
            )
            NSGraphicsContext.restoreGraphicsState()

            image.addRepresentation(rep)
            image.isTemplate = true
        }

        cachedImages[key] = image
        return image
    }

    private static func drawIcon(
        into cg: CGContext,
        state: MenuBarIconState,
        isLowBattery: Bool,
        inkColor: CGColor
    ) {
        cg.setAllowsAntialiasing(true)
        cg.setShouldAntialias(true)

        let bounds = CGRect(x: 0, y: 0, width: 18, height: 18)
        let outer = bounds.insetBy(dx: 1.5, dy: 1.5)
        let strokeW: CGFloat = 1.45

        if state == .error {
            let tri = CGMutablePath()
            tri.move(to: CGPoint(x: outer.midX, y: outer.maxY - 0.8))
            tri.addLine(to: CGPoint(x: outer.maxX - 0.6, y: outer.minY + 1.1))
            tri.addLine(to: CGPoint(x: outer.minX + 0.6, y: outer.minY + 1.1))
            tri.closeSubpath()
            cg.addPath(tri)
            cg.setStrokeColor(inkColor)
            cg.setLineWidth(strokeW)
            cg.setLineJoin(.round)
            cg.strokePath()

            let bar = CGRect(x: outer.midX - 0.75, y: outer.minY + 5.6, width: 1.5, height: 4.5)
            cg.setFillColor(inkColor)
            cg.addPath(CGPath(roundedRect: bar, cornerWidth: 0.75, cornerHeight: 0.75, transform: nil))
            cg.fillPath()
            cg.fillEllipse(in: CGRect(x: outer.midX - 0.9, y: outer.minY + 2.8, width: 1.8, height: 1.8))
        } else {
            cg.addPath(CGPath(roundedRect: outer, cornerWidth: 3.8, cornerHeight: 3.8, transform: nil))
            cg.setStrokeColor(inkColor)
            cg.setLineWidth(strokeW)
            cg.strokePath()

            if isLowBattery {
                // Red bottom inner indicator bar (phone-style low battery gauge inside the same square width).
                let barRect = CGRect(
                    x: outer.minX + 2.0,
                    y: outer.minY + 1.9,
                    width: outer.width - 4.0,
                    height: 2.3
                )
                cg.setFillColor(CGColor(srgbRed: 1.0, green: 0.24, blue: 0.22, alpha: 1.0))
                cg.addPath(CGPath(roundedRect: barRect, cornerWidth: 1.1, cornerHeight: 1.1, transform: nil))
                cg.fillPath()
            }

            let inner = isLowBattery
                ? CGRect(x: outer.minX + 3.6, y: outer.minY + 5.1, width: outer.width - 7.2, height: outer.height - 7.2)
                : outer.insetBy(dx: 3.0, dy: 3.0)
            let gap: CGFloat = isLowBattery ? 1.15 : 1.4
            let cell = (inner.width - gap * 2) / 3.0

            for r in 0..<3 {
                for c in 0..<3 {
                    let x = inner.minX + CGFloat(c) * (cell + gap)
                    let y = inner.minY + CGFloat(2 - r) * (cell + gap)
                    let cellRect = CGRect(x: x, y: y, width: cell, height: cell)

                    let filled: Bool
                    switch state {
                    case .idle:
                        filled = false
                    case .active:
                        filled = (r + c == 2) || (r == 1 && c == 1)
                    case .awaitingUser:
                        filled = (r == 1 && c == 0) || (r == 2 && c == 0) || (r == 1 && c == 1)
                    case .error:
                        filled = false
                    }

                    if state == .awaitingUser && r == 0 && c == 2 {
                        let badge = cellRect.insetBy(dx: -0.55, dy: -0.55)
                        cg.setFillColor(CGColor(srgbRed: 1.0, green: 0.62, blue: 0.04, alpha: 1.0))
                        cg.fillEllipse(in: badge)
                    } else if filled {
                        cg.setFillColor(inkColor)
                        cg.addPath(CGPath(roundedRect: cellRect, cornerWidth: cell * 0.28, cornerHeight: cell * 0.28, transform: nil))
                        cg.fillPath()
                    } else {
                        cg.setFillColor(inkColor.copy(alpha: 0.36)!)
                        cg.fillEllipse(in: cellRect.insetBy(dx: cell * 0.22, dy: cell * 0.22))
                    }
                }
            }
        }
    }
}
