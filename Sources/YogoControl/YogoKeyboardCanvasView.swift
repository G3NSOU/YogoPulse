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
                        let rgb = pixels.flatMap { $0.indices.contains(idx) ? $0[idx] : nil }
                        let isLit = rgb.map { !$0.isOff } ?? false
                        RoundedRectangle(cornerRadius: max(1.2, cellSize * 0.24), style: .continuous)
                            .fill(isLit ? rgb!.swiftUIColor : YogoBoardPalette.dotOff)
                            .frame(width: cellSize, height: cellSize)
                            .shadow(color: isLit ? rgb!.swiftUIColor.opacity(0.45) : .clear, radius: isLit ? max(1.5, cellSize * 0.25) : 0)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if interactive { onTapPixel?(idx) }
                            }
                    }
                }
            }
        }
    }
}

/// Dark matte bezel used wherever a stand-alone 6×6 preview is shown, so every preview
/// on every page shares one visual language.
struct DotMatrixPreview: View {
    let pixels: [YogoCore.RGBColor]?
    var cellSize: CGFloat = 14
    var spacing: CGFloat = 3.5

    var body: some View {
        DotMatrix6x6View(pixels: pixels, cellSize: cellSize, spacing: spacing)
            .padding(cellSize * 0.55)
            .background(
                RoundedRectangle(cornerRadius: cellSize * 0.75, style: .continuous)
                    .fill(YogoBoardPalette.screenBezel)
                    .overlay(
                        RoundedRectangle(cornerRadius: cellSize * 0.75, style: .continuous)
                            .stroke(Color.white.opacity(0.10), lineWidth: 0.75)
                    )
            )
    }
}

enum YogoBoardPalette {
    static let caseTop = Color(red: 0.118, green: 0.126, blue: 0.150)
    static let caseBottom = Color(red: 0.074, green: 0.080, blue: 0.098)
    static let keyFace = Color(red: 0.170, green: 0.180, blue: 0.212)
    static let keyFaceModifier = Color(red: 0.135, green: 0.144, blue: 0.172)
    static let keyEdge = Color.white.opacity(0.07)
    static let legend = Color.white.opacity(0.62)
    static let legendDim = Color.white.opacity(0.28)
    static let screenBezel = Color(red: 0.035, green: 0.038, blue: 0.048)
    static let dotOff = Color(red: 0.125, green: 0.135, blue: 0.165)
}

// MARK: - Full YOGO 75 PRO Interactive Hardware Canvas

enum YogoCanvasMode {
    case liveMirror
    case controlPicker
    case keyPainter
}

/// Hit-testable element of the physical board.
enum YogoBoardElement: Equatable {
    case key(Int)
    case pixel(Int)
    case control(KeyboardControl)
}

/// Physically accurate YOGO 75 PRO board drawn from the official VIA geometry
/// (`YogoKeyLayout.physicalFrames` + right control column). The whole board is a
/// single `Canvas` scaled uniformly into the available width (`aspectRatio(.fit)`),
/// so it is always centred, never overflows and never re-flows while resizing.
struct YogoKeyboardCanvasView: View {
    let mode: YogoCanvasMode
    let frame: LightingFrame?
    var selectedControl: KeyboardControl? = nil
    var highlightedControl: KeyboardControl? = nil
    var triggers: [ControlTrigger] = []
    var maxBoardWidth: CGFloat = .infinity
    var showsStatusLine = true
    var statusOverride: String? = nil
    var onSelectControl: ((KeyboardControl) -> Void)?
    var onTapKey: ((Int) -> Void)?
    var onTapPixel: ((Int) -> Void)?

    @State private var hovered: YogoBoardElement?
    @State private var lastPainted: YogoBoardElement?

    /// Case margin around the key block, in key units.
    nonisolated private static let margin = 0.42
    nonisolated private static var totalWidthUnits: Double { YogoKeyLayout.boardWidthUnits + margin * 2 }
    nonisolated private static var totalHeightUnits: Double { YogoKeyLayout.boardHeightUnits + margin * 2 }
    nonisolated static var aspectRatio: CGFloat { CGFloat(totalWidthUnits / totalHeightUnits) }

