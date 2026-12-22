import Foundation
import Testing
import YogoCore

@Suite("AIMultiTaskMatrixRenderer Tests")
struct AIMultiTaskMatrixRendererTests {
    private let baseTime = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeEvent(
        id: String,
        source: AIEventSource,
        identifier: String,
        state: AITaskState,
        offset: TimeInterval = 0
    ) -> AIEvent {
        AIEvent(
            id: id,
            task: AITaskID(source: source, identifier: identifier),
            state: state,
            occurredAt: baseTime.addingTimeInterval(offset)
        )
    }

    @Test func emptyTasksReturnsNilAndNoAnimationRequired() throws {
        #expect(AIMultiTaskMatrixRenderer.displayedTasks(from: [], focusedTaskID: nil).isEmpty)
        #expect(!AIMultiTaskMatrixRenderer.requiresAnimation(tasks: [], focusedTaskID: nil, acknowledgedEventIDs: [:]))
        #expect(AIMultiTaskMatrixRenderer.frame(tasks: []) == nil)
        #expect(try AIMultiTaskMatrixRenderer.animation(tasks: []) == nil)
    }

    @Test func rowLayoutEncodesFocusSourceAndWorkingRunnerAcrossPhases() throws {
        let codex = makeEvent(id: "e1", source: .codex, identifier: "c1", state: .working)
        let agy = makeEvent(id: "e2", source: .antigravity, identifier: "a1", state: .completed)
        let custom = makeEvent(id: "e3", source: .custom, identifier: "u1", state: .cancelled)
        let tasks = [codex, agy, custom]

        let frame0 = try #require(AIMultiTaskMatrixRenderer.frame(
            tasks: tasks,
            focusedTaskID: agy.task,
            acknowledgedEventIDs: [:],
            phase: 0.0
        ))
        let pixels0 = try #require(frame0.pixels)
        #expect(frame0.keys == nil)
        #expect(pixels0.count == 36)

        let white = RGBColor(red: 255, green: 255, blue: 255)
        let black = RGBColor(red: 0, green: 0, blue: 0)
        let codexColor = AIMultiTaskMatrixRenderer.sourceColor(for: .codex)
        let agyColor = AIMultiTaskMatrixRenderer.sourceColor(for: .antigravity)
        let customColor = AIMultiTaskMatrixRenderer.sourceColor(for: .custom)

        // Row 0 (codex, unfocused, working at step 0 -> col 1 active)
        #expect(pixels0[0] == codexColor)
        #expect(pixels0[1] == codexColor)
        #expect(pixels0[2] != codexColor)
        #expect(pixels0[3] != codexColor)
        #expect(pixels0[4] != codexColor)
        #expect(pixels0[5] == black)

        // Row 1 (antigravity, focused, completed) -> source badge at col 0, solid green cols 1..4, white focus at col 5
        #expect(pixels0[6] == agyColor)
        for col in 1...4 {
            #expect(pixels0[6 + col] == RGBColor(red: 0, green: 210, blue: 95))
        }
        #expect(pixels0[11] == white)

        // Row 2 (custom, unfocused, cancelled -> calm steady red)
        #expect(pixels0[12] == customColor)
        for col in 1...4 {
            #expect(pixels0[12 + col] == RGBColor(red: 235, green: 32, blue: 32))
        }
        #expect(pixels0[17] == black)

        // Rows 3...5 off
        for idx in 18..<36 {
            #expect(pixels0[idx] == black)
        }

        // Advance runner dot across cols 2, 3, 4 and wrap cleanly at 1.6s
        let frameStep1 = try #require(AIMultiTaskMatrixRenderer.frame(tasks: tasks, focusedTaskID: agy.task, phase: 0.2))
        let frameStep2 = try #require(AIMultiTaskMatrixRenderer.frame(tasks: tasks, focusedTaskID: agy.task, phase: 0.4))
        let frameStep3 = try #require(AIMultiTaskMatrixRenderer.frame(tasks: tasks, focusedTaskID: agy.task, phase: 0.6))
        let frameCycleEnd = try #require(AIMultiTaskMatrixRenderer.frame(tasks: tasks, focusedTaskID: agy.task, phase: 1.6))

        #expect(frameStep1.pixels?[2] == codexColor)
        #expect(frameStep2.pixels?[3] == codexColor)
        #expect(frameStep3.pixels?[4] == codexColor)
        #expect(frameCycleEnd == frame0)
    }

    @Test func unacknowledgedAlertsPulseAndCalmUponAcknowledgementOrReAlertOnNewID() throws {
        let waitTask = makeEvent(id: "wait-1", source: .antigravity, identifier: "t1", state: .awaitingUser)
        let failTask = makeEvent(id: "fail-1", source: .codex, identifier: "t2", state: .failed)
        let tasks = [waitTask, failTask]

        let high = try #require(AIMultiTaskMatrixRenderer.frame(
            tasks: tasks,
            focusedTaskID: nil,
            acknowledgedEventIDs: [:],
            phase: 0.0
        ).flatMap(\.pixels))
        let low = try #require(AIMultiTaskMatrixRenderer.frame(
            tasks: tasks,
            focusedTaskID: nil,
            acknowledgedEventIDs: [:],
            phase: 0.8
        ).flatMap(\.pixels))

        // Unacknowledged pulsing changes brightness between phase 0.0 and 0.8 and lights col 5.
        #expect(high[1].red > low[1].red)
        #expect(high[5] != RGBColor(red: 0, green: 0, blue: 0))
        #expect(high[7].red > low[7].red)
        #expect(high[11] != RGBColor(red: 0, green: 0, blue: 0))

        // Acknowledging both silences pulse & turns off col 5 attention dot.
        let ackMap: [AITaskID: String] = [
            waitTask.task: waitTask.id,
            failTask.task: failTask.id
        ]
        #expect(!AIMultiTaskMatrixRenderer.requiresAnimation(
            tasks: tasks,
            focusedTaskID: nil,
            acknowledgedEventIDs: ackMap
        ))
        let calm0 = try #require(AIMultiTaskMatrixRenderer.frame(
            tasks: tasks,
            focusedTaskID: nil,
            acknowledgedEventIDs: ackMap,
            phase: 0.0
        ))
        let calm8 = try #require(AIMultiTaskMatrixRenderer.frame(
            tasks: tasks,
            focusedTaskID: nil,
            acknowledgedEventIDs: ackMap,
            phase: 0.8
        ))
        #expect(calm0 == calm8)
        #expect(calm0.pixels?[5] == RGBColor(red: 0, green: 0, blue: 0))
        #expect(calm0.pixels?[11] == RGBColor(red: 0, green: 0, blue: 0))

        // New event ID on same task re-arms alert pulse.
        let newWait = makeEvent(id: "wait-2", source: .antigravity, identifier: "t1", state: .awaitingUser, offset: 1)
        #expect(AIMultiTaskMatrixRenderer.requiresAnimation(
            tasks: [newWait, failTask],
            focusedTaskID: nil,
            acknowledgedEventIDs: ackMap
        ))
    }

    @Test func viewportShiftsToKeepFocusedTaskVisibleAboveSixTasks() throws {
        let tasks = (0..<8).map { idx in
            makeEvent(id: "e-\(idx)", source: idx.isMultiple(of: 2) ? .codex : .antigravity, identifier: "t-\(idx)", state: .completed)
        }

        // Focused inside initial 6 rows -> window stays 0...5
        let topWindow = AIMultiTaskMatrixRenderer.displayedTasks(from: tasks, focusedTaskID: tasks[3].task)
        #expect(topWindow.map(\.task.identifier) == ["t-0", "t-1", "t-2", "t-3", "t-4", "t-5"])

        // Focused at index 6 -> window shifts to 1...6, row 5 highlighted white
        let shiftedWindow6 = AIMultiTaskMatrixRenderer.displayedTasks(from: tasks, focusedTaskID: tasks[6].task)
        #expect(shiftedWindow6.map(\.task.identifier) == ["t-1", "t-2", "t-3", "t-4", "t-5", "t-6"])
        let frame6 = try #require(AIMultiTaskMatrixRenderer.frame(tasks: tasks, focusedTaskID: tasks[6].task))
        let pixels6 = try #require(frame6.pixels)
        let white = RGBColor(red: 255, green: 255, blue: 255)
        #expect(pixels6[5 * 6] == AIMultiTaskMatrixRenderer.sourceColor(for: tasks[6].task.source))
        #expect(pixels6[5 * 6 + 5] == white)

        // Focused at index 7 -> window shifts to 2...7, row 5 highlighted white
        let shiftedWindow7 = AIMultiTaskMatrixRenderer.displayedTasks(from: tasks, focusedTaskID: tasks[7].task)
        #expect(shiftedWindow7.map(\.task.identifier) == ["t-2", "t-3", "t-4", "t-5", "t-6", "t-7"])
    }

    @Test func animationBuildersProduceClosedLoopAndValidRoundTripAnimations() throws {
        let working = makeEvent(id: "w1", source: .codex, identifier: "c1", state: .working)
        let anim = try #require(try AIMultiTaskMatrixRenderer.animation(tasks: [working], focusedTaskID: working.task))
        #expect(anim.loops == true)
        #expect(anim.keyframes.first?.time == 0)
        #expect(anim.keyframes.last?.time == anim.duration)
        #expect(anim.keyframes.first?.frame == anim.keyframes.last?.frame)
        #expect(anim.keyframes.allSatisfy { $0.frame.pixels?.count == 36 && $0.frame.keys == nil })

        let decoded = try JSONDecoder().decode(LightingAnimation.self, from: JSONEncoder().encode(anim))
        #expect(decoded == anim)

        let calm = makeEvent(id: "c1", source: .antigravity, identifier: "a1", state: .completed)
        let calmAnim = try #require(try AIMultiTaskMatrixRenderer.animation(tasks: [calm], focusedTaskID: calm.task))
        #expect(calmAnim.loops == false)
        #expect(calmAnim.keyframes.count == 1)

        // Urgent backlight alert animations
        #expect(try AIMultiTaskMatrixRenderer.urgentAlertAnimation(for: .working) == nil)
        #expect(try AIMultiTaskMatrixRenderer.urgentAlertAnimation(for: .completed) == nil)
        #expect(try AIMultiTaskMatrixRenderer.urgentAlertAnimation(for: .cancelled) == nil)

        for state in [AITaskState.awaitingUser, .failed] {
            let alert = try #require(try AIMultiTaskMatrixRenderer.urgentAlertAnimation(for: state))
            #expect(alert.loops == true)
            #expect(alert.keyframes.first?.time == 0)
            #expect(alert.keyframes.last?.time == alert.duration)
            #expect(alert.keyframes.first?.frame == alert.keyframes.last?.frame)
            #expect(alert.keyframes.allSatisfy { $0.frame.pixels == nil && $0.frame.keys?.count == 84 })
            let roundTripped = try JSONDecoder().decode(LightingAnimation.self, from: JSONEncoder().encode(alert))
            #expect(roundTripped == alert)
        }

        let awaitingAlert = try #require(try AIMultiTaskMatrixRenderer.urgentAlertAnimation(for: .awaitingUser))
        let peakKey = try #require(awaitingAlert.keyframes.first?.frame.keys?.first)
        #expect(peakKey.red > 200)
        #expect(peakKey.green > 30 && peakKey.green < 60)
        #expect(peakKey.blue == 0)
        #expect(Double(peakKey.green) / Double(peakKey.red) < 0.35)
    }

    @Test func sourceColorsDistinctlySeparateCodexPurpleAntigravityBlueAndCustomTeal() throws {
        let codexColor = AIMultiTaskMatrixRenderer.sourceColor(for: .codex)
        let agyColor = AIMultiTaskMatrixRenderer.sourceColor(for: .antigravity)
        let customColor = AIMultiTaskMatrixRenderer.sourceColor(for: .custom)

        #expect(codexColor == RGBColor(red: 190, green: 30, blue: 255))
        #expect(agyColor == RGBColor(red: 0, green: 110, blue: 255))
        #expect(customColor == RGBColor(red: 0, green: 215, blue: 175))
        #expect(codexColor != agyColor)
        #expect(customColor != codexColor)
        #expect(customColor != agyColor)

        let codexAnim = try #require(try AILightingPresetLibrary.animation(for: .working, source: .codex))
        let agyAnim = try #require(try AILightingPresetLibrary.animation(for: .working, source: .antigravity))
        let codexPixels = try #require(codexAnim.keyframes.first?.frame.pixels)
        let agyPixels = try #require(agyAnim.keyframes.first?.frame.pixels)
        #expect(codexPixels != agyPixels)
        #expect(codexPixels.contains(codexColor))
        #expect(agyPixels.contains(agyColor))
    }

    @Test func yogoKeyLayoutCoversAll84KeysAndCompletionRippleSweepsRightToLeft() throws {
        let positions = YogoKeyLayout.positions
        #expect(positions.count == 84)
        #expect(positions.map(\.index) == Array(0..<84))
        #expect(positions.allSatisfy { $0.x >= 0.0 && $0.x <= 1.0 && $0.y >= 0.0 && $0.y <= 1.0 })

        // Verify firmware 1.26 physical edge alignment (LEDs 30, 45, 59, 73 sit on far right, not far left).
        for rightEdge in [15, 30, 45, 59, 73, 83] {
            #expect(positions[rightEdge].x == 1.0)
        }
        #expect(positions[0].x == 0.0)
        #expect(positions[16].x == 0.0)
        #expect(positions[77].x > 0.35 && positions[77].x < 0.50)

        let black = RGBColor(red: 0, green: 0, blue: 0)
        let ripple = try AIMultiTaskMatrixRenderer.completionBacklightAnimation(style: .rightToLeftRipple)
        #expect(!ripple.loops)
        #expect(ripple.keyframes.allSatisfy { $0.frame.pixels == nil && $0.frame.keys?.count == 84 })
        #expect(try ripple.frame(at: 0).keys == Array(repeating: black, count: 84))
        #expect(try ripple.frame(at: ripple.duration).keys == Array(repeating: black, count: 84))

        // Every row's rightmost key peaks strictly before its leftmost key, and zero right-edge keys re-ignite in the final 25%.
        let rowPairs: [(left: Int, right: Int)] = [
            (0, 15), (16, 30), (31, 45), (46, 59), (60, 73), (74, 83)
        ]
        for pair in rowPairs {
            var peakTimeRight: TimeInterval = 0
            var peakGreenRight: UInt8 = 0
            var peakTimeLeft: TimeInterval = 0
            var peakGreenLeft: UInt8 = 0
            for kf in ripple.keyframes {
                let keys = try #require(kf.frame.keys)
                if keys[pair.right].green > peakGreenRight {
                    peakGreenRight = keys[pair.right].green
                    peakTimeRight = kf.time
                }
                if keys[pair.left].green > peakGreenLeft {
                    peakGreenLeft = keys[pair.left].green
                    peakTimeLeft = kf.time
                }
                if kf.time >= ripple.duration * 0.75 {
                    #expect(keys[pair.right].green == 0)
                }
            }
            #expect(peakGreenRight > 150)
            #expect(peakGreenLeft > 150)
            #expect(peakTimeRight < peakTimeLeft)
        }

        // Penultimate keyframe fades naturally below 20 green before reaching exact black at duration.
        let penultimateKeys = try #require(ripple.keyframes[ripple.keyframes.count - 2].frame.keys)
        for pair in rowPairs {
            #expect(penultimateKeys[pair.left].green < 20)
        }

        let doublePulse = try AIMultiTaskMatrixRenderer.completionBacklightAnimation(style: .doublePulse)
        #expect(!doublePulse.loops)
        #expect(doublePulse.keyframes.allSatisfy { $0.frame.pixels == nil && $0.frame.keys?.count == 84 })
        let startKeys = try #require(try doublePulse.frame(at: 0.0).keys)
        let peak1Keys = try #require(try doublePulse.frame(at: doublePulse.duration * 0.25).keys)
        let troughKeys = try #require(try doublePulse.frame(at: doublePulse.duration * 0.50).keys)
        let peak2Keys = try #require(try doublePulse.frame(at: doublePulse.duration * 0.75).keys)
        let endKeys = try #require(try doublePulse.frame(at: doublePulse.duration).keys)
        #expect(startKeys == Array(repeating: black, count: 84))
        #expect(troughKeys == Array(repeating: black, count: 84))
        #expect(endKeys == Array(repeating: black, count: 84))
        #expect(peak1Keys[0].green > 150)
        #expect(peak1Keys[0] == peak2Keys[0])
    }

    @Test func customLayoutsMotionsColorsAndCompletionVariantsRenderDeterministically() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let agyTask = AITaskID(source: .antigravity, identifier: "conv-custom")
        let workingEvent = AIEvent(id: "e-work", task: agyTask, state: .working, occurredAt: now)
        let awaitingEvent = AIEvent(id: "e-wait", task: agyTask, state: .awaitingUser, occurredAt: now)
        let black = RGBColor(red: 0, green: 0, blue: 0)

        // 1. Custom source color + steady working mode requires no animation.
        var steadyStyle = AILightingStyleConfig.default
        steadyStyle.antigravityColor = RGBColor(red: 10, green: 200, blue: 250)
        steadyStyle.workingAnimation = .steady
        #expect(!AIMultiTaskMatrixRenderer.requiresAnimation(
            tasks: [workingEvent],
            focusedTaskID: agyTask,
            acknowledgedEventIDs: [:],
            style: steadyStyle
        ))
        let steadyFrame = try #require(AIMultiTaskMatrixRenderer.frame(
            tasks: [workingEvent],
            focusedTaskID: agyTask,
            phase: 0,
            style: steadyStyle
        ))
        #expect(steadyFrame.pixels?[0] == steadyStyle.antigravityColor)

        // 2. All 4 matrix layouts produce distinct non-empty 36-pixel frames and cornerBadge keeps >= 27 LEDs off.
        var renderedByLayout: [AIMatrixLayoutStyle: [RGBColor]] = [:]
        for layout in AIMatrixLayoutStyle.allCases {
            var style = AILightingStyleConfig.default
            style.matrixLayout = layout
            style.workingAnimation = .cometTrail
            let frame = try #require(AIMultiTaskMatrixRenderer.frame(
                tasks: [workingEvent],
                focusedTaskID: agyTask,
                phase: 0.2,
                style: style
            ))
            let pixels = try #require(frame.pixels)
            #expect(pixels.count == 36)
            #expect(pixels.contains { $0 != black })
            renderedByLayout[layout] = pixels
        }
        #expect(renderedByLayout[.multiTaskRows] != renderedByLayout[.centeredIcon])
        #expect(renderedByLayout[.centeredIcon] != renderedByLayout[.cornerBadge])
        #expect(renderedByLayout[.cornerBadge] != renderedByLayout[.progressBar])
        let cornerOffCount = try #require(renderedByLayout[.cornerBadge]).filter { $0 == black }.count
        #expect(cornerOffCount >= 27)

        // 3. Alert animation variants (.urgentFlash and .steady).
        var flashStyle = AILightingStyleConfig.default
        flashStyle.alertAnimation = .urgentFlash
        flashStyle.awaitingBacklightColor = RGBColor(red: 255, green: 120, blue: 20)
        let flashAnim = try #require(try AIMultiTaskMatrixRenderer.urgentAlertAnimation(for: .awaitingUser, style: flashStyle))
        #expect(flashAnim.loops)
        #expect(flashAnim.duration < 1.0)

        var steadyAlertStyle = AILightingStyleConfig.default
        steadyAlertStyle.alertAnimation = .steady
        #expect(!AIMultiTaskMatrixRenderer.requiresAnimation(
            tasks: [awaitingEvent],
            focusedTaskID: agyTask,
            acknowledgedEventIDs: [:],
            style: steadyAlertStyle
        ))
        let steadyAlertAnim = try #require(try AIMultiTaskMatrixRenderer.urgentAlertAnimation(for: .awaitingUser, style: steadyAlertStyle))
        #expect(!steadyAlertAnim.loops)
        #expect(steadyAlertAnim.keyframes.count == 1)

        // 4. Completion config variants (.none returns nil; .leftToRightRipple peaks left strictly before right).
        var noneStyle = AILightingStyleConfig.default
        noneStyle.completionEffect = .none
        #expect(try AIMultiTaskMatrixRenderer.completionBacklightAnimation(config: noneStyle) == nil)

        var ltrStyle = AILightingStyleConfig.default
        ltrStyle.completionEffect = .leftToRightRipple
        ltrStyle.completedBacklightColor = RGBColor(red: 40, green: 220, blue: 255)
        let ltr = try #require(try AIMultiTaskMatrixRenderer.completionBacklightAnimation(config: ltrStyle))
        var peakLeftTime: TimeInterval = 0
        var peakLeftBlue: UInt8 = 0
        var peakRightTime: TimeInterval = 0
        var peakRightBlue: UInt8 = 0
        for kf in ltr.keyframes {
            let keys = try #require(kf.frame.keys)
            if keys[0].blue > peakLeftBlue {
                peakLeftBlue = keys[0].blue
                peakLeftTime = kf.time
            }
            if keys[15].blue > peakRightBlue {
                peakRightBlue = keys[15].blue
                peakRightTime = kf.time
            }
        }
        #expect(peakLeftBlue > 150)
        #expect(peakRightBlue > 150)
        #expect(peakLeftTime < peakRightTime)
    }
}
