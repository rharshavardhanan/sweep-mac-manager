import Foundation

/// The system's own list of login and background items (Background Task Management), as `sfltool dumpbtm` prints
/// it. That tool needs root, so the helper runs it and Sweep parses the text here.
public enum BackgroundTaskRecords {
    public struct Record: Sendable, Hashable, Identifiable {
        public let name: String
        public let developer: String?
        public let teamID: String?
        /// "app", "login item", "agent", "daemon", "legacy agent" and so on, as the tool calls it.
        public let type: String
        public let enabled: Bool
        public let identifier: String?
        public let bundleID: String?
        public let path: String?
        public var id: String { (identifier ?? name) + "|" + (path ?? "") }
    }

    /// Each record is a `#N:` heading followed by `Key: value` lines; records of other users' sections are kept too.
    public static func parse(_ text: String) -> [Record] {
        var records: [Record] = []
        var fields: [String: String] = [:]
        func flush() {
            defer { fields = [:] }
            guard let name = fields["Name"], let type = fields["Type"] else { return }
            let disposition = fields["Disposition"] ?? ""
            let url = fields["URL"].flatMap { URL(string: $0) }.map(\.path)
            records.append(Record(
                name: name, developer: fields["Developer Name"].flatMap(Self.known),
                teamID: fields["Team Identifier"].flatMap(Self.known),
                type: type.replacing(/\s*\(0x[0-9a-f]+\)$/, with: ""),
                enabled: disposition.contains("enabled") && !disposition.contains("disabled"),
                identifier: fields["Identifier"], bundleID: fields["Bundle Identifier"].flatMap(Self.known),
                path: fields["Executable Path"].flatMap(Self.known) ?? url))
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.wholeMatch(of: /#\d+:/) != nil || trimmed.hasPrefix("=====") {
                flush()
            } else if let colon = trimmed.firstIndex(of: ":") {
                let key = String(trimmed[..<colon])
                let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if fields[key] == nil, !key.isEmpty { fields[key] = value }
            }
        }
        flush()
        return records
    }

    /// The tool writes "(null)" for unknown values.
    private static func known(_ value: String) -> String? { value.isEmpty || value == "(null)" ? nil : value }
}
