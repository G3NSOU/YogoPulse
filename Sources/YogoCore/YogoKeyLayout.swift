import Foundation

/// Official ATK YOGO 75 PRO 84-key LED index mapping extracted from the
/// vendor web driver's `startSyncMusic` 6×16 matrix (`useDevice-Bb8fueP-.js`).
public enum YogoKeyLayout {
    public struct KeyPosition: Equatable, Hashable, Sendable {
        public let index: Int
        public let row: Int
        public let column: Int
        /// Normalized horizontal position in `[0.0, 1.0]` (left to right).
        public let x: Double
        /// Normalized vertical position in `[0.0, 1.0]` (top to bottom).
        public let y: Double

        public init(index: Int, row: Int, column: Int, x: Double, y: Double) {
            self.index = index
            self.row = row
            self.column = column
            self.x = x
            self.y = y
        }
    }

    public static let keyCount = 84

    /// Official 6×16 music-sync LED index grid (`nil` marks `255` unused slots).
    public static let musicSyncMatrix: [[Int?]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, nil, nil],
        [30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, nil],
        [45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, nil, nil],
        [59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72, nil, nil],
        [73, 74, 75, nil, 76, nil, nil, nil, nil, 77, 78, 79, 80, 81, 82, 83]
    ]

    /// All 84 addressable LED positions sorted by hardware index (`0..<84`).
    public static let positions: [KeyPosition] = {
        let rowDivisors: [Double] = [15.0, 13.0, 14.0, 13.0, 13.0, 15.0]
        var result: [KeyPosition] = []
        result.reserveCapacity(keyCount)

        for (row, columns) in musicSyncMatrix.enumerated() {
            let y = Double(row) * 0.2
            let divisor = rowDivisors[row]
            for (col, maybeIndex) in columns.enumerated() {
                guard let index = maybeIndex else { continue }
                let x: Double = (index == 76) ? (6.3 / 15.0) : (Double(col) / divisor)
                result.append(KeyPosition(index: index, row: row, column: col, x: x, y: y))
            }
        }
        return result.sorted { $0.index < $1.index }
    }()
}
