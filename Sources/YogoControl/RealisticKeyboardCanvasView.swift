import AppKit
import SwiftUI
import YogoCore

// MARK: - Normalized Asset Manifest & Lazy Cache

struct KeyboardNormalizedRect: Codable, Equatable, Sendable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    func cgRect(in size: CGSize) -> CGRect {
        CGRect(
            x: x * size.width,
            y: y * size.height,
            width: width * size.width,
            height: height * size.height
        )
    }
}

struct KeyboardLayoutManifest: Codable, Equatable, Sendable {
    let imageWidth: Double
    let imageHeight: Double
    let keys: [KeyboardNormalizedRect]
    let pixels: [KeyboardNormalizedRect]
    let dotMatrixGlass: KeyboardNormalizedRect
    let dotMatrixGlassOverlay: KeyboardNormalizedRect
    let dial: KeyboardNormalizedRect
    let dialOverlay: KeyboardNormalizedRect
    let sideUpper: KeyboardNormalizedRect
    let sideUpperOverlay: KeyboardNormalizedRect
    let sideLower: KeyboardNormalizedRect
    let sideLowerOverlay: KeyboardNormalizedRect
    let closeUpGlassRect: KeyboardNormalizedRect?
    let closeUpCavityRect: KeyboardNormalizedRect?

    var aspectRatio: CGFloat {
        guard imageHeight > 0 else { return CGFloat(2000.0 / 760.0) }
        return CGFloat(imageWidth / imageHeight)
    }
}

struct KeyboardTextureSet {
    let chassis: NSImage
    let keycaps: NSImage
    let dial: NSImage
    let sideUpper: NSImage
    let sideLower: NSImage
}

/// Loads keyboard layered textures lazily ONLY while a realistic keyboard view is mounted,
/// and releases decoded images when the console window closes so menu-bar idle keeps minimal RAM.
@MainActor
final class KeyboardAssetStore {
    static let shared = KeyboardAssetStore()

    private var activeRetainers = 0
    private var cachedManifest: KeyboardLayoutManifest?
    private var darkTextures: KeyboardTextureSet?
    private var lightTextures: KeyboardTextureSet?
    private var darkCloseUpBezel: NSImage?
    private var lightCloseUpBezel: NSImage?
    private var cachedYogo75Badge: NSImage?

    private init() {}

    static func assetsDirectoryURL() -> URL? {
        if let bundleRes = Bundle.main.resourceURL?.appendingPathComponent("KeyboardAssets", isDirectory: true),
           FileManager.default.fileExists(atPath: bundleRes.appendingPathComponent("layout-manifest.json").path) {
            return bundleRes
        }
        // Fallback for `swift run` development launches outside a packaged .app bundle.
        let cwdCandidate = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/KeyboardAssets", isDirectory: true)
        if FileManager.default.fileExists(atPath: cwdCandidate.appendingPathComponent("layout-manifest.json").path) {
            return cwdCandidate
        }
        return nil
    }

    func retain() {
        activeRetainers += 1
    }

    func release() {
        activeRetainers = max(0, activeRetainers - 1)
        if activeRetainers == 0 {
            darkTextures = nil
            lightTextures = nil
            darkCloseUpBezel = nil
            lightCloseUpBezel = nil
        }
    }

    func closeUpBezel(for colorScheme: ColorScheme) -> NSImage? {
        if colorScheme == .dark, let darkCloseUpBezel { return darkCloseUpBezel }
        if colorScheme == .light, let lightCloseUpBezel { return lightCloseUpBezel }
        guard let dir = Self.assetsDirectoryURL() else { return nil }
        let suffix = colorScheme == .dark ? "dark" : "light"
        guard let img = NSImage(contentsOf: dir.appendingPathComponent("closeup-bezel-\(suffix).png")) else {
            return nil
        }
        if colorScheme == .dark {
            darkCloseUpBezel = img
            lightCloseUpBezel = nil
        } else {
            lightCloseUpBezel = img
            darkCloseUpBezel = nil
        }
        return img
    }

    func yogo75Badge() -> NSImage? {
        if let cachedYogo75Badge { return cachedYogo75Badge }
        guard let dir = Self.assetsDirectoryURL() else { return nil }
        guard let img = NSImage(contentsOf: dir.appendingPathComponent("yogo75-badge.png")) else {
            return nil
        }
        cachedYogo75Badge = img
        return img
    }

