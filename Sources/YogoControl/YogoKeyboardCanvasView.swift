import SwiftUI
import YogoCore

// MARK: - Reusable 6×6 Dot-Matrix Display / Painter

struct DotMatrix6x6View: View {
    let pixels: [YogoCore.RGBColor]?
    var cellSize: CGFloat = 18
    var spacing: CGFloat = 4
    var interactive: Bool = false
    var onTapPixel: ((Int) -> Void)?

    var body: some View {
        VStack(spacing: spacing) {
            ForEach(0..<6, id: \.self) { row in
                HStack(spacing: spacing) {
                    ForEach(0..<6, id: \.self) { col in
                        let idx = row * 6 + col
                        let rgb = (pixels != nil && idx < (pixels?.count ?? 0))
                            ? pixels![idx]
                            : YogoCore.RGBColor(red: 0, green: 0, blue: 0)
                        let isLit = !rgb.isOff
                        RoundedRectangle(cornerRadius: max(1.5, cellSize * 0.24), style: .continuous)
                            .fill(
                                isLit
                                    ? rgb.swiftUIColor
                                    : Color(red: 0.14, green: 0.16, blue: 0.20)
                            )
                            .frame(width: cellSize, height: cellSize)
                            .overlay(
                                RoundedRectangle(cornerRadius: max(1.5, cellSize * 0.24), style: .continuous)
                                    .stroke(Color.white.opacity(isLit ? 0.22 : 0.06), lineWidth: 0.5)
                            )
                            .shadow(
                                color: isLit ? rgb.swiftUIColor.opacity(0.42) : .clear,
                                radius: isLit ? max(2, cellSize * 0.28) : 0
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if interactive {
                                    onTapPixel?(idx)
                                }
                            }
                    }
                }
            }
        }
    }
}

// MARK: - Full YOGO 75 PRO Interactive Hardware Canvas

enum YogoCanvasMode {
    case liveMirror
    case controlPicker
    case keyPainter
}

/// Proportional YOGO 75 PRO 84-key + 6×6 dot matrix + rotary knob + dual side keys canvas
/// grounded in firmware 1.26 (`0x24896`) and official VIA physical layout widths.
struct YogoKeyboardCanvasView: View {
    let mode: YogoCanvasMode
    let frame: LightingFrame?
    var selectedControl: KeyboardControl? = nil
    var highlightedControl: KeyboardControl? = nil
    var triggers: [ControlTrigger] = []
    var compact: Bool = false
    var onSelectControl: ((KeyboardControl) -> Void)?
    var onTapKey: ((Int) -> Void)?
    var onTapPixel: ((Int) -> Void)?

    @State private var hoveredKeyIndex: Int?

    /// Exact physical key widths (`u`) matching `ATK Yogo75 PRO.json` VIA geometry.
    private static let rowSpecs: [[(index: Int, width: CGFloat)]] = [
        // Row 0 (16 keys = 16.0u)
        (0...15).map { ($0, 1.0) },
        // Row 1 (15 keys = 16.0u, Bksp = 2.0u)
        (16...28).map { ($0, 1.0) } + [(29, 2.0), (30, 1.0)],
        // Row 2 (15 keys = 16.0u, Tab = 1.5u, \ = 1.5u)
        [(31, 1.5)] + (32...43).map { ($0, 1.0) } + [(44, 1.5), (45, 1.0)],
        // Row 3 (14 keys = 16.0u, Caps = 1.75u, Enter = 2.25u)
        [(46, 1.75)] + (47...57).map { ($0, 1.0) } + [(58, 2.25), (59, 1.0)],
        // Row 4 (14 keys = 16.0u, LShift = 2.25u, RShift = 1.75u)
        [(60, 2.25)] + (61...70).map { ($0, 1.0) } + [(71, 1.75), (72, 1.0), (73, 1.0)],
        // Row 5 (10 keys = 16.0u, 1.25×3 + Space 6.25 + 1.0×6)
        [(74, 1.25), (75, 1.25), (76, 1.25), (77, 6.25), (78, 1.0), (79, 1.0), (80, 1.0), (81, 1.0), (82, 1.0), (83, 1.0)]
    ]

