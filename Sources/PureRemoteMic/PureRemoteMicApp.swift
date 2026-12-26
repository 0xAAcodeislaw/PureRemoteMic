import AppKit
import PureRemoteMicCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var statusItem: NSStatusItem?
    private var mainWindow: NSWindow?
    private var refreshTimer: Timer?

    private struct StatusSnapshot: Equatable {
        let symbolName: String
        let isStreaming: Bool
        let batteryTitle: String
        let statusSummary: String
        let micSummary: String
    }

    private var lastStatusSnapshot: StatusSnapshot?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupMainMenu()
        setupStatusItem()
        model.start()

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateStatusItem()
            }
        }
        // 首次启动时显示主窗口，方便确认连接状态和按键映射
        openMainWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openMainWindow()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        refreshTimer?.invalidate()
        model.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // 应用菜单
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 PureRemoteMic", action: #selector(openRepository), keyEquivalent: "")
            .target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 PureRemoteMic", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 PureRemoteMic", action: #selector(quitApp), keyEquivalent: "q")
            .target = self
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 窗口菜单
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "打开设置窗口", action: #selector(openMainWindow), keyEquivalent: ",")
            .target = self
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.imagePosition = .imageLeading
        updateStatusItem(for: item)

        let menu = NSMenu()
        let statusLine = NSMenuItem(title: "状态：正在初始化…", action: nil, keyEquivalent: "")
        statusLine.tag = 100
        menu.addItem(statusLine)

        let micLine = NSMenuItem(title: "虚拟麦：未选择", action: nil, keyEquivalent: "")
        micLine.tag = 101
        menu.addItem(micLine)

        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "打开设置窗口…", action: #selector(openMainWindow), keyEquivalent: ",")
        openItem.target = self
        menu.addItem(openItem)

        let reconnectItem = NSMenuItem(title: "重新连接蓝牙", action: #selector(reconnectBluetooth), keyEquivalent: "r")
        reconnectItem.target = self
        menu.addItem(reconnectItem)

        let repoItem = NSMenuItem(
            title: "开源仓库（v\(AppModel.appVersion) · \(AppModel.authorName)）",
            action: #selector(openRepository),
            keyEquivalent: ""
        )
        repoItem.target = self
        menu.addItem(repoItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 PureRemoteMic", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
    }

    private func updateStatusItem(for target: NSStatusItem? = nil) {
        guard let item = target ?? statusItem else { return }
        let snapshot = StatusSnapshot(
            symbolName: model.menuBarSymbolName,
            isStreaming: model.isVoiceStreaming,
            batteryTitle: model.menuBarBatteryTitle,
            statusSummary: model.statusMenuSummary,
            micSummary: model.virtualMicSummary
        )
        guard target != nil || snapshot != lastStatusSnapshot else { return }
        lastStatusSnapshot = snapshot

        if let button = item.button {
            let symbol = NSImage(systemSymbolName: snapshot.symbolName, accessibilityDescription: "PureRemoteMic")
            symbol?.isTemplate = !snapshot.isStreaming
            button.image = symbol
            button.contentTintColor = snapshot.isStreaming ? .systemBlue : nil
            button.title = snapshot.batteryTitle
        }
        if let menu = item.menu {
            if let statusLine = menu.item(withTag: 100) {
                statusLine.title = snapshot.statusSummary
            }
            if let micLine = menu.item(withTag: 101) {
                micLine.title = snapshot.micSummary
            }
        }
    }

    @objc private func openMainWindow() {
        if let window = mainWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let hosting = NSHostingView(rootView: MainWindowView(model: model))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "PureRemoteMic"
        window.center()
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        mainWindow = window
    }

    @objc private func reconnectBluetooth() {
        model.reconnectBluetooth()
    }

    @objc private func openRepository() {
        NSWorkspace.shared.open(AppModel.repositoryURL)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

@main
@MainActor
enum PureRemoteMicEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
