import Foundation
import Testing
@testable import YogoCore

@Suite("WirelessAdaptiveFPSController")
struct WirelessAdaptiveFPSControllerTests {
    @Test("Light load smoothly ramps pixels FPS to 20 and backlight to 6")
    func lightLoadRampsToMax() {
        var controller = WirelessAdaptiveFPSController()
        var now: TimeInterval = 10.0

        #expect(controller.currentMaxFPS(
            includesBacklight: false,
            tier: .adaptive,
            now: now,
            lastTypingActivityUptime: nil
        ) == 14.0)

        for _ in 0..<24 {
            now += 0.05
            controller.recordFrame(
                sendDuration: 0.008,
                packetCount: 2,
                schedulerLag: 0.002,
                now: now,
                isTypingActive: false
            )
        }

        let snapPixels = controller.snapshot(
            includesBacklight: false,
            tier: .adaptive,
            now: now,
            lastTypingActivityUptime: nil
        )
        let snapBacklight = controller.snapshot(
            includesBacklight: true,
            tier: .adaptive,
            now: now,
            lastTypingActivityUptime: nil
        )
        #expect(snapPixels.effectiveFPS == 20.0)
        #expect(snapPixels.loadState == .light)
        #expect(snapBacklight.effectiveFPS == 6.0)
        #expect(controller.recommendedInterFragmentDelay(isTypingActive: false, now: now) == 0)
    }

    @Test("Heavy lag and high RTT multiplicatively drop FPS to 6 with inter-fragment yield")
    func heavyLoadDropsToFloor() {
        var controller = WirelessAdaptiveFPSController()
        var now: TimeInterval = 20.0

        for _ in 0..<6 {
            now += 0.1
            controller.recordFrame(
                sendDuration: 0.048,
                packetCount: 3,
                schedulerLag: 0.055,
                now: now,
                isTypingActive: false
            )
        }

        let snap = controller.snapshot(
            includesBacklight: false,
            tier: .adaptive,
            now: now,
            lastTypingActivityUptime: nil
        )
        #expect(snap.effectiveFPS == 6.0)
        #expect(snap.loadState == .heavy)
        #expect(controller.recommendedInterFragmentDelay(isTypingActive: false, now: now) == WirelessAdaptiveFPSController.interFragmentYieldDelay)
    }

    @Test("Active typing yields immediately to 6/3 FPS and resumes cleanly after pause")
    func typingYieldProtectsAirtime() {
        var controller = WirelessAdaptiveFPSController()
        var now: TimeInterval = 30.0
        for _ in 0..<20 {
            now += 0.05
            controller.recordFrame(
                sendDuration: 0.006,
                packetCount: 2,
                schedulerLag: 0.002,
                now: now,
                isTypingActive: false
            )
        }
        #expect(controller.currentMaxFPS(includesBacklight: false, tier: .adaptive, now: now, lastTypingActivityUptime: nil) == 20.0)

        let typingAt = now + 0.05
        let duringTyping = typingAt + 0.10
        let snapDuring = controller.snapshot(
            includesBacklight: false,
            tier: .adaptive,
            now: duringTyping,
            lastTypingActivityUptime: typingAt
        )
        #expect(snapDuring.loadState == .typingYield)
        #expect(snapDuring.effectiveFPS == 6.0)
        #expect(controller.currentMaxFPS(
            includesBacklight: true,
            tier: .adaptive,
            now: duringTyping,
            lastTypingActivityUptime: typingAt
        ) == 3.0)
        #expect(controller.recommendedInterFragmentDelay(isTypingActive: true, now: duringTyping) == WirelessAdaptiveFPSController.interFragmentYieldDelay)

        let afterPause = typingAt + WirelessAdaptiveFPSController.typingYieldWindow + 0.05
        let snapAfter = controller.snapshot(
            includesBacklight: false,
            tier: .adaptive,
            now: afterPause,
            lastTypingActivityUptime: typingAt
        )
        #expect(snapAfter.loadState == .light)
        #expect(snapAfter.effectiveFPS == 20.0)
    }

    @Test("Transient timeout immediately drops to 6 FPS and enforces 2s cooldown")
    func transientTimeoutDropsAndCoolsDown() {
        var controller = WirelessAdaptiveFPSController()
        let now: TimeInterval = 100.0
        controller.recordTransientTimeout(now: now)

        #expect(controller.transientDropCount == 1)
        #expect(controller.currentPixelsFPS == 6.0)
        #expect(controller.lastLoadState == .heavy)
        #expect(controller.cooldownUntil == now + WirelessAdaptiveFPSController.timeoutCooldown)

        // Healthy frames during cooldown must not raise FPS yet.
        var t = now + 0.1
        for _ in 0..<8 {
            t += 0.1
            controller.recordFrame(
                sendDuration: 0.005,
                packetCount: 1,
                schedulerLag: 0.001,
                now: t,
                isTypingActive: false
            )
        }
        #expect(controller.currentPixelsFPS == 6.0)

        // After cooldown expires, healthy frames start ramping back up.
        t = now + WirelessAdaptiveFPSController.timeoutCooldown + 0.2
        for _ in 0..<4 {
            t += 0.05
            controller.recordFrame(
                sendDuration: 0.005,
                packetCount: 1,
                schedulerLag: 0.001,
                now: t,
                isTypingActive: false
            )
        }
        #expect(controller.currentPixelsFPS > 6.0)
    }

    @Test("Static tiers respect fixed ceilings when idle and still protect typing")
    func staticTiersRespectCaps() {
        let controller = WirelessAdaptiveFPSController()
        let now: TimeInterval = 50.0
        #expect(controller.currentMaxFPS(includesBacklight: false, tier: .conservative, now: now, lastTypingActivityUptime: nil) == 6.0)
        #expect(controller.currentMaxFPS(includesBacklight: true, tier: .conservative, now: now, lastTypingActivityUptime: nil) == 3.0)
        #expect(controller.currentMaxFPS(includesBacklight: false, tier: .balanced, now: now, lastTypingActivityUptime: nil) == 12.0)
        #expect(controller.currentMaxFPS(includesBacklight: true, tier: .balanced, now: now, lastTypingActivityUptime: nil) == 6.0)
        #expect(controller.currentMaxFPS(includesBacklight: false, tier: .smooth, now: now, lastTypingActivityUptime: nil) == 20.0)
        #expect(controller.currentMaxFPS(includesBacklight: true, tier: .smooth, now: now, lastTypingActivityUptime: nil) == 10.0)

        // During typing, even .smooth caps down to protect keystrokes.
        #expect(controller.currentMaxFPS(includesBacklight: false, tier: .smooth, now: now, lastTypingActivityUptime: now - 0.05) == 8.0)
        #expect(controller.currentMaxFPS(includesBacklight: true, tier: .smooth, now: now, lastTypingActivityUptime: now - 0.05) == 3.0)
    }
}