    func manifest() -> KeyboardLayoutManifest? {
        if let cachedManifest { return cachedManifest }
        guard let dir = Self.assetsDirectoryURL() else { return nil }
        let url = dir.appendingPathComponent("layout-manifest.json")
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(KeyboardLayoutManifest.self, from: data),
              decoded.keys.count == YogoKeyLayout.keyCount,
              decoded.pixels.count == 36 else {
            return nil
        }
        cachedManifest = decoded
        return decoded
    }

    func textures(for colorScheme: ColorScheme) -> KeyboardTextureSet? {
        if colorScheme == .dark, let darkTextures { return darkTextures }
        if colorScheme == .light, let lightTextures { return lightTextures }
        guard let dir = Self.assetsDirectoryURL() else { return nil }
        let suffix = colorScheme == .dark ? "dark" : "light"
        guard let chassis = NSImage(contentsOf: dir.appendingPathComponent("chassis-\(suffix).png")),
              let keycaps = NSImage(contentsOf: dir.appendingPathComponent("keycaps-\(suffix).png")),
              let dial = NSImage(contentsOf: dir.appendingPathComponent("dial-\(suffix).png")),
              let sideM1 = NSImage(contentsOf: dir.appendingPathComponent("side-m1-\(suffix).png")),
              let sideM2 = NSImage(contentsOf: dir.appendingPathComponent("side-m2-\(suffix).png")) else {
            return nil
        }
        let set = KeyboardTextureSet(
            chassis: chassis,
            keycaps: keycaps,
            dial: dial,
            sideUpper: sideM1,
            sideLower: sideM2
        )
        if colorScheme == .dark {
            darkTextures = set
            lightTextures = nil
        } else {
            lightTextures = set
            darkTextures = nil
        }
        return set
    }
}

// MARK: - 3-Layer Orthographic Realistic Keyboard View

