import Foundation

/// Verified ATK YOGO 75 PRO 84-key LED index mapping combining the firmware 1.26
/// 6×16 LED matrix (`YOGO75PRO-4507-1.26.bin` @ `0x24896`) with physical keycap
/// centers from the official VIA layout (`ATK Yogo75 PRO.json`).
public enum YogoKeyLayout {
    public struct KeyPosition: Equatable, Hashable, Sendable {
        public let index: Int
        public let row: Int
        public let column: Int
        /// Normalized physical horizontal center in `[0.0, 1.0]` (left to right).
        public let x: Double
        /// Normalized physical vertical row center in `[0.0, 1.0]` (top to bottom).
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

    /// Exact 6×16 switch-matrix LED index table from firmware 1.26 (`0x24896`).
    /// `nil` marks `255` unused matrix slots.
    public static let musicSyncMatrix: [[Int?]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 45],
        [31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, nil, nil],
        [46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, nil, 58, 59, 73],
        [60, nil, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, nil, 71, 72, nil],
        [74, 75, 76, nil, nil, 77, nil, nil, nil, 78, 79, nil, 80, 81, 82, 83]
    ]

    /// All 84 addressable physical LED positions sorted by hardware index (`0..<84`).
    public static let positions: [KeyPosition] = {
        let rawEntries: [(index: Int, physRow: Int, column: Int, centerX: Double)] = [
            // Physical Row 0 (16 keys)
            (0, 0, 0, 0.5), (1, 0, 1, 1.5), (2, 0, 2, 2.5), (3, 0, 3, 3.5),
            (4, 0, 4, 4.5), (5, 0, 5, 5.5), (6, 0, 6, 6.5), (7, 0, 7, 7.5),
            (8, 0, 8, 8.5), (9, 0, 9, 9.5), (10, 0, 10, 10.5), (11, 0, 11, 11.5),
            (12, 0, 12, 12.5), (13, 0, 13, 13.5), (14, 0, 14, 14.5), (15, 0, 15, 15.5),
            // Physical Row 1 (15 keys)
            (16, 1, 0, 0.5), (17, 1, 1, 1.5), (18, 1, 2, 2.5), (19, 1, 3, 3.5),
            (20, 1, 4, 4.5), (21, 1, 5, 5.5), (22, 1, 6, 6.5), (23, 1, 7, 7.5),
            (24, 1, 8, 8.5), (25, 1, 9, 9.5), (26, 1, 10, 10.5), (27, 1, 11, 11.5),
            (28, 1, 12, 12.5), (29, 1, 13, 14.0), (30, 1, 14, 15.5),
            // Physical Row 2 (15 keys)
            (31, 2, 0, 0.75), (32, 2, 1, 2.0), (33, 2, 2, 3.0), (34, 2, 3, 4.0),
            (35, 2, 4, 5.0), (36, 2, 5, 6.0), (37, 2, 6, 7.0), (38, 2, 7, 8.0),
            (39, 2, 8, 9.0), (40, 2, 9, 10.0), (41, 2, 10, 11.0), (42, 2, 11, 12.0),
            (43, 2, 12, 13.0), (44, 2, 13, 14.25), (45, 2, 15, 15.5),
            // Physical Row 3 (14 keys)
            (46, 3, 0, 0.875), (47, 3, 1, 2.25), (48, 3, 2, 3.25), (49, 3, 3, 4.25),
            (50, 3, 4, 5.25), (51, 3, 5, 6.25), (52, 3, 6, 7.25), (53, 3, 7, 8.25),
            (54, 3, 8, 9.25), (55, 3, 9, 10.25), (56, 3, 10, 11.25), (57, 3, 11, 12.25),
            (58, 3, 13, 13.875), (59, 3, 14, 15.5),
            // Physical Row 4 (14 keys)
            (60, 4, 0, 1.125), (61, 4, 2, 2.75), (62, 4, 3, 3.75), (63, 4, 4, 4.75),
            (64, 4, 5, 5.75), (65, 4, 6, 6.75), (66, 4, 7, 7.75), (67, 4, 8, 8.75),
            (68, 4, 9, 9.75), (69, 4, 10, 10.75), (70, 4, 11, 11.75), (71, 4, 13, 13.125),
            (72, 4, 14, 14.5), (73, 4, 15, 15.5),
            // Physical Row 5 (10 keys)
            (74, 5, 0, 0.625), (75, 5, 1, 1.875), (76, 5, 2, 3.125), (77, 5, 5, 6.875),
            (78, 5, 9, 10.5), (79, 5, 10, 11.5), (80, 5, 12, 12.5), (81, 5, 13, 13.5),
            (82, 5, 14, 14.5), (83, 5, 15, 15.5)
        ]

        return rawEntries.map { entry in
            KeyPosition(
                index: entry.index,
                row: entry.physRow,
                column: entry.column,
                x: (entry.centerX - 0.5) / 15.0,
                y: Double(entry.physRow) / 5.0
            )
        }.sorted { $0.index < $1.index }
    }()
}
