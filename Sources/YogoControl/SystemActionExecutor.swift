import AppKit
import ApplicationServices
import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation
import YogoCore
import YogoHID

public enum SystemActionError: Error, LocalizedError, Sendable {
    case accessibilityPermissionRequired
    case applicationNotFound(String)
    case shortcutCreationFailed
    case confirmationBlockedForCustomSource
    case confirmationBlockedNotFrontmost(expected: [String], actual: String?)
    case systemCommandFailed(String)
    case pathNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .accessibilityPermissionRequired:
            "执行快捷键需要辅助功能权限，请在系统设置 → 隐私与安全性 → 辅助功能中授权 YogoPulse。"
        case .applicationNotFound(let bundleID):
            "未找到应用：\(bundleID)"
        case .shortcutCreationFailed:
            "无法创建系统快捷键事件"
        case .confirmationBlockedForCustomSource:
            "自定义来源任务未绑定 AI 应用窗口，已阻止发送确认按键。"
        case .confirmationBlockedNotFrontmost(let expected, let actual):
            "当前前台应用（\(actual ?? "未知")）不是目标 AI 窗口（\(expected.joined(separator: " / "))），已阻止发送确认按键。"
        case .systemCommandFailed(let detail):
            "执行系统指令失败：\(detail)"
        case .pathNotFound(let path):
            "未找到指定文件夹或文件：\(path)"
        }
    }
}

/// Resolves macOS 26 Apps launcher with automatic fallback to macOS 15 Launchpad.
public enum AppLauncherResolver {
    public static let macOS26BundleID = AppLauncherTargetResolver.macOS26BundleID
    public static let macOS26AppPath = AppLauncherTargetResolver.macOS26AppPath
    public static let macOS15BundleID = AppLauncherTargetResolver.macOS15BundleID
    public static let macOS15AppPath = AppLauncherTargetResolver.macOS15AppPath

    public static func resolveURL(
        lookupByBundleID: (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> URL? {
        AppLauncherTargetResolver.resolveURL(
            lookupByBundleID: lookupByBundleID,
            fileExists: fileExists
        )
    }
}

@MainActor
public enum SystemPermissions {
    public static var isInputMonitoringAuthorized: Bool {
        DeviceInputMonitor.isAuthorized
    }

    public static var isAccessibilityAuthorized: Bool {
        AXIsProcessTrusted()
    }

    public static func openInputMonitoringSettings() -> Bool {
        DeviceInputMonitor.requestAuthorization()
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }

    public static func openAccessibilitySettings() -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }
}

/// Reads default output volume and mute state via CoreAudio without third-party dependencies.
public struct CoreAudioVolumeReader: SystemLevelReading {
    public init() {}

    public func readAudioLevel() -> SystemAudioLevel? {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var deviceSize = UInt32(MemoryLayout<AudioObjectID>.size)
        var defaultDeviceAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let devStatus = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &defaultDeviceAddress,
            0,
            nil,
            &deviceSize,
            &deviceID
        )
        guard devStatus == noErr, deviceID != kAudioObjectUnknown else { return nil }

        var volume: Float32 = 0
        var volumeSize = UInt32(MemoryLayout<Float32>.size)
        var volumeAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let volStatus = AudioObjectGetPropertyData(deviceID, &volumeAddress, 0, nil, &volumeSize, &volume)

        var mute: UInt32 = 0
        var muteSize = UInt32(MemoryLayout<UInt32>.size)
        var muteAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let muteStatus = AudioObjectGetPropertyData(deviceID, &muteAddress, 0, nil, &muteSize, &mute)

        guard volStatus == noErr || muteStatus == noErr else { return nil }
        return SystemAudioLevel(level: Double(volume), isMuted: mute != 0)
    }
}

