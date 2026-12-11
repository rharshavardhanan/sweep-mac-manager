import Foundation

/// Something set to run, or to load into an app, without the user opening it: the places malware hides to survive
/// a restart. Sweep only lists these; quarantining one is a separate, reviewed action.
public struct PersistenceItem: Sendable, Identifiable, Hashable {
    public enum Source: String, Sendable, Hashable, CaseIterable {
        case userAgent, systemAgent, systemDaemon, cron, shellStartup, safariExtension, browserExtension
        case profile, systemExtension, authorizationPlugin, quickLookPlugin, spotlightImporter

        public var title: String {
            switch self {
            case .userAgent: "Your launch agents"
            case .systemAgent: "Launch agents for all users"
            case .systemDaemon: "Launch daemons"
            case .cron: "Scheduled jobs (cron)"
            case .shellStartup: "Shell startup files"
            case .safariExtension: "Safari extensions"
            case .browserExtension: "Browser extensions"
            case .profile: "Configuration profiles"
            case .systemExtension: "System extensions"
            case .authorizationPlugin: "Login window plug-ins"
            case .quickLookPlugin: "Quick Look plug-ins"
            case .spotlightImporter: "Spotlight importers"
            }
        }
    }

    /// Reasons to look closer. None of them alone means malware.
    public enum Flag: String, Sendable, Hashable, CaseIterable {
        case unsigned, adHoc, invalidSignature, binaryMissing, oddLocation, alwaysRestarts
        case pipesDownloadToShell, setsDYLD, longBase64, broadPermissions

        public var title: String {
            switch self {
            case .unsigned: "Not signed by any developer"
            case .adHoc: "Signed without a developer certificate"
            case .invalidSignature: "Changed after it was signed"
            case .binaryMissing: "The program it runs is gone"
            case .oddLocation: "Runs from a hidden or temporary folder"
            case .alwaysRestarts: "Restarts itself whenever it stops, and isn't signed"
            case .pipesDownloadToShell: "Downloads something and runs it straight away"
            case .setsDYLD: "Injects code into other programs (DYLD_ variable)"
            case .longBase64: "Contains a long encoded blob"
            case .broadPermissions: "Can read or change every website you visit"
            }
        }
    }

    public let source: Source
    /// The label, extension or file name.
    public let name: String
    /// The file that sets it up: a plist, a manifest, a shell file. Empty for items that only exist in a command's output.
    public let path: String
    /// The program it runs, when there is one.
    public let program: String?
    public let signature: CodeSignature?
    /// The app it belongs to, when Sweep can tell.
    public let owner: String?
    public let flags: [Flag]
    /// Extra facts shown in the inspector, such as a cron line or a manifest's permissions.
    public let details: [String]

    public var id: String { "\(source.rawValue):\(path):\(name)" }
}

/// Text and file parsers, kept apart from the audit so each can be tested from captured output.
public enum PersistenceParsers {
    /// A launchd plist's label, program and arguments, and whether launchd restarts it whenever it exits.
    public struct LaunchJob: Sendable, Equatable {
        public let label: String?
        public let arguments: [String]
        public let keepAlive: Bool
        public let disabled: Bool

        /// The file that really runs: the script when the program is an interpreter such as `/bin/sh` or `python3`.
        public var program: String? {
            guard let first = arguments.first else { return nil }
            let name = (first as NSString).lastPathComponent
            let interpreters: Set = ["sh", "bash", "zsh", "dash", "python", "python3", "perl", "ruby", "osascript", "node", "env"]
            if interpreters.contains(name), let script = arguments.dropFirst().first(where: { $0.hasPrefix("/") }) {
                return script
            }
            return first
        }
    }

    public static func launchJob(_ plist: [String: Any]) -> LaunchJob {
        var arguments = plist["ProgramArguments"] as? [String] ?? []
        if let program = plist["Program"] as? String {
            if arguments.isEmpty { arguments = [program] } else { arguments[0] = program }
        }
        // KeepAlive is either a plain yes/no or a dictionary of conditions; a dictionary still means "restart it".
        let keepAlive = (plist["KeepAlive"] as? Bool) ?? (plist["KeepAlive"] is [String: Any])
        return LaunchJob(label: plist["Label"] as? String, arguments: arguments, keepAlive: keepAlive,
                         disabled: plist["Disabled"] as? Bool ?? false)
    }

    /// Each scheduled line of `crontab -l`, without comments, blank lines or variable settings.
    public static func cronJobs(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { line in
            guard !line.isEmpty, !line.hasPrefix("#") else { return false }
            // `NAME=value` lines set variables; a job starts with five time fields or an @word.
            if line.hasPrefix("@") { return true }
            return line.first.map { $0.isNumber || $0 == "*" } ?? false
        }
    }

