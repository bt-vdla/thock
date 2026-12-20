import Cocoa
import SwiftUI

class MenuBarController {
    private var menu: NSMenu
    private var statusBarItem: NSStatusItem
    private weak var delegate: MenuBarControllerDelegate?
    private var hasUpdate: Bool = false
    private var needsAuthorization: Bool = false
    
    private enum MenuItemTitle {
        static var app: String { AppInfoHelper.appName }
        static var volume: String { L10n.volume }
        static var pitch: String { L10n.pitch }
        static var pitchTooltip: String { L10n.pitchTooltip }
        static var quit: String { L10n.quit }
        static var version: String { L10n.version }
        static var quickSettings: String { L10n.quickSettings }
        static var settings: String { L10n.settings }
        static var openAtLogin: String { L10n.launchAtLogin }
        static var disableModifierKeys: String { L10n.disableModifierKeys }
        static var ignoreRapidKeyEvents: String { L10n.ignoreRapidKeys }
        static var autoMuteOnMusicPlayback: String { L10n.autoMute }
        static var releaseNotes: String { L10n.releaseNotes }
        static var updateAvailable: String { L10n.updateAvailable }
        static var updateNow: String { L10n.updateNow }
        static var checkForUpdates: String { L10n.checkForUpdates }
        static var keyOverlay: String { L10n.keyOverlay }
        static var keyOverlayMenu: String { L10n.keyOverlayMenu }
        static var keyOverlayClickThrough: String { L10n.keyOverlayClickThrough }
        static var keyOverlayZoomIn: String { L10n.keyOverlayZoomIn }
        static var keyOverlayZoomOut: String { L10n.keyOverlayZoomOut }
        static var keyOverlayOpacityUp: String { L10n.keyOverlayOpacityUp }
        static var keyOverlayOpacityDown: String { L10n.keyOverlayOpacityDown }
        static var keyOverlayLightTheme: String { L10n.keyOverlayLightTheme }
        static var keyOverlayResetPosition: String { L10n.keyOverlayResetPosition }
    }
    
    // MARK: - Init
    