    var body: some View {
        let unit: CGFloat = compact ? 29 : 35
        let gap: CGFloat = compact ? 3.5 : 4.5
        let keyHeight: CGFloat = unit

        HardwareStageContainer(cornerRadius: 18) {
            VStack(alignment: .leading, spacing: compact ? 8 : 10) {
                HStack(alignment: .center, spacing: compact ? 14 : 18) {
                    // Left: 84-key proportional matrix
                    VStack(alignment: .leading, spacing: gap) {
                        ForEach(Array(Self.rowSpecs.enumerated()), id: \.offset) { _, row in
                            HStack(spacing: gap) {
                                ForEach(row, id: \.index) { item in
                                    keycapView(index: item.index, width: item.width * unit + (item.width - 1) * gap, height: keyHeight)
                                }
                            }
                        }
                    }

                    // Right column: Metallic rotary knob + 6×6 dot matrix + dual side keys
                    VStack(spacing: compact ? 10 : 12) {
                        knobClusterView(size: compact ? 42 : 52)

                        VStack(spacing: 4) {
                            DotMatrix6x6View(
                                pixels: frame?.pixels,
                                cellSize: compact ? 10 : 12.5,
                                spacing: compact ? 2.5 : 3.2,
                                interactive: mode == .keyPainter,
                                onTapPixel: onTapPixel
                            )
                            .padding(compact ? 6 : 8)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.black.opacity(0.62))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .stroke(Color.white.opacity(0.08), lineWidth: 0.75)
                                    )
                            )
                        }

                        sideButtonsView(compact: compact)
                    }
                    .frame(width: compact ? 92 : 114)
                }

