import Foundation

public enum AIStatusLighting {
    /// A readable six-by-six status icon plus a gentle keyboard color wave.
    public static func playback(for event: AIEvent, duration: TimeInterval = 6) throws -> LightingPlayback {
        let icon: [String]
        let color: RGBColor
        switch event.state {
        case .working:
            if event.task.source == .codex {
                icon = ["011110", "110011", "100000", "100000", "110011", "011110"]
                color = RGBColor(red: 25, green: 145, blue: 200)
            } else {
                icon = ["001000", "001100", "111111", "011110", "001100", "001000"]
                color = RGBColor(red: 110, green: 45, blue: 190)
            }
        case .awaitingUser:
            icon = ["011110", "100011", "000110", "001100", "000000", "001100"]
            color = RGBColor(red: 210, green: 150, blue: 0)
        case .completed:
            icon = ["000001", "000011", "100110", "111100", "011000", "000000"]
            color = RGBColor(red: 0, green: 180, blue: 65)
        case .failed:
            icon = ["100001", "010010", "001100", "001100", "010010", "100001"]
            color = RGBColor(red: 210, green: 25, blue: 30)
        case .cancelled:
            icon = ["000000", "000000", "111111", "111111", "000000", "000000"]
            color = RGBColor(red: 100, green: 100, blue: 100)
        }
        let mask = icon.joined().map { $0 == "1" }
        let off = RGBColor(red: 0, green: 0, blue: 0)
        let frames = try (0..<6).map { step in
            let gain = 0.5 + Double(step <= 3 ? step : 6 - step) / 6
            func scaled(_ factor: Double) -> RGBColor {
                RGBColor(red: UInt8(Double(color.red) * factor), green: UInt8(Double(color.green) * factor),
                         blue: UInt8(Double(color.blue) * factor))
            }
            let pixels = mask.map { $0 ? scaled(gain) : off }
            let keys = (0..<84).map { index in
                scaled((index / 14 + step).isMultiple(of: 6) ? gain : 0.16)
            }
            return try LightingFrame(pixels: pixels, keys: keys)
        }
        return try LightingPlayback(frames: frames, duration: duration)
    }
}
