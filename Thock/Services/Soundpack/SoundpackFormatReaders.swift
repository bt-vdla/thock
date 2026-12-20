import Foundation

/// Pure readers that turn another app's pack description into an ImportPlan. They only
/// read JSON; audio is decoded later by ImportAudio.
enum SoundpackFormatReaders {

    // MARK: - Detection

    /// The format a pack folder is in, from its parsed `config.json` and `pack.json`
    static func detect(config: [String: Any]?, packJSON: [String: Any]?) -> SoundpackSourceFormat? {
        if let config {
            if config["metadata"] is [String: Any], config["sounds"] is [String: Any] { return .thock }
            if config["key_define_type"] != nil || config["definition_method"] != nil { return .mechvibes }
            if config["mappings"] is [String: Any] || config["defaults"] is [Any] { return .wayclick }
        }
        if let packJSON, packJSON["schemaVersion"] != nil, packJSON["sounds"] is [String: Any] {
            return .leantype
        }
        return nil
    }

    // MARK: - Mechvibes

    /// A `[start, end]` or `[start, duration]` pair in milliseconds. Mechvibes v1 stores a
    /// duration; v2 stores an end, but some converted packs still carry a duration, which
    /// shows as a second value not past the first.
    static func timingRange(_ pair: [Double], isV1: Bool) -> (start: Double, end: Double)? {
        guard pair.count >= 2, pair[0] >= 0, pair[1] > 0, pair[0].isFinite, pair[1].isFinite else { return nil }
        let start = pair[0]
        let end = (isV1 || pair[1] <= start) ? start + pair[1] : pair[1]
        return end > start ? (start, end) : nil
    }

    /// Every range in a timing value: `[[s, e], [s, e]]` (v2, the second is the release)
    /// or a flat `[s, d]` (v1)
    static func timingRanges(_ value: Any?, isV1: Bool) -> [(start: Double, end: Double)] {
        guard let list = value as? [Any], !list.isEmpty else { return [] }
        if number(list[0]) != nil {
            let pair = list.compactMap(number)
            return timingRange(pair, isV1: isV1).map { [$0] } ?? []
        }
        return list.compactMap { item in
            guard let pair = item as? [Any] else { return nil }
            return timingRange(pair.compactMap(number), isV1: isV1)
        }
    }

    static func readMechvibes(_ json: [String: Any], folderName: String) -> ImportPlan {
        let isV2 = json["definition_method"] != nil || json["definitions"] != nil
            || string(json["config_version"]) == "2"
        let method = (string(json["definition_method"]) ?? string(json["key_define_type"]) ?? "single").lowercased()
        let definitions = (json[isV2 ? "definitions" : "defines"] as? [String: Any]) ?? [:]
        let sprite = string(json["audio_file"]) ?? string(json["sound"])

        var builder = PlanBuilder()
        for key in definitions.keys.sorted() {
            let value = definitions[key]
            if value == nil || value is NSNull { continue }
            let mapped = isV2 ? ImportKeyNames.browserCode(key) : Int(key).flatMap(ImportKeyNames.uiohookCode)
            guard let mapped else {
                builder.unmapped.append(key)
                continue
            }

            var sounds = ImportKeySounds()
            if method == "multi" {
                let entry = value as? [String: Any]
                guard let file = (value as? String) ?? string(entry?["audio_file"]) ?? string(entry?["sound"]),
                      !file.isEmpty, file.lowercased() != "null" else { continue }
                let ranges = timingRanges(entry?["timing"], isV1: !isV2)
                if ranges.count >= 2 {
                    sounds.down = [ImportSoundRef(file: file, startMs: ranges[0].start, endMs: ranges[0].end)]
                    sounds.up = [ImportSoundRef(file: file, startMs: ranges[1].start, endMs: ranges[1].end)]
                } else {
                    sounds.down = [ImportSoundRef(file: file)]
                }
            } else {
                guard let sprite else { continue }
                let timing = isV2 ? (value as? [String: Any])?["timing"] : value
                let ranges = timingRanges(timing, isV1: !isV2)
                guard let press = ranges.first else { continue }
                sounds.down = [ImportSoundRef(file: sprite, startMs: press.start, endMs: press.end)]
                if ranges.count >= 2 {
                    sounds.up = [ImportSoundRef(file: sprite, startMs: ranges[1].start, endMs: ranges[1].end)]
                }
            }
            builder.add(mapped, sounds)
        }

        let fallback = sprite.map { [ImportSoundRef(file: $0)] } ?? []
        return ImportPlan(
            format: .mechvibes,
            name: nonEmpty(string(json["name"])) ?? prettifiedName(folderName),
            author: nonEmpty(string(json["author"])) ?? "Unknown",
            description: nonEmpty(string(json["description"])),
            icon: nonEmpty(string(json["icon"])),
            license: nil,
            sourceURL: nonEmpty(string(json["source_url"])),
            originalName: nonEmpty(string(json["name"])) ?? folderName,
            sounds: builder.build(fallbackDefault: fallback),
            unmappedKeys: builder.unmapped
        )
    }

