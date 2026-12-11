import Foundation

/// The only door to the network. Every request names the feature it is for, and the gate asks the user's switch
/// for that feature first: with the switch off it refuses before any request exists. It only GETs https URLs, with
/// an ephemeral session (no cookies, no cache, nothing written to disk), and never sends a body.
public actor NetworkGate {
    public enum Feature: String, Sendable, CaseIterable {
        /// Read Sparkle update feeds (`SUFeedURL`) of installed apps.
        case sparkleFeeds
        /// Ask VirusTotal about a file, by its SHA-256 only. Needs the user's own API key.
        case virusTotal
        /// Run `softwareupdate -l`, which asks Apple's servers for pending macOS updates.
        case softwareUpdate
    }

    public enum Refusal: Error, Equatable {
        case featureOff, notHTTPS, badStatus(Int), tooLarge
    }

    /// Feeds are a few hundred kilobytes at most; anything bigger isn't a feed.
    static let maxBytes = 5_000_000

    private let isOn: @Sendable (Feature) -> Bool
    private var session: URLSession?

    public init(isOn: @escaping @Sendable (Feature) -> Bool) {
        self.isOn = isOn
    }

    /// `headers` carries a feature's credentials (VirusTotal's key) and nothing about the user or the Mac.
    public func get(_ url: URL, for feature: Feature, headers: [String: String] = [:]) async throws -> Data {
        guard isOn(feature) else { throw Refusal.featureOff }
        guard url.scheme?.lowercased() == "https" else { throw Refusal.notHTTPS }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await openSession().data(for: request)
        // A redirect may have left https; the app's App Transport Security also blocks that, this checks it here too.
        guard response.url?.scheme?.lowercased() == "https" else { throw Refusal.notHTTPS }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Refusal.badStatus(status) }
        guard data.count <= Self.maxBytes else { throw Refusal.tooLarge }
        return data
    }

    /// Pending macOS updates, from `softwareupdate -l`. That tool talks to Apple itself, so it is behind a switch
    /// here like every other request.
    public func pendingSystemUpdates() async throws -> [String] {
        guard isOn(.softwareUpdate) else { throw Refusal.featureOff }
        return SoftwareUpdate.titles(ExternalCommand.output("/usr/sbin/softwareupdate", ["--list"]) ?? "")
    }

    /// Made on first use, so a gate whose switches stay off never creates a session at all.
    private func openSession() -> URLSession {
        if let session { return session }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let made = URLSession(configuration: configuration)
        session = made
        return made
    }
}

/// Reads `softwareupdate --list`.
public enum SoftwareUpdate {
    /// "macOS Tahoe 27.3 (27D5)" for each `* Label:` block's `Title:` and `Version:`.
    public static func titles(_ text: String) -> [String] {
        text.matches(of: /Title:\s*([^,\n]+),\s*Version:\s*([^,\n]+)/).map {
            "\($0.1.trimmingCharacters(in: .whitespaces)) \($0.2.trimmingCharacters(in: .whitespaces))"
        }
    }
}
