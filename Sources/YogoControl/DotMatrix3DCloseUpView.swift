import AppKit
import SceneKit
import SwiftUI
import YogoCore

/// Standalone, ultra-lightweight (~8.4K tris) macOS native SceneKit 3D close-up of ONLY
/// the YOGO 75 PRO top-right 6×6 dot-matrix module & 24-reed fluted satin glass.
/// Uses `rendersContinuously = false` so idle CPU/GPU overhead is near 0% even while open,
/// and tears down the scene completely in `dismantleNSView` when collapsed or closed.
struct DotMatrix3DCloseUpView: View {
    let pixels: [YogoCore.RGBColor]?
    var height: CGFloat = 210
    var showsHint: Bool = true

    @Environment(\.colorScheme) private var colorScheme
    @State private var yawRadians: CGFloat = 0.24
    @State private var pitchRadians: CGFloat = -0.38
    @State private var dragStartYaw: CGFloat = 0.24
    @State private var dragStartPitch: CGFloat = -0.38
    @State private var isDragging = false

    private static let defaultYaw: CGFloat = 0.24
    private static let defaultPitch: CGFloat = -0.38

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let usdzURL = KeyboardAssetStore.closeUpUSDZURL() {
                DotMatrixSCNRepresentable(
                    usdzURL: usdzURL,
                    pixels: pixels,
                    yawRadians: yawRadians,
                    pitchRadians: pitchRadians,
                    isDarkMode: colorScheme == .dark
                )
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            if !isDragging {
                                isDragging = true
                                dragStartYaw = yawRadians
                                dragStartPitch = pitchRadians
                            }
                            let maxYaw: CGFloat = 0.62
                            yawRadians = max(-maxYaw, min(maxYaw, dragStartYaw + value.translation.width * 0.0085))
                            pitchRadians = max(-0.85, min(0.18, dragStartPitch + value.translation.height * 0.0085))
                        }
                        .onEnded { _ in
                            isDragging = false
                        }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.78)) {
                        yawRadians = Self.defaultYaw
                        pitchRadians = Self.defaultPitch
                    }
                }
            } else {
                VStack(spacing: 8) {
                    DotMatrixPreview(pixels: pixels, cellSize: 16, spacing: 4)
                    Text("3D 长虹玻璃资源未就绪")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if showsHint {
                HStack(spacing: 6) {
                    Image(systemName: "cube.transparent")
                        .font(.system(size: 10, weight: .semibold))
                    Text("拖动微倾观察长虹玻璃折射 · 双击复位")
                        .font(.caption2)
                }
                .foregroundStyle(.white.opacity(0.78))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.black.opacity(0.45)))
                .padding(10)
                .allowsHitTesting(false)
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color(red: 0.07, green: 0.08, blue: 0.11), Color(red: 0.04, green: 0.045, blue: 0.065)]
                            : [Color(red: 0.17, green: 0.19, blue: 0.24), Color(red: 0.11, green: 0.13, blue: 0.17)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.12 : 0.18), lineWidth: 0.8)
        )
    }
}

// MARK: - On-Demand SceneKit Host (0% Idle CPU)

private struct DotMatrixSCNRepresentable: NSViewRepresentable {
    let usdzURL: URL
    let pixels: [YogoCore.RGBColor]?
    let yawRadians: CGFloat
    let pitchRadians: CGFloat
    let isDarkMode: Bool

    final class Coordinator {
        var pivotNode: SCNNode?
        var ledNodes: [SCNNode?] = Array(repeating: nil, count: 36)
        var streakNodes: [SCNNode?] = Array(repeating: nil, count: 36)
        var lastPixels: [YogoCore.RGBColor]?
        var lastYaw: CGFloat = .nan
        var lastPitch: CGFloat = .nan
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = false
        view.autoenablesDefaultLighting = false
        // Key optimization: render ONLY when LEDs update or user drags -> 0% idle CPU.
        view.rendersContinuously = false
        view.isPlaying = false
        view.preferredFramesPerSecond = 30

        let scene = SCNScene()
        scene.background.contents = NSColor.clear

        let pivot = SCNNode()
        scene.rootNode.addChildNode(pivot)
        context.coordinator.pivotNode = pivot

        if let loadedScene = try? SCNScene(url: usdzURL, options: [.checkConsistency: false]) {
            let modelHolder = SCNNode()
            for child in loadedScene.rootNode.childNodes {
                modelHolder.addChildNode(child.clone())
            }
            // Blender USDZ is Z-up: glass face points toward +Z, SilverBezel is at -Z.
            // Keep modelHolder facing +Z directly toward the camera (no 90° flip!).
            pivot.addChildNode(modelHolder)

            configureMaterialsAndLEDs(in: modelHolder, coordinator: context.coordinator)
        }