    var body: some View {
        VStack(spacing: 8) {
            Canvas(rendersAsynchronously: false) { context, size in
                draw(in: &context, size: size)
            }
            .aspectRatio(Self.aspectRatio, contentMode: .fit)
            .frame(maxWidth: maxBoardWidth)
            .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
            .overlay {
                GeometryReader { proxy in
                    Color.clear
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let point):
                                let element = hitTest(point, size: proxy.size)
                                if element != hovered { hovered = element }
                            case .ended:
                                hovered = nil
                            }
                        }
                        .gesture(interactionGesture(size: proxy.size))
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("YOGO 75 PRO 键盘视图")

            if showsStatusLine {
                statusLine
                    .frame(maxWidth: maxBoardWidth)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: Status line (fixed height, never shifts layout)

    private var statusLine: some View {
        HStack(spacing: 6) {
            Image(systemName: statusSymbol)
                .foregroundStyle(.secondary)
                .frame(width: 14)
            Text(statusText)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .frame(height: 16)
        .padding(.horizontal, 4)
    }

    private var statusSymbol: String {
        switch hovered {
        case .key: "keyboard"
        case .pixel: "square.grid.3x3"
        case .control: "dial.low"
        case nil: mode == .liveMirror ? "eye" : "hand.point.up.left"
        }
    }

    private var statusText: String {
        switch hovered {
        case .key(let index):
            let pos = YogoKeyLayout.position(for: index)
            return "\(pos?.label ?? "?") · LED #\(index) · 矩阵 R\(pos?.row ?? 0) C\(pos?.column ?? 0)"
        case .pixel(let index):
            return "点阵像素 #\(index) · 第 \(index / 6 + 1) 行 第 \(index % 6 + 1) 列"
        case .control(let control):
            let binding = triggerLabel(for: control).map { " · 触发键 \($0)" } ?? " · 未绑定"
            return AppCoordinator.controlLabel(control) + binding
        case nil:
            if let statusOverride {
                return statusOverride
            }
            switch mode {
            case .liveMirror: return "实时镜像当前灯效合成帧（只读内存镜像，不占用 HID）"
            case .controlPicker: return "点击旋钮、旋钮上方的 ↺ / ↻ 或两颗侧键选择要配置的控件"
            case .keyPainter: return "在键帽或 6×6 像素上点击 / 拖动涂色"
            }
        }
    }

    // MARK: Geometry

    private struct Metrics {
        let unit: CGFloat
        let origin: CGPoint

        init(size: CGSize) {
            let u = min(size.width / CGFloat(YogoKeyboardCanvasView.totalWidthUnits),
                        size.height / CGFloat(YogoKeyboardCanvasView.totalHeightUnits))
            unit = max(0.0001, u)
            let boardW = CGFloat(YogoKeyboardCanvasView.totalWidthUnits) * u
            let boardH = CGFloat(YogoKeyboardCanvasView.totalHeightUnits) * u
            origin = CGPoint(
                x: (size.width - boardW) / 2 + CGFloat(YogoKeyboardCanvasView.margin) * u,
                y: (size.height - boardH) / 2 + CGFloat(YogoKeyboardCanvasView.margin) * u
            )
        }

        func rect(_ f: YogoKeyLayout.PhysicalFrame, inset: CGFloat = 0) -> CGRect {
            CGRect(
                x: origin.x + CGFloat(f.x) * unit,
                y: origin.y + CGFloat(f.y) * unit,
                width: CGFloat(f.width) * unit,
                height: CGFloat(f.height) * unit
            ).insetBy(dx: inset, dy: inset)
        }

        func units(of point: CGPoint) -> (Double, Double) {
            (Double((point.x - origin.x) / unit), Double((point.y - origin.y) / unit))
        }
    }

    private static let screenInset = 0.16

    private func pixelRect(_ index: Int, metrics m: Metrics) -> CGRect {
        let screen = m.rect(YogoKeyLayout.dotMatrixFrame).insetBy(dx: CGFloat(Self.screenInset) * m.unit, dy: CGFloat(Self.screenInset) * m.unit)
        let gap = screen.width * 0.045
        let cell = (screen.width - gap * 5) / 6
        let row = index / 6
        let col = index % 6
        return CGRect(x: screen.minX + CGFloat(col) * (cell + gap), y: screen.minY + CGFloat(row) * (cell + gap), width: cell, height: cell)
    }

    /// Small rotate-direction targets between the screen and the encoder (picker mode only).
    private func rotateTargetRect(clockwise: Bool, metrics m: Metrics) -> CGRect {
        let knob = YogoKeyLayout.rotaryEncoderFrame
        let d = 0.42
        let cy = (YogoKeyLayout.dotMatrixFrame.maxY + knob.y) / 2
        let cx = knob.midX + (clockwise ? 0.3 : -0.3)
        return m.rect(YogoKeyLayout.PhysicalFrame(x: cx - d / 2, y: cy - d / 2, width: d, height: d))
    }

    private func hitTest(_ point: CGPoint, size: CGSize) -> YogoBoardElement? {
        let m = Metrics(size: size)
        if mode == .controlPicker {
            if rotateTargetRect(clockwise: false, metrics: m).insetBy(dx: -3, dy: -3).contains(point) { return .control(.rotaryCounterclockwise) }
            if rotateTargetRect(clockwise: true, metrics: m).insetBy(dx: -3, dy: -3).contains(point) { return .control(.rotaryClockwise) }
        }
        let knob = m.rect(YogoKeyLayout.rotaryEncoderFrame)
        if Path(ellipseIn: knob).contains(point) { return .control(.rotaryPress) }
        if m.rect(YogoKeyLayout.sideUpperKeyFrame).contains(point) { return .control(.sideUpper) }
        if m.rect(YogoKeyLayout.sideLowerKeyFrame).contains(point) { return .control(.sideLower) }
        if m.rect(YogoKeyLayout.dotMatrixFrame).contains(point) {
            for i in 0..<36 where pixelRect(i, metrics: m).insetBy(dx: -1.5, dy: -1.5).contains(point) {
                return .pixel(i)
            }
            return nil
        }
        let (ux, uy) = m.units(of: point)
        return YogoKeyLayout.keyIndex(atX: ux, y: uy).map { .key($0) }
    }

    private func interactionGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                guard let element = hitTest(value.location, size: size) else { return }
                switch (mode, element) {
                case (.keyPainter, .key(let i)):
                    if lastPainted != element { lastPainted = element; onTapKey?(i) }
                case (.keyPainter, .pixel(let i)):
                    if lastPainted != element { lastPainted = element; onTapPixel?(i) }
                default:
                    break
                }
            }
            .onEnded { value in
                defer { lastPainted = nil }
                guard mode != .keyPainter else { return }
                if case .control(let control)? = hitTest(value.location, size: size),
                   hypot(value.translation.width, value.translation.height) < 6 {
                    onSelectControl?(control)
                }
            }
    }

    // MARK: Drawing

    private func isActive(_ control: KeyboardControl) -> Bool {
        selectedControl == control || highlightedControl == control
    }

    private func draw(in ctx: inout GraphicsContext, size: CGSize) {
        let m = Metrics(size: size)
        let u = m.unit

        // Anodised case.
        let caseRect = CGRect(
            x: m.origin.x - CGFloat(Self.margin) * u,
            y: m.origin.y - CGFloat(Self.margin) * u,
            width: CGFloat(Self.totalWidthUnits) * u,
            height: CGFloat(Self.totalHeightUnits) * u
        )
        let casePath = Path(roundedRect: caseRect, cornerRadius: u * 0.42, style: .continuous)
        ctx.fill(casePath, with: .linearGradient(
            Gradient(colors: [YogoBoardPalette.caseTop, YogoBoardPalette.caseBottom]),
            startPoint: CGPoint(x: caseRect.midX, y: caseRect.minY),
            endPoint: CGPoint(x: caseRect.midX, y: caseRect.maxY)
        ))
        ctx.stroke(casePath, with: .color(Color.white.opacity(0.13)), lineWidth: max(0.75, u * 0.025))

        // Key plate recess behind the 16u block.
        let plate = m.rect(YogoKeyLayout.PhysicalFrame(x: 0, y: 0, width: YogoKeyLayout.mainBlockWidthUnits, height: YogoKeyLayout.mainBlockHeightUnits), inset: -u * 0.06)
        ctx.fill(Path(roundedRect: plate, cornerRadius: u * 0.16, style: .continuous), with: .color(Color.black.opacity(0.32)))

        let keyGap = u * 0.075
        let dimKeys = mode == .controlPicker
        let legendSize = max(6.5, min(13, u * 0.235))

        for index in 0..<YogoKeyLayout.keyCount {
            let frameU = YogoKeyLayout.physicalFrames[index]
            let rect = m.rect(frameU, inset: keyGap / 2)
            let path = Path(roundedRect: rect, cornerRadius: u * 0.12, style: .continuous)
            let color = frame?.keys.flatMap { $0.indices.contains(index) ? $0[index] : nil }
            let lit = color.map { !$0.isOff } ?? false
            let isHovered = hovered == .key(index)

            if lit, let color {
                var glow = ctx
                glow.addFilter(.shadow(color: color.swiftUIColor.opacity(0.55), radius: u * 0.18))
                glow.fill(path, with: .color(color.swiftUIColor.opacity(0.92)))
            } else {
                let isModifier = frameU.width > 1.0 || frameU.x >= 15.0 || frameU.y == 0
                ctx.fill(path, with: .color((isModifier ? YogoBoardPalette.keyFaceModifier : YogoBoardPalette.keyFace).opacity(dimKeys ? 0.55 : 1)))
                // Subtle top highlight to read as a keycap.
                let top = Path(roundedRect: rect.insetBy(dx: u * 0.06, dy: u * 0.05).offsetBy(dx: 0, dy: -u * 0.02), cornerRadius: u * 0.09, style: .continuous)
                ctx.stroke(top, with: .color(Color.white.opacity(dimKeys ? 0.015 : 0.035)), lineWidth: 0.6)
            }
            ctx.stroke(path, with: .color(isHovered ? Color.white.opacity(0.85) : (lit ? Color.white.opacity(0.28) : YogoBoardPalette.keyEdge)), lineWidth: isHovered ? max(1, u * 0.04) : 0.6)

            if u >= 16, let label = YogoKeyLayout.position(for: index)?.label {
                let textColor: Color = lit ? Color.black.opacity(0.75) : (dimKeys ? YogoBoardPalette.legendDim : YogoBoardPalette.legend)
                let baseSize = legendSize * (label.count >= 4 && frameU.width <= 1.05 ? 0.80 : 1.0)
                let initial = ctx.resolve(Text(label).font(.system(size: baseSize, weight: .medium, design: .rounded)).foregroundStyle(textColor))
                let availableWidth = max(4, rect.width - 4)
                let measured = initial.measure(in: CGSize(width: 200, height: rect.height))
                if measured.width > availableWidth, measured.width > 0 {
                    let shrunk = max(5.5, baseSize * (availableWidth / measured.width))
                    let fitted = ctx.resolve(Text(label).font(.system(size: shrunk, weight: .medium, design: .rounded)).foregroundStyle(textColor))
                    ctx.draw(fitted, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
                } else {
                    ctx.draw(initial, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
                }
            }
        }

        drawScreen(in: &ctx, metrics: m)
        drawKnob(in: &ctx, metrics: m)
        drawSideKey(.sideUpper, frame: YogoKeyLayout.sideUpperKeyFrame, in: &ctx, metrics: m)
        drawSideKey(.sideLower, frame: YogoKeyLayout.sideLowerKeyFrame, in: &ctx, metrics: m)
    }

    private func drawScreen(in ctx: inout GraphicsContext, metrics m: Metrics) {
        let u = m.unit
        let bezel = m.rect(YogoKeyLayout.dotMatrixFrame)
        let bezelPath = Path(roundedRect: bezel, cornerRadius: u * 0.16, style: .continuous)
        ctx.fill(bezelPath, with: .color(YogoBoardPalette.screenBezel))
        ctx.stroke(bezelPath, with: .color(Color.white.opacity(0.12)), lineWidth: 0.75)

        for i in 0..<36 {
            let r = pixelRect(i, metrics: m)
            let p = Path(roundedRect: r, cornerRadius: r.width * 0.24, style: .continuous)
            let rgb = frame?.pixels.flatMap { $0.indices.contains(i) ? $0[i] : nil }
            if let rgb, !rgb.isOff {
                var glow = ctx
                glow.addFilter(.shadow(color: rgb.swiftUIColor.opacity(0.6), radius: r.width * 0.35))
                glow.fill(p, with: .color(rgb.swiftUIColor))
            } else {
                ctx.fill(p, with: .color(YogoBoardPalette.dotOff))
            }
            if hovered == .pixel(i) {
                ctx.stroke(p, with: .color(Color.white.opacity(0.9)), lineWidth: 1)
            }
        }
    }

    private func drawKnob(in ctx: inout GraphicsContext, metrics m: Metrics) {
        let u = m.unit
        let rect = m.rect(YogoKeyLayout.rotaryEncoderFrame)
        let anyActive = isActive(.rotaryPress) || isActive(.rotaryClockwise) || isActive(.rotaryCounterclockwise)
        let hoveredKnob = hovered == .control(.rotaryPress)
        let knob = Path(ellipseIn: rect)

        var shadowed = ctx
        shadowed.addFilter(.shadow(color: anyActive ? Color.accentColor.opacity(0.6) : Color.black.opacity(0.55), radius: u * (anyActive ? 0.22 : 0.12), y: anyActive ? 0 : u * 0.04))
        shadowed.fill(knob, with: .radialGradient(
            Gradient(colors: [Color(red: 0.62, green: 0.65, blue: 0.70), Color(red: 0.30, green: 0.32, blue: 0.37), Color(red: 0.18, green: 0.19, blue: 0.23)]),
            center: CGPoint(x: rect.minX + rect.width * 0.32, y: rect.minY + rect.height * 0.28),
            startRadius: 0,
            endRadius: rect.width * 0.85
        ))
        // Knurled rim.
        let ticks = 36
        for t in 0..<ticks {
            let a = Double(t) / Double(ticks) * .pi * 2
            let r0 = rect.width / 2 * 0.86
            let r1 = rect.width / 2 * 0.98
            var tick = Path()
            tick.move(to: CGPoint(x: rect.midX + CGFloat(cos(a)) * r0, y: rect.midY + CGFloat(sin(a)) * r0))
            tick.addLine(to: CGPoint(x: rect.midX + CGFloat(cos(a)) * r1, y: rect.midY + CGFloat(sin(a)) * r1))
            ctx.stroke(tick, with: .color(Color.black.opacity(0.22)), lineWidth: max(0.5, u * 0.018))
        }
        ctx.stroke(knob, with: .color(anyActive ? Color.accentColor : (hoveredKnob ? Color.white.opacity(0.8) : Color.white.opacity(0.22))), lineWidth: anyActive ? max(1.5, u * 0.05) : 0.9)
        // Indicator notch.
        var notch = Path()
        notch.move(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.14))
        notch.addLine(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.30))
        ctx.stroke(notch, with: .color(Color.white.opacity(0.75)), style: StrokeStyle(lineWidth: max(1, u * 0.04), lineCap: .round))

        if mode == .controlPicker {
            for clockwise in [false, true] {
                let control: KeyboardControl = clockwise ? .rotaryClockwise : .rotaryCounterclockwise
                let target = rotateTargetRect(clockwise: clockwise, metrics: m)
                let active = isActive(control)
                let hoveredTarget = hovered == .control(control)
                let circle = Path(ellipseIn: target)
                ctx.fill(circle, with: .color(active ? Color.accentColor : Color.white.opacity(hoveredTarget ? 0.22 : 0.10)))
                let glyph = Text(Image(systemName: clockwise ? "arrow.clockwise" : "arrow.counterclockwise"))
                    .font(.system(size: max(7, target.width * 0.5), weight: .bold))
                    .foregroundStyle(active ? Color.white : Color.white.opacity(0.78))
                ctx.draw(glyph, at: CGPoint(x: target.midX, y: target.midY), anchor: .center)
            }
        }
    }

    private func drawSideKey(_ control: KeyboardControl, frame f: YogoKeyLayout.PhysicalFrame, in ctx: inout GraphicsContext, metrics m: Metrics) {
        let u = m.unit
        let rect = m.rect(f, inset: u * 0.08)
        let path = Path(roundedRect: rect, cornerRadius: u * 0.2, style: .continuous)
        let active = isActive(control)
        let isHovered = hovered == .control(control)
        // Black (upper) / white (lower) two-tone side keys as on the real board.
        let face: Color = control == .sideUpper ? Color(red: 0.10, green: 0.105, blue: 0.125) : Color(red: 0.86, green: 0.87, blue: 0.89)
        var shadowed = ctx
        shadowed.addFilter(.shadow(color: active ? Color.accentColor.opacity(0.6) : Color.black.opacity(0.45), radius: u * (active ? 0.2 : 0.08), y: active ? 0 : u * 0.03))
        shadowed.fill(path, with: .color(face))
        ctx.stroke(path, with: .color(active ? Color.accentColor : (isHovered ? Color.white.opacity(0.85) : Color.white.opacity(0.16))), lineWidth: active ? max(1.5, u * 0.05) : 0.8)

        if u >= 16 {
            let title = control == .sideUpper ? "上" : "下"
            let hint = triggerLabel(for: control)
            let ink: Color = control == .sideUpper ? Color.white.opacity(0.78) : Color.black.opacity(0.68)
            let main = Text(title).font(.system(size: max(7, u * 0.26), weight: .semibold, design: .rounded)).foregroundStyle(ink)
            if let hint, u >= 26 {
                ctx.draw(main, at: CGPoint(x: rect.midX, y: rect.midY - u * 0.13), anchor: .center)
                let sub = Text(hint).font(.system(size: max(6, u * 0.17), weight: .medium, design: .monospaced)).foregroundStyle(ink.opacity(0.75))
                ctx.draw(sub, at: CGPoint(x: rect.midX, y: rect.midY + u * 0.17), anchor: .center)
            } else {
                ctx.draw(main, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
            }
        }
    }

    private func triggerLabel(for control: KeyboardControl) -> String? {
        guard let binding = triggers.first(where: { $0.control == control }) else { return nil }
        return binding.trigger.label
            .replacingOccurrences(of: "Numpad ", with: "N")
            .replacingOccurrences(of: "Num ", with: "N")
    }
}
