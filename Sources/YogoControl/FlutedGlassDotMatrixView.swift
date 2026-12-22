import AppKit
import Metal
import MetalKit
import SwiftUI
import YogoCore

/// Fixed orthographic top-down close-up of the YOGO 75 PRO 6×6 dot-matrix behind
/// its 24-reed horizontal frosted fluted glass & 4 matte-black hex bolts.
///
/// Rendering architecture:
/// 1. Native Metal (`MTKView`, on-demand `isPaused = true`) analytical fragment shader
///    evaluating 24-reed Snell refraction, anisotropic frosted flute scatter, subtle RGB
///    dispersion, deep recessed LED cavity, and restrained mouse-hover specular glint.
/// 2. Cycles-rendered orthographic CNC silver surround & 4 matte-black hex socket bolts
///    (`closeup-bezel-dark.png` / `closeup-bezel-light.png`) composited cleanly on top.
///
/// Zero 3D rotation, zero polygon aliasing, 0.0% idle CPU, and automatic asset release on close.
struct FlutedGlassDotMatrixView: View {
    let pixels: [YogoCore.RGBColor]?
    var size: CGFloat = 196
    var showsHint: Bool = false
    /// When true, renders edge-to-edge inside a full keyboard's `dotMatrixGlass` rect
    /// (omitting outer card border/shadow and aligning the 4 Cycles hex bolts to the glass aperture).
    var embedded: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @State private var bezelImage: NSImage?
    @State private var glassRect: KeyboardNormalizedRect = FlutedGlassDotMatrixView.defaultGlassRect
    @State private var cavityRect: KeyboardNormalizedRect = FlutedGlassDotMatrixView.defaultCavityRect
    @State private var hoverPoint: CGPoint?

    // Exact defaults matching CLOSEUP_ORTHO_SCALE = 36.2 mm (32.4 mm glass / 22.1 mm cavity).
    private static let defaultGlassRect = KeyboardNormalizedRect(
        x: 0.052486, y: 0.052486, width: 0.895028, height: 0.895028
    )
    private static let defaultCavityRect = KeyboardNormalizedRect(
        x: 0.194751, y: 0.194751, width: 0.610497, height: 0.610497
    )

    var body: some View {
        Group {
            if embedded {
                embeddedBody
            } else {
                standaloneBody
            }
        }
        .onAppear {
            KeyboardAssetStore.shared.retain()
            reloadAssets()
        }
        .onDisappear {
            bezelImage = nil
            KeyboardAssetStore.shared.release()
        }
        .onChange(of: colorScheme) { _, _ in
            reloadAssets()
        }
    }

    private var embeddedBody: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let relCavity = normalizedCavityInGlass
            let glassScaleW = max(0.001, glassRect.width)
            let glassScaleH = max(0.001, glassRect.height)

