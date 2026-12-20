import Foundation

/// Validates a specific section and records the ranges of editable values only.
/// Source bytes never leave the local read/commit operation.
struct AdvancedDocument {
    static let invalid = Problem(
        "Unrecognized or ambiguous configuration. Review the file in CrossOver or Steam.")
    static let protected = Problem(
        "Custom, managed or unrecognized launch options are protected. Review them in Steam.")
    let scope: AdvancedScope
    let subject: String
    private let text: String
    private let newline: String
    private var section: NSRange?
    private var header = ""
    private var slots = [String: (token: NSRange, line: NSRange)]()
    private var launch: SteamEvidence.LaunchSlot?
    private var modPrefix: String?
    private(set) var values = [String: String]()
    private(set) var fields: [AdvancedField] = []
    private(set) var notes = [String]()

    init(_ bytes: Data, scope: AdvancedScope, subject: String) throws {
        guard !bytes.isEmpty, !bytes.contains(0), let input = String(data: bytes, encoding: .utf8),
            Data(input.utf8) == bytes
        else { throw Self.invalid }
        text = input
        newline = input.contains("\r\n") ? "\r\n" : "\n"
        self.scope = scope
        self.subject = subject
        if scope == .launch {
            guard DiagnosticReport.number(subject) != nil, subject.first != "0",
                let slot = SteamEvidence.launchSlot(input, app: subject)
            else { throw Self.invalid }
            guard slot.close != nil else {
                throw Problem("This profile has no entry for the selected game. Check the account in Steam.")
            }
            var flags = slot.raw
            if ["1222680", "1846380"].contains(subject) {
                // Preserve a single, relative Frostbite data path byte for byte. The UI and
                // backup see only the additional flags, never the path or quoted prefix.
                let pattern =
                    #"(?i)^-datapath (?:ModData/[a-z0-9_-]{1,96}|\\"ModData/[a-z0-9 _-]{1,96}\\")(?= |$)"#
                if let match = flags.range(of: pattern, options: .regularExpression) {
                    modPrefix = String(flags[match])
                    let suffix = flags[match.upperBound...]
                    guard suffix.count != 1 else { throw Self.protected }
                    flags = String(suffix.dropFirst())
                    notes.append("The mod data path is protected. These flags follow the existing path.")
                }
            }
            guard AdvancedField.safeOptions(flags) else { throw Self.protected }
            launch = slot
            fields = scope.fields
            if slot.value != nil { values["LaunchOptions"] = flags }
            return
        }

        let registry = scope == .libraries
        if registry {
            guard input.hasPrefix("WINE REGISTRY Version 2" + newline),
                subject.range(
                    of: #"^[a-z0-9_ (.+-][a-z0-9_. ()+-]{0,125}\.exe$"#, options: .regularExpression) != nil,
                subject.utf8.allSatisfy({ $0 >= 32 && $0 <= 126 })
            else { throw Self.invalid }
            header = #"[Software\\Wine\\AppDefaults\\"# + subject + #"\\DllOverrides]"#
        } else {
            header = "[EnvironmentVariables]"
        }

        let string = input as NSString
        let whole = NSRange(location: 0, length: string.length)
        func find(_ pattern: String, in range: NSRange) throws -> [NSTextCheckingResult] {
            try NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .anchorsMatchLines])
                .matches(in: input, range: range)
        }
        let pattern = NSRegularExpression.escapedPattern(for: header)
        let headers = try find("^[ \\t]*" + pattern + #"[^\r\n]*"#, in: whole)
        guard headers.count <= 1 else { throw Self.invalid }
        if let hit = headers.first {
            let title = string.substring(with: hit.range).trimmingCharacters(in: .whitespaces)
            let suffix = title.dropFirst(header.count).trimmingCharacters(in: .whitespaces)
            guard suffix.isEmpty || (registry && suffix.allSatisfy(\.isNumber)) else { throw Self.invalid }
            let start = NSMaxRange(hit.range)
            let remaining = NSRange(location: start, length: string.length - start)
            let end = try find(#"^[ \t]*\["#, in: remaining).first?.range.location ?? string.length
            section = NSRange(location: start, length: end - start)
        } else {
            guard registry, input.utf8.last == 10 else { throw Self.invalid }
        }
        var custom = [String]()
        for field in scope.fields {
            if let section {
                let key = NSRegularExpression.escapedPattern(for: field.id)
                let head = registry ? #"^[ \t]*"\*?"# + key + #"(?:\.dll)?""# : #"^[ \t]*""# + key + #"""#
                let occurrences = try find(head, in: section)
                guard occurrences.count <= 1 else { throw Self.invalid }
                if let occurrence = occurrences.first {
                    let exact = #"^[ \t]*""# + key + #""[ \t]*=[ \t]*"([^"\r\n]*)"[ \t]*$"#
                    guard let match = try find(exact, in: section).first,
                        match.range.location == occurrence.range.location
                    else {
                        custom.append(field.name)
                        continue
                    }
                    let token = match.range(at: 1)
                    let original = string.substring(with: token)
                    let value = registry && original.isEmpty ? "disabled" : original
                    guard field.valid(value), !(registry && original == "disabled") else {
                        custom.append(field.name)
                        continue
                    }
                    slots[field.id] = (token, string.lineRange(for: match.range))
                    values[field.id] = value
                }
            }
            fields.append(field)
        }
        guard !fields.isEmpty else { throw Self.invalid }
        if !custom.isEmpty {
            notes.append("Existing custom settings stay untouched (\(custom.joined(separator: ", "))).")
        }
    }

    func encoded(_ next: [String: String]) throws -> Data {
        guard next.allSatisfy({ key, value in fields.contains { $0.id == key && $0.valid(value) } }) else {
            throw Self.invalid
        }
        let bytes: Data
        if let launch {
            bytes = try steamBytes(launch, value: next["LaunchOptions"])
        } else {
            let registry = scope == .libraries
            let target = NSMutableString(string: text)
            var edits = [(NSRange, String)]()
            var additions = [String]()
            for field in fields where values[field.id] != next[field.id] {
                let key = field.id
                if let value = next[key] {
                    let token = registry && value == "disabled" ? "" : value
                    if let position = slots[key] {
                        edits.append((position.token, token))
                    } else {
                        let separator = registry ? "=" : " = "
                        additions.append("\"\(key)\"\(separator)\"\(token)\"" + newline)
                    }
                } else if let position = slots[key] {
                    edits.append((position.line, ""))
                }
            }
            if !additions.isEmpty {
                let at = section.map(NSMaxRange) ?? target.length
                guard at > 0, target.character(at: at - 1) == 10 else { throw Self.invalid }
                let prefix = section == nil ? header + newline : ""
                edits.append((NSRange(location: at, length: 0), prefix + additions.joined()))
            }
            for (range, value) in edits.sorted(by: { $0.0.location > $1.0.location }) {
                target.replaceCharacters(in: range, with: value)
            }
            // An empty generated section has no timestamp, metadata or unrelated entries.
            // Existing Wine sections, including those rewritten by Wine, keep their metadata.
            let emptyHeader = header + newline
            if registry && next.isEmpty && !values.isEmpty && target.hasSuffix(emptyHeader) {
                target.deleteCharacters(
                    in: NSRange(
                        location: target.length - (emptyHeader as NSString).length,
                        length: (emptyHeader as NSString).length))
            }
            bytes = Data((target as String).utf8)
        }
        let check = try Self(bytes, scope: scope, subject: subject)
        guard check.values == next, check.fields == fields, check.modPrefix == modPrefix else {
            throw Self.invalid
        }
        return bytes
    }

    private func steamBytes(_ slot: SteamEvidence.LaunchSlot, value: String?) throws -> Data {
        var raw = Array(text.utf8)
        if let pair = slot.value, let key = slot.keyStart {
            if let value {
                let original = modPrefix.map { $0 + (value.isEmpty ? "" : " ") } ?? ""
                raw.replaceSubrange(pair, with: (original + value).utf8)
            } else {
                guard modPrefix == nil else { throw Self.protected }
                // Only undo a key inserted by this editor, never an arbitrary surrounding line.
                let lineStart = (raw[..<key].lastIndex(of: 10).map { $0 + 1 }) ?? 0
                let end = pair.upperBound + 1
                if raw[lineStart..<key].allSatisfy({ $0 == 9 || $0 == 32 }),
                    raw[end...].starts(with: newline.utf8)
                {
                    raw.removeSubrange(lineStart..<(end + newline.utf8.count))
                } else {
                    guard end < raw.count, raw[end] == 32 else { throw Self.invalid }
                    raw.removeSubrange(key...end)
                }
            }
        } else if let close = slot.close, let value {
            let start = (raw[..<close].lastIndex(of: 10).map { $0 + 1 }) ?? 0
            let indent = raw[start..<close]
            let pair = "\"LaunchOptions\"\t\t\"\(value)\""
            if indent.allSatisfy({ $0 == 9 || $0 == 32 }) {
                raw.insert(
                    contentsOf: (String(decoding: indent, as: UTF8.self) + "\t" + pair + newline).utf8,
                    at: start)
            } else {
                raw.insert(contentsOf: (pair + " ").utf8, at: close)
            }
        }
        return Data(raw)
    }
}