public final class MacOSSystemActionExecutor: ActionExecuting, AIWindowActivating, AIConfirmationSending, @unchecked Sendable {
    private let sceneSwitchHandler: @Sendable (String) async -> Void
    private let brightnessAdjustHandler: @Sendable (Double) async -> Void
    private let systemCommandHandler: (@Sendable (SystemCommand) async throws -> Void)?

    public init(
        sceneSwitchHandler: @escaping @Sendable (String) async -> Void,
        brightnessAdjustHandler: @escaping @Sendable (Double) async -> Void = { _ in },
        systemCommandHandler: (@Sendable (SystemCommand) async throws -> Void)? = nil
    ) {
        self.sceneSwitchHandler = sceneSwitchHandler
        self.brightnessAdjustHandler = brightnessAdjustHandler
        self.systemCommandHandler = systemCommandHandler
    }

    public func execute(_ action: KeyboardAction) async throws {
        switch action {
        case .openApplication(let bundleIdentifier):
            try await openApplication(bundleIdentifier: bundleIdentifier)
        case .shortcut(let keyCode, let modifiers):
            try performShortcut(keyCode: keyCode, modifiers: modifiers)
        case .switchScene(let identifier):
            await sceneSwitchHandler(identifier)
        case .adjustDotMatrixBrightness(let delta):
            await brightnessAdjustHandler(delta)
        case .systemCommand(let command):
            if let systemCommandHandler {
                try await systemCommandHandler(command)
            } else {
                try await executeSystemCommand(command)
            }
        case .openPath(let path):
            try await openPath(path)
        }
    }

    private func executeSystemCommand(_ command: SystemCommand) async throws {
        switch command {
        case .missionControl:
            try await runProcess(
                executablePath: "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control",
                arguments: []
            )
        case .showDesktop:
            try await runProcess(
                executablePath: "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control",
                arguments: ["1"]
            )
        case .appExpose:
            try await runProcess(
                executablePath: "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control",
                arguments: ["2"]
            )
        case .openAppLauncher:
            try await openAppLauncher()
        case .openScreenshotTool:
            try await openPath("/System/Applications/Utilities/Screenshot.app")
        case .toggleMute:
            try toggleSystemOutputMute()
        case .openSystemSettings:
            try await openSystemSettings()
        case .openDownloadsFolder:
            try await openPath("~/Downloads")
        case .openDesktopFolder:
            try await openPath("~/Desktop")
        case .openDocumentsFolder:
            try await openPath("~/Documents")
        case .sleepDisplay:
            try await runProcess(executablePath: "/usr/bin/pmset", arguments: ["displaysleepnow"])
        case .lockScreen:
            if AXIsProcessTrusted() {
                try performShortcut(keyCode: 12, modifiers: [.control, .command])
            } else {
                try await runProcess(executablePath: "/usr/bin/pmset", arguments: ["displaysleepnow"])
            }
        case .sleepMac:
            try await runProcess(executablePath: "/usr/bin/pmset", arguments: ["sleepnow"])
        }
    }

