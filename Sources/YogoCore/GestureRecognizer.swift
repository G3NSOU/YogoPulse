import Foundation

public struct GestureTimingConfig: Codable, Equatable, Sendable {
    public var debounceInterval: TimeInterval
    public var doublePressWindow: TimeInterval
    public var longPressThreshold: TimeInterval

    public init(
        debounceInterval: TimeInterval = 0.03,
        doublePressWindow: TimeInterval = 0.30,
        longPressThreshold: TimeInterval = 0.45
    ) {
        self.debounceInterval = max(0, debounceInterval)
        self.doublePressWindow = max(0.05, doublePressWindow)
        self.longPressThreshold = max(0.10, longPressThreshold)
    }
}

public struct RecognizedGesture: Equatable, Sendable {
    public let control: KeyboardControl
    public let gesture: KeyGesture
    public let timestamp: TimeInterval

    public init(control: KeyboardControl, gesture: KeyGesture, timestamp: TimeInterval) {
        self.control = control
        self.gesture = gesture
        self.timestamp = timestamp
    }
}

/// Pure, deterministic key-gesture state machine with mechanical debounce.
/// Supports immediate zero-latency single press for controls without multi-gesture
/// bindings, and full single/double/long press disambiguation when enabled.
public struct GestureRecognizer: Sendable {
    private struct ControlState: Sendable {
        var isDown = false
        var lastAcceptedPressTime: TimeInterval?
        var pressStartTime: TimeInterval?
        var longPressFired = false
        var pendingSingleDeadline: TimeInterval?
        var supportsMultiGesture = false
    }

    private static let timeEpsilon: TimeInterval = 1e-9

    public var config: GestureTimingConfig
    private var states: [KeyboardControl: ControlState] = [:]

    public init(config: GestureTimingConfig = GestureTimingConfig()) {
        self.config = config
    }

    public mutating func press(
        control: KeyboardControl,
        at time: TimeInterval,
        supportsMultiGesture: Bool
    ) -> [RecognizedGesture] {
        var emitted = advance(to: time)
        var state = states[control] ?? ControlState()

        if state.isDown {
            return emitted
        }
        let isRotaryPulse = (control == .rotaryClockwise || control == .rotaryCounterclockwise)
        if !isRotaryPulse,
           let lastPress = state.lastAcceptedPressTime,
           time - lastPress < config.debounceInterval {
            return emitted
        }

        let effectiveMultiGesture = isRotaryPulse ? false : supportsMultiGesture
        state.lastAcceptedPressTime = time
        state.isDown = true
        state.longPressFired = false
        state.supportsMultiGesture = effectiveMultiGesture

        if !effectiveMultiGesture {
            state.pendingSingleDeadline = nil
            state.pressStartTime = nil
            states[control] = state
            emitted.append(RecognizedGesture(control: control, gesture: .singlePress, timestamp: time))
            return emitted
        }

        state.pressStartTime = time
        states[control] = state
        return emitted
    }

    public mutating func release(control: KeyboardControl, at time: TimeInterval) -> [RecognizedGesture] {
        var emitted = advance(to: time)
        guard var state = states[control], state.isDown else {
            return emitted
        }

        state.isDown = false
        state.pressStartTime = nil

        if !state.supportsMultiGesture {
            state.longPressFired = false
            states[control] = state
            return emitted
        }

        if state.longPressFired {
            state.longPressFired = false
            state.pendingSingleDeadline = nil
            states[control] = state
            return emitted
        }

        if let deadline = state.pendingSingleDeadline, time <= deadline + Self.timeEpsilon {
            state.pendingSingleDeadline = nil
            states[control] = state
            emitted.append(RecognizedGesture(control: control, gesture: .doublePress, timestamp: time))
            return emitted
        }

        state.pendingSingleDeadline = time + config.doublePressWindow
        states[control] = state
        return emitted
    }

    public mutating func advance(to time: TimeInterval) -> [RecognizedGesture] {
        var emitted: [RecognizedGesture] = []
        let keys = Array(states.keys)
        for control in keys {
            guard var state = states[control] else { continue }
            var changed = false

            if state.isDown,
               state.supportsMultiGesture,
               !state.longPressFired,
               let pressStart = state.pressStartTime,
               time - pressStart + Self.timeEpsilon >= config.longPressThreshold {
                state.longPressFired = true
                state.pendingSingleDeadline = nil
                changed = true
                emitted.append(RecognizedGesture(control: control, gesture: .longPress, timestamp: time))
            }

            if !state.isDown,
               let deadline = state.pendingSingleDeadline,
               time + Self.timeEpsilon >= deadline {
                state.pendingSingleDeadline = nil
                changed = true
                emitted.append(RecognizedGesture(control: control, gesture: .singlePress, timestamp: time))
            }

            if changed {
                states[control] = state
            }
        }
        return emitted
    }

    public func nextDeadline() -> TimeInterval? {
        var earliest: TimeInterval?
        for state in states.values {
            if state.isDown,
               state.supportsMultiGesture,
               !state.longPressFired,
               let pressStart = state.pressStartTime {
                let candidate = pressStart + config.longPressThreshold
                earliest = min(earliest ?? candidate, candidate)
            }
            if !state.isDown, let deadline = state.pendingSingleDeadline {
                earliest = min(earliest ?? deadline, deadline)
            }
        }
        return earliest
    }

    public mutating func reset() {
        states.removeAll()
    }
}