        // Studio lighting tuned for machined anodized silver + crisp fluted glass reed highlights
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 220
        ambient.light?.color = NSColor(calibratedRed: 0.72, green: 0.78, blue: 0.86, alpha: 1.0)
        scene.rootNode.addChildNode(ambient)

        let keyLight = SCNNode()
        keyLight.light = SCNLight()
        keyLight.light?.type = .directional
        keyLight.light?.intensity = 680
        keyLight.light?.color = NSColor(calibratedRed: 0.96, green: 0.98, blue: 1.0, alpha: 1.0)
        keyLight.position = SCNVector3(-0.06, 0.08, 0.12)
        keyLight.look(at: SCNVector3Zero)
        scene.rootNode.addChildNode(keyLight)

        let rimLight = SCNNode()
        rimLight.light = SCNLight()
        rimLight.light?.type = .directional
        rimLight.light?.intensity = 420
        rimLight.light?.color = NSColor(calibratedRed: 0.68, green: 0.82, blue: 1.0, alpha: 1.0)
        rimLight.position = SCNVector3(0.08, -0.05, 0.08)
        rimLight.look(at: SCNVector3Zero)
        scene.rootNode.addChildNode(rimLight)

        let topGlint = SCNNode()
        topGlint.light = SCNLight()
        topGlint.light?.type = .omni
        topGlint.light?.intensity = 260
        topGlint.light?.attenuationStartDistance = 0.02
        topGlint.light?.attenuationEndDistance = 0.25
        topGlint.position = SCNVector3(0.015, 0.045, 0.055)
        scene.rootNode.addChildNode(topGlint)

        let cameraNode = SCNNode()
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.fieldOfView = 33
        cameraNode.camera?.zNear = 0.005
        cameraNode.camera?.zFar = 2.0
        cameraNode.camera?.wantsHDR = true
        cameraNode.camera?.bloomIntensity = 0.45
        cameraNode.camera?.bloomThreshold = 0.72
        cameraNode.camera?.bloomBlurRadius = 7.0
        cameraNode.position = SCNVector3(0, 0, 0.082)
        cameraNode.look(at: SCNVector3Zero)
        scene.rootNode.addChildNode(cameraNode)

        view.scene = scene
        view.pointOfView = cameraNode

        applyOrientation(coordinator: context.coordinator)
        applyLEDs(pixels, coordinator: context.coordinator)
        view.setNeedsDisplay(view.bounds)
        return view
    }

    func updateNSView(_ nsView: SCNView, context: Context) {
        var needsRedraw = false
        if context.coordinator.lastYaw != yawRadians || context.coordinator.lastPitch != pitchRadians {
            applyOrientation(coordinator: context.coordinator)
            needsRedraw = true
        }
        if context.coordinator.lastPixels != pixels {
            applyLEDs(pixels, coordinator: context.coordinator)
            needsRedraw = true
        }
        if needsRedraw {
            nsView.setNeedsDisplay(nsView.bounds)
        }
    }

    static func dismantleNSView(_ nsView: SCNView, coordinator: Coordinator) {
        nsView.scene?.rootNode.enumerateChildNodes { node, _ in
            node.geometry = nil
            node.removeFromParentNode()
        }
        nsView.scene = nil
        coordinator.pivotNode = nil
        coordinator.ledNodes = Array(repeating: nil, count: 36)
        coordinator.streakNodes = Array(repeating: nil, count: 36)
        coordinator.lastPixels = nil
    }

    // MARK: - Materials & Live Updates

