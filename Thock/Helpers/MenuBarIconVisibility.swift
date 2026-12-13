import Foundation

/// Whether the menu bar icon is shown (#33).
enum MenuBarIconVisibility {
    /// The icon follows the user's "Hide menu bar icon" setting, except while Thock is
    /// missing a permission: then it is the only place that says so (the recovery window
    /// needs macOS 14), so it comes back until access is granted.
    static func isVisible(hiddenByUser: Bool, needsAuthorization: Bool) -> Bool {
        !hiddenByUser || needsAuthorization
    }
}
