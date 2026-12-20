import Foundation

/// The wire format of the thock-cli pipe, and the checks every command passes before it runs.
///
/// Each line written to the pipe is one command. A line is a list of tokens separated by
/// whitespace; a token may be wrapped in double quotes, and inside quotes `\"` is a quote,
/// `\\` a backslash and `\n` a newline, so any path (spaces, quotes, newlines) round-trips.
/// thock-cli quotes every token.
enum PipeCommandParser {
    /// Commands the pipe runs. Anything else is logged and dropped.
    static let allowedCommands: Set<String> = [
        "set-soundpack",
        "set-enabled",
        "show-settings",
        "set-menu-bar-icon",
        "import",
        "remove",
    ]

    /// The `import` flag that installs a pack even when it sounds like an installed one
    static let forceFlag = "--force"

    /// Splits pipe data into command lines, dropping blank ones
    static func lines(in text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// The tokens of one command line, or nil when a quote is left open or a line ends in
    /// a lone backslash inside quotes. Outside quotes a backslash is kept as is.
    static func tokenize(_ line: String) -> [String]? {
        var tokens: [String] = []
        var current = ""
        var inToken = false
        var inQuotes = false
        var characters = line.makeIterator()

        while let character = characters.next() {
            if inQuotes {
                switch character {
                case "\\":
                    guard let escaped = characters.next() else { return nil }
                    current.append(escaped == "n" ? "\n" : escaped)
                case "\"":
                    inQuotes = false
                default:
                    current.append(character)
                }
            } else if character == "\"" {
                inQuotes = true
                inToken = true
            } else if character.isWhitespace {
                if inToken {
                    tokens.append(current)
                    current = ""
                    inToken = false
                }
            } else {
                current.append(character)
                inToken = true
            }
        }

        guard !inQuotes else { return nil }
        if inToken { tokens.append(current) }
        return tokens
    }

    /// Quotes a token the way `tokenize` reads it back (what thock-cli does in Python)
    static func quote(_ token: String) -> String {
        let escaped = token
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }

    /// A request id names the result file the CLI waits for, so it must be a plain UUID:
    /// nothing in it can reach outside the results folder.
    static func isValidRequestID(_ id: String) -> Bool {
        id.count == 36
            && id.allSatisfy { $0.isHexDigit || $0 == "-" }
            && UUID(uuidString: id) != nil
    }

    /// Where `import` may read from: the user's home folder and mounted volumes
    static var defaultImportRoots: [URL] {
        [FileManager.default.homeDirectoryForCurrentUser,
         URL(fileURLWithPath: "/Volumes", isDirectory: true)]
    }

    /// The path an `import` may read, resolved, or nil when it is relative or lands outside
    /// every allowed root once `..` and symbolic links are resolved (a link in the home
    /// folder pointing at /etc is refused, and so is `/Volumes/Macintosh HD`, which links
    /// to `/`). A root itself is never allowed, only what is inside it.
    static func allowedImportURL(_ path: String, roots: [URL] = defaultImportRoots) -> URL? {
        guard path.hasPrefix("/"), !path.contains("\0") else { return nil }
        let components = canonicalComponents(of: URL(fileURLWithPath: path))
        guard !components.contains("..") else { return nil }

        for root in roots {
            let rootComponents = canonicalComponents(of: root)
            if components.count > rootComponents.count,
               Array(components.prefix(rootComponents.count)) == rootComponents {
                return URL(fileURLWithPath: NSString.path(withComponents: components))
            }
        }
        return nil
    }

    /// The path's components with `..` and every symbolic link resolved, like realpath(3),
    /// also for a path that doesn't exist yet: its deepest existing folder is resolved and
    /// the rest appended. realpath keeps `/private`, so /var and /tmp compare consistently.
    private static func canonicalComponents(of url: URL) -> [String] {
        var existing = url.standardizedFileURL
        var rest: [String] = []
        while existing.path != "/", !FileManager.default.fileExists(atPath: existing.path) {
            rest.insert(existing.lastPathComponent, at: 0)
            existing = existing.deletingLastPathComponent()
        }
        guard let resolved = realpath(existing.path, nil) else { return existing.pathComponents + rest }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved)).pathComponents + rest
    }
}
