import Foundation
import OSLog

final class PipeListenerService {
    static let shared = PipeListenerService()
    
    private let pipePath: String
    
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
        print("[PIPE] Pipe cleaned up")
    }
    
    private func recreatePipeIfNeeded() {
        var statInfo = stat()
        if stat(pipePath, &statInfo) == 0 {
            // File exists – check if it's actually a pipe
            if (statInfo.st_mode & S_IFMT) != S_IFIFO {
                print("[PIPE] Existing file is not a pipe. Removing.")
                try? FileManager.default.removeItem(atPath: pipePath)
            }
        }
        
        if !FileManager.default.fileExists(atPath: pipePath) {
            let result = pipePath.withCString { mkfifo($0, 0o600) }
            if result != 0 {
                let err = String(cString: strerror(errno))
                print("[PIPE] Failed to create pipe: \(err)")
            } else {
                print("[PIPE] Pipe created at \(pipePath)")
            }
        }
    }
    
    private func startListening() {
        DispatchQueue.global(qos: .background).async { [pipePath] in
            print("[PIPE] Listener started at \(pipePath)")
            
            while true {
                let fd = open(pipePath, O_RDONLY)
                if fd == -1 {
                    let err = String(cString: strerror(errno))
                    print("[PIPE] Failed to open pipe: \(err)")
                    sleep(1)
                    continue
                }
                
                let fileHandle = FileHandle(fileDescriptor: fd)
                let data = fileHandle.readDataToEndOfFile()
                fileHandle.closeFile()
                
                if !data.isEmpty,
                   let command = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) {
                    print("[COMMAND] Received: \(command)")
                    self.handle(command: command)
                }
                
                // Loop continues, reopens pipe
            }
        }
    }
    
    private func handle(command: String) {
        let pattern = #"(".*?"|\S+)"#
        let regex = try! NSRegularExpression(pattern: pattern)
        let nsrange = NSRange(command.startIndex..., in: command)
        
        let matches = regex.matches(in: command, range: nsrange)
        let components = matches.compactMap {
            Range($0.range, in: command).map { range in
                var token = String(command[range])
                if token.hasPrefix("\"") && token.hasSuffix("\"") {
                    token = String(token.dropFirst().dropLast())
                }
                return token
            }
        }
        
        guard let commandName = components.first else {
            print("[COMMAND] Empty command")
            return
        }
        
        switch commandName {
        case "set-soundpack":
            handleSetSoundpackCommand(components: components)
        case "set-enabled":
            handleSetEnabledCommand(components: components)
        case "show-settings":
            handleShowSettingsCommand()
        case "set-menu-bar-icon":
            handleSetMenuBarIconCommand(components: components)
        default:
            print("[COMMAND] Unknown command '\(commandName)'")
        }
    }
    
    private func handleSetSoundpackCommand(components: [String]) {
        guard components.count >= 2 else {
            print("[COMMAND] Invalid set-soundpack format. Usage: set-soundpack <id>")
            return
        }
        
        let idString = components[1]
        
        DispatchQueue.main.async {
            guard let uuid = UUID(uuidString: idString) else {
                print("[COMMAND] Invalid UUID '\(idString)'")
                return
            }
            
            guard let soundpack = SoundpackDatabase().getSoundpack(by: uuid) else {
                print("[COMMAND] Soundpack '\(idString)' not found")
                return
            }
            
            if soundpack.category == "mouse" {
                SoundpackEngine.shared.applyMouse(soundpack: soundpack)
            } else {
                SoundpackEngine.shared.applyKeyboard(soundpack: soundpack)
            }
            print("[COMMAND] Soundpack '\(soundpack.name)' applied successfully")
        }
    }
    
    private func handleSetEnabledCommand(components: [String]) {
        guard components.count == 2 else {
            print("[COMMAND] Invalid set-enabled format. Usage: set-enabled true|false")
            return
        }
        
        let arg = components[1].lowercased()
        guard let enabled = Self.parseBool(arg) else {
            print("[COMMAND] Invalid value for set-enabled: '\(arg)'")
            return
        }
        
        DispatchQueue.main.async {
            AppEngine.shared.setEnabled(enabled)
            SettingsEngine.shared.refreshMenu()
            print("[COMMAND] Thock is now \(enabled ? "enabled" : "disabled")")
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
