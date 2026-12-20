import AppKit
import SwiftUI

/// Opens the settings window, or brings the open one to the front. Used by the menu bar,
/// by reopening the app (Finder, Spotlight, Launchpad, `open -a Thock`) and by
/// `thock-cli show-settings`, so settings stay reachable with the menu bar icon hidden.
enum SettingsWindowPresenter {
    /// - Parameter tab: the pane to show; nil keeps the open window's pane (or General)
    static func show(tab: SettingsTab? = nil) {
        if let existingWindow = NSApplication.shared.windows.first(where: { $0.contentView is NSHostingView<SettingsView> }) {
            if let tab {
                NotificationCenter.default.post(name: .settingsTabRequested, object: nil,
                                                userInfo: [SettingsTab.userInfoKey: tab.rawValue])
            }
            bringForward(existingWindow)
            return
        }
        
        let settingsView = SettingsView(initialTab: tab ?? .general)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.title = "Settings"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.contentView = NSHostingView(rootView: settingsView)
        window.isReleasedWhenClosed = false
        bringForward(window)
    }

    /// From macOS 14 activation is cooperative and `ignoringOtherApps` is ignored, so a request
    /// with no user event behind it (the CLI's pipe command) can be refused while another app is
    /// in front. Ordering the window front regardless keeps it visible above that app even then.
    private static func bringForward(_ window: NSWindow) {
        window.makeKeyAndOrderFront(nil)
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        window.orderFrontRegardless()
    }
}

extension Notification.Name {
    /// Asks the open settings window to show a pane; `userInfo[SettingsTab.userInfoKey]`
    /// holds the tab's raw value
    static let settingsTabRequested = Notification.Name("settingsTabRequested")
}