    init(statusBarItem: NSStatusItem, delegate: MenuBarControllerDelegate) {
        self.menu = NSMenu()
        self.statusBarItem = statusBarItem
        self.delegate = delegate
        DispatchQueue.main.async {
            self.setupMenu()
        }
        updateIconVisibility()
        forgetSavedIconVisibility()
        
        // StatusBarItem left/right click event
        if let button = statusBarItem.button {
            button.target = self
            button.action = #selector(onStatusBarIconClick(sender:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSettingsUpdate),
            name: .settingsDidChange,
            object: nil
        )
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSettingsUpdate),
            name: .soundpackLibraryDidChange,
            object: nil
        )
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppStateUpdate),
            name: .appStateDidChange,
            object: nil
        )
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMenuBarIconVisibilityChange),
            name: .menuBarIconVisibilityDidChange,
            object: nil
        )
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLanguageChange),
            name: .languageDidChange,
            object: nil
        )
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLibraryChange),
            name: .soundpackLibraryDidChange,
            object: nil
        )
        
        // Hiding or renaming a pack changes the soundpack submenus
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLibraryChange),
            name: .soundpackUserStateDidChange,
            object: nil
        )
    }
    
    // MARK: - Public API
    
    public func getMenu() -> NSMenu {
        return menu
    }
    
    public func setNeedsAuthorization(_ needs: Bool) {
        needsAuthorization = needs
        updateIconVisibility()
        DispatchQueue.main.async { self.setupMenu() }
    }
    
    public func setUpdateAvailable(_ isAvailable: Bool) {
        self.hasUpdate = isAvailable
        DispatchQueue.main.async {
            self.setupMenu()
        }
    }
    
    /// Updates the menu bar icon based on app state.
    func updateMenuBarIcon(for state: Bool) {
        statusBarItem.button?.image = NSImage(named: "MenuBarIcon")
        statusBarItem.button?.image?.isTemplate = true
        statusBarItem.button?.alphaValue = state ? 1.0 : 0.3
    }
    
    /// Shows or hides the menu bar icon from the user's setting (#33).
    func updateIconVisibility() {
        let visible = MenuBarIconVisibility.isVisible(
            hiddenByUser: SettingsEngine.shared.isMenuBarIconHidden(),
            needsAuthorization: needsAuthorization
        )
        guard statusBarItem.isVisible != visible else { return }
        statusBarItem.isVisible = visible
        forgetSavedIconVisibility()
        // AppKit may write its copy after this run loop turn; clear that too
        DispatchQueue.main.async { [weak self] in self?.forgetSavedIconVisibility() }
    }

    /// AppKit saves `isVisible` under the item's autosave name, apart from Thock's own setting,
    /// and restores it at launch. A build without the hide option would then start with the icon
    /// gone and nothing to bring it back, so only Thock's setting is kept.
    func forgetSavedIconVisibility() {
        let name: String = statusBarItem.autosaveName ?? MenuBarIconVisibility.defaultAutosaveName
        UserDefaults.standard.removeObject(forKey: MenuBarIconVisibility.appKitVisibilityKey(autosaveName: name))
    }
    
    /// Toggles sound on/off.
    func toggleSound() {
        updateMenuBarIcon(for: AppEngine.shared.toggleIsEnabled())
    }
    
    // MARK: - Menu Setup
    
    func setupMenu() {
        menu.removeAllItems()
        updateMenuBarIcon(for: AppEngine.shared.isEnabled())
        
        addToggleMenuItem()
        if needsAuthorization { addAuthorizeMenuItem() }
        addVolumeSliderItem()
        addPitchButtonRowItem()
        addSoundpacksMenu()
        addQuickSettingsMenu()
        addSettingsMenuItem()
        if hasUpdate {
            addUpdateMenuItem()
        }
        addQuitMenuItem()
    }
    
    private func addAuthorizeMenuItem() {
        menu.addItem(createMenuLabel(L10n.missingPermissions))
        let item = NSMenuItem(title: L10n.grantAccess, action: #selector(openInputMonitoringSettings), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        let docsItem = NSMenuItem(title: L10n.openDocs, action: #selector(openPermissionsDocs), keyEquivalent: "")
        docsItem.target = self
        menu.addItem(docsItem)
        menu.addItem(NSMenuItem.separator())
    }
    
    private func addPitchButtonRowItem() {
        menu.addItem(createMenuLabel(MenuItemTitle.pitch, tooltip: MenuItemTitle.pitchTooltip))
        menu.addItem(createPitchButtonRowItem())
        menu.addItem(NSMenuItem.separator())
    }
    
    /// Adds an enabled/disabled toggle item for the app.
    private func addToggleMenuItem() {
        let toggleItem = NSMenuItem()
        toggleItem.view = EnableAppMenuItem(title: MenuItemTitle.app, isOn: AppEngine.shared.isEnabled()) { [weak self] _ in
            self?.toggleSound()
        }
        menu.addItem(toggleItem)
        menu.addItem(NSMenuItem.separator())
    }
    
    /// Adds a volume slider to the menu.
    private func addVolumeSliderItem() {
        menu.addItem(createMenuLabel(MenuItemTitle.volume))
        
        let volumeItem = NSMenuItem()
        volumeItem.view = createVolumeSlider()
        menu.addItem(volumeItem)
        menu.addItem(NSMenuItem.separator())
    }
    
    private func addQuickSettingsMenu() {
        let settingsItem = NSMenuItem(title: MenuItemTitle.quickSettings, action: nil, keyEquivalent: "")
        let subMenu = createQuickSettingsSubmenu()
        menu.addItem(settingsItem)
        menu.setSubmenu(subMenu, for: settingsItem)
    }
    
    private func addSettingsMenuItem() {
        let settingsItem = NSMenuItem(
            title: MenuItemTitle.settings,
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.target = self
        settingsItem.image = NSImage()
        settingsItem.image = nil
        menu.addItem(settingsItem)
        menu.addItem(NSMenuItem.separator())
    }
    
    private func addUpdateMenuItem() {
        let updateMenuItem = NSMenuItem(
            title: MenuItemTitle.updateNow,
            action: #selector(checkForUpdates),
            keyEquivalent: ""
        )
        updateMenuItem.target = self
        
        menu.addItem(createMenuLabel(MenuItemTitle.updateAvailable))
        menu.addItem(updateMenuItem)
        menu.addItem(NSMenuItem.separator())
    }
    
    @objc private func checkForUpdates() {
        AppUpdater.shared.checkForUpdates()
    }
    
    /// Adds a quit application menu item.
    private func addQuitMenuItem() {
        let quitItem = NSMenuItem(title: MenuItemTitle.quit, action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }
    
    /// Adds submenus for selecting keyboard and mouse soundpacks, each grouped by brand.
    /// Packs the user hid are left out, except the one in use, so its check mark stays.
    private func addSoundpacksMenu() {
        let db = SoundpackDatabase()
        let currentKeyboard = SoundpackEngine.shared.getCurrentKeyboardSoundpack()
        let currentMouse = SoundpackEngine.shared.getCurrentMouseSoundpack()
        let states = SoundpackUserStateStore.shared
        let hidden = states.hiddenIds
        let displayNames = states.displayNames
        
        func shown(_ category: String, current: Soundpack?) -> [Soundpack] {
            db.getSoundpacks(for: category).filter { !hidden.contains($0.id) || $0 == current }
        }
        
        addSoundpackSection(
            label: L10n.keyboard,
            soundpacks: shown("keyboard", current: currentKeyboard),
            current: currentKeyboard,
            displayNames: displayNames
        )
        
        addSoundpackSection(
            label: L10n.mouse,
            soundpacks: shown("mouse", current: currentMouse),
            current: currentMouse,
            displayNames: displayNames
        )
        
        menu.addItem(NSMenuItem.separator())
    }
    
    /// Lists packs by brand, then author, then display name: the order SoundpackCycle steps
    /// through, so keep the two in step.
    private func addSoundpackSection(label: String, soundpacks: [Soundpack], current: Soundpack?, displayNames: [UUID: String]) {
        guard !soundpacks.isEmpty else { return }
        
        menu.addItem(createMenuLabel(label))
        
        let brands = Array(Set(soundpacks.map { $0.brand })).sorted()
        for brand in brands {
            let brandPacks = soundpacks.filter { $0.brand == brand }
            guard !brandPacks.isEmpty else { continue }
            
            let subMenu = NSMenu()
            var hasActive = false
            
            let authors = Array(Set(brandPacks.map { $0.author })).sorted()
            for author in authors {
                let authorPacks = SoundpackCycle.menuOrder(brandPacks.filter { $0.author == author }, displayNames: displayNames)
                
                if !author.isEmpty {
                    subMenu.addItem(createMenuLabel("by \(author)"))
                }
                
                for soundpack in authorPacks {
                    let title = displayNames[soundpack.id] ?? soundpack.name
                    let item = NSMenuItem(title: title, action: #selector(changeSoundpack(_:)), keyEquivalent: "")
                    item.state = (soundpack == current) ? .on : .off
                    item.representedObject = soundpack
                    item.target = self
                    if item.state == .on { hasActive = true }
                    subMenu.addItem(item)
                }
                
                subMenu.addItem(NSMenuItem.separator())
            }
            
            let brandItem = NSMenuItem(title: brand, action: nil, keyEquivalent: "")
            if hasActive {
                brandItem.attributedTitle = NSAttributedString(
                    string: brand,
                    attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .bold)]
                )
            }
            menu.addItem(brandItem)
            menu.setSubmenu(subMenu, for: brandItem)
        }
    }
    
    // MARK: - Menu Creation Helpers
    
    private func createMenuLabel(_ text: String, tooltip: String? = nil) -> NSMenuItem {
        let menuItem = NSMenuItem()
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 160, height: 20))
        
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 11)
        label.textColor = NSColor.disabledControlTextColor
        label.frame = NSRect(x: 12, y: 2, width: 140, height: 16)
        if let tooltip = tooltip {
            label.stringValue += " 􀁜"
            label.toolTip = tooltip
        }
        
        container.addSubview(label)
        menuItem.view = container
        return menuItem
    }
    
    /// Creates a volume slider using SwiftUI inside an NSHostingView.
    private func createVolumeSlider() -> NSView {
        let hostingView = NSHostingView(rootView: VolumeSliderMenuItem(
            volume: Binding(
                get: { Double(SettingsEngine.shared.getVolume()) },
                set: { _ in }
            ),
            onVolumeChange: { newValue in SettingsEngine.shared.setVolume(Float(newValue)) },
            step: 0.01
        ))
        
        hostingView.frame = NSRect(x: 15, y: 0, width: 150, height: 20)
        
        let containerView = NSView(frame: NSRect(x: 0, y: 0, width: 180, height: 20))
        containerView.addSubview(hostingView)
        
        return containerView
    }
    
    /// Creates a pitch variation button row
    private func createPitchButtonRowItem() -> NSMenuItem {
        let pitchBinding = Binding<Float>(
            get: { SettingsEngine.shared.getPitchVariation() },
            set: { newVal in SettingsEngine.shared.setPitchVariation(newVal) }
        )
        
        let view = PitchVariationButtonRow(
            values: [0, 2.5, 5, 7.5, 10],
            selected: pitchBinding,
            onSelect: { _ in
                DispatchQueue.main.async {
                    self.setupMenu()
                }
            }
        )
        
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: 180, height: 26)
        
        let item = NSMenuItem()
        item.view = hosting
        return item
    }
    
    
    private func createQuickSettingsSubmenu() -> NSMenu {
        let subMenu = NSMenu()
        
        // Open at login toggle
        let openAtLoginItem = NSMenuItem(
            title: MenuItemTitle.openAtLogin,
            action: #selector(toggleOpenAtLogin(_:)),
            keyEquivalent: ""
        )
        openAtLoginItem.state = SettingsEngine.shared.isOpenAtLoginEnabled() ? .on : .off
        openAtLoginItem.target = self
        subMenu.addItem(openAtLoginItem)
        
        // Disable modifier keys toggle
        let disableModKeysItem = NSMenuItem(
            title: MenuItemTitle.disableModifierKeys,
            action: #selector(toggleModifierKeysSetting(_:)),
            keyEquivalent: ""
        )
        disableModKeysItem.state = SettingsEngine.shared.isModifierKeySoundDisabled() ? .on : .off
        disableModKeysItem.target = self
        subMenu.addItem(disableModKeysItem)
        
        // Ignore rapid key events
        let ignoreRapidKeyEventsItem = NSMenuItem(
            title: MenuItemTitle.ignoreRapidKeyEvents,
            action: #selector(toggleIgnoreRapidKeyEventsSetting(_:)),
            keyEquivalent: ""
        )
        ignoreRapidKeyEventsItem.state = SettingsEngine.shared.isIgnoreRapidKeyEventsEnabled() ? .on : .off
        ignoreRapidKeyEventsItem.target = self
        subMenu.addItem(ignoreRapidKeyEventsItem)
        
        // Mute when Music app is playing
        let autoMuteOnMusicPlaybackItem = NSMenuItem(
            title: MenuItemTitle.autoMuteOnMusicPlayback,
            action: #selector(toggleAutoMuteOnMusicPlayback(_:)),
            keyEquivalent: ""
        )
        autoMuteOnMusicPlaybackItem.state = SettingsEngine.shared.isAutoMuteOnMusicPlaybackEnabled() ? .on : .off
        autoMuteOnMusicPlaybackItem.target = self
        subMenu.addItem(autoMuteOnMusicPlaybackItem)

        if MicrophoneMonitor.isSupported {
            let microphoneItem = NSMenuItem(
                title: L10n.autoMuteOnMicrophoneUse,
                action: #selector(toggleAutoMuteOnMicrophoneUse(_:)),
                keyEquivalent: ""
            )
            microphoneItem.state = SettingsEngine.shared.isAutoMuteOnMicrophoneUseEnabled() ? .on : .off
            microphoneItem.target = self
            subMenu.addItem(microphoneItem)
        }
        
        // Key overlay (floating on-screen keyboard) submenu
        let keyOverlayMenuItem = NSMenuItem(
            title: MenuItemTitle.keyOverlayMenu,
            action: nil,
            keyEquivalent: ""
        )
        let keyOverlaySubMenu = NSMenu()
        
        let keyOverlayItem = NSMenuItem(
            title: MenuItemTitle.keyOverlay,
            action: #selector(toggleKeyOverlay(_:)),
            keyEquivalent: ""
        )
        keyOverlayItem.state = SettingsEngine.shared.isKeyOverlayEnabled() ? .on : .off
        keyOverlayItem.target = self
        keyOverlaySubMenu.addItem(keyOverlayItem)
        
        let keyOverlayClickThroughItem = NSMenuItem(
            title: MenuItemTitle.keyOverlayClickThrough,
            action: #selector(toggleKeyOverlayClickThrough(_:)),
            keyEquivalent: ""
        )
        keyOverlayClickThroughItem.state = SettingsEngine.shared.isKeyOverlayClickThroughEnabled() ? .on : .off
        keyOverlayClickThroughItem.target = self
        keyOverlaySubMenu.addItem(keyOverlayClickThroughItem)
        
        keyOverlaySubMenu.addItem(NSMenuItem.separator())
        
        let zoomInItem = NSMenuItem(title: MenuItemTitle.keyOverlayZoomIn, action: #selector(keyOverlayZoomIn(_:)), keyEquivalent: "")
        zoomInItem.target = self
        keyOverlaySubMenu.addItem(zoomInItem)
        
        let zoomOutItem = NSMenuItem(title: MenuItemTitle.keyOverlayZoomOut, action: #selector(keyOverlayZoomOut(_:)), keyEquivalent: "")
        zoomOutItem.target = self
        keyOverlaySubMenu.addItem(zoomOutItem)
        
        keyOverlaySubMenu.addItem(NSMenuItem.separator())
        
        let opacityUpItem = NSMenuItem(title: MenuItemTitle.keyOverlayOpacityUp, action: #selector(keyOverlayOpacityUp(_:)), keyEquivalent: "")
        opacityUpItem.target = self
        keyOverlaySubMenu.addItem(opacityUpItem)
        
        let opacityDownItem = NSMenuItem(title: MenuItemTitle.keyOverlayOpacityDown, action: #selector(keyOverlayOpacityDown(_:)), keyEquivalent: "")
        opacityDownItem.target = self
        keyOverlaySubMenu.addItem(opacityDownItem)
        
        keyOverlaySubMenu.addItem(NSMenuItem.separator())
        
        let themeItem = NSMenuItem(title: MenuItemTitle.keyOverlayLightTheme, action: #selector(toggleKeyOverlayTheme(_:)), keyEquivalent: "")
        themeItem.state = SettingsEngine.shared.isKeyOverlayLightTheme() ? .on : .off
        themeItem.target = self
        keyOverlaySubMenu.addItem(themeItem)
        
        let resetPosItem = NSMenuItem(title: MenuItemTitle.keyOverlayResetPosition, action: #selector(keyOverlayResetPosition(_:)), keyEquivalent: "")
        resetPosItem.target = self
        keyOverlaySubMenu.addItem(resetPosItem)
        
        keyOverlayMenuItem.submenu = keyOverlaySubMenu
        subMenu.addItem(keyOverlayMenuItem)
        
        subMenu.addItem(NSMenuItem.separator())
        
        // App version
        let versionItem = NSMenuItem(
            title: "\(MenuItemTitle.version) \(AppInfoHelper.appVersion)",
            action: nil,
            keyEquivalent: ""
        ).disabled()
        subMenu.addItem(versionItem)
        
        // What's new link
        let releaseNotesItem = NSMenuItem(
            title: MenuItemTitle.releaseNotes,
            action: #selector(openChangelog),
            keyEquivalent: ""
        )
        releaseNotesItem.target = self
        subMenu.addItem(releaseNotesItem)
        
        subMenu.addItem(NSMenuItem.separator())
        
        // Check for updates
        let checkUpdatesItem = NSMenuItem(
            title: MenuItemTitle.checkForUpdates,
            action: #selector(checkForUpdates),
            keyEquivalent: ""
        )
        checkUpdatesItem.target = self
        subMenu.addItem(checkUpdatesItem)
        
        return subMenu
    }
    
    // MARK: - StatusBarItem Click Handlers
    
    private func handleLeftClick(sender: NSStatusBarButton) {
        statusBarItem.menu = self.menu
        sender.performClick(nil)
        statusBarItem.menu = nil
    }
    
    private func handleRightClick(sender: NSStatusBarButton) {
        toggleSound()
        DispatchQueue.main.async {
            self.setupMenu()
        }
    }
    
    // MARK: - Actions
    
    @objc private func onStatusBarIconClick(sender: NSStatusBarButton) {
        // Cheap moment to notice a permission granted or revoked in System Settings.
        PermissionHelper.requestRecheck()
        guard let event = NSApp.currentEvent else {
            handleLeftClick(sender: sender)
            return
        }
        
        switch event.type {
        case .rightMouseUp:
            handleRightClick(sender: sender)
        case .leftMouseUp:
            handleLeftClick(sender: sender)
        default:
            break
        }
    }
    
    @objc private func handleSettingsUpdate() {
        DispatchQueue.main.async {
            self.setupMenu()
        }
    }
    
    @objc private func handleAppStateUpdate() {
        DispatchQueue.main.async {
            self.updateMenuBarIcon(for: AppEngine.shared.isEnabled())
            self.setupMenu()  // Rebuild menu to update toggle button state
        }
    }
    
    @objc private func handleMenuBarIconVisibilityChange() {
        DispatchQueue.main.async {
            self.updateIconVisibility()
        }
    }
    
    @objc private func handleLanguageChange() {
        DispatchQueue.main.async {
            self.setupMenu()
        }
    }
    
    @objc private func handleLibraryChange() {
        DispatchQueue.main.async {
            self.setupMenu()
        }
    }
    
    @objc private func toggleOpenAtLogin(_ sender: NSMenuItem) {
        sender.state = SettingsEngine.shared.toggleOpenAtLogin() ? .on : .off
    }
    
    @objc private func toggleModifierKeysSetting(_ sender: NSMenuItem) {
        sender.state = SettingsEngine.shared.toggleModifierKeySound() ? .on : .off
    }
    
    @objc private func toggleIgnoreRapidKeyEventsSetting(_ sender: NSMenuItem) {
        sender.state = SettingsEngine.shared.toggleIgnoreRapidKeyEvents() ? .on : .off
    }
    
    @objc private func toggleAutoMuteOnMusicPlayback(_ sender: NSMenuItem) {
        sender.state = SettingsEngine.shared.toggleAutoMuteOnMusicPlayback() ? .on : .off
    }
    
    @objc private func toggleAutoMuteOnMicrophoneUse(_ sender: NSMenuItem) {
        sender.state = SettingsEngine.shared.toggleAutoMuteOnMicrophoneUse() ? .on : .off
    }

    @objc private func toggleKeyOverlay(_ sender: NSMenuItem) {
        sender.state = SettingsEngine.shared.toggleKeyOverlay() ? .on : .off
    }
    
    @objc private func toggleKeyOverlayClickThrough(_ sender: NSMenuItem) {
        sender.state = SettingsEngine.shared.toggleKeyOverlayClickThrough() ? .on : .off
    }
    
    @objc private func keyOverlayZoomIn(_ sender: NSMenuItem) {
        SettingsEngine.shared.increaseKeyOverlayScale()
    }
    
    @objc private func keyOverlayZoomOut(_ sender: NSMenuItem) {
        SettingsEngine.shared.decreaseKeyOverlayScale()
    }
    
    @objc private func keyOverlayOpacityUp(_ sender: NSMenuItem) {
        SettingsEngine.shared.increaseKeyOverlayOpacity()
    }
    
    @objc private func keyOverlayOpacityDown(_ sender: NSMenuItem) {
        SettingsEngine.shared.decreaseKeyOverlayOpacity()
    }
    
    @objc private func toggleKeyOverlayTheme(_ sender: NSMenuItem) {
        sender.state = SettingsEngine.shared.toggleKeyOverlayTheme() ? .on : .off
    }
    
    @objc private func keyOverlayResetPosition(_ sender: NSMenuItem) {
        SettingsEngine.shared.resetKeyOverlayPosition()
    }
    
    @objc private func openInputMonitoringSettings() {
        PermissionHelper.requestInputMonitoring()
        PermissionHelper.openSettings(for: .inputMonitoring)
    }
    
    @objc private func openPermissionsDocs() {
        if let url = URL(string: "https://thockapp.com/docs/\(AppInfoHelper.appVersion)/getting-started/permissions") {
            NSWorkspace.shared.open(url)
        }
    }
    
    @objc private func openChangelog() {
        if let url = URL(string: "https://github.com/kamillobinski/thock/releases/tag/\(AppInfoHelper.appVersion)") {
            NSWorkspace.shared.open(url)
        }
    }
    
    @objc private func changeSoundpack(_ sender: NSMenuItem) {
        guard let soundpack = sender.representedObject as? Soundpack else { return }
        if soundpack.category == "mouse" {
            SettingsEngine.shared.selectMouseSoundpack(soundpack)
        } else {
            SettingsEngine.shared.selectKeyboardSoundpack(soundpack)
        }
    }
    
    @objc private func quitApp() {
        delegate?.quitApp()
    }
    
    @objc private func openSettings() {
        SettingsWindowPresenter.show()
    }
}

/// A helper extension to disable menu items.
private extension NSMenuItem {
    func disabled() -> NSMenuItem {
        self.isEnabled = false
        return self
    }
}

protocol MenuBarControllerDelegate: AnyObject {
    func quitApp()
}
