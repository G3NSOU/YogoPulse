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
        let totalSize = cellSize * 6 + spacing * 5
        let canvas = Canvas(rendersAsynchronously: false) { context, _ in
            let corner = max(1.2, cellSize * 0.24)
            let glowRadius = max(1.5, cellSize * 0.25)
            for row in 0..<6 {
                for col in 0..<6 {
                    let idx = row * 6 + col
                    let rect = CGRect(
                        x: CGFloat(col) * (cellSize + spacing),
                        y: CGFloat(row) * (cellSize + spacing),
                        width: cellSize,
                        height: cellSize
                    )
                    let path = Path(roundedRect: rect, cornerRadius: corner, style: .continuous)
                    if let rgb = pixels.flatMap({ $0.indices.contains(idx) ? $0[idx] : nil }), !rgb.isOff {
                        var glowCtx = context
                        glowCtx.addFilter(.shadow(color: rgb.swiftUIColor.opacity(0.45), radius: glowRadius))
                        glowCtx.fill(path, with: .color(rgb.swiftUIColor))
                    } else {
                        context.fill(path, with: .color(YogoBoardPalette.dotOff))
                    }
                }
            }
        }
        .frame(width: totalSize, height: totalSize)

        if interactive {
            canvas
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { point in
                    let step = cellSize + spacing
                    let col = Int((point.x / step).rounded(.down))
                    let row = Int((point.y / step).rounded(.down))
                    guard (0..<6).contains(row), (0..<6).contains(col) else { return }
                    let localX = point.x - CGFloat(col) * step
                    let localY = point.y - CGFloat(row) * step
                    guard localX >= 0, localX <= cellSize, localY >= 0, localY <= cellSize else { return }
                    onTapPixel?(row * 6 + col)
                }
        } else {
            canvas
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

private struct YogoBoardTheme {
    let caseTop: Color
    let caseBottom: Color
    let caseStroke: Color?
    let caseInnerRim: Color?
    let plateRecess: Color
    let keyFace: Color
    let keyFaceModifier: Color
    let keyEdge: Color
    let keyTopHighlight: Color
    let keyTopHighlightDim: Color
    let legend: Color
    let legendDim: Color
    let screenBezel: Color
    let screenBezelStroke: Color
    let dotOff: Color
    let knobSeatFill: Color
    let knobSeatStroke: Color
    let knobSeatStrokeActive: Color
    let badgeOpacity: Double
    let shadowOpacity: Double
    let shadowRadius: CGFloat
    let shadowY: CGFloat
    let selectedFillOpacity: Double
    let modifiedFillOpacity: Double

    static func resolved(for colorScheme: ColorScheme) -> YogoBoardTheme {
        if colorScheme == .light {
            // Softened medium-dark anodised gray without outer stroke; separated from light background via gentle drop shadow.
            return YogoBoardTheme(
                caseTop: Color(red: 0.46, green: 0.48, blue: 0.515),
                caseBottom: Color(red: 0.40, green: 0.42, blue: 0.455),
                caseStroke: nil,
                caseInnerRim: nil,
                plateRecess: Color.black.opacity(0.14),
                keyFace: Color(red: 0.55, green: 0.57, blue: 0.605),
                keyFaceModifier: Color(red: 0.495, green: 0.515, blue: 0.55),
                keyEdge: Color.white.opacity(0.08),
                keyTopHighlight: Color.white.opacity(0.07),
                keyTopHighlightDim: Color.white.opacity(0.035),
                legend: Color.white.opacity(0.94),
                legendDim: Color.white.opacity(0.52),
                screenBezel: Color(red: 0.16, green: 0.17, blue: 0.195),
                screenBezelStroke: Color.white.opacity(0.16),
                dotOff: Color(red: 0.26, green: 0.275, blue: 0.31),
                knobSeatFill: Color.black.opacity(0.08),
                knobSeatStroke: Color.white.opacity(0.22),
                knobSeatStrokeActive: Color.white.opacity(0.40),
                badgeOpacity: 0.82,
                shadowOpacity: 0.16,
                shadowRadius: 14,
                shadowY: 5,
                selectedFillOpacity: 0.42,
                modifiedFillOpacity: 0.32
            )
        }
        return YogoBoardTheme(
            caseTop: YogoBoardPalette.caseTop,
            caseBottom: YogoBoardPalette.caseBottom,
            caseStroke: Color.white.opacity(0.13),
            caseInnerRim: nil,
            plateRecess: Color.black.opacity(0.32),
            keyFace: YogoBoardPalette.keyFace,
            keyFaceModifier: YogoBoardPalette.keyFaceModifier,
            keyEdge: YogoBoardPalette.keyEdge,
            keyTopHighlight: Color.white.opacity(0.035),
            keyTopHighlightDim: Color.white.opacity(0.015),
            legend: YogoBoardPalette.legend,
            legendDim: YogoBoardPalette.legendDim,
            screenBezel: YogoBoardPalette.screenBezel,
            screenBezelStroke: Color.white.opacity(0.18),
            dotOff: YogoBoardPalette.dotOff,
            knobSeatFill: Color.white.opacity(0.04),
            knobSeatStroke: Color.white.opacity(0.18),
            knobSeatStrokeActive: Color.white.opacity(0.34),
            badgeOpacity: 0.52,
            shadowOpacity: 0.18,
            shadowRadius: 14,
            shadowY: 6,
            selectedFillOpacity: 0.28,
            modifiedFillOpacity: 0.20
        )
    }
}

// MARK: - Full YOGO 75 PRO Interactive Hardware Canvas

enum YogoCanvasMode {
    case liveMirror
    case controlPicker
    case keyPainter
    case onboardKeyRemapper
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
    var rotaryAngleDegrees: Double = 0
    var triggers: [ControlTrigger] = []
    var maxBoardWidth: CGFloat = .infinity
    var showsStatusLine = true
    var statusOverride: String? = nil
    var statusTrailing: AnyView? = nil
    var onSelectControl: ((KeyboardControl) -> Void)?
    var onTapKey: ((Int) -> Void)?
    var onTapPixel: ((Int) -> Void)?
    var onHoverStatusChange: ((String?) -> Void)? = nil
    var selectedSlot: Int? = nil
    var keycapLabelOverrides: [Int: String] = [:]
    var modifiedSlots: Set<Int> = []
    var protectedSlots: Set<Int> = []
    var onSelectSlot: ((Int) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered: YogoBoardElement?
    @State private var lastPainted: YogoBoardElement?

    /// Case margin around the key block, in key units (total 18.70 × 6.80, aspect 2.75 vs V3 2.734).
    nonisolated private static let margin = 0.40
    nonisolated private static var totalWidthUnits: Double { YogoKeyLayout.boardWidthUnits + margin * 2 }
    nonisolated private static var totalHeightUnits: Double { YogoKeyLayout.boardHeightUnits + margin * 2 }
    nonisolated static var aspectRatio: CGFloat { CGFloat(totalWidthUnits / totalHeightUnits) }

    var body: some View {
        let badgeImage = KeyboardAssetStore.shared.yogo75Badge()
        let theme = YogoBoardTheme.resolved(for: colorScheme)
        VStack(spacing: 8) {
            Canvas(rendersAsynchronously: false) { context, size in
                draw(in: &context, size: size, badgeImage: badgeImage, theme: theme)
            }
            .aspectRatio(Self.aspectRatio, contentMode: .fit)
            .frame(maxWidth: maxBoardWidth)
            .background {
                GeometryReader { proxy in
                    let u = min(
                        proxy.size.width / CGFloat(Self.totalWidthUnits),
                        proxy.size.height / CGFloat(Self.totalHeightUnits)
                    )
                    RoundedRectangle(cornerRadius: u * 0.42, style: .continuous)
                        .fill(theme.caseBottom)
                        .frame(
                            width: CGFloat(Self.totalWidthUnits) * u,
                            height: CGFloat(Self.totalHeightUnits) * u
                        )
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                        .shadow(color: Color.black.opacity(theme.shadowOpacity), radius: theme.shadowRadius, y: theme.shadowY)
                }
            }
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
        .onChange(of: hovered) { _, newValue in
            onHoverStatusChange?(newValue == nil ? nil : statusText)
        }
    }

    // MARK: Status line (fixed height, never shifts layout)

    private var statusLine: some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: statusSymbol)
                .foregroundStyle(.secondary)
                .frame(width: 14)
            Text(statusText)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            if let statusTrailing {
                statusTrailing
            }
        }
        .frame(minHeight: statusTrailing != nil ? 20 : 16)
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
            case .controlPicker: return "点击旋钮、旋钮左右两侧的 ↺ / ↻ 或两颗侧键选择要配置的控件"
            case .keyPainter: return "在键帽或 6×6 像素上点击 / 拖动涂色"
            case .onboardKeyRemapper: return "点击任意按键、侧键 M1/M2 或旋钮（↺ / 按压 / ↻）编辑当前层映射"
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

    private static let screenInset = 0.25

    private func pixelRect(_ index: Int, metrics m: Metrics) -> CGRect {
        let screen = m.rect(YogoKeyLayout.dotMatrixFrame).insetBy(dx: CGFloat(Self.screenInset) * m.unit, dy: CGFloat(Self.screenInset) * m.unit)
        let gap = screen.width * 0.045
        let cell = (screen.width - gap * 5) / 6
        let row = index / 6
        let col = index % 6
        return CGRect(x: screen.minX + CGFloat(col) * (cell + gap), y: screen.minY + CGFloat(row) * (cell + gap), width: cell, height: cell)
    }

    /// Fixed-size comfortable left/right rotation targets flanking the compact V3 inner dial barrel (picker mode only).
    private func rotateTargetRect(clockwise: Bool, metrics m: Metrics) -> CGRect {
        let knob = m.rect(YogoKeyLayout.rotaryEncoderFrame)
        let capDiameter = knob.width * 0.42
        let d: CGFloat = 22
        let offsetX = capDiameter * 0.5 + d * 0.5 + 4
        let cx = knob.midX + (clockwise ? offsetX : -offsetX)
        return CGRect(x: cx - d / 2, y: knob.midY - d / 2, width: d, height: d)
    }

    private func hitTest(_ point: CGPoint, size: CGSize) -> YogoBoardElement? {
        let m = Metrics(size: size)
        if mode == .controlPicker || mode == .onboardKeyRemapper {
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
                guard hypot(value.translation.width, value.translation.height) < 6 else { return }
                switch (mode, hitTest(value.location, size: size)) {
                case (.onboardKeyRemapper, .key(let ledIndex)?):
                    if let slot = OnboardKeySlotCatalog.slot(forLEDIndex: ledIndex) {
                        onSelectSlot?(slot)
                    }
                case (.onboardKeyRemapper, .control(let control)?):
                    if let slot = OnboardKeySlotCatalog.slot(forControl: control) {
                        onSelectSlot?(slot)
                    }
                case (_, .control(let control)?):
                    onSelectControl?(control)
                default:
                    break
                }
            }
    }

    // MARK: Drawing

    private func isActive(_ control: KeyboardControl) -> Bool {
        selectedControl == control || highlightedControl == control
    }

    private func draw(in ctx: inout GraphicsContext, size: CGSize, badgeImage: NSImage?, theme: YogoBoardTheme) {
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
            Gradient(colors: [theme.caseTop, theme.caseBottom]),
            startPoint: CGPoint(x: caseRect.midX, y: caseRect.minY),
            endPoint: CGPoint(x: caseRect.midX, y: caseRect.maxY)
        ))
        if let caseStroke = theme.caseStroke {
            ctx.stroke(casePath, with: .color(caseStroke), lineWidth: max(0.75, u * 0.025))
        }
        if let innerRim = theme.caseInnerRim {
            let rimInset = max(0.75, u * 0.03)
            let rimPath = Path(roundedRect: caseRect.insetBy(dx: rimInset, dy: rimInset), cornerRadius: max(1, u * 0.42 - rimInset), style: .continuous)
            ctx.stroke(rimPath, with: .color(innerRim), lineWidth: max(0.6, u * 0.02))
        }

        // Key plate recess behind the 16u block.
        let plate = m.rect(YogoKeyLayout.PhysicalFrame(x: 0, y: 0, width: YogoKeyLayout.mainBlockWidthUnits, height: YogoKeyLayout.mainBlockHeightUnits), inset: -u * 0.06)
        ctx.fill(Path(roundedRect: plate, cornerRadius: u * 0.16, style: .continuous), with: .color(theme.plateRecess))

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
            let slotID = OnboardKeySlotCatalog.slot(forLEDIndex: index)
            let isSelectedKey = mode == .onboardKeyRemapper && slotID != nil && slotID == selectedSlot
            let isModifiedKey = mode == .onboardKeyRemapper && slotID.map { modifiedSlots.contains($0) } == true
            let isProtectedKey = mode == .onboardKeyRemapper && slotID.map { protectedSlots.contains($0) } == true

            if lit, let color {
                var glow = ctx
                glow.addFilter(.shadow(color: color.swiftUIColor.opacity(0.55), radius: u * 0.18))
                glow.fill(path, with: .color(color.swiftUIColor.opacity(0.92)))
            } else {
                let isModifier = frameU.width > 1.0 || frameU.x >= 15.0 || frameU.y == 0
                let baseFill: Color = {
                    if isSelectedKey {
                        return Color.accentColor.opacity(theme.selectedFillOpacity)
                    }
                    if isModifiedKey {
                        return Color.orange.opacity(theme.modifiedFillOpacity)
                    }
                    return (isModifier ? theme.keyFaceModifier : theme.keyFace).opacity(dimKeys ? 0.55 : 1)
                }()
                ctx.fill(path, with: .color(baseFill))
                // Subtle top highlight to read as a keycap.
                let top = Path(roundedRect: rect.insetBy(dx: u * 0.06, dy: u * 0.05).offsetBy(dx: 0, dy: -u * 0.02), cornerRadius: u * 0.09, style: .continuous)
                ctx.stroke(top, with: .color(dimKeys ? theme.keyTopHighlightDim : theme.keyTopHighlight), lineWidth: 0.6)
            }
            let strokeColor: Color = {
                if isSelectedKey { return Color.accentColor }
                if isModifiedKey { return Color.orange.opacity(0.92) }
                if isHovered { return Color.white.opacity(0.85) }
                if lit { return Color.white.opacity(0.28) }
                return theme.keyEdge
            }()
            ctx.stroke(path, with: .color(strokeColor), lineWidth: (isSelectedKey || isModifiedKey) ? max(1.3, u * 0.05) : (isHovered ? max(1, u * 0.04) : 0.6))

            if isModifiedKey {
                let dotR = max(2.2, u * 0.065)
                let dotRect = CGRect(x: rect.maxX - dotR - u * 0.08, y: rect.minY + u * 0.08, width: dotR, height: dotR)
                ctx.fill(Path(ellipseIn: dotRect), with: .color(Color.orange))
            } else if isProtectedKey {
                let lockGlyph = Text(Image(systemName: "lock.fill"))
                    .font(.system(size: max(5.5, u * 0.14)))
                    .foregroundStyle(Color.white.opacity(0.55))
                ctx.draw(lockGlyph, at: CGPoint(x: rect.maxX - u * 0.14, y: rect.minY + u * 0.15), anchor: .center)
            }

            let overrideText = (mode == .onboardKeyRemapper ? slotID.flatMap { keycapLabelOverrides[$0] } : nil)
            if u >= 16, let rawLabel = overrideText ?? YogoKeyLayout.position(for: index)?.label {
                let label = overrideText ?? Self.v3Legend(for: rawLabel)
                let textColor: Color = lit ? Color.black.opacity(0.75) : (isSelectedKey ? .white : (dimKeys ? theme.legendDim : theme.legend))
                let baseSize = legendSize * (label.count >= 4 && frameU.width <= 1.05 ? 0.72 : 0.96)
                let font = Font.system(size: baseSize, weight: isSelectedKey || isModifiedKey ? .semibold : .regular, design: .rounded)
                if label.count <= 2 {
                    let resolved = ctx.resolve(Text(label).font(font).foregroundStyle(textColor))
                    ctx.draw(resolved, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
                } else {
                    let initial = ctx.resolve(Text(label).font(font).foregroundStyle(textColor))
                    let availableWidth = max(4, rect.width - 4)
                    let measured = initial.measure(in: CGSize(width: 200, height: rect.height))
                    if measured.width > availableWidth, measured.width > 0 {
                        let shrunk = max(5.5, baseSize * (availableWidth / measured.width))
                        let fitted = ctx.resolve(Text(label).font(.system(size: shrunk, weight: isSelectedKey || isModifiedKey ? .semibold : .regular, design: .rounded)).foregroundStyle(textColor))
                        ctx.draw(fitted, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
                    } else {
                        ctx.draw(initial, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
                    }
                }
            }
        }

        drawScreen(in: &ctx, metrics: m, theme: theme)
        drawKnob(in: &ctx, metrics: m, theme: theme)
        drawSideKey(.sideUpper, frame: YogoKeyLayout.sideUpperKeyFrame, in: &ctx, metrics: m)
        drawSideKey(.sideLower, frame: YogoKeyLayout.sideLowerKeyFrame, in: &ctx, metrics: m)
        drawBranding(in: &ctx, metrics: m, badgeImage: badgeImage, theme: theme)
    }

    private func drawScreen(in ctx: inout GraphicsContext, metrics m: Metrics, theme: YogoBoardTheme) {
        let u = m.unit
        let bezel = m.rect(YogoKeyLayout.dotMatrixFrame)
        let bezelPath = Path(roundedRect: bezel, cornerRadius: u * 0.16, style: .continuous)
        ctx.fill(bezelPath, with: .color(theme.screenBezel))
        ctx.stroke(bezelPath, with: .color(theme.screenBezelStroke), lineWidth: 0.9)

        for i in 0..<36 {
            let r = pixelRect(i, metrics: m)
            let p = Path(roundedRect: r, cornerRadius: r.width * 0.24, style: .continuous)
            let rgb = frame?.pixels.flatMap { $0.indices.contains(i) ? $0[i] : nil }
            if let rgb, !rgb.isOff {
                var glow = ctx
                glow.addFilter(.shadow(color: rgb.swiftUIColor.opacity(0.6), radius: r.width * 0.35))
                glow.fill(p, with: .color(rgb.swiftUIColor))
            } else {
                ctx.fill(p, with: .color(theme.dotOff))
            }
            if hovered == .pixel(i) {
                ctx.stroke(p, with: .color(Color.white.opacity(0.9)), lineWidth: 1)
            }
        }

        // Subtle horizontal fluted-glass reed lines + 4 corner hex bolts (matching V3 hardware).
        let reedCount = 12
        for k in 1..<reedCount {
            let y = bezel.minY + bezel.height * CGFloat(k) / CGFloat(reedCount)
            var line = Path()
            line.move(to: CGPoint(x: bezel.minX + u * 0.08, y: y))
            line.addLine(to: CGPoint(x: bezel.maxX - u * 0.08, y: y))
            ctx.stroke(line, with: .color(Color.white.opacity(0.055)), lineWidth: 0.5)
        }
        let boltInset = u * 0.14
        let boltSize = max(2.6, u * 0.11)
        for (bx, by) in [
            (bezel.minX + boltInset, bezel.minY + boltInset),
            (bezel.maxX - boltInset, bezel.minY + boltInset),
            (bezel.minX + boltInset, bezel.maxY - boltInset),
            (bezel.maxX - boltInset, bezel.maxY - boltInset)
        ] {
            let bRect = CGRect(x: bx - boltSize / 2, y: by - boltSize / 2, width: boltSize, height: boltSize)
            ctx.fill(Path(ellipseIn: bRect), with: .color(Color(red: 0.12, green: 0.13, blue: 0.15)))
            ctx.stroke(Path(ellipseIn: bRect), with: .color(Color.white.opacity(0.24)), lineWidth: 0.5)
        }
    }

    private func drawKnob(in ctx: inout GraphicsContext, metrics m: Metrics, theme: YogoBoardTheme) {
        let u = m.unit
        let rect = m.rect(YogoKeyLayout.rotaryEncoderFrame)
        let anyActive = isActive(.rotaryPress) || isActive(.rotaryClockwise) || isActive(.rotaryCounterclockwise)
        let hoveredKnob = hovered == .control(.rotaryPress)

        // Outer concentric machined turned-seat recess ring filling the full 1.44u frame (matching V3 hardware).
        let seatPath = Path(ellipseIn: rect)
        ctx.fill(seatPath, with: .color(theme.knobSeatFill))
        ctx.stroke(seatPath, with: .color(anyActive ? theme.knobSeatStrokeActive : theme.knobSeatStroke), lineWidth: max(0.75, u * 0.02))

        // Compact V3 metallic barrel centered inside the concentric turned seat.
        let barrelSize = rect.width * 0.42
        let barrelRect = CGRect(
            x: rect.midX - barrelSize / 2,
            y: rect.midY - barrelSize / 2,
            width: barrelSize,
            height: barrelSize
        )
        let barrel = Path(ellipseIn: barrelRect)
        var shadowed = ctx
        shadowed.addFilter(.shadow(color: anyActive ? Color.accentColor.opacity(0.65) : Color.black.opacity(0.55), radius: u * (anyActive ? 0.22 : 0.12), y: anyActive ? 0 : u * 0.04))
        shadowed.fill(barrel, with: .radialGradient(
            Gradient(colors: [Color(red: 0.78, green: 0.80, blue: 0.84), Color(red: 0.42, green: 0.45, blue: 0.50)]),
            center: CGPoint(x: barrelRect.minX + barrelRect.width * 0.32, y: barrelRect.minY + barrelRect.height * 0.28),
            startRadius: 0,
            endRadius: barrelRect.width * 0.85
        ))
        // Knurled metallic rim ticks.
        let ticks = 24
        let baseAngle = rotaryAngleDegrees * .pi / 180.0
        for t in 0..<ticks {
            let a = baseAngle + Double(t) / Double(ticks) * .pi * 2
            let r0 = barrelRect.width / 2 * 0.78
            let r1 = barrelRect.width / 2 * 0.98
            var tick = Path()
            tick.move(to: CGPoint(x: barrelRect.midX + CGFloat(cos(a)) * r0, y: barrelRect.midY + CGFloat(sin(a)) * r0))
            tick.addLine(to: CGPoint(x: barrelRect.midX + CGFloat(cos(a)) * r1, y: barrelRect.midY + CGFloat(sin(a)) * r1))
            ctx.stroke(tick, with: .color(Color.black.opacity(0.35)), lineWidth: max(0.5, u * 0.016))
        }

        // Matte black flat dial top face (80% of barrel diameter) + rotating white orientation dot.
        let faceSize = barrelRect.width * 0.80
        let faceRect = CGRect(
            x: barrelRect.midX - faceSize / 2,
            y: barrelRect.midY - faceSize / 2,
            width: faceSize,
            height: faceSize
        )
        let facePath = Path(ellipseIn: faceRect)
        ctx.fill(facePath, with: .linearGradient(
            Gradient(colors: [Color(red: 0.16, green: 0.17, blue: 0.20), Color(red: 0.07, green: 0.08, blue: 0.10)]),
            startPoint: CGPoint(x: faceRect.midX, y: faceRect.minY),
            endPoint: CGPoint(x: faceRect.midX, y: faceRect.maxY)
        ))
        ctx.stroke(barrel, with: .color(anyActive ? Color.accentColor : (hoveredKnob ? Color.white.opacity(0.85) : Color.white.opacity(0.24))), lineWidth: anyActive ? max(1.4, u * 0.045) : 0.85)

        let dotAngle = baseAngle - .pi / 2
        let dotDist = faceRect.width * 0.30
        let dotSize = max(1.9, u * 0.062)
        let dotCenter = CGPoint(
            x: faceRect.midX + CGFloat(cos(dotAngle)) * dotDist,
            y: faceRect.midY + CGFloat(sin(dotAngle)) * dotDist
        )
        let dotRect = CGRect(x: dotCenter.x - dotSize / 2, y: dotCenter.y - dotSize / 2, width: dotSize, height: dotSize)
        ctx.fill(Path(ellipseIn: dotRect), with: .color(Color.white.opacity(0.92)))

        if mode == .controlPicker || mode == .onboardKeyRemapper {
            for clockwise in [false, true] {
                let control: KeyboardControl = clockwise ? .rotaryClockwise : .rotaryCounterclockwise
                let target = rotateTargetRect(clockwise: clockwise, metrics: m)
                let slotMatch = mode == .onboardKeyRemapper && OnboardKeySlotCatalog.slot(forControl: control) == selectedSlot
                let active = isActive(control) || slotMatch
                let hoveredTarget = hovered == .control(control)
                let circle = Path(ellipseIn: target)
                ctx.fill(circle, with: .color(active ? Color.accentColor : Color.black.opacity(hoveredTarget ? 0.68 : 0.48)))
                ctx.stroke(circle, with: .color(Color.white.opacity(active ? 0.92 : (hoveredTarget ? 0.65 : 0.30))), lineWidth: active ? 1.3 : 0.9)
                let glyph = Text(Image(systemName: clockwise ? "arrow.clockwise" : "arrow.counterclockwise"))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.white.opacity(active ? 1.0 : 0.90))
                ctx.draw(glyph, at: CGPoint(x: target.midX, y: target.midY), anchor: .center)
            }
        }
    }

    private func drawSideKey(_ control: KeyboardControl, frame f: YogoKeyLayout.PhysicalFrame, in ctx: inout GraphicsContext, metrics m: Metrics) {
        let u = m.unit
        let rect = m.rect(f, inset: u * 0.03)
        let path = Path(roundedRect: rect, cornerRadius: u * 0.14, style: .continuous)
        let controlSlot = OnboardKeySlotCatalog.slot(forControl: control)
        let active = isActive(control) || (mode == .onboardKeyRemapper && controlSlot != nil && controlSlot == selectedSlot)
        let isModifiedControl = mode == .onboardKeyRemapper && controlSlot.map { modifiedSlots.contains($0) } == true
        let isHovered = hovered == .control(control)
        // V3 physical hardware: M1 (upper) is pearl white with black center dot; M2 (lower) is matte black with white center dot.
        let isUpper = (control == .sideUpper)
        let face: Color = isUpper ? Color(red: 0.89, green: 0.90, blue: 0.92) : Color(red: 0.10, green: 0.105, blue: 0.125)
        var shadowed = ctx
        shadowed.addFilter(.shadow(color: active ? Color.accentColor.opacity(0.65) : (isModifiedControl ? Color.orange.opacity(0.55) : Color.black.opacity(0.45)), radius: u * (active ? 0.2 : 0.08), y: active ? 0 : u * 0.03))
        shadowed.fill(path, with: .color(face))
        ctx.stroke(path, with: .color(active ? Color.accentColor : (isModifiedControl ? Color.orange : (isHovered ? Color.white.opacity(0.85) : Color.white.opacity(0.18)))), lineWidth: (active || isModifiedControl) ? max(1.5, u * 0.05) : 0.8)

        let ink: Color = isUpper ? Color.black.opacity(0.76) : Color.white.opacity(0.86)
        let dotSize = max(2.2, u * 0.085)
        let hint = (mode == .onboardKeyRemapper ? controlSlot.flatMap { keycapLabelOverrides[$0] } : nil) ?? triggerLabel(for: control)
        if let hint, u >= 28 {
            let dotRect = CGRect(x: rect.midX - dotSize / 2, y: rect.midY - u * 0.12 - dotSize / 2, width: dotSize, height: dotSize)
            ctx.fill(Path(ellipseIn: dotRect), with: .color(ink))
            let sub = Text(hint).font(.system(size: max(5.5, u * 0.14), weight: .medium, design: .monospaced)).foregroundStyle(ink.opacity(0.72))
            ctx.draw(sub, at: CGPoint(x: rect.midX, y: rect.midY + u * 0.14), anchor: .center)
        } else {
            let dotRect = CGRect(x: rect.midX - dotSize / 2, y: rect.midY - dotSize / 2, width: dotSize, height: dotSize)
            ctx.fill(Path(ellipseIn: dotRect), with: .color(ink))
        }
    }

    // MARK: - V3 Bottom-Right YOGO 75 Badge (Single Unified Image — Scales Strictly With Board)

    /// Exact top 84/192 rows of the V3 bottom-right badge footprint (512:84 aspect ratio,
    /// height = 0.372 * 84 / 192 = 0.16275u), keeping x/y/width locked so 'YOGO 75' stays at
    /// the exact same relative position as Build 8 with zero shift.
    private static let yogo75BadgeFrame = YogoKeyLayout.PhysicalFrame(
        x: 16.554,
        y: 5.62,
        width: 0.992,
        height: 0.16275
    )

    private func drawBranding(in ctx: inout GraphicsContext, metrics m: Metrics, badgeImage: NSImage?, theme: YogoBoardTheme) {
        guard let badgeImage else { return }
        let badgeRect = m.rect(Self.yogo75BadgeFrame)
        ctx.drawLayer { layerCtx in
            layerCtx.opacity = theme.badgeOpacity
            layerCtx.draw(Image(nsImage: badgeImage), in: badgeRect)
        }
    }

    private static func v3Legend(for label: String) -> String {
        switch label {
        case "Esc": "esc"
        case "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12": label.lowercased()
        case "PrtSc": "prt"
        case "Ins": "ins"
        case "Del": "del"
        case "Bksp": "bksp"
        case "Home": "home"
        case "Tab": "tab"
        case "End": "end"
        case "Caps": "caps"
        case "Enter": "enter"
        case "PgUp": "pgup"
        case "LShift", "RShift": "shift"
        case "PgDn": "pgdn"
        case "LCtrl", "RCtrl": "ctrl"
        case "LWin": "opt"
        case "LAlt", "RAlt": "cmd"
        case "Fn": "fn"
        case "Space": ""
        default: label
        }
    }

    private func triggerLabel(for control: KeyboardControl) -> String? {
        guard let binding = triggers.first(where: { $0.control == control }) else { return nil }
        return binding.trigger.label
            .replacingOccurrences(of: "Numpad ", with: "N")
            .replacingOccurrences(of: "Num ", with: "N")
    }
}
