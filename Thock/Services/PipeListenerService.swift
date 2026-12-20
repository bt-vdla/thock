import Foundation
import OSLog

final class PipeListenerService {
    static let shared = PipeListenerService()
    
    private let pipePath: String
    /// Runs the CLI's imports and removes one at a time, off the main thread, in the order
    /// they arrived. (Imports from anywhere, Settings included, are also serialised by
    /// SoundpackImporter itself, which is what keeps duplicate checks from racing.)
    private let packCommandQueue = DispatchQueue(label: "dev.kamillobinski.Thock.cli-packs", qos: .userInitiated)
    
    private init() {
        let supportDir = FileManager.default
            .homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/thock")
        if !FileManager.default.fileExists(atPath: supportDir.path) {
            try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        }
        
        self.pipePath = supportDir.appendingPathComponent("thock.pipe").path
        recreatePipeIfNeeded()
        startListening()
    }
    
    func cleanUp() {
        try? FileManager.default.removeItem(atPath: pipePath)
        Logger.cli.info("Pipe cleaned up")
    }
    
    private func recreatePipeIfNeeded() {
        var statInfo = stat()
        if stat(pipePath, &statInfo) == 0 {
            // File exists – check if it's actually a pipe
            if (statInfo.st_mode & S_IFMT) != S_IFIFO {
                Logger.cli.error("Existing file at the pipe path is not a pipe, removing it")
                try? FileManager.default.removeItem(atPath: pipePath)
            }
        }
        
        if !FileManager.default.fileExists(atPath: pipePath) {
            let result = pipePath.withCString { mkfifo($0, 0o600) }
            if result != 0 {
                let err = String(cString: strerror(errno))
                Logger.cli.error("Failed to create pipe: \(err, privacy: .public)")
            } else {
                Logger.cli.info("Pipe created")
            }
        }
    }
    
    private func startListening() {
        DispatchQueue.global(qos: .background).async { [pipePath] in
            Logger.cli.info("Pipe listener started")
            
            while true {
                let fd = open(pipePath, O_RDONLY)
                if fd == -1 {
                    let err = String(cString: strerror(errno))
                    Logger.cli.error("Failed to open pipe: \(err, privacy: .public)")
                    sleep(1)
                    continue
                }
                
                let fileHandle = FileHandle(fileDescriptor: fd)
                let data = fileHandle.readDataToEndOfFile()
                fileHandle.closeFile()
                
                // Several CLI calls can land in one read: one command per line
                for line in PipeCommandParser.lines(in: data) {
                    self.handle(command: line)
                }
                
                // Loop continues, reopens pipe
            }
        }
    }
    
    private func handle(command: String) {
        guard let components = PipeCommandParser.tokenize(command) else {
            Logger.cli.error("Dropped a command with an unterminated quote")
            return
        }
        
        guard let commandName = components.first else {
            Logger.cli.error("Empty command")
            return
        }
        
        // Only allowlisted commands run; nothing else from the pipe is ever acted on
        guard PipeCommandParser.allowedCommands.contains(commandName) else {
            Logger.cli.error("Unknown command '\(commandName, privacy: .private)'")
            return
        }
        Logger.cli.info("Received \(commandName, privacy: .public)")
        
        switch commandName {
        case "set-soundpack":
            handleSetSoundpackCommand(components: components)
        case "set-enabled":
            handleSetEnabledCommand(components: components)
        case "show-settings":
            handleShowSettingsCommand()
        case "set-menu-bar-icon":
            handleSetMenuBarIconCommand(components: components)
        case "import":
            handleImportCommand(components: components)
        case "remove":
            handleRemoveCommand(components: components)
        default:
            Logger.cli.error("Allowlisted command '\(commandName, privacy: .public)' has no handler")
        }
    }
    
    // MARK: - Pack Commands
    
    /// `import <request-id> [--force] <path>...`: imports each pack off the main thread and
    /// writes a CLIImportReport to cli-results/<request-id>.json for thock-cli to read.
    private func handleImportCommand(components: [String]) {
        guard components.count >= 2, PipeCommandParser.isValidRequestID(components[1]) else {
            Logger.cli.error("Invalid import command. Usage: import <request-id> [--force] <path>...")
            return
        }
        let requestID = components[1]
        let arguments = components.dropFirst(2)
        let force = arguments.contains(PipeCommandParser.forceFlag)
        let paths = arguments.filter { $0 != PipeCommandParser.forceFlag }
        
        // Started before queueing, so the CLI keeps waiting while an earlier request runs
        let heartbeat = CLIRequestHeartbeat(requestID: requestID, total: paths.count)
        packCommandQueue.async {
            heartbeat.started()
            let report = CLIPackCommands().importPacks(paths: Array(paths), force: force, requestID: requestID,
                                                       progress: heartbeat.advance)
            heartbeat.finish(with: report)
        }
    }
    
