import AppKit
import SwiftUI
import YogoCore

// MARK: - Liquid Glass Adaptive Modifiers

struct LiquidGlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if let tint {
                content
                    .glassEffect(.regular.tint(tint), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                content
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        } else {
            content
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(tint?.opacity(colorScheme == .dark ? 0.16 : 0.10) ?? Color.clear)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(
                            colorScheme == .dark
                                ? Color.white.opacity(0.14)
                                : Color.white.opacity(0.65),
                            lineWidth: 0.75
                        )
                )
        }
    }
}

struct LiquidGlassTileModifier: ViewModifier {
    let isActive: Bool
    let accentColor: Color
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        isActive
                            ? accentColor.opacity(colorScheme == .dark ? 0.24 : 0.16)
                            : (colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.045))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        isActive
                            ? accentColor.opacity(colorScheme == .dark ? 0.48 : 0.36)
                            : (colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)),
                        lineWidth: 0.75
                    )
            )
    }
}

extension View {
    func liquidGlassCard(cornerRadius: CGFloat = 14, tint: Color? = nil) -> some View {
        modifier(LiquidGlassCardModifier(cornerRadius: cornerRadius, tint: tint))
    }

    func liquidGlassTile(isActive: Bool, accent: Color = .accentColor, cornerRadius: CGFloat = 12) -> some View {
        modifier(LiquidGlassTileModifier(isActive: isActive, accentColor: accent, cornerRadius: cornerRadius))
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
                    .stroke(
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

    var isOff: Bool {
        red == 0 && green == 0 && blue == 0
    }
}

// MARK: - Menu Bar 3×3 Template Icon Renderer

enum MenuBarIconState: Equatable, Sendable {
    case idle
    case active
    case awaitingUser
    case error
}

enum MenuBarTemplateIconRenderer {
    @MainActor
    static func image(for state: MenuBarIconState, isDarkMode: Bool) -> NSImage {
        let pixelSize = 36 // 18pt @2x Retina
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size)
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
        let cg = nsCtx.cgContext
        cg.setAllowsAntialiasing(true)
        cg.setShouldAntialias(true)

        let inkColor: CGColor
        if state == .awaitingUser {
            inkColor = isDarkMode
                ? CGColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 1.0)
                : CGColor(srgbRed: 0.08, green: 0.10, blue: 0.15, alpha: 1.0)
        } else {
            inkColor = CGColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)
        }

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

            let inner = outer.insetBy(dx: 3.0, dy: 3.0)
            let gap: CGFloat = 1.4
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

        NSGraphicsContext.restoreGraphicsState()
        image.addRepresentation(rep)
        image.isTemplate = (state != .awaitingUser)
        return image
    }
}