    private func configureMaterialsAndLEDs(in root: SCNNode, coordinator: Coordinator) {
        // Locate and calibrate SilverBezel, Pixel substrate, Bolts, FlutedGlass, and all 36 LEDs.
        var substrateTopZ: CGFloat = -0.0016
        root.enumerateChildNodes { node, _ in
            let name = node.name ?? ""
            if (name.contains("Pixel_substrate") || name.contains("Pixel substrate")), node.geometry != nil {
                let (_, maxB) = node.boundingBox
                substrateTopZ = max(substrateTopZ, CGFloat(maxB.z))
            }
        }

        root.enumerateChildNodes { node, _ in
            let name = node.name ?? ""

            if name.contains("SilverBezel") {
                // Replace with a mathematically smooth CNC chamfered aluminum bezel tile.
                let cleanBezel = SCNBox(width: 0.0396, height: 0.0396, length: 0.0034, chamferRadius: 0.0012)
                cleanBezel.chamferSegmentCount = 6
                let mat = SCNMaterial()
                mat.lightingModel = .physicallyBased
                mat.diffuse.contents = NSColor(calibratedRed: 0.64, green: 0.67, blue: 0.71, alpha: 1.0)
                mat.metalness.contents = 0.80
                mat.roughness.contents = 0.30
                cleanBezel.materials = [mat]
                node.geometry = cleanBezel
                node.position = SCNVector3(0, 0, Float(substrateTopZ) - 0.00215)
                node.renderingOrder = 0
            } else if name.contains("Pixel_substrate") || name.contains("Pixel substrate") {
                if let geom = node.geometry {
                    let mat = SCNMaterial()
                    mat.lightingModel = .physicallyBased
                    mat.diffuse.contents = NSColor(calibratedRed: 0.045, green: 0.05, blue: 0.065, alpha: 1.0)
                    mat.roughness.contents = 0.75
                    geom.materials = [mat]
                    node.renderingOrder = 1
                }
            } else if name.contains("Bolt") || name.contains("Hex") {
                if let geom = node.geometry {
                    let mat = SCNMaterial()
                    mat.lightingModel = .physicallyBased
                    mat.diffuse.contents = NSColor(calibratedRed: 0.07, green: 0.075, blue: 0.09, alpha: 1.0)
                    mat.metalness.contents = 0.78
                    mat.roughness.contents = 0.28
                    geom.materials = [mat]
                    node.renderingOrder = 25
                }
            } else if name.contains("FlutedGlass") {
                if let geom = node.geometry {
                    let glass = SCNMaterial()
                    glass.lightingModel = .physicallyBased
                    glass.diffuse.contents = NSColor(calibratedRed: 0.85, green: 0.90, blue: 0.96, alpha: 1.0)
                    glass.metalness.contents = 0.04
                    glass.roughness.contents = 0.14
                    glass.clearCoat.contents = 1.0
                    glass.clearCoatRoughness.contents = 0.05
                    glass.transparency = 0.28
                    glass.transparencyMode = .dualLayer
                    glass.fresnelExponent = 2.6
                    glass.isDoubleSided = true
                    glass.writesToDepthBuffer = false
                    // Anisotropic 24-reed horizontal glass shimmer across the cylindrical flutes.
                    glass.shaderModifiers = [
                        .surface: """
                        float reedWave = sin(_surface.position.y * 4650.0);
                        float glint = smoothstep(0.50, 1.0, abs(reedWave)) * 0.22;
                        _surface.roughness = clamp(_surface.roughness + (1.0 - abs(reedWave)) * 0.12, 0.05, 0.42);
                        _surface.emission.rgb += vec3(0.76, 0.84, 0.94) * glint * 0.20;
                        """
                    ]
                    geom.materials = [glass]
                    node.renderingOrder = 20
                }
            } else if let idx = Self.parseLEDIndex(from: name), node.geometry != nil {
                // Lift LED pad cleanly above the dark substrate and right beneath the fluted glass (z=0).
                let (minB, maxB) = node.boundingBox
                let desiredBottomZ = substrateTopZ + 0.00018
                let dz = max(0, desiredBottomZ - CGFloat(minB.z))
                if dz > 0 {
                    node.position.z += CGFloat(dz)
                }
                coordinator.ledNodes[idx] = node
                node.renderingOrder = 6

                // Attach a ribbed horizontal refraction glow plane right beneath the 24 glass reeds
                // so lit LEDs smear horizontally along the flutes just like physical fluted glass!
                let cx = (minB.x + maxB.x) * 0.5
                let cy = (minB.y + maxB.y) * 0.5
                let streakZ = max(maxB.z + CGFloat(dz) + 0.00035, -0.00035)

                let plane = SCNPlane(width: 0.0076, height: 0.0034)
                let streakMat = SCNMaterial()
                streakMat.lightingModel = .constant
                streakMat.diffuse.contents = Self.flutedStreakTexture
                streakMat.multiply.contents = NSColor.black
                streakMat.blendMode = .add
                streakMat.writesToDepthBuffer = false
                streakMat.readsFromDepthBuffer = false
                plane.materials = [streakMat]

                let streakNode = SCNNode(geometry: plane)
                streakNode.position = SCNVector3(cx, cy, streakZ)
                streakNode.renderingOrder = 15
                streakNode.isHidden = true
                node.parent?.addChildNode(streakNode)
                coordinator.streakNodes[idx] = streakNode
            }
        }
    }