    /// `remove <request-id> <uuid>`: removes an installed pack as Settings does (a registry
    /// pack is uninstalled and its user state cleared, any other moved to the Trash), then
    /// lets the engine pick another pack if it was in use.
    private func handleRemoveCommand(components: [String]) {
        guard components.count == 3, PipeCommandParser.isValidRequestID(components[1]) else {
            Logger.cli.error("Invalid remove command. Usage: remove <request-id> <uuid>")
            return
        }
        let requestID = components[1]
        guard let id = UUID(uuidString: components[2]) else {
            Self.writeResult(CLIRemoveReport(requestId: requestID, status: .notFound), requestID: requestID)
            return
        }
        
        let heartbeat = CLIRequestHeartbeat(requestID: requestID, total: 1)
        packCommandQueue.async {
            heartbeat.started()
            let (report, removed) = CLIPackCommands().removePack(id: id, requestID: requestID)
            if let removed {
                if !removed.wasTrashed {
                    SoundpackUserStateStore.shared.removeState(for: removed.pack.id)
                }
                DispatchQueue.main.async {
                    SoundpackEngine.shared.reloadAfterRemoval(for: removed.pack.category)
                    NotificationCenter.default.post(name: .soundpackLibraryDidChange, object: nil)
                }
            }
            heartbeat.advance()
            heartbeat.finish(with: report)
        }
    }
    
    private static func writeResult<Report: Encodable>(_ report: Report, requestID: String) {
        do {
            try CLIResultStore().write(report, requestID: requestID)
        } catch {
            Logger.cli.error("Could not write the result for \(requestID, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
    
    // MARK: - Settings Commands
    
    private func handleSetSoundpackCommand(components: [String]) {
        guard components.count >= 2 else {
            Logger.cli.error("Invalid set-soundpack command. Usage: set-soundpack <id>")
            return
        }
        
        let idString = components[1]
        
        DispatchQueue.main.async {
            guard let uuid = UUID(uuidString: idString) else {
                Logger.cli.error("Invalid soundpack UUID '\(idString, privacy: .private)'")
                return
            }
            
            guard let soundpack = SoundpackDatabase().getSoundpack(by: uuid) else {
                Logger.cli.error("Soundpack '\(idString, privacy: .public)' not found")
                return
            }
            
            if soundpack.category == "mouse" {
                SoundpackEngine.shared.applyMouse(soundpack: soundpack)
            } else {
                SoundpackEngine.shared.applyKeyboard(soundpack: soundpack)
            }
            Logger.cli.info("Soundpack '\(soundpack.name, privacy: .public)' applied")
        }
    }
    
    private func handleSetEnabledCommand(components: [String]) {
        guard components.count == 2 else {
            Logger.cli.error("Invalid set-enabled command. Usage: set-enabled true|false")
            return
        }
        
        let arg = components[1].lowercased()
        guard let enabled = Self.parseBool(arg) else {
            Logger.cli.error("Invalid value for set-enabled: '\(arg, privacy: .private)'")
            return
        }
        
        DispatchQueue.main.async {
            AppEngine.shared.setEnabled(enabled)
            SettingsEngine.shared.refreshMenu()
            Logger.cli.info("Thock is now \(enabled ? "enabled" : "disabled", privacy: .public)")
        }
    }
    
    /// Opens the settings window. The way back to settings when the menu bar icon is hidden (#33).
    private func handleShowSettingsCommand() {
        DispatchQueue.main.async {
            SettingsWindowPresenter.show()
            Logger.ui.info("Settings opened from the command line")
        }
    }
    
    private func handleSetMenuBarIconCommand(components: [String]) {
        guard components.count == 2, let visible = Self.parseMenuBarIconVisibility(components[1]) else {
            Logger.settings.error("Invalid set-menu-bar-icon command. Usage: set-menu-bar-icon visible|hidden")
            return
        }
        DispatchQueue.main.async {
            SettingsEngine.shared.setMenuBarIconHidden(!visible)
        }
    }
    
    // MARK: - Argument Parsing
    
    /// Reads a boolean argument: true/1/yes/on or false/0/no/off, any case.
    static func parseBool(_ argument: String) -> Bool? {
        switch argument.lowercased() {
        case "true", "1", "yes", "on":
            return true
        case "false", "0", "no", "off":
            return false
        default:
            return nil
        }
    }
    
    /// Reads the `set-menu-bar-icon` argument, returning whether the icon should be visible:
    /// visible/show or hidden/hide, or any boolean `parseBool` accepts (true = visible).
    static func parseMenuBarIconVisibility(_ argument: String) -> Bool? {
        switch argument.lowercased() {
        case "visible", "show", "shown":
            return true
        case "hidden", "hide":
            return false
        default:
            return parseBool(argument)
        }
    }
}