    /// Warning signs in a shell startup file such as `.zshrc`.
    public static func shellFlags(_ text: String) -> [PersistenceItem.Flag] {
        var flags: [PersistenceItem.Flag] = []
        let lines = text.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
        let code = lines.joined(separator: "\n")
        if code.contains(/(curl|wget)[^\n|]*\|\s*(sudo\s+)?(ba|z|da)?sh\b/) { flags.append(.pipesDownloadToShell) }
        if code.contains(/\bDYLD_[A-Z_]+\s*=/) { flags.append(.setsDYLD) }
        if code.contains(/[A-Za-z0-9+\/]{200,}={0,2}/) { flags.append(.longBase64) }
        return flags
    }

    /// Profile identifiers from `profiles list`.
    public static func profiles(_ text: String) -> [String] {
        text.matches(of: /profileIdentifier:\s*(\S+)/).map { String($0.1) }
    }

    /// One row of `systemextensionsctl list`: who made it, its bundle ID, its name and its state.
    public struct SystemExtension: Sendable, Equatable {
        public let teamID: String
        public let bundleID: String
        public let name: String
        public let state: String
    }

    public static func systemExtensions(_ text: String) -> [SystemExtension] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            // enabled, active, teamID, "bundleID (version)", name, "[state]"
            guard columns.count >= 6, columns[2].count == 10 || columns[2] == "-" else { return nil }
            let bundleID = columns[3].split(separator: " ").first.map(String.init) ?? columns[3]
            return SystemExtension(teamID: columns[2], bundleID: bundleID, name: columns[4],
                                   state: columns[5].trimmingCharacters(in: CharacterSet(charactersIn: "[]")))
        }
    }

    /// A browser extension's name and the permissions in its manifest that reach every site or the browser itself.
    public struct BrowserExtension: Sendable, Equatable {
        public let name: String
        public let broadPermissions: [String]
    }

    static let broad: Set = ["<all_urls>", "*://*/*", "http://*/*", "https://*/*", "debugger", "nativeMessaging", "proxy",
                             "webRequestBlocking", "management"]

    /// Reads a Chrome, Brave or Edge `manifest.json`. `messages` resolves a `__MSG_name__` title from `_locales`.
    public static func chromeExtension(manifest: Data, messages: Data?) -> BrowserExtension? {
        guard let json = try? JSONSerialization.jsonObject(with: manifest) as? [String: Any] else { return nil }
        var name = json["name"] as? String ?? "Unnamed extension"
        if let key = name.firstMatch(of: /^__MSG_(.+)__$/)?.1, let messages,
           let table = try? JSONSerialization.jsonObject(with: messages) as? [String: Any] {
            let entry = table.first { $0.key.caseInsensitiveCompare(String(key)) == .orderedSame }?.value as? [String: Any]
            name = entry?["message"] as? String ?? name
        }
        let asked = (json["permissions"] as? [Any] ?? []) + (json["host_permissions"] as? [Any] ?? [])
            + ((json["content_scripts"] as? [[String: Any]] ?? []).flatMap { $0["matches"] as? [Any] ?? [] })
        let found = Set(asked.compactMap { $0 as? String }).filter { broad.contains($0) }
        return BrowserExtension(name: name, broadPermissions: found.sorted())
    }

    /// Firefox's `extensions.json`: the add-ons the user installed, not Firefox's built-in ones.
    public static func firefoxExtensions(_ data: Data) -> [BrowserExtension] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let addons = json["addons"] as? [[String: Any]] else { return [] }
        return addons.compactMap { addon in
            guard addon["location"] as? String == "app-profile", addon["type"] as? String == "extension" else { return nil }
            let name = (addon["defaultLocale"] as? [String: Any])?["name"] as? String ?? addon["id"] as? String ?? "Unnamed"
            let permissions = addon["userPermissions"] as? [String: Any] ?? [:]
            let asked = (permissions["permissions"] as? [String] ?? []) + (permissions["origins"] as? [String] ?? [])
            return BrowserExtension(name: name, broadPermissions: Set(asked).filter { broad.contains($0) }.sorted())
        }
    }

    /// A program in `/tmp`, `/Users/Shared` or any hidden folder: places installers don't put real software.
    /// Inside `home`, only the part after it counts, so a fixture's home under /private/tmp is judged like a real one.
    public static func isOddLocation(_ path: String, home: String) -> Bool {
        func hidden(_ path: String) -> Bool {
            path.split(separator: "/").dropLast().contains { $0.hasPrefix(".") && $0 != "." && $0 != ".." }
        }
        if path.hasPrefix(home + "/") { return hidden(String(path.dropFirst(home.count))) }
        let temporary = ["/tmp/", "/private/tmp/", "/private/var/tmp/", "/var/tmp/", "/users/shared/"]
        return temporary.contains { path.lowercased().hasPrefix($0) } || hidden(path)
    }
}