    // MARK: - WayClick

    /// Mouse buttons (BTN_LEFT, BTN_RIGHT, BTN_MIDDLE…) that WayClick packs may map
    private static let evdevMouseButtons = 0x110...0x117

    static func readWayClick(_ json: [String: Any], folderName: String) -> ImportPlan {
        var builder = PlanBuilder()
        let mappings = (json["mappings"] as? [String: Any]) ?? [:]
        for key in mappings.keys.sorted(by: { (Int($0) ?? .max, $0) < (Int($1) ?? .max, $1) }) {
            guard let file = nonEmpty(string(mappings[key])) else { continue }
            guard let code = Int(key) else {
                builder.unmapped.append(key)
                continue
            }
            if evdevMouseButtons.contains(code) { continue }
            guard let mapped = ImportKeyNames.evdevCode(code) else {
                builder.unmapped.append(key)
                continue
            }
            builder.add(mapped, ImportKeySounds(down: [ImportSoundRef(file: file)]))
        }
        let defaults = ((json["defaults"] as? [Any]) ?? []).compactMap { nonEmpty(string($0)) }
        var unique: [String] = []
        for file in defaults where !unique.contains(file) { unique.append(file) }

        let name = prettifiedName(folderName)
        return ImportPlan(
            format: .wayclick, name: name, author: "Unknown", description: nil, icon: nil,
            license: nil, sourceURL: nil, originalName: folderName,
            sounds: builder.build(explicitDefault: unique.map { ImportSoundRef(file: $0) }),
            unmappedKeys: builder.unmapped
        )
    }

    // MARK: - LeanType

    static func readLeanType(_ json: [String: Any], folderName: String) -> ImportPlan {
        var sounds: [String: ImportKeySounds] = [:]
        var unmapped: [String] = []
        let entries = (json["sounds"] as? [String: Any]) ?? [:]
        for id in entries.keys.sorted() {
            guard let entry = entries[id] as? [String: Any] else { continue }
            guard let names = ImportKeyNames.leanTypeSound(id) else {
                unmapped.append(id)
                continue
            }
            let gain = Float(min(max(number(entry["volume"]) ?? 1, 0), 1))
            let files = ((entry["files"] as? [Any]) ?? []).compactMap { nonEmpty(string($0)) }
            guard !files.isEmpty else { continue }
            let refs = files.map { ImportSoundRef(file: $0, gain: gain) }
            for name in names { sounds[name, default: ImportKeySounds()].down = refs }
        }
        if sounds[KeyMapper.keyCodeNotFound] == nil, let first = sounds.keys.sorted().first {
            sounds[KeyMapper.keyCodeNotFound] = sounds[first]
        }

        let license: String?
        if let text = string(json["license"]) {
            license = text
        } else if let dict = json["license"] as? [String: Any] {
            license = string(dict["id"]) ?? string(dict["type"]) ?? string(dict["name"])
        } else {
            license = nil
        }
        return ImportPlan(
            format: .leantype,
            name: nonEmpty(string(json["name"])) ?? prettifiedName(folderName),
            author: nonEmpty(string(json["author"])) ?? "Unknown",
            description: nonEmpty(string(json["summary"]) ?? string(json["description"])),
            icon: nonEmpty(string(json["icon"])),
            license: nonEmpty(license),
            sourceURL: nonEmpty(string(json["homepage"]) ?? string(json["url"])),
            originalName: nonEmpty(string(json["id"])) ?? folderName,
            sounds: sounds,
            unmappedKeys: unmapped
        )
    }

    // MARK: - Names and licences

    private static let upperCaseWords: Set<String> = [
        "mx", "abs", "pbt", "pom", "ibm", "tkl", "nk", "gmk", "kbd", "hhkb", "ttc", "ec",
    ]

