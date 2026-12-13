import AppKit
import UniformTypeIdentifiers
import OSLog

/// How the chosen app list is applied to key and mouse sounds.
enum AppFilterMode: String, CaseIterable {
    /// Sounds play in every app; the list is kept but ignored.
    case off
    /// Sounds play in every app except the chosen ones.
    case exceptChosen
    /// Sounds play only in the chosen apps.
    case onlyChosen
}

/// Pure decision behind the per-app filter, kept apart from `NSWorkspace` so it can be tested.
enum AppFilter {
    /// Whether sounds may play while `frontmostBundleID` is the app in front.
    ///
    /// An empty list never mutes: "only in these apps" with nothing chosen would silence
    /// everything, which reads as a broken app rather than a filter. With no known frontmost
    /// app there is nothing to compare against, so sounds play.
    static func allowsSound(mode: AppFilterMode, chosenBundleIDs: Set<String>, frontmostBundleID: String?) -> Bool {
        guard mode != .off, !chosenBundleIDs.isEmpty, let frontmostBundleID else { return true }
        let isChosen = chosenBundleIDs.contains(frontmostBundleID)
        switch mode {
        case .off: return true
        case .exceptChosen: return !isChosen
        case .onlyChosen: return isChosen
        }
    }

    /// The app that should count as frontmost after `activatedBundleID` became active.
    ///
    /// Activating Thock itself (its settings window, the menu bar) is not switching away from
    /// the app the user is working in, so the previous app keeps counting.
    static func frontmost(afterActivating activatedBundleID: String?, previous: String?, ownBundleID: String?) -> String? {
        if let activatedBundleID, activatedBundleID == ownBundleID { return previous }
        return activatedBundleID
    }

    /// Adds a bundle identifier to the list, keeping order and skipping duplicates and Thock itself.
    static func adding(_ bundleID: String, to list: [String], ownBundleID: String?) -> [String] {
        guard !bundleID.isEmpty, bundleID != ownBundleID, !list.contains(bundleID) else { return list }
        return list + [bundleID]
    }
}

/// Keeps track of which app is in front so key and mouse sounds can be muted in, or limited
/// to, a chosen list of apps (#66).
///
/// `NSWorkspace` reports app activations, so nothing is polled: the decision is recomputed on
/// each app switch and each filter change, and the event taps read one cached `Bool`.
///
/// Everything here is read and written on the main thread: the event tap callbacks run on the
/// main run loop and both observers are delivered on the main queue, so no locking is needed.
final class AppFilterService {
    static let shared = AppFilterService()

    /// Whether sounds may play for the app currently in front. Read on every key and click.
    private(set) var isSoundAllowed = true

    private var frontmostBundleID: String?
    private var mode: AppFilterMode = .off
    private var chosenBundleIDs: Set<String> = []
    private var activationObserver: NSObjectProtocol?
    private var settingsObserver: NSObjectProtocol?
    private let ownBundleID = Bundle.main.bundleIdentifier

    private init() {
        frontmostBundleID = AppFilter.frontmost(
            afterActivating: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            previous: nil,
            ownBundleID: ownBundleID
        )
        reload()

        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self else { return }
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self.frontmostBundleID = AppFilter.frontmost(
                afterActivating: app?.bundleIdentifier,
                previous: self.frontmostBundleID,
                ownBundleID: self.ownBundleID
            )
            self.update()
        }

        settingsObserver = NotificationCenter.default.addObserver(
            forName: .appFilterDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reload()
        }
    }

    deinit {
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    }

    /// Re-reads the persisted mode and list.
    private func reload() {
        mode = SettingsEngine.shared.getAppFilterMode()
        chosenBundleIDs = Set(SettingsEngine.shared.getAppFilterBundleIDs())
        update()
    }

    private func update() {
        let allowed = AppFilter.allowsSound(mode: mode, chosenBundleIDs: chosenBundleIDs, frontmostBundleID: frontmostBundleID)
        if allowed != isSoundAllowed {
            Logger.settings.info("App filter \(allowed ? "unmuted" : "muted") sounds for the frontmost app")
        }
        isSoundAllowed = allowed
    }

    // MARK: - Display helpers

    /// A human readable name for a bundle identifier, resolved through Launch Services.
    static func displayName(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return bundleID
        }
        return FileManager.default.displayName(atPath: url.path)
    }

    /// The app's icon at `size` points, or a generic app icon when the app is no longer installed.
    static func icon(for bundleID: String, size: CGFloat) -> NSImage {
        let icon: NSImage
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            icon = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            icon = NSWorkspace.shared.icon(for: .application)
        }
        return resized(icon, to: size)
    }

    /// An app that is running and can be added to the list.
    struct RunningApp: Identifiable {
        let bundleID: String
        let name: String
        let icon: NSImage
        var id: String { bundleID }
    }

    /// Regular (Dock) apps currently running, other than Thock and `excluding`, sorted by name.
    static func runningApps(excluding excluded: Set<String>) -> [RunningApp] {
        let own = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> RunningApp? in
                guard let bundleID = app.bundleIdentifier, bundleID != own,
                      !excluded.contains(bundleID), seen.insert(bundleID).inserted else { return nil }
                let icon = app.icon ?? NSWorkspace.shared.icon(for: .application)
                return RunningApp(bundleID: bundleID, name: app.localizedName ?? bundleID, icon: resized(icon, to: 16))
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// A copy of `image` drawn at `size` points, so menus and rows don't show it at full size.
    private static func resized(_ image: NSImage, to size: CGFloat) -> NSImage {
        let copy = (image.copy() as? NSImage) ?? image
        copy.size = NSSize(width: size, height: size)
        return copy
    }
}
