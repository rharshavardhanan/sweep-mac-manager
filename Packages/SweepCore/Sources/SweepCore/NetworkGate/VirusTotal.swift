import Foundation

/// VirusTotal's opinion of a file, asked by its SHA-256 only. The file itself is never uploaded, and nothing else
/// about it (name, path, origin) is sent. Off by default; needs the user's own API key, kept in the Keychain.
public enum VirusTotal {
    public enum Verdict: Sendable, Equatable {
        /// How many of VirusTotal's engines called it malicious or suspicious, out of how many looked.
        case known(malicious: Int, suspicious: Int, engines: Int)
        /// VirusTotal has never seen a file with this hash.
        case unknown
    }

    public enum Problem: Error, Equatable {
        case notAHash, badKey, rateLimited, unreadableAnswer
    }

    /// The only URL Sweep ever asks VirusTotal for: the hash and nothing else.
    public static func url(sha256: String) -> URL? {
        guard sha256.wholeMatch(of: /[0-9a-fA-F]{64}/) != nil else { return nil }
        return URL(string: "https://www.virustotal.com/api/v3/files/" + sha256.lowercased())
    }

    /// A link the user can open in their browser to read the full report.
    public static func reportPage(sha256: String) -> URL? {
        URL(string: "https://www.virustotal.com/gui/file/" + sha256.lowercased())
    }

    public static func lookup(sha256: String, key: String, gate: NetworkGate) async throws -> Verdict {
        guard let url = url(sha256: sha256) else { throw Problem.notAHash }
        do {
            return try parse(await gate.get(url, for: .virusTotal, headers: ["x-apikey": key]))
        } catch NetworkGate.Refusal.badStatus(404) {
            return .unknown
        } catch NetworkGate.Refusal.badStatus(401), NetworkGate.Refusal.badStatus(403) {
            throw Problem.badKey
        } catch NetworkGate.Refusal.badStatus(429) {
            throw Problem.rateLimited
        }
    }

    static func parse(_ data: Data) throws -> Verdict {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let attributes = (json["data"] as? [String: Any])?["attributes"] as? [String: Any],
              let stats = attributes["last_analysis_stats"] as? [String: Int] else { throw Problem.unreadableAnswer }
        return .known(malicious: stats["malicious"] ?? 0, suspicious: stats["suspicious"] ?? 0,
                      engines: stats.values.reduce(0, +))
    }
}
