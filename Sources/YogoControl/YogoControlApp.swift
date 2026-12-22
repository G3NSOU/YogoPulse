import AppKit
import SwiftUI
import YogoCore
import YogoHID

@MainActor
final class YogoAppDelegate: NSObject, NSApplicationDelegate {
    var coordinator: AppCoordinator?
    private var isTerminating = false
    private var terminationCompleted = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyBundledAppIcon()
        guard let coordinator else { return }
        Task { @MainActor in
            await coordinator.start()
        }
    }

    /// Ensures the Dock, App Switcher and About panel always display the bundled G1 icon
    /// even when LaunchServices icon cache has not yet refreshed after an in-place install.
    private func applyBundledAppIcon() {
        if let icnsURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: icnsURL) {
            NSApp.applicationIconImage = icon
        } else if let icon = Bundle.main.image(forResource: "AppIcon") {
            NSApp.applicationIconImage = icon
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if terminationCompleted {
            return .terminateNow
        }
        guard !isTerminating else {
            return .terminateLater
        }
        isTerminating = true

        let coordinator = self.coordinator
        Task { @MainActor [weak self] in
            await coordinator?.prepareForTermination()
            self?.terminationCompleted = true
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main
struct YogoControlApp: App {
    @NSApplicationDelegateAdaptor(YogoAppDelegate.self) private var appDelegate
    private let coordinator: AppCoordinator

    init() {
        let coordinator = AppCoordinator()
        self.coordinator = coordinator
        appDelegate.coordinator = coordinator
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarControlCenterView(coordinator: coordinator)
        } label: {
            MenuBarExtraLabelView(state: menuBarIconState)
        }
        .menuBarExtraStyle(.window)

        Window("YOGO 75 PRO", id: "console") {
            MainConsoleView(coordinator: coordinator)
                .frame(minWidth: 960, minHeight: 640)
        }
        .defaultSize(width: 1120, height: 740)
        .windowToolbarStyle(.unified)
    }

    private var menuBarIconState: MenuBarIconState {
        if coordinator.engineStatus.phase == .error || coordinator.engineStatus.phase == .recoveryPending {
            return .error
        }
        if coordinator.aiSnapshot.hasUnacknowledgedAlert {
            return .awaitingUser
        }
        if coordinator.engineStatus.phase == .active || !coordinator.aiSnapshot.visibleTasks.isEmpty {
            return .active
        }
        return .idle
    }
}

private struct MenuBarExtraLabelView: View {
    let state: MenuBarIconState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(nsImage: MenuBarTemplateIconRenderer.image(for: state, isDarkMode: colorScheme == .dark))
            .accessibilityLabel("YOGO 75 PRO")
    }
}
