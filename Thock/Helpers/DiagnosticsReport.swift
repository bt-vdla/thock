import CoreAudio
import Foundation
import OSLog

/// The plain-text report behind "Export diagnostics": what a bug report needs to tell why sounds
/// stop or repeat (#127, #116). Pure, so formatting, scrubbing and the log filter can be tested.
///
/// The report never holds keystrokes or personal data: no key codes or characters, the home
/// folder and the user's account and full names are replaced, hardware addresses are masked,
/// and the app's log is filtered to categories that do not describe typing.
struct DiagnosticsReport {
    struct Section: Equatable {
        let title: String
        var rows: [Row]
    }

    struct Row: Equatable {
        let label: String
        let value: String
    }

    /// The input taps' state, read on the main thread where the trackers live
    struct InputTaps: Equatable {
        var waitingForPermission: Bool
        var keyboardTapExists: Bool
        var keyboardTapEnabled: Bool
        var keyboardCleaningModeTap: Bool
        var keyboardTapReEnables: Int
        var mouseTapExists: Bool
        var mouseTapEnabled: Bool
        var mouseTapReEnables: Int
    }

    var generatedAt: Date
    var sections: [Section]
    var logLines: [String]
    /// Why the log could not be read, when it could not
    var logUnavailableReason: String?

    /// The report as text, scrubbed of personal data
    func render(scrubber: Scrubber) -> String {
        var lines: [String] = []
        lines.append("Thock diagnostics")
        lines.append("Generated: \(Self.timestamp(generatedAt))")
        lines.append("Contains no keystrokes. Home folder, user names and hardware addresses are replaced.")
        for section in sections {
            lines.append("")
            lines.append("== \(section.title) ==")
            let width = section.rows.map(\.label.count).max() ?? 0
            for row in section.rows {
                let padding = String(repeating: " ", count: width - row.label.count)
                lines.append("\(row.label):\(padding) \(row.value)")
            }
        }
        lines.append("")
        lines.append("== Recent log (last \(logLines.count) entries) ==")
        if let logUnavailableReason {
            lines.append("(log unavailable: \(logUnavailableReason))")
        } else if logLines.isEmpty {
            lines.append("(no entries)")
        } else {
            lines.append(contentsOf: logLines)
        }
        lines.append("")
        return scrubber.scrub(lines.joined(separator: "\n"))
    }

    // MARK: - Formatting

    static func yesNo(_ value: Bool) -> String {
        value ? "yes" : "no"
    }

    static func optional<T>(_ value: T?, _ format: (T) -> String = { "\($0)" }) -> String {
        value.map(format) ?? "unknown"
    }

    static func sampleRate(_ rate: Double?) -> String {
        guard let rate, rate > 0 else { return "unknown" }
        return rate.rounded() == rate ? "\(Int(rate)) Hz" : String(format: "%.1f Hz", rate)
    }

    static func frames(_ frames: UInt32?, sampleRate: Double) -> String {
        guard let frames else { return "unknown" }
        guard sampleRate > 0 else { return "\(frames) frames" }
        return String(format: "%u frames (%.1f ms)", frames, Double(frames) / sampleRate * 1000)
    }

    static func seconds(_ interval: TimeInterval?) -> String {
        guard let interval else { return "never" }
        return String(format: "%.2f s ago", interval)
    }

