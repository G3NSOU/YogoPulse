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

@MainActor
private final class MetalFlutedRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice?
    private var commandQueue: MTLCommandQueue?
    private var pipelineState: MTLRenderPipelineState?

    private var lastPixelHash: Int = 0
    private var lastDarkMode: Bool?
    private var lastHover: SIMD3<Float> = SIMD3<Float>(-1, -1, -1)
    private var lastCavity: SIMD4<Float> = .zero

    private var ledColors: [SIMD4<Float>] = Array(repeating: SIMD4<Float>(0, 0, 0, 0), count: 36)
    private var uniforms = FlutedGlassUniforms(
        cavityRect: SIMD4<Float>(0.159, 0.159, 0.841, 0.841),
        hoverState: SIMD4<Float>(0.5, 0.5, 0.0, 1.0),
        glassParams: SIMD4<Float>(24.0, 0.0175, 2.0, 0.0)
    )

    override init() {
        self.device = MTLCreateSystemDefaultDevice()
        super.init()
        setupPipeline()
    }

    private func setupPipeline() {
        guard let device else { return }
        commandQueue = device.makeCommandQueue()
        do {
            let library = try device.makeLibrary(source: Self.flutedGlassMSL, options: nil)
            guard let vertexFn = library.makeFunction(name: "flutedVertex"),
                  let fragmentFn = library.makeFunction(name: "flutedFragment") else {
                return
            }
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vertexFn
            desc.fragmentFunction = fragmentFn
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipelineState = try device.makeRenderPipelineState(descriptor: desc)
        } catch {
            pipelineState = nil
        }
    }

    func teardown() {
        pipelineState = nil
        commandQueue = nil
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
            glassParams: SIMD4<Float>(24.0, 0.0175, 2.0, 0.0)
        )
        return true
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        view.setNeedsDisplay(view.bounds)
    }

    func draw(in view: MTKView) {
        guard let pipelineState,
              let commandQueue,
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

    private static let flutedGlassMSL = """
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
        // Full-screen oversized triangle covering [0, 1] x [0, 1] with top-left UV origin.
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

    // Evaluates the 6x6 LED field at a refracted coordinate (x, y) under the frosted glass.
    // Returns (core + anisotropic fluted horizontal scatter + soft cavity bounce).
    static float3 sampleLEDField(
        float2 pt,
        float4 cavityRect,
        constant float4 *leds,
        float frostedScale
    ) {
        float2 cMin = cavityRect.xy;
        float2 cMax = cavityRect.zw;
        float2 cSize = cMax - cMin;

        // Slight inner margin matching physical LED 1.1..6.6 inside 22.1mm substrate.
        float2 gridMin = cMin + cSize * 0.015;
        float2 gridSize = cSize * 0.970;
        float2 step = gridSize / 6.0;

        float3 accum = float3(0.0);

        for (int row = 0; row < 6; ++row) {
            float cy = gridMin.y + (float(row) + 0.5) * step.y;
            float dy = pt.y - cy;
            // Quick vertical reject for far rows
            if (abs(dy) > step.y * 2.4) continue;

            for (int col = 0; col < 6; ++col) {
                float4 led = leds[row * 6 + col];
                if (led.a < 0.001) continue;

                float cx = gridMin.x + (float(col) + 0.5) * step.x;
                float dx = pt.x - cx;
                if (abs(dx) > step.x * 2.8) continue;

                float2 d = float2(dx, dy) / step;

                // 1) Crisp frosted square-ish SMD LED body refracted through reeds
                float2 boxD = max(abs(d) - float2(0.28, 0.24), 0.0);
                float coreDist2 = dot(boxD * float2(1.0, 1.12), boxD * float2(1.0, 1.12));
                float core = exp(-coreDist2 * (16.0 / frostedScale));

                // 2) Anisotropic horizontal fluted-glass light streak (spreads wider along X flutes)
                float streakDist2 = (d.x * d.x) * 0.72 + (d.y * d.y) * 2.35;
                float streak = exp(-streakDist2 * 2.35) * 0.44;

                // 3) Soft diffused inner-cavity bounce
                float bounceDist2 = dot(d, d);
                float bounce = exp(-bounceDist2 * 0.85) * 0.13;

                accum += led.rgb * (core * 1.18 + streak + bounce);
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
        float refractK = u.glassParams.y;        // physical Snell displacement
        bool isDark = u.hoverState.w > 0.5;

        // Cylindrical horizontal reed phase p in [-1, 1]
        float reedCoord = uv.y * reedCount;
        float p = fract(reedCoord) * 2.0 - 1.0;

        // Cylindrical arc normal for a PMMA horizontal flute (n ~ 1.49)
        float ny = clamp(p * 0.78, -0.92, 0.92);
        float nz = sqrt(max(0.06, 1.0 - ny * ny));

        // Snell vertical refraction displacement (steepest near reed valleys)
        float snellShift = p * (1.0 + 0.34 * p * p) * refractK;

        // Subtle RGB chromatic dispersion across the horizontal flute
        float2 uvR = float2(uv.x, clamp(uv.y - snellShift * 0.95, 0.0, 1.0));
        float2 uvG = float2(uv.x, clamp(uv.y - snellShift * 1.00, 0.0, 1.0));
        float2 uvB = float2(uv.x, clamp(uv.y - snellShift * 1.06, 0.0, 1.0));

        // --- 1. Under-glass substrate: recessed dark LED well vs outer silver shelf ---
        float2 cavCenter = (u.cavityRect.xy + u.cavityRect.zw) * 0.5;
        float2 cavHalf = (u.cavityRect.zw - u.cavityRect.xy) * 0.5;

        // Evaluate substrate through refracted G coordinate so cavity edges refract organically!
        float cavSDF = roundedBoxSDF(uvG - cavCenter, cavHalf, 0.012);
        // Frosted acrylic edge blur (~2.6% of glass width) matching Glass_Off.png
        float insideCavity = 1.0 - smoothstep(-0.022, 0.024, cavSDF);

        // Unlit outer silver shelf seen through frosted fluted glass
        float3 shelfDark = float3(0.30, 0.33, 0.37);
        float3 shelfLight = float3(0.75, 0.78, 0.81);
        float3 shelfBase = isDark ? shelfDark : shelfLight;

        // Unlit deep matte charcoal-slate recessed cavity (never whitewashed!)
        float3 wellDark = float3(0.062, 0.070, 0.084);
        float3 wellLight = float3(0.155, 0.172, 0.198);
        float3 wellBase = isDark ? wellDark : wellLight;

        // Subtle recessed inner wall shadow along top & left of the LED well
        float topWallShadow = smoothstep(0.0, 0.055, uvG.y - u.cavityRect.y);
        float leftWallShadow = smoothstep(0.0, 0.040, uvG.x - u.cavityRect.x);
        wellBase *= mix(0.76, 1.0, topWallShadow * 0.7 + leftWallShadow * 0.3);

        float3 substrate = mix(shelfBase, wellBase, insideCavity);

        // Subtle unlit LED dark micro-grid faintly visible inside the dark cavity
        float2 cSize = u.cavityRect.zw - u.cavityRect.xy;
        float2 gLocal = (uvG - (u.cavityRect.xy + cSize * 0.015)) / (cSize * 0.970);
        if (all(gLocal >= 0.0) && all(gLocal <= 1.0)) {
            float2 cellUV = fract(gLocal * 6.0) - 0.5;
            float cellBox = smoothstep(0.46, 0.32, max(abs(cellUV.x), abs(cellUV.y)));
            substrate = mix(substrate, substrate * 0.80, cellBox * insideCavity * 0.55);
        }

        // --- 2. 24-reed horizontal fluted glass ambient shading (crisp dark/light ribs) ---
        // Top-down studio light slightly offset upward (-Y) produces classic upper-ridge highlight
        // and lower-valley shadow on every horizontal cylinder.
        float3 lightDir = normalize(float3(-0.10, -0.42, 0.90));
        float3 reedNormal = normalize(float3(0.0, ny, nz));
        float ndotl = max(0.0, dot(reedNormal, lightDir));

        // Valley groove ambient occlusion at |p| -> 1 (soft frosty translucency on light silver border,
        // crisp dark/light ribbing inside the recessed dark cavity matching Glass_Off.png).
        float valleyFloor = isDark ? 0.70 : mix(0.84, 0.72, insideCavity);
        float valleyAO = mix(valleyFloor, 1.0, smoothstep(1.0, 0.52, abs(p)));
        float ribShading = mix(isDark ? 0.84 : 0.90, isDark ? 1.12 : 1.08, ndotl) * valleyAO;

        float3 glassColor = substrate * ribShading;

        // Restrained frosted glass top-edge specular ribbon on each reed ridge
        float3 halfVec = normalize(lightDir + float3(0.0, 0.0, 1.0));
        float ridgeSpec = pow(max(0.0, dot(reedNormal, halfVec)), 18.0);
        float specIntensity = isDark ? 0.085 : 0.115;
        glassColor += float3(0.92, 0.95, 1.0) * ridgeSpec * specIntensity * mix(1.0, 0.55, insideCavity);

        // --- 3. Real-time 36-LED optical transmission + Snell refraction + chromatic dispersion ---
        float3 ledR = sampleLEDField(uvR, u.cavityRect, leds, 1.0);
        float3 ledG = sampleLEDField(uvG, u.cavityRect, leds, 1.0);
        float3 ledB = sampleLEDField(uvB, u.cavityRect, leds, 1.0);
        float3 ledEnergy = float3(ledR.r, ledG.g, ledB.b);

        // Flute optical caustic modulation: bright through convex crest, subtle dark rib at valley!
        float caustic = 0.72 + 0.38 * pow(nz, 1.35);
        // Subtle dark valley interference line right over glowing LEDs (signature fluted glass look!)
        float valleyRib = mix(0.76, 1.0, smoothstep(1.0, 0.72, abs(p)));
        float3 transmitted = ledEnergy * caustic * valleyRib;

        // Slightly attenuate bleed onto the outer frosted silver border so cavity reads crisply
        float borderAtten = mix(0.42, 1.0, smoothstep(-0.08, 0.03, -cavSDF));
        transmitted *= borderAtten;

        // Filmic highlight shoulder: preserves vivid RGB hue in halos while letting bright LED
        // centers bloom gently toward incandescent frosted white (just like Glass_On.png).
        float luma = dot(transmitted, float3(0.2126, 0.7152, 0.0722));
        float3 whiteCore = float3(luma);
        float desat = smoothstep(0.72, 1.85, luma) * 0.58;
        float3 styledLED = mix(transmitted, whiteCore, desat);
        // Soft Reinhard-style highlight compression to prevent harsh digital clipping
        styledLED = styledLED / (1.0 + styledLED * 0.42);

        glassColor += styledLED * (isDark ? 1.08 : 0.98);

        // --- 4. Subtle mouse-hover specular glint flowing across the 24 cylindrical reeds ---
        if (u.hoverState.z > 0.5) {
            float2 hUV = u.hoverState.xy;
            float2 toHover = uv - hUV;
            // Light source gently tracks cursor over the glass
            float3 hoverLight = normalize(float3((hUV.x - uv.x) * 1.8, (hUV.y - uv.y) * 1.8 - 0.18, 0.85));
            float3 hoverHalf = normalize(hoverLight + float3(0.0, 0.0, 1.0));
            float hoverSpec = pow(max(0.0, dot(reedNormal, hoverHalf)), 28.0);
            float hoverFalloff = exp(-dot(toHover, toHover) * 5.2);
            float glintStrength = isDark ? 0.18 : 0.24;
            glassColor += float3(0.90, 0.95, 1.0) * hoverSpec * hoverFalloff * glintStrength;
        }

        // --- 5. Frosted glass outer bevel edge catch-light (1.5mm acrylic edge thickness) ---
        float edgeSDF = roundedBoxSDF(uv - float2(0.5), float2(0.495), 0.072);
        float innerBevel = smoothstep(-0.030, -0.002, edgeSDF) * (1.0 - smoothstep(-0.002, 0.008, edgeSDF));
        float topLeftBias = clamp(0.65 - (uv.x - 0.5) * 0.45 - (uv.y - 0.5) * 0.75, 0.15, 1.0);
        glassColor += float3(0.92, 0.95, 1.0) * innerBevel * topLeftBias * (isDark ? 0.22 : 0.34);

        // Subtle dark outer edge contact shadow right where the glass meets the CNC aluminum
        float outerEdgeAO = smoothstep(-0.014, 0.003, edgeSDF);
        glassColor *= mix(1.0, isDark ? 0.72 : 0.84, outerEdgeAO);

        // Gentle subtle frosted micro-grain (high-frequency deterministic hash, barely perceptible)
        float grain = fract(sin(dot(floor(uv * 320.0), float2(12.9898, 78.233))) * 43758.5453) - 0.5;
        glassColor += grain * (isDark ? 0.010 : 0.008);

        return float4(clamp(glassColor, 0.0, 1.0), 1.0);
    }
    """
}