    private func runProcess(executablePath: String, arguments: [String]) async throws {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            let stderrPipe = Pipe()
            process.standardError = stderrPipe
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                throw SystemActionError.systemCommandFailed(
                    errText.isEmpty ? "\(URL(fileURLWithPath: executablePath).lastPathComponent) 退出码 \(process.terminationStatus)" : errText
                )
            }
        }.value
    }

    private func toggleSystemOutputMute() throws {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var deviceSize = UInt32(MemoryLayout<AudioObjectID>.size)
        var defaultDeviceAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let devStatus = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &defaultDeviceAddress,
            0,
            nil,
            &deviceSize,
            &deviceID
        )
        guard devStatus == noErr, deviceID != kAudioObjectUnknown else {
            throw SystemActionError.systemCommandFailed("未检测到可用音频输出设备")
        }

        var muteAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &muteAddress) else {
            throw SystemActionError.systemCommandFailed("当前音频输出设备不支持软件静音切换")
        }

        var isSettable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(deviceID, &muteAddress, &isSettable) == noErr, isSettable.boolValue else {
            throw SystemActionError.systemCommandFailed("当前音频输出设备静音属性为只读")
        }

        var currentMute: UInt32 = 0
        var muteSize = UInt32(MemoryLayout<UInt32>.size)
        let readStatus = AudioObjectGetPropertyData(deviceID, &muteAddress, 0, nil, &muteSize, &currentMute)
        guard readStatus == noErr else {
            throw SystemActionError.systemCommandFailed("读取静音状态失败 (\(readStatus))")
        }

        var nextMute: UInt32 = currentMute == 0 ? 1 : 0
        let writeStatus = AudioObjectSetPropertyData(deviceID, &muteAddress, 0, nil, muteSize, &nextMute)
        guard writeStatus == noErr else {
            throw SystemActionError.systemCommandFailed("切换静音状态失败 (\(writeStatus))")
        }
    }

    @MainActor
    private func openSystemSettings() async throws {
        guard let url = URL(string: "x-apple.systempreferences:"), NSWorkspace.shared.open(url) else {
            throw SystemActionError.systemCommandFailed("无法打开系统设置")
        }
    }

    @MainActor
    private func openPath(_ rawPath: String) async throws {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SystemActionError.pathNotFound(rawPath)
        }
        let expanded = SystemPathFormatter.expandHome(trimmed)
        guard FileManager.default.fileExists(atPath: expanded) else {
            throw SystemActionError.pathNotFound(trimmed)
        }
        let url = URL(fileURLWithPath: expanded)
        guard NSWorkspace.shared.open(url) else {
            throw SystemActionError.systemCommandFailed("无法打开路径：\(trimmed)")
        }
    }

    @MainActor
    private func openAppLauncher() async throws {
        guard let url = AppLauncherResolver.resolveURL() else {
            throw SystemActionError.applicationNotFound(AppLauncherResolver.macOS26BundleID)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    @MainActor
    public func activateAIApplication(for source: AIEventSource) async throws {
        let candidateBundleIDs = AIAppBundlePolicy.allowedBundleIDs(for: source)
        guard !candidateBundleIDs.isEmpty else { return }

        let runningApps = NSWorkspace.shared.runningApplications
        for bundleID in candidateBundleIDs {
            if let running = runningApps.first(where: { $0.bundleIdentifier == bundleID }) {
                if let bundleURL = running.bundleURL {
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.activates = true
                    _ = try await NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration)
                } else {
                    running.activate()
                }
                return
            }
        }

        for bundleID in candidateBundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
                return
            }
        }

        throw SystemActionError.applicationNotFound(candidateBundleIDs[0])
    }

    @MainActor
    public func frontmostBundleIdentifier() async -> String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    @MainActor
    public func sendConfirmationShortcut(
        for source: AIEventSource,
        keyCode: UInt16,
        modifiers: Set<ActionModifier>
    ) async throws {
        let allowed = AIAppBundlePolicy.allowedBundleIDs(for: source)
        guard !allowed.isEmpty else {
            throw SystemActionError.confirmationBlockedForCustomSource
        }
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard let frontmost, allowed.contains(frontmost) else {
            throw SystemActionError.confirmationBlockedNotFrontmost(expected: allowed, actual: frontmost)
        }
        try performShortcut(keyCode: keyCode, modifiers: modifiers)
    }

    @MainActor
    private func openApplication(bundleIdentifier: String) async throws {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            throw SystemActionError.applicationNotFound(bundleIdentifier)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    private func performShortcut(keyCode: UInt16, modifiers: Set<ActionModifier>) throws {
        guard AXIsProcessTrusted() else {
            throw SystemActionError.accessibilityPermissionRequired
        }
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: false) else {
            throw SystemActionError.shortcutCreationFailed
        }

        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }

        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: BoundTriggerKeySuppressor.syntheticEventTag)
        up.setIntegerValueField(.eventSourceUserData, value: BoundTriggerKeySuppressor.syntheticEventTag)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}