            ZStack {
                FlutedGlassMetalRepresentable(
                    pixels: pixels,
                    isDarkMode: colorScheme == .dark,
                    cavityBounds: relCavity,
                    hoverUV: SIMD3<Float>(0.5, 0.5, 0.0)
                )
                .frame(width: w, height: h)

                if let bezelImage {
                    Image(nsImage: bezelImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: w / glassScaleW, height: h / glassScaleH)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: max(3, w * 0.078), style: .continuous))
            .allowsHitTesting(false)
        }
    }

    private var standaloneBody: some View {
        ZStack(alignment: .bottomLeading) {
            GeometryReader { proxy in
                let side = min(proxy.size.width, proxy.size.height)
                // Expand Metal layer by 2pt under the opaque Cycles bezel rim so there is never a subpixel seam.
                let gRect = glassRect.cgRect(in: CGSize(width: side, height: side)).insetBy(dx: -2, dy: -2)
                let relCavity = normalizedCavityInGlass

                ZStack(alignment: .topLeading) {
                    // Base anodized backing (covers any initial frame before MTKView first draw).
                    RoundedRectangle(cornerRadius: side * 0.09, style: .continuous)
                        .fill(colorScheme == .dark ? Color(white: 0.14) : Color(white: 0.82))

                    // Layer 1: On-demand Metal 24-reed physical optical fluted glass refraction.
                    FlutedGlassMetalRepresentable(
                        pixels: pixels,
                        isDarkMode: colorScheme == .dark,
                        cavityBounds: relCavity,
                        hoverUV: normalizedHoverInGlass(size: CGSize(width: side, height: side), glassRect: gRect)
                    )
                    .frame(width: gRect.width, height: gRect.height)
                    .clipShape(RoundedRectangle(cornerRadius: gRect.width * 0.075, style: .continuous))
                    .position(x: gRect.midX, y: gRect.midY)

                    // Layer 2: Cycles-rendered CNC anodized silver bezel + 4 matte-black hex bolts overlay.
                    if let bezelImage {
                        Image(nsImage: bezelImage)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: side, height: side)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: max(12, side * 0.08), style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: max(12, side * 0.08), style: .continuous)
                        .strokeBorder(
                            Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.12),
                            lineWidth: 0.8
                        )
                )
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.34 : 0.14),
                    radius: colorScheme == .dark ? 12 : 8,
                    y: 4
                )
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let pt):
                        hoverPoint = pt
                    case .ended:
                        hoverPoint = nil
                    }
                }
            }
            .frame(width: size, height: size)

            if showsHint {
                HStack(spacing: 4) {
                    Image(systemName: "rectangle.split.3x1")
                        .font(.system(size: 9))
                    Text("正交长虹玻璃 · 24 棱折射")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(.white.opacity(0.84))
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(Color.black.opacity(0.46)))
                .padding(8)
                .allowsHitTesting(false)
            }
        }
    }

    private func reloadAssets() {
        bezelImage = KeyboardAssetStore.shared.closeUpBezel(for: colorScheme)
        if let manifest = KeyboardAssetStore.shared.manifest() {
            if let g = manifest.closeUpGlassRect {
                glassRect = g
            }
            if let c = manifest.closeUpCavityRect {
                cavityRect = c
            }
        }
    }

    /// Cavity bounds (minX, minY, maxX, maxY) normalized inside the glass UV space [0, 1].
    private var normalizedCavityInGlass: SIMD4<Float> {
        let gw = max(0.001, glassRect.width)
        let gh = max(0.001, glassRect.height)
        let minX = Float((cavityRect.x - glassRect.x) / gw)
        let minY = Float((cavityRect.y - glassRect.y) / gh)
        let maxX = Float(((cavityRect.x + cavityRect.width) - glassRect.x) / gw)
        let maxY = Float(((cavityRect.y + cavityRect.height) - glassRect.y) / gh)
        return SIMD4<Float>(minX, minY, maxX, maxY)
    }

    private func normalizedHoverInGlass(size: CGSize, glassRect: CGRect) -> SIMD3<Float> {
        guard let pt = hoverPoint, glassRect.width > 1, glassRect.height > 1 else {
            return SIMD3<Float>(0.5, 0.5, 0.0)
        }
        let u = Float((pt.x - glassRect.minX) / glassRect.width)
        let v = Float((pt.y - glassRect.minY) / glassRect.height)
        let clampedU = min(max(u, 0), 1)
        let clampedV = min(max(v, 0), 1)
        return SIMD3<Float>(clampedU, clampedV, 1.0)
    }
}

// MARK: - On-Demand Metal Optical Refraction Engine

private struct FlutedGlassUniforms {
    var cavityRect: SIMD4<Float>      // minU, minV, maxU, maxV in glass UV
    var hoverState: SIMD4<Float>      // hoverU, hoverV, hoverActive, isDarkMode
    var glassParams: SIMD4<Float>     // reedCount, refractionStrength, pixelScale, reserved
}

