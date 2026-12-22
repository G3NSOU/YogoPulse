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
        NSWindow.allowsAutomaticWindowTabbing = false
        // Launch as a menu-bar-only accessory (like Berth); only show in Dock while the console window is open.
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = makeMainMenu()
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
        window.title = "YogoPulse — YOGO 75 PRO"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.toolbarStyle = .unified
        window.setContentSize(NSSize(width: 1120, height: 740))
        window.contentMinSize = NSSize(width: 960, height: 640)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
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

    @objc private func openConsoleFromMenu(_ sender: Any?) {
        openConsoleWindow(section: coordinator?.selectedSection ?? .overview)
    }

    private func makeMainMenu() -> NSMenu {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "YogoPulse")
        let openItem = NSMenuItem(title: "打开控制台…", action: #selector(openConsoleFromMenu(_:)), keyEquivalent: ",")
        openItem.target = self
        appMenu.addItem(openItem)
        appMenu.addItem(.separator())
        let hideItem = NSMenuItem(title: "隐藏 YogoPulse", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(hideItem)
        let hideOthersItem = NSMenuItem(title: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthersItem)
        appMenu.addItem(NSMenuItem(title: "全部显示", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: ""))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "退出 YogoPulse", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit Menu (enables standard copy/paste/undo inside console TextFields)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(NSMenuItem(title: "撤销", action: Selector(("undo:")), keyEquivalent: "z"))
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(NSMenuItem(title: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenu.addItem(NSMenuItem(title: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        return mainMenu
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
@MainActor
enum YogoPulseMain {
    private static var retainedDelegate: YogoAppDelegate?

    static func main() {
        let app = NSApplication.shared
        let coordinator = AppCoordinator()
        let delegate = YogoAppDelegate()
        delegate.coordinator = coordinator
        retainedDelegate = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
