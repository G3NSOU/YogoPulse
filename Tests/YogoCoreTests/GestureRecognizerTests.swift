import Foundation
import Testing
import YogoCore

@Test func debounceFiltersRapidBounceAndSingleModeFiresImmediately() {
    var recognizer = GestureRecognizer()
    let first = recognizer.press(control: .sideUpper, at: 1.00, supportsMultiGesture: false)
    #expect(first == [RecognizedGesture(control: .sideUpper, gesture: .singlePress, timestamp: 1.00)])

    let released = recognizer.release(control: .sideUpper, at: 1.01)
    #expect(released.isEmpty)

    // Within 30ms debounce window from 1.00 -> ignored.
    let bounce = recognizer.press(control: .sideUpper, at: 1.02, supportsMultiGesture: false)
    #expect(bounce.isEmpty)

    // After 30ms debounce window -> accepted immediately.
    let second = recognizer.press(control: .sideUpper, at: 1.04, supportsMultiGesture: false)
    #expect(second == [RecognizedGesture(control: .sideUpper, gesture: .singlePress, timestamp: 1.04)])
    #expect(recognizer.nextDeadline() == nil)
}

@Test func multiGestureDisambiguatesSingleDoubleAndLongPress() {
    var recognizer = GestureRecognizer(
        config: GestureTimingConfig(debounceInterval: 0.03, doublePressWindow: 0.30, longPressThreshold: 0.45)
    )

    // 1. Single press waits until double-press window expires.
    #expect(recognizer.press(control: .sideUpper, at: 0.0, supportsMultiGesture: true).isEmpty)
    #expect(recognizer.nextDeadline() == 0.45)
    #expect(recognizer.release(control: .sideUpper, at: 0.08).isEmpty)
    #expect(recognizer.nextDeadline() == 0.38)
    #expect(recognizer.advance(to: 0.30).isEmpty)
    #expect(recognizer.advance(to: 0.38) == [RecognizedGesture(control: .sideUpper, gesture: .singlePress, timestamp: 0.38)])
    #expect(recognizer.nextDeadline() == nil)

    // 2. Double press emits immediately on second release without stale singlePress.
    #expect(recognizer.press(control: .sideUpper, at: 1.0, supportsMultiGesture: true).isEmpty)
    #expect(recognizer.release(control: .sideUpper, at: 1.06).isEmpty)
    #expect(recognizer.press(control: .sideUpper, at: 1.15, supportsMultiGesture: true).isEmpty)
    let doubleResult = recognizer.release(control: .sideUpper, at: 1.22)
    #expect(doubleResult == [RecognizedGesture(control: .sideUpper, gesture: .doublePress, timestamp: 1.22)])
    #expect(recognizer.advance(to: 2.0).isEmpty)

    // 3. Long press emits at threshold and absorbs release.
    #expect(recognizer.press(control: .rotaryPress, at: 3.0, supportsMultiGesture: true).isEmpty)
    #expect(recognizer.advance(to: 3.44).isEmpty)
    #expect(recognizer.advance(to: 3.45) == [RecognizedGesture(control: .rotaryPress, gesture: .longPress, timestamp: 3.45)])
    #expect(recognizer.release(control: .rotaryPress, at: 3.90).isEmpty)
    #expect(recognizer.advance(to: 5.0).isEmpty)
}

@Test func concurrentControlsTrackIndependently() {
    var recognizer = GestureRecognizer()
    #expect(recognizer.press(control: .sideUpper, at: 10.0, supportsMultiGesture: true).isEmpty)
    let lowerImmediate = recognizer.press(control: .sideLower, at: 10.1, supportsMultiGesture: false)
    #expect(lowerImmediate == [RecognizedGesture(control: .sideLower, gesture: .singlePress, timestamp: 10.1)])
    #expect(recognizer.release(control: .sideLower, at: 10.15).isEmpty)
    #expect(recognizer.advance(to: 10.45) == [RecognizedGesture(control: .sideUpper, gesture: .longPress, timestamp: 10.45)])
}

@Test func rotaryRotationAcceptsRapidConsecutivePulsesWithoutDebounceDrops() {
    var recognizer = GestureRecognizer(
        config: GestureTimingConfig(debounceInterval: 0.03, doublePressWindow: 0.30, longPressThreshold: 0.45)
    )

    let cwTimes: [TimeInterval] = [1.000, 1.015, 1.030, 1.045]
    for t in cwTimes {
        let down = recognizer.press(control: .rotaryClockwise, at: t, supportsMultiGesture: true)
        #expect(down == [RecognizedGesture(control: .rotaryClockwise, gesture: .singlePress, timestamp: t)])
        #expect(recognizer.release(control: .rotaryClockwise, at: t + 0.005).isEmpty)
    }

    let ccwTimes: [TimeInterval] = [2.000, 2.012, 2.024]
    for t in ccwTimes {
        let down = recognizer.press(control: .rotaryCounterclockwise, at: t, supportsMultiGesture: true)
        #expect(down == [RecognizedGesture(control: .rotaryCounterclockwise, gesture: .singlePress, timestamp: t)])
        #expect(recognizer.release(control: .rotaryCounterclockwise, at: t + 0.005).isEmpty)
    }

    #expect(recognizer.nextDeadline() == nil)
}