@MainActor
private struct FlutedGlassMetalRepresentable: NSViewRepresentable {
    let pixels: [YogoCore.RGBColor]?
    let isDarkMode: Bool
    let cavityBounds: SIMD4<Float>
    let hoverUV: SIMD3<Float>

    func makeCoordinator() -> MetalFlutedRenderer {
        MetalFlutedRenderer()
    }

    func makeNSView(context: Context) -> MTKView {
        let mtkView = MTKView()
        mtkView.device = context.coordinator.device
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        mtkView.framebufferOnly = true
        mtkView.layer?.isOpaque = false
        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = true
        mtkView.delegate = context.coordinator
        context.coordinator.configure(
            pixels: pixels,
            isDarkMode: isDarkMode,
            cavityBounds: cavityBounds,
            hoverUV: hoverUV
        )
        mtkView.setNeedsDisplay(mtkView.bounds)
        return mtkView
    }

    func updateNSView(_ mtkView: MTKView, context: Context) {
        let changed = context.coordinator.configure(
            pixels: pixels,
            isDarkMode: isDarkMode,
            cavityBounds: cavityBounds,
            hoverUV: hoverUV
        )
        if changed {
            mtkView.setNeedsDisplay(mtkView.bounds)
        }
    }

    static func dismantleNSView(_ mtkView: MTKView, coordinator: MetalFlutedRenderer) {
        mtkView.delegate = nil
        coordinator.teardown()
    }
}

/// Shared Metal device + command queue + compiled fluted-glass pipeline state so every
/// `FlutedGlassDotMatrixView` (embedded on the full board or standalone in Studio/AI)
/// shares a single compiled shader with zero duplicate compilation or extra pipeline memory.
@MainActor
private final class FlutedGlassMetalPipeline {
    static let shared = FlutedGlassMetalPipeline()

    let device: MTLDevice?
    let commandQueue: MTLCommandQueue?
    let pipelineState: MTLRenderPipelineState?

    private init() {
        let dev = MTLCreateSystemDefaultDevice()
        self.device = dev
        self.commandQueue = dev?.makeCommandQueue()
        if let dev {
            do {
                let library = try dev.makeLibrary(source: MetalFlutedRenderer.flutedGlassMSL, options: nil)
                if let vertexFn = library.makeFunction(name: "flutedVertex"),
                   let fragmentFn = library.makeFunction(name: "flutedFragment") {
                    let desc = MTLRenderPipelineDescriptor()
                    desc.vertexFunction = vertexFn
                    desc.fragmentFunction = fragmentFn
                    desc.colorAttachments[0].pixelFormat = .bgra8Unorm
                    self.pipelineState = try dev.makeRenderPipelineState(descriptor: desc)
                } else {
                    self.pipelineState = nil
                }
            } catch {
                self.pipelineState = nil
            }
        } else {
            self.pipelineState = nil
        }
    }
}

@MainActor
private final class MetalFlutedRenderer: NSObject, MTKViewDelegate {
    var device: MTLDevice? { FlutedGlassMetalPipeline.shared.device }

    private var lastPixelHash: Int = 0
    private var lastDarkMode: Bool?
    private var lastHover: SIMD3<Float> = SIMD3<Float>(-1, -1, -1)
    private var lastCavity: SIMD4<Float> = .zero

    private var ledColors: [SIMD4<Float>] = Array(repeating: SIMD4<Float>(0, 0, 0, 0), count: 36)
    private var uniforms = FlutedGlassUniforms(
        cavityRect: SIMD4<Float>(0.159, 0.159, 0.841, 0.841),
        hoverState: SIMD4<Float>(0.5, 0.5, 0.0, 1.0),
        glassParams: SIMD4<Float>(24.0, 0.0125, 2.0, 0.0)
    )

    override init() {
        super.init()
    }

    func teardown() {
        // Pipeline & queue are shared across instances in FlutedGlassMetalPipeline.shared.
    }

