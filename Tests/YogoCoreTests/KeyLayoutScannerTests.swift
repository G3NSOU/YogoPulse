import Foundation
import Testing
import YogoCore

@Test func yogoKeyLayoutLabelsAndRowDistributionAreComplete() {
    #expect(YogoKeyLayout.positions.count == 84)
    #expect(YogoKeyLayout.positions.allSatisfy { !$0.label.isEmpty })

    let expectedRowCounts = [16, 15, 15, 14, 14, 10]
    for row in 0..<YogoKeyLayout.rowCount {
        let rowKeys = YogoKeyLayout.positions(inRow: row)
        #expect(rowKeys.count == expectedRowCounts[row])
        // Strictly ordered left-to-right.
        #expect(zip(rowKeys, rowKeys.dropFirst()).allSatisfy { $0.0.x < $0.1.x })
    }
    #expect(expectedRowCounts.reduce(0, +) == 84)

    #expect(YogoKeyLayout.position(for: 0)?.label == "Esc")
    #expect(YogoKeyLayout.position(for: 77)?.label == "Space")
    #expect(YogoKeyLayout.position(for: 83)?.label == "→")
    #expect(YogoKeyLayout.position(for: -1) == nil)
    #expect(YogoKeyLayout.position(for: 84) == nil)
}

@Test func keyLayoutScannerBuildsKeysOnlyNonLoopingSequences() throws {
    let expectedCounts: [(KeyLayoutScanMode, Int)] = [
        (.rowByRow, 6),
        (.columnByColumn, 16),
        (.keyByKey, 84),
        (.allKeysCheck, 1)
    ]

    for transport in YogoTransport.allCases {
        let minStep = 1.0 / transport.maxAnimationFPS(includesBacklight: true)
        for (mode, expectedSteps) in expectedCounts {
            let step = KeyLayoutScanner.recommendedStepDuration(for: mode, transport: transport)
            #expect(step >= minStep)

            let anim = try KeyLayoutScanner.scanAnimation(mode: mode, transport: transport)
            #expect(anim.loops == false)
            #expect(anim.interpolation == .step)
            #expect(anim.keyframes.count == expectedSteps)
            #expect(abs(anim.duration - Double(expectedSteps) * step) < 1e-9)
            #expect(anim.keyframes.allSatisfy { $0.frame.pixels == nil && $0.frame.keys?.count == 84 })
            #expect(zip(anim.keyframes, anim.keyframes.dropFirst()).allSatisfy { $0.0.time < $0.1.time })
        }
    }

    #expect(KeyLayoutScanner.activeStepIndex(mode: .rowByRow, elapsed: 0.0, stepDuration: 0.8) == 0)
    #expect(KeyLayoutScanner.activeStepIndex(mode: .rowByRow, elapsed: 1.65, stepDuration: 0.8) == 2)
    #expect(KeyLayoutScanner.activeStepIndex(mode: .rowByRow, elapsed: 4.9, stepDuration: 0.8) == nil)
}

@Test func keyLayoutScannerSingleKeyAndBoundsValidation() throws {
    let highlight = RGBColor(red: 255, green: 255, blue: 255)
    let dim = RGBColor(red: 0, green: 0, blue: 0)
    let frame = try KeyLayoutScanner.singleKeyFrame(index: 45, highlight: highlight, dimAnchor: dim)
    #expect(frame.pixels == nil)
    let keys = try #require(frame.keys)
    #expect(keys.count == 84)
    #expect(keys[45] == highlight)
    #expect(keys.enumerated().filter { $0.offset != 45 }.allSatisfy { $0.element == dim })

    #expect(throws: KeyLayoutScannerError.invalidKeyIndex(-1)) {
        try KeyLayoutScanner.singleKeyFrame(index: -1)
    }
    #expect(throws: KeyLayoutScannerError.invalidKeyIndex(84)) {
        try KeyLayoutScanner.singleKeyFrame(index: 84)
    }
    #expect(throws: KeyLayoutScannerError.invalidRow(6)) {
        try KeyLayoutScanner.singleRowFrame(row: 6)
    }
    #expect(throws: KeyLayoutScannerError.invalidColumn(16)) {
        try KeyLayoutScanner.singleColumnFrame(column: 16)
    }
    #expect(throws: KeyLayoutScannerError.invalidStepDuration) {
        try KeyLayoutScanner.scanAnimation(mode: .keyByKey, transport: .wireless, stepDuration: 0.1)
    }
}

@Test func yogoKeyLayoutPhysicalFramesMatchOfficialVIAGeometry() {
    let frames = YogoKeyLayout.physicalFrames
    #expect(frames.count == YogoKeyLayout.keyCount)

    // Every VIA row spans exactly the 16u key block with no gaps.
    for row in 0..<YogoKeyLayout.rowCount {
        let rowFrames = frames.filter { Int($0.y) == row }.sorted { $0.x < $1.x }
        #expect(abs(rowFrames.reduce(0) { $0 + $1.width } - YogoKeyLayout.mainBlockWidthUnits) < 1e-9)
        #expect(rowFrames.first?.x == 0)
        #expect(zip(rowFrames, rowFrames.dropFirst()).allSatisfy { abs($0.0.maxX - $0.1.x) < 1e-9 })
    }

    // No keycaps overlap and every centre resolves back to its own LED index.
    for (i, a) in frames.enumerated() {
        for b in frames[(i + 1)...] { #expect(!a.intersects(b)) }
        #expect(YogoKeyLayout.keyIndex(atX: a.midX, y: a.midY) == i)
    }

    // Representative VIA widths.
    #expect(YogoKeyLayout.physicalFrame(for: 29)?.width == 2.0)   // Backspace
    #expect(YogoKeyLayout.physicalFrame(for: 58)?.width == 2.25)  // Enter
    #expect(YogoKeyLayout.physicalFrame(for: 77)?.width == 6.25)  // Space
    #expect(YogoKeyLayout.physicalFrame(for: 77)?.x == 3.75)
    #expect(YogoKeyLayout.position(for: 13)?.label == "PrtSc")
    #expect(YogoKeyLayout.position(for: 30)?.label == "Home")
    #expect(YogoKeyLayout.position(for: 73)?.label == "PgDn")

    // Control column sits to the right of the key block, stacked top → bottom without overlap.
    let column = [
        YogoKeyLayout.dotMatrixFrame,
        YogoKeyLayout.rotaryEncoderFrame,
        YogoKeyLayout.sideUpperKeyFrame,
        YogoKeyLayout.sideLowerKeyFrame
    ]
    #expect(column.allSatisfy { $0.x > YogoKeyLayout.mainBlockWidthUnits && $0.maxX <= YogoKeyLayout.boardWidthUnits })
    #expect(zip(column, column.dropFirst()).allSatisfy { $0.0.maxY <= $0.1.y })
    #expect(abs(YogoKeyLayout.rotaryEncoderFrame.midX - YogoKeyLayout.sideUpperKeyFrame.midX) < 1e-9)
    #expect(YogoKeyLayout.keyIndex(atX: YogoKeyLayout.rotaryEncoderFrame.midX, y: YogoKeyLayout.rotaryEncoderFrame.midY) == nil)
}