                // Compact live hover telemetry strip
                HStack {
                    if let hovered = hoveredKeyIndex, let pos = YogoKeyLayout.position(for: hovered) {
                        Text("LED #\(pos.index) · \(pos.label)  (R\(pos.row), C\(pos.column))")
                            .font(.caption.monospaced())
                            .foregroundStyle(Color.white.opacity(0.82))
                    } else if mode == .controlPicker {
                        Text("点击右侧旋钮或上下侧键选择要编辑的物理控件")
                            .font(.caption)
                            .foregroundStyle(Color.white.opacity(0.55))
                    } else if mode == .keyPainter {
                        Text("点选任意键帽或 6×6 像素进行涂色 / 吸管")
                            .font(.caption)
                            .foregroundStyle(Color.white.opacity(0.55))
                    } else {
                        Text("YOGO 75 PRO · 84 键 + 6×6 点阵实时镜像（纯内存只读，不争抢 HID 锁）")
                            .font(.caption)
                            .foregroundStyle(Color.white.opacity(0.46))
                    }
                    Spacer()
                }
                .frame(height: 16)
            }
            .padding(compact ? 14 : 18)
        }
    }

    private func keycapView(index: Int, width: CGFloat, height: CGFloat) -> some View {
        let color: YogoCore.RGBColor? = frame?.keys.flatMap { $0.indices.contains(index) ? $0[index] : nil }
        let isLit = (color != nil && !color!.isOff)
        let isHovered = (hoveredKeyIndex == index)
        let label = YogoKeyLayout.position(for: index)?.label ?? ""
        let dim = (mode == .controlPicker)

        return ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(
                    isLit
                        ? color!.swiftUIColor.opacity(0.86)
                        : Color(red: 0.145, green: 0.16, blue: 0.195).opacity(dim ? 0.55 : 1.0)
                )
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(
                    isHovered
                        ? Color.white.opacity(0.75)
                        : (isLit ? Color.white.opacity(0.32) : Color.white.opacity(0.08)),
                    lineWidth: isHovered ? 1.2 : 0.6
                )
            if width >= 28 {
                Text(label)
                    .font(.system(size: compact ? 8 : 9, weight: .medium, design: .rounded))
                    .foregroundStyle(
                        isLit
                            ? Color.black.opacity(0.75)
                            : Color.white.opacity(dim ? 0.25 : 0.48)
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 2)
            }
        }
        .frame(width: width, height: height)
        .shadow(
            color: isLit ? color!.swiftUIColor.opacity(0.45) : .clear,
            radius: isLit ? 6 : 0
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                hoveredKeyIndex = index
            } else if hoveredKeyIndex == index {
                hoveredKeyIndex = nil
            }
        }
        .onTapGesture {
            if mode == .keyPainter {
                onTapKey?(index)
            }
        }
    }

    private func knobClusterView(size: CGFloat) -> some View {
        let pressSelected = selectedControl == .rotaryPress || highlightedControl == .rotaryPress
        let ccwSelected = selectedControl == .rotaryCounterclockwise || highlightedControl == .rotaryCounterclockwise
        let cwSelected = selectedControl == .rotaryClockwise || highlightedControl == .rotaryClockwise
        let anyHighlighted = pressSelected || ccwSelected || cwSelected

        return VStack(spacing: 4) {
            HStack(spacing: 6) {
                if mode == .controlPicker {
                    Button {
                        onSelectControl?(.rotaryCounterclockwise)
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(ccwSelected ? Color.accentColor : Color.white.opacity(0.6))
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(ccwSelected ? Color.accentColor.opacity(0.24) : Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }

                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color(red: 0.46, green: 0.49, blue: 0.56),
                                    Color(red: 0.19, green: 0.21, blue: 0.26)
                                ],
                                center: .topLeading,
                                startRadius: 4,
                                endRadius: size * 0.65
                            )
                        )
                        .frame(width: size, height: size)
                        .overlay(
                            Circle()
                                .stroke(
                                    anyHighlighted ? Color.accentColor : Color.white.opacity(0.26),
                                    lineWidth: anyHighlighted ? 2.2 : 1.0
                                )
                        )
                        .shadow(color: anyHighlighted ? Color.accentColor.opacity(0.55) : Color.black.opacity(0.45), radius: anyHighlighted ? 8 : 5)

                    Circle()
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
                        .foregroundStyle(Color.white.opacity(0.22))
                        .frame(width: size - 6, height: size - 6)

                    Image(systemName: "dial.low.fill")
                        .font(.system(size: size * 0.28))
                        .foregroundStyle(pressSelected ? Color.accentColor : Color.white.opacity(0.55))
                }
                .contentShape(Circle())
                .onTapGesture {
                    onSelectControl?(.rotaryPress)
                }

                if mode == .controlPicker {
                    Button {
                        onSelectControl?(.rotaryClockwise)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(cwSelected ? Color.accentColor : Color.white.opacity(0.6))
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(cwSelected ? Color.accentColor.opacity(0.24) : Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }
            }

            if let label = triggerHint(for: .rotaryPress) {
                Text("旋钮 · \(label)")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.5))
            }
        }
    }

    private func sideButtonsView(compact: Bool) -> some View {
        HStack(spacing: 6) {
            sideButtonPill(control: .sideUpper, title: "上侧键", compact: compact)
            sideButtonPill(control: .sideLower, title: "下侧键", compact: compact)
        }
    }

    private func sideButtonPill(control: KeyboardControl, title: String, compact: Bool) -> some View {
        let active = (selectedControl == control || highlightedControl == control)
        let hint = triggerHint(for: control)
        return VStack(spacing: 2) {
            Text(title)
                .font(.system(size: compact ? 8.5 : 9.5, weight: .semibold))
                .foregroundStyle(active ? Color.white : Color.white.opacity(0.75))
            if let hint {
                Text(hint)
                    .font(.system(size: 7.5, design: .monospaced))
                    .foregroundStyle(active ? Color.white.opacity(0.9) : Color.white.opacity(0.45))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, compact ? 5 : 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(active ? Color.accentColor.opacity(0.42) : Color(red: 0.16, green: 0.18, blue: 0.22))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(active ? Color.accentColor : Color.white.opacity(0.14), lineWidth: active ? 1.5 : 0.7)
        )
        .shadow(color: active ? Color.accentColor.opacity(0.45) : .clear, radius: 5)
        .contentShape(Rectangle())
        .onTapGesture {
            onSelectControl?(control)
        }
    }

    private func triggerHint(for control: KeyboardControl) -> String? {
        guard let binding = triggers.first(where: { $0.control == control }) else { return nil }
        return binding.trigger.label
            .replacingOccurrences(of: "Numpad ", with: "N")
            .replacingOccurrences(of: "Num ", with: "N")
    }
}