/// Renders the physical V3 ATK YOGO 75 PRO using 3 orthographic layers:
/// 1) CNC Silver Chassis layer,
/// 2) Real-time 84-key per-key RGB seam-glow layer (SwiftUI Canvas + additive blending),
/// 3) Transparent-seam PBT Keycaps layer,
/// plus fluted-glass dot-matrix & independently animated 2.5D moving controls (Dial, M1, M2).
struct RealisticKeyboardCanvasView: View {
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
    var onTapDotMatrix: (() -> Void)?
    var onHoverStatusChange: ((String?) -> Void)? = nil
    var selectedSlot: Int? = nil
    var modifiedSlots: Set<Int> = []
    var onSelectSlot: ((Int) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered: YogoBoardElement?
    @State private var localPressedControl: KeyboardControl?
    @State private var loadedManifest: KeyboardLayoutManifest?
    @State private var loadedTextures: KeyboardTextureSet?

    var body: some View {
        Group {
            if let manifest = loadedManifest, let textures = loadedTextures {
                VStack(spacing: 8) {
                    realisticBoard(manifest: manifest, textures: textures)
                        .aspectRatio(manifest.aspectRatio, contentMode: .fit)
                        .frame(maxWidth: maxBoardWidth)

                    if showsStatusLine {
                        HStack(alignment: .center, spacing: 8) {
                            Image(systemName: statusSymbol)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(statusText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 8)
                            if let statusTrailing {
                                statusTrailing
                            }
                        }
                        .frame(minHeight: 20)
                        .frame(maxWidth: maxBoardWidth)
                    }
                }
            } else {
                // Graceful fallback to V3-aligned 2D schematic if bundle assets are unavailable.
                YogoKeyboardCanvasView(
                    mode: mode,
                    frame: frame,
                    selectedControl: selectedControl,
                    highlightedControl: highlightedControl,
                    rotaryAngleDegrees: rotaryAngleDegrees,
                    triggers: triggers,
                    maxBoardWidth: maxBoardWidth,
                    showsStatusLine: showsStatusLine,
                    statusOverride: statusOverride,
                    onSelectControl: onSelectControl
                )
            }
        }
        .onAppear {
            KeyboardAssetStore.shared.retain()
            reloadAssets()
        }
        .onDisappear {
            loadedTextures = nil
            KeyboardAssetStore.shared.release()
        }
        .onChange(of: colorScheme) { _, _ in
            reloadAssets()
        }
        .onChange(of: hovered) { _, newValue in
            onHoverStatusChange?(newValue == nil ? nil : statusText)
        }
    }

    private func reloadAssets() {
        loadedManifest = KeyboardAssetStore.shared.manifest()
        loadedTextures = KeyboardAssetStore.shared.textures(for: colorScheme)
    }

    private func realisticBoard(manifest: KeyboardLayoutManifest, textures: KeyboardTextureSet) -> some View {
        GeometryReader { proxy in
            let size = proxy.size
            let dialRect = manifest.dialOverlay.cgRect(in: size)
            let m1Rect = manifest.sideUpperOverlay.cgRect(in: size)
            let m2Rect = manifest.sideLowerOverlay.cgRect(in: size)
            let dotGlassRect = manifest.dotMatrixGlass.cgRect(in: size)

            let dialPressed = isControlPressed(.rotaryPress)
            let m1Pressed = isControlPressed(.sideUpper)
            let m2Pressed = isControlPressed(.sideLower)

            ZStack(alignment: .topLeading) {
                // Layer 1: Anodized Silver CNC Chassis + Plate + Fixed Wells
                // Apply the outer board drop-shadow ONLY to the static chassis layer so SwiftUI
                // never propagates a drop-shadow onto the live RGB backlight layer or PBT keycaps!
                Image(nsImage: textures.chassis)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width, height: size.height)
                    .shadow(
                        color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.16),
                        radius: colorScheme == .dark ? 18 : 12,
                        y: 8
                    )

                // Layer 2: Real-Time 84-Key RGB Backlight Seam Glow
                // Flattened via compositingGroup and hard-clipped strictly inside the dark CNC key-well opening
                // so blurred glow/shadows can NEVER bleed onto the anodized silver CNC bezel.
                if let keys = frame?.keys, keys.contains(where: { !$0.isOff }) {
                    let keyWell = keyWellBounds(size: size)
                    let blurRadius = max(3.4, size.width * 0.0080)
                    ZStack {
                        Canvas(rendersAsynchronously: false) { ctx, canvasSize in
                            drawKeySeamGlow(keys: keys, manifest: manifest, in: &ctx, size: canvasSize, softPass: true)
                        }
                        .blur(radius: blurRadius)

                        Canvas(rendersAsynchronously: false) { ctx, canvasSize in
                            drawKeySeamGlow(keys: keys, manifest: manifest, in: &ctx, size: canvasSize, softPass: false)
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .compositingGroup()
                    .clipShape(
                        KeyWellClipShape(
                            rect: keyWell,
                            cornerRadius: max(4, size.height * 0.015)
                        )
                    )
                    .blendMode(colorScheme == .dark ? .plusLighter : .screen)
                    .allowsHitTesting(false)
                }

                // Layer 3: Alpha-Transparent-Seam PBT Keycaps & Legends
                Image(nsImage: textures.keycaps)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width, height: size.height)
                    .allowsHitTesting(false)

                // Live 6×6 Dot-Matrix: reuses the exact same shared Metal milky white-tinted frosted
                // fluted-glass optical refraction shader + Cycles 4-bolt overlay as standalone preview!
                FlutedGlassDotMatrixView(
                    pixels: frame?.pixels,
                    embedded: true
                )
                .frame(width: dotGlassRect.width, height: dotGlassRect.height)
                .position(x: dotGlassRect.midX, y: dotGlassRect.midY)
                .allowsHitTesting(false)

                // Interactive Moving Hardware Control 1: Rotary Dial (smooth rotation + press)
                Image(nsImage: textures.dial)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: dialRect.width, height: dialRect.height)
                    .rotationEffect(.degrees(rotaryAngleDegrees))
                    .scaleEffect(dialPressed ? 0.93 : 1.0)
                    .brightness(dialPressed ? -0.05 : 0)
                    .shadow(
                        color: controlGlowColor(.rotaryPress, defaultShadow: true),
                        radius: isRotaryHighlighted ? 9 : (dialPressed ? 2 : 5),
                        y: dialPressed ? 0.5 : 2.5
                    )
                    .position(x: dialRect.midX, y: dialRect.midY)
                    .animation(.spring(response: 0.22, dampingFraction: 0.72), value: rotaryAngleDegrees)
                    .animation(.easeOut(duration: 0.12), value: dialPressed)
                    .allowsHitTesting(false)

                // Interactive Moving Hardware Control 2: Upper White Side Key (M1)
                Image(nsImage: textures.sideUpper)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: m1Rect.width, height: m1Rect.height)
                    .scaleEffect(m1Pressed ? 0.955 : 1.0)
                    .offset(y: m1Pressed ? 1.5 : 0)
                    .brightness(m1Pressed ? -0.04 : 0)
                    .shadow(
                        color: controlGlowColor(.sideUpper, defaultShadow: false),
                        radius: isControlHighlighted(.sideUpper) ? 8 : (m1Pressed ? 1 : 3),
                        y: m1Pressed ? 0.5 : 1.5
                    )
                    .position(x: m1Rect.midX, y: m1Rect.midY)
                    .animation(.easeOut(duration: 0.11), value: m1Pressed)
                    .allowsHitTesting(false)

                // Interactive Moving Hardware Control 3: Lower Black Side Key (M2)
                Image(nsImage: textures.sideLower)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: m2Rect.width, height: m2Rect.height)
                    .scaleEffect(m2Pressed ? 0.955 : 1.0)
                    .offset(y: m2Pressed ? 1.5 : 0)
                    .brightness(m2Pressed ? -0.04 : 0)
                    .shadow(
                        color: controlGlowColor(.sideLower, defaultShadow: false),
                        radius: isControlHighlighted(.sideLower) ? 8 : (m2Pressed ? 1 : 3),
                        y: m2Pressed ? 0.5 : 1.5
                    )
                    .position(x: m2Rect.midX, y: m2Rect.midY)
                    .animation(.easeOut(duration: 0.11), value: m2Pressed)
                    .allowsHitTesting(false)

