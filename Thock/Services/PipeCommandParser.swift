import Foundation

/// The wire format of the thock-cli pipe, and the checks every command passes before it runs.
///
/// Each line written to the pipe is one command, ended by a line feed (byte 0x0A) and
/// nothing else: carriage returns, form feeds and Unicode line separators never end a
/// command. A line is a list of tokens separated by whitespace; a token may be wrapped in
/// double quotes, and inside quotes `\"` is a quote, `\\` a backslash, `\n`, `\r` and
/// `\t` the usual controls, and `\uXXXX` any UTF-16 code unit below U+10000. `quote` (and
/// thock-cli's own) escapes every control and line-separator character that way, so a
/// quoted token never holds a raw line break and any path round-trips.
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

    /// Splits raw pipe data into command lines on line feeds only, dropping blank ones. Each
    /// line is decoded on its own, so one line that isn't UTF-8 doesn't take the rest with it.
    static func lines(in data: Data) -> [String] {
        data.split(separator: 0x0A, omittingEmptySubsequences: true).compactMap { bytes in
            String(data: Data(bytes), encoding: .utf8)
        }
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    }

    /// `lines(in:)` for text already decoded
    static func lines(in text: String) -> [String] {
        lines(in: Data(text.utf8))
    }

    /// The tokens of one command line, or nil when a quote is left open, a line ends in a
    /// lone backslash inside quotes, or a `\u` escape is malformed. Outside quotes a
    /// backslash is kept as is. Works on Unicode scalars, so a combining mark after a
    /// backslash can't merge with it.
    static func tokenize(_ line: String) -> [String]? {
        var tokens: [String] = []
        var current = String.UnicodeScalarView()
        var inToken = false
        var inQuotes = false
        var scalars = line.unicodeScalars.makeIterator()

        while let scalar = scalars.next() {
            if inQuotes {
                switch scalar {
                case "\\":
                    guard let escaped = scalars.next() else { return nil }
                    switch escaped {
                    case "n": current.append("\n")
                    case "r": current.append("\r")
                    case "t": current.append("\t")
                    case "u":
                        var hex = ""
                        for _ in 0..<4 {
                            guard let digit = scalars.next(), digit.properties.isASCIIHexDigit else { return nil }
                            hex.unicodeScalars.append(digit)
                        }
                        guard let value = UInt32(hex, radix: 16), let decoded = Unicode.Scalar(value) else { return nil }
                        current.append(decoded)
                    default:
                        current.append(escaped)
                    }
                case "\"":
                    inQuotes = false
                default:
                    current.append(scalar)
                }
            } else if scalar == "\"" {
                inQuotes = true
                inToken = true
            } else if scalar.properties.isWhitespace {
                if inToken {
                    tokens.append(String(current))
                    current = String.UnicodeScalarView()
                    inToken = false
                }
            } else {
                current.append(scalar)
                inToken = true
            }
        }

        guard !inQuotes else { return nil }
        if inToken { tokens.append(String(current)) }
        return tokens
    }

    /// Quotes a token the way `tokenize` reads it back (what thock-cli does in Python):
    /// backslash and quote are escaped, and so is every control character and line or
    /// paragraph separator, so nothing in a token can end the line it is sent on
    static func quote(_ token: String) -> String {
        var escaped = ""
        for scalar in token.unicodeScalars {
            switch scalar {
            case "\\": escaped += "\\\\"
            case "\"": escaped += "\\\""
            case "\n": escaped += "\\n"
            case "\r": escaped += "\\r"
            case "\t": escaped += "\\t"
            default:
                if needsEscape(scalar) {
                    escaped += String(format: "\\u%04X", scalar.value)
                } else {
                    escaped.unicodeScalars.append(scalar)
                }
            }
        }
        return "\"\(escaped)\""
    }

    /// C0 and C1 controls, DEL, and the Unicode line and paragraph separators
    private static func needsEscape(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value) || scalar.value == 0x2028 || scalar.value == 0x2029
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
