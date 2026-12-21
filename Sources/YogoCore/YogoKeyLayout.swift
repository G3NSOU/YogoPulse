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
        /// Human-readable keycap label matching firmware 1.26 (`0x24896`) + VIA layout.
        public let label: String

        public init(index: Int, row: Int, column: Int, x: Double, y: Double, label: String = "") {
            self.index = index
            self.row = row
            self.column = column
            self.x = x
            self.y = y
            self.label = label
        }
    }

    public static let keyCount = 84
    public static let rowCount = 6
    public static let columnCount = 16
    /// Firmware 1.26 (`0x24896`) leaves rotary encoder (5,6) and both side keys (2,14 / 2,15)
    /// marked `255`, outside the 84-key `0x2E` LED index range `0..<84`.
    public static let unmappedHardwareControlsNote =
        "固件 1.26（0x24896）矩阵中，旋钮（5,6）与上下侧键（2,14 / 2,15）为 255，不在 0–83 的 0x2E 索引内；可用「全 84 键点亮」肉眼确认是否独立于背光通道。"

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
        let rawEntries: [(index: Int, physRow: Int, column: Int, centerX: Double, label: String)] = [
            // Physical Row 0 (16 keys)
            (0, 0, 0, 0.5, "Esc"), (1, 0, 1, 1.5, "F1"), (2, 0, 2, 2.5, "F2"), (3, 0, 3, 3.5, "F3"),
            (4, 0, 4, 4.5, "F4"), (5, 0, 5, 5.5, "F5"), (6, 0, 6, 6.5, "F6"), (7, 0, 7, 7.5, "F7"),
            (8, 0, 8, 8.5, "F8"), (9, 0, 9, 9.5, "F9"), (10, 0, 10, 10.5, "F10"), (11, 0, 11, 11.5, "F11"),
            (12, 0, 12, 12.5, "F12"), (13, 0, 13, 13.5, "R0·13"), (14, 0, 14, 14.5, "R0·14"), (15, 0, 15, 15.5, "R0·15"),
            // Physical Row 1 (15 keys)
            (16, 1, 0, 0.5, "`"), (17, 1, 1, 1.5, "1"), (18, 1, 2, 2.5, "2"), (19, 1, 3, 3.5, "3"),
            (20, 1, 4, 4.5, "4"), (21, 1, 5, 5.5, "5"), (22, 1, 6, 6.5, "6"), (23, 1, 7, 7.5, "7"),
            (24, 1, 8, 8.5, "8"), (25, 1, 9, 9.5, "9"), (26, 1, 10, 10.5, "0"), (27, 1, 11, 11.5, "-"),
            (28, 1, 12, 12.5, "="), (29, 1, 13, 14.0, "Bksp"), (30, 1, 14, 15.5, "Nav1"),
            // Physical Row 2 (15 keys)
            (31, 2, 0, 0.75, "Tab"), (32, 2, 1, 2.0, "Q"), (33, 2, 2, 3.0, "W"), (34, 2, 3, 4.0, "E"),
            (35, 2, 4, 5.0, "R"), (36, 2, 5, 6.0, "T"), (37, 2, 6, 7.0, "Y"), (38, 2, 7, 8.0, "U"),
            (39, 2, 8, 9.0, "I"), (40, 2, 9, 10.0, "O"), (41, 2, 10, 11.0, "P"), (42, 2, 11, 12.0, "["),
            (43, 2, 12, 13.0, "]"), (44, 2, 13, 14.25, "\\"), (45, 2, 15, 15.5, "Nav2"),
            // Physical Row 3 (14 keys)
            (46, 3, 0, 0.875, "Caps"), (47, 3, 1, 2.25, "A"), (48, 3, 2, 3.25, "S"), (49, 3, 3, 4.25, "D"),
            (50, 3, 4, 5.25, "F"), (51, 3, 5, 6.25, "G"), (52, 3, 6, 7.25, "H"), (53, 3, 7, 8.25, "J"),
            (54, 3, 8, 9.25, "K"), (55, 3, 9, 10.25, "L"), (56, 3, 10, 11.25, ";"), (57, 3, 11, 12.25, "'"),
            (58, 3, 13, 13.875, "Enter"), (59, 3, 14, 15.5, "Nav3"),
            // Physical Row 4 (14 keys)
            (60, 4, 0, 1.125, "LShift"), (61, 4, 2, 2.75, "Z"), (62, 4, 3, 3.75, "X"), (63, 4, 4, 4.75, "C"),
            (64, 4, 5, 5.75, "V"), (65, 4, 6, 6.75, "B"), (66, 4, 7, 7.75, "N"), (67, 4, 8, 8.75, "M"),
            (68, 4, 9, 9.75, ","), (69, 4, 10, 10.75, "."), (70, 4, 11, 11.75, "/"), (71, 4, 13, 13.125, "RShift"),
            (72, 4, 14, 14.5, "↑"), (73, 4, 15, 15.5, "Nav4"),
            // Physical Row 5 (10 keys)
            (74, 5, 0, 0.625, "LCtrl"), (75, 5, 1, 1.875, "LWin"), (76, 5, 2, 3.125, "LAlt"), (77, 5, 5, 6.875, "Space"),
            (78, 5, 9, 10.5, "RAlt"), (79, 5, 10, 11.5, "Fn"), (80, 5, 12, 12.5, "RCtrl"), (81, 5, 13, 13.5, "←"),
            (82, 5, 14, 14.5, "↓"), (83, 5, 15, 15.5, "→")
        ]

        return rawEntries.map { entry in
            KeyPosition(
                index: entry.index,
                row: entry.physRow,
                column: entry.column,
                x: (entry.centerX - 0.5) / 15.0,
                y: Double(entry.physRow) / 5.0,
                label: entry.label
            )
        }.sorted { $0.index < $1.index }
    }()

    public static func positions(inRow row: Int) -> [KeyPosition] {
        positions.filter { $0.row == row }.sorted { $0.x < $1.x }
    }

    public static func position(for index: Int) -> KeyPosition? {
        guard (0..<keyCount).contains(index) else { return nil }
        return positions[index]
    }
}