    /// `cherry_mx_black_abs` → `Cherry MX Black ABS`
    static func prettifiedName(_ raw: String) -> String {
        let words = raw
            .split(whereSeparator: { $0 == "_" || $0 == "-" || $0 == " " || $0 == "." })
            .map(String.init)
        guard !words.isEmpty else { return raw }
        return words.map { word in
            let lower = word.lowercased()
            if upperCaseWords.contains(lower) { return word.uppercased() }
            if word.contains(where: \.isNumber) && word.count <= 4 { return word.uppercased() }
            return word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }

    /// A short licence name for a licence file's text: a recognised licence's SPDX id,
    /// else its first line
    static func licenseType(fromText text: String) -> String? {
        let lower = text.lowercased()
        if let gnu = gnuLicenseType(lower) { return gnu }
        let known: [(String, String)] = [
            ("cc0", "CC0-1.0"), ("creative commons zero", "CC0-1.0"),
            ("attribution-noncommercial-sharealike 4.0", "CC-BY-NC-SA-4.0"),
            ("attribution-noncommercial 4.0", "CC-BY-NC-4.0"),
            ("attribution-sharealike 4.0", "CC-BY-SA-4.0"),
            ("attribution 4.0", "CC-BY-4.0"),
            ("mit license", "MIT"), ("permission is hereby granted, free of charge", "MIT"),
            ("apache license", "Apache-2.0"),
            ("bsd 3-clause", "BSD-3-Clause"), ("the unlicense", "Unlicense"),
            ("this is free and unencumbered software", "Unlicense"),
        ]
        if let match = known.first(where: { lower.contains($0.0) }) { return match.1 }
        return firstLine(of: text)
    }

    /// The SPDX id of a GNU licence text, nil when it isn't one or its version is unclear.
    /// The LGPL is checked first: its text names the GPL it builds on, and GPL-2.0's own
    /// text mentions no other version.
    private static func gnuLicenseType(_ lower: String) -> String? {
        let header = String(lower.prefix(400))
        if lower.contains("gnu lesser general public license") || lower.contains("gnu library general public license") {
            if names(version: "3", in: header) { return "LGPL-3.0" }
            if header.contains("version 2.1") { return "LGPL-2.1" }
            if header.contains("version 2") { return "LGPL-2.0" }
            return nil
        }
        if lower.contains("gnu affero general public license") {
            return names(version: "3", in: header) ? "AGPL-3.0" : nil
        }
        guard lower.contains("gnu general public license") else { return nil }
        if names(version: "3", in: header) { return "GPL-3.0" }
        if names(version: "2", in: header) { return "GPL-2.0" }
        return nil
    }

    /// "Version 3", "v3" or "GPL-3" near the top of a licence text
    private static func names(version: String, in header: String) -> Bool {
        ["version \(version)", "v\(version)", "gpl-\(version)", "gplv\(version)"].contains { header.contains($0) }
    }

    private static func firstLine(of text: String) -> String? {
        let firstLine = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        return firstLine.map { String($0.prefix(60)) }
    }

    /// A link for an SPDX licence id, empty when the name isn't one
    static func licenseURL(for type: String) -> String {
        let spdx = type.range(of: "^[A-Za-z0-9.+-]+$", options: .regularExpression) != nil
        guard spdx, type.lowercased() != "unknown" else { return "" }
        return "https://spdx.org/licenses/\(type).html"
    }

    // MARK: - JSON helpers

    static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.doubleValue }
        if let text = value as? String { return Double(text) }
        return nil
    }

    static func string(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.stringValue }
        return nil
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

// MARK: - PlanBuilder

/// Collects per-key sounds, lets a main key's sound win over a secondary key's, and picks
/// the `default` a converted pack falls back to
struct PlanBuilder {
    private var main: [String: ImportKeySounds] = [:]
    private var secondary: [String: ImportKeySounds] = [:]
    /// Order keys were first added in, so defaults are picked deterministically
    private var order: [String] = []
    var unmapped: [String] = []

    /// Most samples the picked default plays at random
    static let defaultVariations = 6

    mutating func add(_ key: ImportKeyName, _ sounds: ImportKeySounds) {
        guard !sounds.down.isEmpty || !sounds.up.isEmpty else { return }
        if !order.contains(key.name) { order.append(key.name) }
        if key.isSecondary {
            if secondary[key.name] == nil { secondary[key.name] = sounds }
        } else {
            main[key.name] = sounds
        }
    }

    /// The per-key sounds plus a `default`: the given one, or the samples letters use most
    func build(explicitDefault: [ImportSoundRef] = [], fallbackDefault: [ImportSoundRef] = []) -> [String: ImportKeySounds] {
        var sounds = main
        for (name, entry) in secondary where sounds[name] == nil { sounds[name] = entry }

        var fallback = ImportKeySounds()
        if !explicitDefault.isEmpty {
            fallback.down = explicitDefault
        } else {
            let letters = order.filter { $0.count == 1 && $0.first?.isLetter == true }
            let pool = letters.isEmpty ? order : letters
            fallback.down = Self.mostCommon(pool.compactMap { sounds[$0]?.down.first })
            if fallback.down.isEmpty { fallback.down = fallbackDefault }
        }
        let letters = order.filter { $0.count == 1 && $0.first?.isLetter == true }
        let pool = letters.isEmpty ? order : letters
        fallback.up = Self.mostCommon(pool.compactMap { sounds[$0]?.up.first })
        if !fallback.down.isEmpty || !fallback.up.isEmpty {
            sounds[KeyMapper.keyCodeNotFound] = fallback
        }
        return sounds
    }

    /// Up to `defaultVariations` refs, most used first, ties in first-seen order
    static func mostCommon(_ refs: [ImportSoundRef]) -> [ImportSoundRef] {
        var counts: [ImportSoundRef: Int] = [:]
        var firstSeen: [ImportSoundRef] = []
        for ref in refs {
            if counts[ref] == nil { firstSeen.append(ref) }
            counts[ref, default: 0] += 1
        }
        let ranked = firstSeen.enumerated().sorted { lhs, rhs in
            let (left, right) = (counts[lhs.element] ?? 0, counts[rhs.element] ?? 0)
            return left != right ? left > right : lhs.offset < rhs.offset
        }
        return ranked.prefix(defaultVariations).map(\.element)
    }
}
