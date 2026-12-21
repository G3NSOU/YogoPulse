import Foundation

public enum KnobFeedbackKind: Equatable, Sendable {
    case volume(level: Double, muted: Bool)
    case brightness(level: Double)
    case step(clockwise: Bool)
}

/// Renders compact 6x6 dot-matrix visual gauges for rotary knob adjustments.
/// Always leaves per-key backlight untouched (`keys == nil`).
public enum KnobFeedbackRenderer {
    private static let pixelCount = 36
    private static let black = RGBColor(red: 0, green: 0, blue: 0)

    public static func frame(for kind: KnobFeedbackKind) throws -> LightingFrame {
        var pixels = Array(repeating: black, count: pixelCount)

        switch kind {
        case .volume(let rawLevel, let muted):
            let level = rawLevel.isFinite ? min(1.0, max(0.0, rawLevel)) : 0.0
            if muted {
                let red = RGBColor(red: 235, green: 36, blue: 36)
                let dimRed = RGBColor(red: 70, green: 10, blue: 10)
                // Cross in upper 4 rows
                let muteCross: Set<Int> = [1, 4, 8, 9, 14, 15, 19, 22]
                for idx in muteCross { pixels[idx] = red }
                // Dim red bar in bottom 2 rows
                for idx in 24..<36 { pixels[idx] = dimRed }
            } else {
                // Compact cyan speaker glyph on top 2 rows
                let cyan = RGBColor(red: 0, green: 205, blue: 235)
                let speaker: Set<Int> = [1, 2, 4, 6, 7, 8, 10]
                for idx in speaker { pixels[idx] = cyan }
                fillGaugeRows(pixels: &pixels, level: level, palette: volumeColor(for:))
            }

        case .brightness(let rawLevel):
            let level = rawLevel.isFinite ? min(1.0, max(0.0, rawLevel)) : 0.0
            // Compact warm gold sun glyph on top 2 rows
            let gold = RGBColor(red: 255, green: 196, blue: 48)
            let sun: Set<Int> = [1, 2, 3, 4, 7, 8, 9, 10]
            let rays: Set<Int> = [0, 5, 6, 11]
            for idx in sun { pixels[idx] = gold }
            for idx in rays { pixels[idx] = RGBColor(red: 130, green: 92, blue: 16) }
            fillGaugeRows(pixels: &pixels, level: level, palette: brightnessColor(for:))

        case .step(let clockwise):
            let accent = clockwise
                ? RGBColor(red: 0, green: 210, blue: 170)
                : RGBColor(red: 90, green: 160, blue: 255)
            let rightArrow: Set<Int> = [2, 9, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 27, 32]
            let leftArrow: Set<Int> = [3, 8, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 26, 33]
            let arrow = clockwise ? rightArrow : leftArrow
            for idx in arrow { pixels[idx] = accent }
        }

        return try LightingFrame(pixels: pixels, keys: nil)
    }

    /// Fills rows 2...5 (24 pixels, left-to-right, bottom-to-top) proportional to `level`.
    private static func fillGaugeRows(
        pixels: inout [RGBColor],
        level: Double,
        palette: (Double) -> RGBColor
    ) {
        let totalCells = 24
        let filled = Int((level * Double(totalCells)).rounded())
        let dimTrack = RGBColor(red: 18, green: 24, blue: 30)
        // Bottom row (row 5) fills first up to row 2
        for step in 0..<totalCells {
            let row = 5 - (step / 6)
            let col = step % 6
            let index = row * 6 + col
            if step < filled {
                let ratio = Double(step + 1) / Double(totalCells)
                pixels[index] = palette(ratio)
            } else {
                pixels[index] = dimTrack
            }
        }
    }

    private static func volumeColor(for ratio: Double) -> RGBColor {
        if ratio <= 0.45 {
            RGBColor(red: 0, green: 205, blue: 115) // green
        } else if ratio <= 0.80 {
            RGBColor(red: 0, green: 190, blue: 235) // cyan
        } else {
            RGBColor(red: 255, green: 165, blue: 0) // amber
        }
    }

    private static func brightnessColor(for ratio: Double) -> RGBColor {
        let boost = 0.45 + 0.55 * ratio
        return RGBColor(
            red: UInt8((255.0 * boost).rounded()),
            green: UInt8((220.0 * boost).rounded()),
            blue: UInt8((120.0 * boost).rounded())
        )
    }
}
