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
        MenuBarExtra("YOGO 75 PRO", systemImage: menuBarSymbolName) {
            MenuBarView(coordinator: coordinator)
        }
        .menuBarExtraStyle(.menu)

        Window("YOGO 75 PRO 开发验证", id: "verification") {
            VerificationWindowView(coordinator: coordinator)
                .frame(minWidth: 680, minHeight: 540)
        }
        .defaultSize(width: 780, height: 640)
    }

    private var menuBarSymbolName: String {
        if coordinator.engineStatus.hasPendingRecovery || coordinator.engineStatus.phase == .error {
            return "exclamationmark.triangle"
        }
        return "keyboard"
    }
}
