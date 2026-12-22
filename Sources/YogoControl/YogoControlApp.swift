import AppKit
import SwiftUI
import YogoCore
import YogoHID

@MainActor
final class YogoAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static weak var shared: YogoAppDelegate?

    var coordinator: AppCoordinator?
    private var menuBarController: MenuBarPopoverController?
    private var consoleWindow: NSWindow?
    private var isTerminating = false
    private var terminationCompleted = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        // Launch as a menu-bar-only accessory (like Berth); only show in Dock while the console window is open.
        NSApp.setActivationPolicy(.accessory)
        applyBundledAppIcon()

        guard let coordinator else { return }
        menuBarController = MenuBarPopoverController(coordinator: coordinator) { [weak self] section in
            self?.openConsoleWindow(section: section)
        }

        Task { @MainActor in
            await coordinator.start()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openConsoleWindow(section: coordinator?.selectedSection ?? .overview)
        return true
    }

    func openConsoleWindow(section: ConsoleSection) {
        guard let coordinator else { return }
        coordinator.selectedSection = section
        prepareToShowConsoleWindow()

        let window = ensureConsoleWindow(coordinator: coordinator)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func prepareToShowConsoleWindow() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        applyBundledAppIcon()
    }

    func consoleWindowDidAppear() {
        prepareToShowConsoleWindow()
    }

    func consoleWindowDidDisappear() {
        scheduleDockVisibilitySync()
    }

    func windowWillClose(_ notification: Notification) {
        if let closed = notification.object as? NSWindow, closed == consoleWindow {
            scheduleDockVisibilitySync()
        }
    }

    private func ensureConsoleWindow(coordinator: AppCoordinator) -> NSWindow {
        if let existing = consoleWindow {
            return existing
        }

        let rootView = MainConsoleView(coordinator: coordinator)
            .frame(minWidth: 960, minHeight: 640)
        let hostingController = NSHostingController(rootView: rootView)

        let window = NSWindow(contentViewController: hostingController)
        window.identifier = NSUserInterfaceItemIdentifier("console")
        window.title = "YOGO 75 PRO"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.toolbarStyle = .unified
        window.setContentSize(NSSize(width: 1120, height: 740))
        window.contentMinSize = NSSize(width: 960, height: 640)
        window.isReleasedWhenClosed = false
        window.center()
        window.delegate = self

        self.consoleWindow = window
        return window
    }

    private func scheduleDockVisibilitySync() {
        DispatchQueue.main.async { [weak self] in
            self?.syncDockVisibility()
        }
    }

    private func syncDockVisibility() {
        let hasVisibleConsole = (consoleWindow?.isVisible == true) && (consoleWindow?.isMiniaturized == false)
        if hasVisibleConsole {
            if NSApp.activationPolicy() != .regular {
                NSApp.setActivationPolicy(.regular)
                applyBundledAppIcon()
            }
        } else {
            if NSApp.activationPolicy() != .accessory {
                NSApp.setActivationPolicy(.accessory)
            }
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

        menuBarController?.tearDown()
        menuBarController = nil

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
        Settings {
            EmptyView()
        }
    }
}