                // Subtle selection / hover / picker overlays
                Canvas(rendersAsynchronously: false) { ctx, canvasSize in
                    drawInteractionOverlays(manifest: manifest, in: &ctx, size: canvasSize)
                }
                .frame(width: size.width, height: size.height)
                .allowsHitTesting(false)

                // Unified Hit-Test & Hover Surface
                Color.clear
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let pt):
                            let next = hitTest(pt, size: size, manifest: manifest)
                            if next != hovered {
                                hovered = next
                            }
                        case .ended:
                            if hovered != nil {
                                hovered = nil
                            }
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .local)
                            .onChanged { value in
                                if case .control(let c)? = hitTest(value.location, size: size, manifest: manifest) {
                                    localPressedControl = c
                                } else {
                                    localPressedControl = nil
                                }
                            }
                            .onEnded { value in
                                defer { localPressedControl = nil }
                                guard hypot(value.translation.width, value.translation.height) < 8 else { return }
                                let hit = hitTest(value.location, size: size, manifest: manifest)
                                switch hit {
                                case .key(let ledIndex) where mode == .onboardKeyRemapper:
                                    if let slot = OnboardKeySlotCatalog.slot(forLEDIndex: ledIndex) {
                                        onSelectSlot?(slot)
                                    }
                                case .control(let c) where mode == .onboardKeyRemapper:
                                    if let slot = OnboardKeySlotCatalog.slot(forControl: c) {
                                        onSelectSlot?(slot)
                                    }
                                case .control(let c):
                                    onSelectControl?(c)
                                case .pixel:
                                    onTapDotMatrix?()
                                default:
                                    break
                                }
                            }
                    )
            }
        }
    }

    // MARK: - Layer Drawing Helpers

    /// Exact inner aperture of the recessed dark 84-key well in `chassis-{dark|light}.png`
    /// (measured strictly inside the silver CNC chamfer wall on all 4 sides so glow never touches the frame).
    private func keyWellBounds(size: CGSize) -> CGRect {
        let minX = 0.0428 * size.width
        let maxX = 0.8702 * size.width
        let minY = 0.0898 * size.height
        let maxY = 0.9090 * size.height
        return CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
    }

    private func drawKeySeamGlow(
        keys: [YogoCore.RGBColor],
        manifest: KeyboardLayoutManifest,
        in ctx: inout GraphicsContext,
        size: CGSize,
        softPass: Bool
    ) {
        let count = min(keys.count, manifest.keys.count)
        let spread = max(2.0, size.width * 0.0050)
        let inset = softPass ? -spread : -spread * 0.45
        let alpha: Double = softPass
            ? (colorScheme == .dark ? 0.90 : 0.72)
            : (colorScheme == .dark ? 0.65 : 0.45)

        for idx in 0..<count {
            let rgb = keys[idx]
            guard !rgb.isOff else { continue }
            let rect = manifest.keys[idx].cgRect(in: size)
            let inflated = rect.insetBy(dx: inset, dy: inset)
            let path = Path(
                roundedRect: inflated,
                cornerRadius: max(softPass ? 3 : 2.5, rect.height * (softPass ? 0.16 : 0.14)),
                style: .continuous
            )
            ctx.fill(path, with: .color(rgb.swiftUIColor.opacity(alpha)))
        }
    }

    private func drawInteractionOverlays(manifest: KeyboardLayoutManifest, in ctx: inout GraphicsContext, size: CGSize) {
        if case .pixel = hovered, onTapDotMatrix != nil {
            let g = manifest.dotMatrixGlass.cgRect(in: size)
            let p = Path(roundedRect: g, cornerRadius: max(4, g.width * 0.09), style: .continuous)
            ctx.stroke(p, with: .color(Color.accentColor.opacity(0.85)), lineWidth: 1.5)
        }

        if mode == .controlPicker || mode == .onboardKeyRemapper {
            for clockwise in [false, true] {
                let control: KeyboardControl = clockwise ? .rotaryClockwise : .rotaryCounterclockwise
                let target = rotateTargetRect(clockwise: clockwise, manifest: manifest, size: size)
                let slotMatch = mode == .onboardKeyRemapper && OnboardKeySlotCatalog.slot(forControl: control) == selectedSlot
                let active = isControlHighlighted(control) || slotMatch
                let isHov = hovered == .control(control)
                let circle = Path(ellipseIn: target)
                var shadowed = ctx
                shadowed.addFilter(.shadow(color: Color.black.opacity(0.32), radius: 3, y: 1.5))
                shadowed.fill(circle, with: .color(active ? Color.accentColor : Color.black.opacity(isHov ? 0.72 : 0.54)))
                ctx.stroke(circle, with: .color(Color.white.opacity(active ? 0.95 : (isHov ? 0.65 : 0.35))), lineWidth: active ? 1.4 : 1.0)
                let glyph = Text(Image(systemName: clockwise ? "arrow.clockwise" : "arrow.counterclockwise"))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.95))
                ctx.draw(glyph, at: CGPoint(x: target.midX, y: target.midY), anchor: .center)
            }
        }

        if mode == .onboardKeyRemapper {
            let count = min(YogoKeyLayout.keyCount, manifest.keys.count)
            for ledIndex in 0..<count {
                guard let slot = OnboardKeySlotCatalog.slot(forLEDIndex: ledIndex) else { continue }
                let isSelected = (slot == selectedSlot)
                let isModified = modifiedSlots.contains(slot)
                let isHov = (hovered == .key(ledIndex))
                guard isSelected || isModified || isHov else { continue }
                let rect = manifest.keys[ledIndex].cgRect(in: size)
                let path = Path(roundedRect: rect.insetBy(dx: -1, dy: -1), cornerRadius: max(3, rect.height * 0.14), style: .continuous)
                let stroke: Color = isSelected ? .accentColor : (isModified ? .orange : .white.opacity(0.75))
                ctx.stroke(path, with: .color(stroke), lineWidth: isSelected ? 2.2 : (isModified ? 1.6 : 1.0))
            }
        }

        let controlRects: [(KeyboardControl, CGRect, Bool)] = [
            (.rotaryPress, manifest.dial.cgRect(in: size), true),
            (.sideUpper, manifest.sideUpper.cgRect(in: size), false),
            (.sideLower, manifest.sideLower.cgRect(in: size), false)
        ]

        for (control, rect, isCircle) in controlRects {
            let slotMatch = mode == .onboardKeyRemapper && OnboardKeySlotCatalog.slot(forControl: control) == selectedSlot
            let active = isControlHighlighted(control) || (control == .rotaryPress && isRotaryHighlighted) || slotMatch
            let isHov = hovered == .control(control)
            guard active || isHov else { continue }
            let path = isCircle
                ? Path(ellipseIn: rect.insetBy(dx: -2, dy: -2))
                : Path(roundedRect: rect.insetBy(dx: -1.5, dy: -1.5), cornerRadius: max(4, rect.width * 0.18), style: .continuous)
            ctx.stroke(
                path,
                with: .color(active ? Color.accentColor : Color.white.opacity(0.75)),
                lineWidth: active ? 2.0 : 1.1
            )
        }
    }

    // MARK: - Hit-Testing & Status

    /// Fixed-size comfortable left/right rotation picker buttons flanking the rotary dial.
    private func rotateTargetRect(clockwise: Bool, manifest: KeyboardLayoutManifest, size: CGSize) -> CGRect {
        let dial = manifest.dial.cgRect(in: size)
        let d: CGFloat = 22
        let offsetX = dial.width * 0.5 + d * 0.5 + 4
        let cx = dial.midX + (clockwise ? offsetX : -offsetX)
        return CGRect(x: cx - d / 2, y: dial.midY - d / 2, width: d, height: d)
    }

    private func hitTest(_ pt: CGPoint, size: CGSize, manifest: KeyboardLayoutManifest) -> YogoBoardElement? {
        if mode == .controlPicker || mode == .onboardKeyRemapper {
            if rotateTargetRect(clockwise: false, manifest: manifest, size: size).insetBy(dx: -3, dy: -3).contains(pt) {
                return .control(.rotaryCounterclockwise)
            }
            if rotateTargetRect(clockwise: true, manifest: manifest, size: size).insetBy(dx: -3, dy: -3).contains(pt) {
                return .control(.rotaryClockwise)
            }
        }
        if Path(ellipseIn: manifest.dial.cgRect(in: size).insetBy(dx: -2, dy: -2)).contains(pt) {
            return .control(.rotaryPress)
        }
        if manifest.sideUpper.cgRect(in: size).contains(pt) {
            return .control(.sideUpper)
        }
        if manifest.sideLower.cgRect(in: size).contains(pt) {
            return .control(.sideLower)
        }
        if manifest.dotMatrixGlass.cgRect(in: size).contains(pt) {
            return .pixel(0)
        }
        for i in 0..<manifest.keys.count where manifest.keys[i].cgRect(in: size).contains(pt) {
            return .key(i)
        }
        return nil
    }

    private func isControlHighlighted(_ control: KeyboardControl) -> Bool {
        selectedControl == control || highlightedControl == control
    }

    private var isRotaryHighlighted: Bool {
        isControlHighlighted(.rotaryPress) || isControlHighlighted(.rotaryClockwise) || isControlHighlighted(.rotaryCounterclockwise)
    }

    private func isControlPressed(_ control: KeyboardControl) -> Bool {
        highlightedControl == control || localPressedControl == control
    }

    private func controlGlowColor(_ control: KeyboardControl, defaultShadow: Bool) -> Color {
        if isControlHighlighted(control) || (control == .rotaryPress && isRotaryHighlighted) {
            return Color.accentColor.opacity(0.65)
        }
        return Color.black.opacity(defaultShadow ? 0.38 : 0.25)
    }

    private var statusSymbol: String {
        switch hovered {
        case .key: "keyboard"
        case .pixel: "square.grid.3x3"
        case .control: "dial.medium"
        case nil: "camera.metering.matrix"
        }
    }

    private var statusText: String {
        switch hovered {
        case .key(let index):
            let pos = YogoKeyLayout.position(for: index)
            return "\(pos?.label ?? "?") · LED #\(index) · 矩阵 R\(pos?.row ?? 0) C\(pos?.column ?? 0)"
        case .pixel:
            return onTapDotMatrix != nil
                ? "6×6 点阵屏 · 点击切换实景折射预览"
                : "6×6 点阵屏（实时只读镜像）"
        case .control(let control):
            let hint = triggers.first(where: { $0.control == control })?.trigger.label
            return AppCoordinator.controlLabel(control) + (hint.map { " · 触发键 \($0)" } ?? " · 未绑定")
        case nil:
            if let statusOverride { return statusOverride }
            return mode == .controlPicker
                ? "点击旋钮、旋钮左右两侧的 ↺ / ↻ 或黑白双侧键选择要配置的控件"
                : "实景键盘镜像（三层贴图合成 · 实时只读镜像，不抢 HID 锁）"
        }
    }
}

private struct KeyWellClipShape: Shape {
    let rect: CGRect
    let cornerRadius: CGFloat

    func path(in _: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadius: cornerRadius, style: .continuous)
    }
}
