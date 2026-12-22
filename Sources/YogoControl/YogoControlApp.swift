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
        guard let coordinator else { return }
        Task { @MainActor in
            await coordinator.start()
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
        .defaultSize(width: 1080, height: 720)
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