    private func applyOrientation(coordinator: Coordinator) {
        coordinator.lastYaw = yawRadians
        coordinator.lastPitch = pitchRadians
        guard let pivot = coordinator.pivotNode else { return }
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        // Pitch around X (negative tilts top edge away so we look gracefully down onto the glass)
        // Yaw around Y (positive turns slightly left/right to catch reed specular highlights)
        let qYaw = simd_quatf(angle: Float(yawRadians), axis: SIMD3<Float>(0, 1, 0))
        let qPitch = simd_quatf(angle: Float(pitchRadians), axis: SIMD3<Float>(1, 0, 0))
        pivot.simdOrientation = qYaw * qPitch
        SCNTransaction.commit()
    }

    private func applyLEDs(_ latest: [YogoCore.RGBColor]?, coordinator: Coordinator) {
        coordinator.lastPixels = latest
        SCNTransaction.begin()
        SCNTransaction.disableActions = true

        for idx in 0..<36 {
            let rgb = latest.flatMap { $0.indices.contains(idx) ? $0[idx] : nil }
            let isLit = rgb.map { !$0.isOff } ?? false

            if let ledNode = coordinator.ledNodes[idx], let geom = ledNode.geometry {
                if isLit, let rgb {
                    let r = CGFloat(rgb.red) / 255.0
                    let g = CGFloat(rgb.green) / 255.0
                    let b = CGFloat(rgb.blue) / 255.0
                    let emissive = NSColor(
                        calibratedRed: min(1.0, r * 1.15 + 0.08),
                        green: min(1.0, g * 1.15 + 0.08),
                        blue: min(1.0, b * 1.15 + 0.08),
                        alpha: 1.0
                    )
                    let mat = SCNMaterial()
                    mat.lightingModel = .physicallyBased
                    mat.diffuse.contents = emissive
                    mat.emission.contents = emissive
                    mat.emission.intensity = 1.65
                    mat.roughness.contents = 0.2
                    geom.materials = [mat]

                    if let streakNode = coordinator.streakNodes[idx], let streakMat = streakNode.geometry?.firstMaterial {
                        streakMat.multiply.contents = NSColor(
                            calibratedRed: min(1.0, r * 1.05 + 0.06),
                            green: min(1.0, g * 1.05 + 0.06),
                            blue: min(1.0, b * 1.05 + 0.06),
                            alpha: 1.0
                        )
                        streakNode.isHidden = false
                    }
                } else {
                    let offMat = SCNMaterial()
                    offMat.lightingModel = .physicallyBased
                    offMat.diffuse.contents = NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.15, alpha: 1.0)
                    offMat.roughness.contents = 0.55
                    geom.materials = [offMat]
                    coordinator.streakNodes[idx]?.isHidden = true
                }
            }
        }

        SCNTransaction.commit()
    }

    /// Cached 96×48 anisotropic horizontal fluted-glass light-refraction glow texture
    /// (smooth horizontal Gaussian smear modulated by 4 crisp horizontal glass reed bands).
    private static let flutedStreakTexture: NSImage = {
        let width = 96
        let height = 48
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            let ny = (Double(y) + 0.5) / Double(height) * 2.0 - 1.0 // -1...1
            let falloffY = exp(-(ny * ny) * 3.8)
            // Modulate vertically with 4 horizontal fluted-glass reed bands
            let reedBand = 0.62 + 0.38 * cos(ny * .pi * 4.0)
            for x in 0..<width {
                let nx = (Double(x) + 0.5) / Double(width) * 2.0 - 1.0 // -1...1
                let falloffX = exp(-(nx * nx) * 2.6)
                let core = exp(-(nx * nx * 6.0 + ny * ny * 7.0)) * 0.45
                let intensity = min(1.0, max(0.0, falloffX * falloffY * reedBand * 0.85 + core))
                let v = UInt8((intensity * 255.0).rounded())
                let offset = (y * width + x) * 4
                bytes[offset] = v
                bytes[offset + 1] = v
                bytes[offset + 2] = v
                bytes[offset + 3] = v
            }
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        let image: NSImage = bytes.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo.rawValue
            ), let cg = ctx.makeImage() else {
                return NSImage(size: NSSize(width: width, height: height))
            }
            return NSImage(cgImage: cg, size: NSSize(width: width, height: height))
        }
        return image
    }()

    private static func parseLEDIndex(from name: String) -> Int? {
        guard name.hasPrefix("LED_") else { return nil }
        let suffix = name.dropFirst(4)
        let digits = suffix.prefix(2)
        guard digits.count == 2, let idx = Int(digits), (0..<36).contains(idx) else { return nil }
        return idx
    }
}