    @discardableResult
    func configure(
        pixels: [YogoCore.RGBColor]?,
        isDarkMode: Bool,
        cavityBounds: SIMD4<Float>,
        hoverUV: SIMD3<Float>
    ) -> Bool {
        var hasher = Hasher()
        if let pixels {
            hasher.combine(pixels.count)
            for p in pixels.prefix(36) {
                hasher.combine(p.red)
                hasher.combine(p.green)
                hasher.combine(p.blue)
            }
        } else {
            hasher.combine(0)
        }
        let pixelHash = hasher.finalize()

        let hoverDelta = abs(hoverUV.x - lastHover.x) + abs(hoverUV.y - lastHover.y) + abs(hoverUV.z - lastHover.z)
        guard pixelHash != lastPixelHash
            || lastDarkMode != isDarkMode
            || lastCavity != cavityBounds
            || hoverDelta > 0.002 else {
            return false
        }

        lastPixelHash = pixelHash
        lastDarkMode = isDarkMode
        lastHover = hoverUV
        lastCavity = cavityBounds

        for idx in 0..<36 {
            if let pixels, idx < pixels.count, !pixels[idx].isOff {
                let c = pixels[idx]
                // Convert sRGB LED channels to linear-ish optical energy so colors stay punchy and true.
                let r = powf(Float(c.red) / 255.0, 1.35)
                let g = powf(Float(c.green) / 255.0, 1.35)
                let b = powf(Float(c.blue) / 255.0, 1.35)
                ledColors[idx] = SIMD4<Float>(r, g, b, 1.0)
            } else {
                ledColors[idx] = SIMD4<Float>(0, 0, 0, 0)
            }
        }

        uniforms = FlutedGlassUniforms(
            cavityRect: cavityBounds,
            hoverState: SIMD4<Float>(hoverUV.x, hoverUV.y, hoverUV.z, isDarkMode ? 1.0 : 0.0),
            glassParams: SIMD4<Float>(24.0, 0.0125, 2.0, 0.0)
        )
        return true
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        view.setNeedsDisplay(view.bounds)
    }