    /// Readable name of a Core Audio transport type, with its four-character code
    static func transportTypeName(_ type: UInt32?) -> String {
        guard let type else { return "unknown" }
        let name: String
        switch type {
        case kAudioDeviceTransportTypeBuiltIn: name = "built-in"
        case kAudioDeviceTransportTypeAggregate: name = "aggregate"
        case kAudioDeviceTransportTypeVirtual: name = "virtual"
        case kAudioDeviceTransportTypePCI: name = "PCI"
        case kAudioDeviceTransportTypeUSB: name = "USB"
        case kAudioDeviceTransportTypeFireWire: name = "FireWire"
        case kAudioDeviceTransportTypeBluetooth: name = "Bluetooth"
        case kAudioDeviceTransportTypeBluetoothLE: name = "Bluetooth LE"
        case kAudioDeviceTransportTypeHDMI: name = "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: name = "DisplayPort"
        case kAudioDeviceTransportTypeAirPlay: name = "AirPlay"
        case kAudioDeviceTransportTypeAVB: name = "AVB"
        case kAudioDeviceTransportTypeThunderbolt: name = "Thunderbolt"
        case kAudioDeviceTransportTypeContinuityCaptureWired,
             kAudioDeviceTransportTypeContinuityCaptureWireless: name = "Continuity"
        case kAudioDeviceTransportTypeUnknown: name = "unknown"
        default: name = "other"
        }
        return "\(name) (\(fourCharCode(type)))"
    }

    static func fourCharCode(_ value: UInt32) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) }
        guard bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else { return String(format: "0x%08X", value) }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS ZZZZZ"
        return formatter.string(from: date)
    }

    // MARK: - Log

    /// Log categories left out of the report: latency traces follow individual keystrokes, and
    /// the UI category can carry what the user types into settings fields.
    static let excludedLogCategories: Set<String> = ["latency", "ui"]

    /// Whether a log entry of this app belongs in the report. Debug entries are left out, they
    /// are only produced by development builds and are too chatty to be useful here.
    static func includesLogEntry(category: String, level: OSLogEntryLog.Level) -> Bool {
        guard !excludedLogCategories.contains(category) else { return false }
        switch level {
        case .debug, .undefined: return false
        default: return true
        }
    }

    static func levelName(_ level: OSLogEntryLog.Level) -> String {
        switch level {
        case .debug: return "debug"
        case .info: return "info"
        case .notice: return "notice"
        case .error: return "error"
        case .fault: return "fault"
        default: return "-"
        }
    }

    static func logLine(date: Date, category: String, level: OSLogEntryLog.Level, message: String) -> String {
        // One entry per line, so a message with line breaks cannot pass for several entries
        let flat = message.replacingOccurrences(of: "\n", with: " ")
        return "\(timestamp(date)) [\(category)] \(levelName(level)): \(flat)"
    }

    // MARK: - Scrubbing

    /// Replaces personal data in the report text.
    struct Scrubber {
        let homeDirectory: String
        /// The account name and the parts of the full name, matched as whole words
        let userNames: [String]

        static var current: Scrubber {
            let full = NSFullUserName().components(separatedBy: .whitespacesAndNewlines)
            return Scrubber(homeDirectory: NSHomeDirectory(), userNames: [NSUserName()] + full)
        }

        func scrub(_ text: String) -> String {
            var result = text
            if homeDirectory.count > 1 {
                result = result.replacingOccurrences(of: homeDirectory, with: "~")
            }
            // Longest first, so a full name part is not cut by a shorter one inside it
            let names = Set(userNames.filter { $0.count >= 3 }).sorted { $0.count > $1.count }
            for name in names {
                let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: name) + "(?![\\p{L}\\p{N}])"
                result = Self.replace(pattern, in: result, with: "<user>", caseInsensitive: true)
            }
            // MAC-style hardware addresses, e.g. in a Bluetooth device's UID
            let address = "(?<![0-9A-Fa-f])(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}(?![0-9A-Fa-f])"
            return Self.replace(address, in: result, with: "xx-xx-xx-xx-xx-xx", caseInsensitive: false)
        }

        private static func replace(_ pattern: String, in text: String, with template: String,
                                    caseInsensitive: Bool) -> String {
            guard let regex = try? NSRegularExpression(pattern: pattern,
                                                       options: caseInsensitive ? [.caseInsensitive] : []) else {
                return text
            }
            let range = NSRange(text.startIndex..., in: text)
            return regex.stringByReplacingMatches(in: text, range: range,
                                                  withTemplate: NSRegularExpression.escapedTemplate(for: template))
        }
    }
}
