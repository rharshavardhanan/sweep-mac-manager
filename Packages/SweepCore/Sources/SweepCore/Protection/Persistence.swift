import Foundation

/// The persistence audit: everything set to start or load on its own, with who signed it and what looks wrong.
/// Read-only. It never loads, unloads or changes an item.
public enum Persistence {
    /// - Parameters:
    ///   - home: the home folder (a fixture's, in tests).
    ///   - systemLibrary: `/Library` on the Mac, or the fixture's stand-in.
    ///   - runCommands: also ask `crontab`, `profiles`, `systemextensionsctl` and `pluginkit`, which only describe the
    ///     real Mac, so a fixture run leaves them out.
    @concurrent public static func audit(home: String, systemLibrary: String, runCommands: Bool) async -> [PersistenceItem] {
        var items = launchItems(in: home + "/Library/LaunchAgents", source: .userAgent, home: home)
        items += launchItems(in: systemLibrary + "/LaunchAgents", source: .systemAgent, home: home)
        items += launchItems(in: systemLibrary + "/LaunchDaemons", source: .systemDaemon, home: home)
        items += shellStartupFiles(home: home)
        items += browserExtensions(home: home)
        items += authorizationPlugins(systemLibrary: systemLibrary)
        if runCommands {
            items += cronJobs()
            items += profiles()
            items += systemExtensions()
            items += await pluginExtensions(home: home)
        }
        return items.sorted { ($0.source.rawValue, $0.name.lowercased()) < ($1.source.rawValue, $1.name.lowercased()) }
    }

    // MARK: Launch agents and daemons

