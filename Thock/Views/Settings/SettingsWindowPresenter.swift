import AppKit
import SwiftUI

/// Opens the settings window, or brings the open one to the front. Used by the menu bar,
/// by reopening the app (Finder, Spotlight, Launchpad, `open -a Thock`) and by
/// `thock-cli show-settings`, so settings stay reachable with the menu bar icon hidden.
enum SettingsWindowPresenter {
    static func show() {
        if let existingWindow = NSApplication.shared.windows.first(where: { $0.contentView is NSHostingView<SettingsView> }) {
            existingWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        
        let settingsView = SettingsView()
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
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
