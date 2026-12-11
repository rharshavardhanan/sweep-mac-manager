import Darwin
import Foundation

public enum CandidateError: Error, Equatable, Sendable {
    case denied(PathGuard.Reason)
    case unresolvable(String)
    case missing(String)
}

/// One item a scanner proposes to clean up. It records which rule found it,
/// which app owns it (if known), and its identity at scan time. A scanner
/// can only *propose*; RemovalEngine re-checks everything before acting.
public struct CleanupCandidate: Sendable, Identifiable, Hashable {
    public let id: UUID
    public let snapshot: FileSnapshot
    public let ruleID: String
    public let ownerBundleID: String?

    /// The scan-time door: canonicalise, ask PathGuard, then record the
    /// identity. A protected or missing path never becomes a candidate.
    public static func make(path: String, ruleID: String, ownerBundleID: String? = nil,
                            guard pathGuard: PathGuard) throws -> CleanupCandidate {
        let canonical: CanonicalPath
        do { canonical = try CanonicalPath(path) } catch { throw CandidateError.unresolvable(path) }

        if case .denied(let reason) = pathGuard.check(canonical) { throw CandidateError.denied(reason) }

        do {
            let snapshot = try FileSnapshot.capture(canonical)
            return CleanupCandidate(id: UUID(), snapshot: snapshot, ruleID: ruleID, ownerBundleID: ownerBundleID)
        } catch CanonicalPathError.unresolvable(_, errno: ENOENT) {
            throw CandidateError.missing(path)
        } catch {
            throw CandidateError.unresolvable(path)
        }
    }
}