    static func launchItems(in folder: String, source: PersistenceItem.Source, home: String) -> [PersistenceItem] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return [] }
        return names.filter { $0.hasSuffix(".plist") }.sorted().compactMap { name in
            let path = folder + "/" + name
            // A symlinked plist is listed by its own path; Sweep never follows it to read another file.
            guard let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey]),
                  values.isSymbolicLink != true, values.isRegularFile == true,
                  let data = FileManager.default.contents(atPath: path),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
            let job = PersistenceParsers.launchJob(plist)
            let program = job.program
            let signature = program.flatMap(CodeSigner.signature(of:))
            var flags = signatureFlags(signature)
            if program != nil, signature == nil { flags.append(.binaryMissing) }
            if let program, PersistenceParsers.isOddLocation(program, home: home) { flags.append(.oddLocation) }
            if job.keepAlive, [.unsigned, .adHoc, .invalid].contains(signature?.kind) { flags.append(.alwaysRestarts) }
            var details = job.arguments.isEmpty ? [] : ["Runs: " + job.arguments.joined(separator: " ")]
            if job.keepAlive { details.append("Restarted by macOS whenever it stops") }
            if job.disabled { details.append("Marked disabled in its plist") }
            return PersistenceItem(source: source, name: job.label ?? (name as NSString).deletingPathExtension, path: path,
                                   program: program, signature: signature, owner: program.flatMap(appBundle(containing:)),
                                   flags: flags, details: details)
        }
    }

    static func signatureFlags(_ signature: CodeSignature?) -> [PersistenceItem.Flag] {
        switch signature?.kind {
        case .unsigned: [.unsigned]
        case .adHoc: [.adHoc]
        case .invalid: [.invalidSignature]
        default: []
        }
    }

    /// The `.app` a program sits inside, if any.
    static func appBundle(containing path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    // MARK: Shell, cron, profiles, system extensions

    static func shellStartupFiles(home: String) -> [PersistenceItem] {
        [".zshenv", ".zprofile", ".zshrc", ".zlogin", ".bash_profile", ".bashrc", ".profile"].compactMap { name in
            let path = home + "/" + name
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
            return PersistenceItem(source: .shellStartup, name: name, path: path, program: nil, signature: nil, owner: nil,
                                   flags: PersistenceParsers.shellFlags(text), details: ["Runs each time a Terminal window opens"])
        }
    }

    static func cronJobs() -> [PersistenceItem] {
        guard let text = ExternalCommand.output("/usr/bin/crontab", ["-l"]) else { return [] }
        return PersistenceParsers.cronJobs(text).map { line in
            PersistenceItem(source: .cron, name: line, path: "", program: nil, signature: nil, owner: nil,
                            flags: PersistenceParsers.shellFlags(line), details: ["crontab line: " + line])
        }
    }

    static func profiles() -> [PersistenceItem] {
        guard let text = ExternalCommand.output("/usr/bin/profiles", ["list"]) else { return [] }
        return PersistenceParsers.profiles(text).map { id in
            PersistenceItem(source: .profile, name: id, path: "", program: nil, signature: nil, owner: nil, flags: [],
                            details: ["Can change system settings. Review in System Settings › General › Device Management."])
        }
    }

    static func systemExtensions() -> [PersistenceItem] {
        guard let text = ExternalCommand.output("/usr/bin/systemextensionsctl", ["list"]) else { return [] }
        return PersistenceParsers.systemExtensions(text).map { ext in
            PersistenceItem(source: .systemExtension, name: ext.name, path: "", program: nil, signature: nil,
                            owner: nil, flags: [], details: ["\(ext.bundleID) · team \(ext.teamID) · \(ext.state)"])
        }
    }

    // MARK: Plug-ins and extensions

    static func authorizationPlugins(systemLibrary: String) -> [PersistenceItem] {
        let folder = systemLibrary + "/Security/SecurityAgentPlugins"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return [] }
        return names.sorted().compactMap { name in
            let path = folder + "/" + name
            let signature = CodeSigner.signature(of: path)
            guard signature?.kind != .apple else { return nil }
            return PersistenceItem(source: .authorizationPlugin, name: name, path: path, program: path, signature: signature,
                                   owner: nil, flags: signatureFlags(signature),
                                   details: ["Loads into the login window and can see your password"])
        }
    }

    static func pluginExtensions(home: String) async -> [PersistenceItem] {
        await Extensions.list(home: home).compactMap { ext in
            let source: PersistenceItem.Source
            switch ext.point {
            case .safari: source = .safariExtension
            case .quickLook: source = .quickLookPlugin
            case .spotlight: source = .spotlightImporter
            case .prefPane, .internetPlugin: return nil
            }
            let signature = CodeSigner.signature(of: ext.owner ?? ext.path)
            return PersistenceItem(source: source, name: ext.name, path: ext.path, program: nil, signature: signature,
                                   owner: ext.owner, flags: signatureFlags(signature), details: [ext.bundleID])
        }
    }

    static func browserExtensions(home: String) -> [PersistenceItem] {
        let support = home + "/Library/Application Support/"
        var items: [PersistenceItem] = []
        for (browser, folder) in [("Chrome", "Google/Chrome"), ("Brave", "BraveSoftware/Brave-Browser"), ("Edge", "Microsoft Edge")] {
            let root = support + folder
            let profiles = (try? FileManager.default.contentsOfDirectory(atPath: root))?
                .filter { $0 == "Default" || $0.hasPrefix("Profile ") }.sorted() ?? []
            for profile in profiles {
                let extensions = root + "/" + profile + "/Extensions"
                for id in (try? FileManager.default.contentsOfDirectory(atPath: extensions))?.sorted() ?? [] where !id.hasPrefix(".") {
                    guard let version = (try? FileManager.default.contentsOfDirectory(atPath: extensions + "/" + id))?
                            .filter({ !$0.hasPrefix(".") }).max() else { continue }
                    let folder = extensions + "/" + id + "/" + version
                    guard let manifest = FileManager.default.contents(atPath: folder + "/manifest.json") else { continue }
                    let locale = ((try? JSONSerialization.jsonObject(with: manifest)) as? [String: Any])?["default_locale"] as? String ?? "en"
                    let messages = FileManager.default.contents(atPath: folder + "/_locales/\(locale)/messages.json")
                    guard let ext = PersistenceParsers.chromeExtension(manifest: manifest, messages: messages) else { continue }
                    items.append(browserItem(ext, browser: browser, profile: profile, path: folder + "/manifest.json"))
                }
            }
        }
        let firefox = support + "Firefox/Profiles"
        for profile in (try? FileManager.default.contentsOfDirectory(atPath: firefox))?.sorted() ?? [] {
            let path = firefox + "/" + profile + "/extensions.json"
            guard let data = FileManager.default.contents(atPath: path) else { continue }
            items += PersistenceParsers.firefoxExtensions(data).map { browserItem($0, browser: "Firefox", profile: profile, path: path) }
        }
        return items
    }

    private static func browserItem(_ ext: PersistenceParsers.BrowserExtension, browser: String, profile: String,
                                     path: String) -> PersistenceItem {
        var details = ["\(browser) · \(profile)"]
        if !ext.broadPermissions.isEmpty { details.append("Asks for: " + ext.broadPermissions.joined(separator: ", ")) }
        return PersistenceItem(source: .browserExtension, name: ext.name, path: path, program: nil, signature: nil,
                               owner: browser, flags: ext.broadPermissions.isEmpty ? [] : [.broadPermissions], details: details)
    }
}