    func draw(in view: MTKView) {
        let shared = FlutedGlassMetalPipeline.shared
        guard let pipelineState = shared.pipelineState,
              let commandQueue = shared.commandQueue,
              let drawable = view.currentDrawable,
              let passDescriptor = view.currentRenderPassDescriptor,
              let cmdBuffer = commandQueue.makeCommandBuffer(),
              let encoder = cmdBuffer.makeRenderCommandEncoder(descriptor: passDescriptor) else {
            return
        }

        encoder.setRenderPipelineState(pipelineState)
        var localUniforms = uniforms
        encoder.setFragmentBytes(&localUniforms, length: MemoryLayout<FlutedGlassUniforms>.stride, index: 0)
        ledColors.withUnsafeBytes { ptr in
            if let base = ptr.baseAddress {
                encoder.setFragmentBytes(base, length: ptr.count, index: 1)
            }
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()

        cmdBuffer.present(drawable)
        cmdBuffer.commit()
    }

    // MARK: - Inline Metal Shading Language (Zero External metallib Dependency)

    static let flutedGlassMSL = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexOut {
        float4 position [[position]];
        float2 uv;
    };

    struct FlutedGlassUniforms {
        float4 cavityRect;   // minU, minV, maxU, maxV
        float4 hoverState;   // hoverU, hoverV, hoverActive, isDarkMode
        float4 glassParams;  // reedCount, refractionStrength, reserved, reserved
    };

    vertex VertexOut flutedVertex(uint vid [[vertex_id]]) {
        float2 pos[3] = {
            float2(-1.0, -1.0),
            float2( 3.0, -1.0),
            float2(-1.0,  3.0)
        };
        float2 uvs[3] = {
            float2(0.0, 1.0),
            float2(2.0, 1.0),
            float2(0.0, -1.0)
        };
        VertexOut out;
        out.position = float4(pos[vid], 0.0, 1.0);
        out.uv = uvs[vid];
        return out;
    }

    static inline float roundedBoxSDF(float2 p, float2 halfSize, float radius) {
        float2 q = abs(p) - halfSize + float2(radius);
        return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
    }

    // Evaluates the 6x6 LED field diffused through milky white-tinted frosted acrylic.
    // Smooth, dreamy frosted diffusion (matching real physical YOGO 75 PRO milky fluted glass)
    // with wide horizontal flute scattering and subtle soft spillover onto the milky outer rim.
    static float3 sampleMilkyFrostedLEDField(
        float2 pt,
        float4 cavityRect,
        constant float4 *leds
    ) {
        float2 cMin = cavityRect.xy;
        float2 cMax = cavityRect.zw;
        float2 cSize = cMax - cMin;

        float2 gridMin = cMin + cSize * 0.02;
        float2 gridSize = cSize * 0.96;
        float2 step = gridSize / 6.0;

        float3 accum = float3(0.0);

        for (int row = 0; row < 6; ++row) {
            float cy = gridMin.y + (float(row) + 0.5) * step.y;
            float dy = pt.y - cy;
            if (abs(dy) > step.y * 3.4) continue;

            for (int col = 0; col < 6; ++col) {
                float4 led = leds[row * 6 + col];
                if (led.a < 0.001) continue;

                float cx = gridMin.x + (float(col) + 0.5) * step.x;
                float dx = pt.x - cx;
                if (abs(dx) > step.x * 3.8) continue;

                float2 d = float2(dx, dy) / step;

                // 1) Distinct yet softly frosted milk-glass orb (matches Image 3's luminous soft LEDs)
                float coreDist2 = (d.x * d.x) * 1.18 + (d.y * d.y) * 1.42;
                float core = exp(-coreDist2 * 3.35) * 0.80;

                // 2) Anisotropic horizontal fluted-glass streak (light stretches smoothly along horizontal flutes)
                float streakDist2 = (d.x * d.x) * 0.48 + (d.y * d.y) * 2.15;
                float streak = exp(-streakDist2 * 1.75) * 0.28;

                // 3) Wide milky internal subsurface glow (soft aura tinting neighboring frosted glass)
                float scatterDist2 = dot(d, d);
                float scatter = exp(-scatterDist2 * 0.62) * 0.10;

                accum += led.rgb * (core + streak + scatter);
            }
        }
        return accum;
    }

    fragment float4 flutedFragment(
        VertexOut in [[stage_in]],
        constant FlutedGlassUniforms &u [[buffer(0)]],
        constant float4 *leds [[buffer(1)]]
    ) {
        float2 uv = in.uv;
        float reedCount = u.glassParams.x;       // 24 horizontal reeds
        float refractK = u.glassParams.y;        // physical Snell vertical step
        bool isDark = u.hoverState.w > 0.5;

        // Cylindrical horizontal reed phase p in [-1, 1]
        float reedCoord = uv.y * reedCount;
        float p = fract(reedCoord) * 2.0 - 1.0;

        // Smooth cylindrical flute normal (gentle curvature so glass looks frosted acrylic, not ribbed metal)
        float ny = clamp(p * 0.62, -0.82, 0.82);
        float nz = sqrt(max(0.18, 1.0 - ny * ny));

        // Subtle Snell vertical refraction across each horizontal flute
        float snellShift = p * (1.0 + 0.20 * p * p) * refractK;

        // Delicate RGB dispersion across the frosted flutes
        float2 uvR = float2(uv.x, clamp(uv.y - snellShift * 0.96, 0.0, 1.0));
        float2 uvG = float2(uv.x, clamp(uv.y - snellShift * 1.00, 0.0, 1.0));
        float2 uvB = float2(uv.x, clamp(uv.y - snellShift * 1.05, 0.0, 1.0));

        // --- 1. Milky white-tinted frosted acrylic base (matches Image 2 off & Image 3 lit) ---
        float2 cavCenter = (u.cavityRect.xy + u.cavityRect.zw) * 0.5;
        float2 cavHalf = (u.cavityRect.zw - u.cavityRect.xy) * 0.5;
        float cavSDF = roundedBoxSDF(uvG - cavCenter, cavHalf, 0.028);

        // Soft frosted cavity transition (no sharp black cutout, no visible unlit LED grid!)
        float insideCavity = 1.0 - smoothstep(-0.065, 0.055, cavSDF);

        float3 ledR = sampleMilkyFrostedLEDField(uvR, u.cavityRect, leds);
        float3 ledG = sampleMilkyFrostedLEDField(uvG, u.cavityRect, leds);
        float3 ledB = sampleMilkyFrostedLEDField(uvB, u.cavityRect, leds);
        float3 ledEnergy = float3(ledR.r, ledG.g, ledB.b);

        float totalBoardEnergy = 0.0;
        for (int i = 0; i < 36; ++i) {
            totalBoardEnergy += leds[i].a * (leds[i].r + leds[i].g + leds[i].b);
        }
        float litFactor = smoothstep(0.0, 2.0, totalBoardEnergy);

        // Outer milky white-silver frosted rim over anodized CNC aluminum
        float3 rimDark = float3(0.68, 0.71, 0.75);
        float3 rimLight = float3(0.84, 0.86, 0.89);
        float3 rimBase = isDark ? rimDark : rimLight;

        // Inner cavity seen through white-tinted frosted glass:
        // - Off (Image 2): luminous milky frosted silver-grey (unlit dark dots completely invisible)
        // - Lit (Image 3): refined cool-slate frosted haze (~0.34 dark / ~0.44 light) so colors pop vividly!
        float3 wellDarkOff = float3(0.56, 0.59, 0.63);
        float3 wellDarkLit = float3(0.30, 0.34, 0.40);
        float3 wellLightOff = float3(0.76, 0.78, 0.81);
        float3 wellLightLit = float3(0.45, 0.49, 0.55);

        float3 wellBase = isDark
            ? mix(wellDarkOff, wellDarkLit, litFactor)
            : mix(wellLightOff, wellLightLit, litFactor);

        // Soft internal depth vignette inside the cavity (subtle natural shadow, zero black box edges)
        float cavityDepth = smoothstep(0.0, 0.16, -cavSDF);
        wellBase *= mix(1.03, 0.92, cavityDepth);

        float3 substrate = mix(rimBase, wellBase, insideCavity);

        // Subtle top-to-bottom studio gradient
        substrate *= mix(1.03, 0.95, uv.y);

        // --- 2. Ultra-refined 24-reed translucent frosted horizontal lines (Image 2 & Image 3) ---
        float3 lightDir = normalize(float3(-0.06, -0.40, 0.91));
        float3 reedNormal = normalize(float3(0.0, ny, nz));
        float ndotl = max(0.0, dot(reedNormal, lightDir));

        // Gentle, silky flute shading + delicate thin translucent seam line (NO heavy zebra bars!)
        float seamLine = smoothstep(0.76, 1.0, abs(p));
        float grooveShade = mix(1.0, isDark ? 0.87 : 0.90, seamLine);
        float gentleCurve = mix(0.955, 1.035, ndotl);

        float3 glassColor = substrate * gentleCurve * grooveShade;

        // Subtle crisp fine specular hairline along each flute crest (very delicate!)
        float3 halfVec = normalize(lightDir + float3(0.0, 0.0, 1.0));
        float ridgeSpec = pow(max(0.0, dot(reedNormal, halfVec)), 28.0);
        glassColor += float3(0.96, 0.98, 1.0) * ridgeSpec * (isDark ? 0.048 : 0.055);

        // Delicate micro-brushed horizontal acrylic texture
        float rowStreak = fract(sin(floor(uv.y * 460.0) * 91.7) * 43758.5453) - 0.5;
        glassColor += rowStreak * 0.010;

        // --- 3. Real-time 36-LED milky frosted transmission (vivid color aura + soft white-hot cores) ---
        // Delicate horizontal refraction ribbing visible across the glowing light (just like Image 3!)
        float caustic = 0.92 + 0.12 * nz;
        float fineReedLine = mix(1.0, 0.88, seamLine);
        float3 transmitted = ledEnergy * caustic * fineReedLine;

        // Soft luminous spillover onto the frosted white outer rim (matching Image 3)
        float borderSpill = mix(0.42, 1.0, smoothstep(-0.16, 0.02, -cavSDF));
        transmitted *= borderSpill;

        // Preserve vivid chromatic saturation (rich sky-blue & electric violet!), lifting to pure
        // incandescent frosted white ONLY at genuinely intense LED peaks (luma > 0.95) or neutral white LEDs.
        float maxChan = max(transmitted.r, max(transmitted.g, transmitted.b));
        float minChan = min(transmitted.r, min(transmitted.g, transmitted.b));
        float chroma = maxChan - minChan;
        float luma = dot(transmitted, float3(0.2126, 0.7152, 0.0722));

        // Hue-preserving milky frosted-diffuser blend:
        // Keeps vivid purple/blue/amber/mint saturation intact without clipping to washed-out pink/white!
        float peak = max(maxChan, 0.0001);
        float mappedPeak = peak / (1.0 + peak * 0.42);
        float3 huePreserved = transmitted * (mappedPeak / peak);
        // Only neutral-white or ultra-intense cores lift gently toward incandescent white
        float coreWhiteLift = smoothstep(0.95, 1.95, peak) * (0.28 - 0.18 * clamp(chroma / peak, 0.0, 1.0));
        float3 styledLED = mix(huePreserved, float3(mappedPeak), clamp(coreWhiteLift, 0.0, 0.30));

        float glowCoverage = 1.0 - exp(-peak * 1.55);
        float3 tintedGlass = mix(glassColor, glassColor * (isDark ? 0.34 : 0.44), glowCoverage * 0.78);
        float3 bloomed = tintedGlass + styledLED * (isDark ? 1.14 : 1.06);
        glassColor = clamp(bloomed, 0.0, 1.0);

        // Crisp translucent top-surface flute sheen riding gently over the glowing LEDs
        glassColor += float3(0.95, 0.97, 1.0) * (ridgeSpec * 0.032 - seamLine * 0.025);

        // --- 4. Subtle mouse-hover specular glint gliding across the 24 cylindrical flutes ---
        if (u.hoverState.z > 0.5) {
            float2 hUV = u.hoverState.xy;
            float2 toHover = uv - hUV;
            float3 hoverLight = normalize(float3((hUV.x - uv.x) * 1.6, (hUV.y - uv.y) * 1.6 - 0.16, 0.88));
            float3 hoverHalf = normalize(hoverLight + float3(0.0, 0.0, 1.0));
            float hoverSpec = pow(max(0.0, dot(reedNormal, hoverHalf)), 26.0);
            float hoverFalloff = exp(-dot(toHover, toHover) * 4.8);
            glassColor += float3(0.96, 0.98, 1.0) * hoverSpec * hoverFalloff * 0.14;
        }

        // --- 5. Translucent milky acrylic outer chamfered thickness rim ---
        float edgeSDF = roundedBoxSDF(uv - float2(0.5), float2(0.495), 0.072);
        float innerBevel = smoothstep(-0.026, -0.003, edgeSDF) * (1.0 - smoothstep(-0.003, 0.008, edgeSDF));
        float topLeftBias = clamp(0.68 - (uv.x - 0.5) * 0.35 - (uv.y - 0.5) * 0.65, 0.25, 1.0);
        glassColor += float3(0.96, 0.98, 1.0) * innerBevel * topLeftBias * (isDark ? 0.18 : 0.22);

        float outerSeam = smoothstep(-0.010, 0.003, edgeSDF);
        glassColor *= mix(1.0, isDark ? 0.85 : 0.91, outerSeam);

        return float4(clamp(glassColor, 0.0, 1.0), 1.0);
    }
    """
}
