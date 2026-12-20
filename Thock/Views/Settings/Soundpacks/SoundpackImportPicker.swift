import AppKit
import UniformTypeIdentifiers

/// Where the soundpack library gets folders and zips to import from: an open panel, or
/// files dropped on the list
enum SoundpackImportPicker {
    /// Asks for pack folders or `.zip` files; empty when cancelled
    @MainActor
    static func chooseURLs() -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.zip, .folder]
        panel.prompt = L10n.soundpackImportPrompt
        panel.message = L10n.soundpackImportPanelMessage
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return [] }
        return panel.urls
    }

    /// The file URLs in dropped items, in drop order
    static func fileURLs(from providers: [NSItemProvider]) async -> [URL] {
        var urls: [URL] = []
        for provider in providers where provider.canLoadObject(ofClass: URL.self) {
            if let url = await loadURL(from: provider) {
                urls.append(url)
            }
        }
        return urls
    }

    private static func loadURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                continuation.resume(returning: url?.isFileURL == true ? url : nil)
            }
        }
    }
}

/// "Import Soundpack…" from the menu bar: opens Settings → Soundpacks, which then shows the
/// import panel, so menu imports get the same duplicate checks and result banner.
/// The request is kept until the soundpacks pane takes it, whether that pane is already
/// open (it gets `.soundpackImportRequested`) or appears later (it checks on appear).
@MainActor
enum SoundpackImportRequest {
    private static var isPending = false

    static func request() {
        isPending = true
        SettingsWindowPresenter.show(tab: .soundpacks)
        NotificationCenter.default.post(name: .soundpackImportRequested, object: nil)
    }

    /// True once per request, for the pane that handles it
    static func take() -> Bool {
        defer { isPending = false }
        return isPending
    }
}

extension Notification.Name {
    static let soundpackImportRequested = Notification.Name("soundpackImportRequested")
}
