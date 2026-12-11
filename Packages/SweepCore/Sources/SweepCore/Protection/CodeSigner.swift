import Foundation
import Security

/// Who signed a program, read from its code signature on disk. Never runs the program, and every check passes
/// `kSecCSNoNetworkAccess`, so asking "is this notarized?" never contacts Apple.
public struct CodeSignature: Sendable, Equatable, Hashable {
    public enum Kind: String, Sendable, Hashable {
        /// Part of macOS, signed by Apple itself.
        case apple
        case appStore
        case developerID
        /// Signed with some other certificate, such as a development one.
        case otherCertificate
        /// Signed without a certificate: anyone could have made it.
        case adHoc
        case unsigned
        /// Has a signature that no longer matches the program: it was changed after signing.
        case invalid
    }

    public let kind: Kind
    public let teamID: String?
    public let signingID: String?
    /// A notarization ticket is stapled or already known to this Mac. Nil when that can't apply (unsigned, Apple's own).
    public let notarized: Bool?

    public var title: String {
        switch kind {
        case .apple: "Apple"
        case .appStore: "App Store"
        case .developerID: teamID.map { "Developer ID (\($0))" } ?? "Developer ID"
        case .otherCertificate: teamID.map { "Certificate (\($0))" } ?? "Certificate"
        case .adHoc: "Ad-hoc, no developer"
        case .unsigned: "Not signed"
        case .invalid: "Signature broken"
        }
    }
}

public enum CodeSigner {
    private static let offline: SecCSFlags = .noNetworkAccess

    /// The signature of the program, app or bundle at `path`. Nil when nothing is there.
    public static func signature(of path: String) -> CodeSignature? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return nil }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else {
            return CodeSignature(kind: .unsigned, teamID: nil, signingID: nil, notarized: nil)
        }
        let validity = SecStaticCodeCheckValidity(code, offline, nil)
        if validity == errSecCSUnsigned {
            return CodeSignature(kind: .unsigned, teamID: nil, signingID: nil, notarized: nil)
        }
        var info: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        let dictionary = info as? [String: Any] ?? [:]
        let teamID = dictionary[kSecCodeInfoTeamIdentifier as String] as? String
        let signingID = dictionary[kSecCodeInfoIdentifier as String] as? String
        guard validity == errSecSuccess else {
            return CodeSignature(kind: .invalid, teamID: teamID, signingID: signingID, notarized: nil)
        }
        let flags = (dictionary[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        if flags & SecCodeSignatureFlags.adhoc.rawValue != 0 {
            return CodeSignature(kind: .adHoc, teamID: nil, signingID: signingID, notarized: nil)
        }
        let kind: CodeSignature.Kind =
            satisfies(code, "anchor apple") ? .apple
            : satisfies(code, "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9]") ? .appStore
            : satisfies(code, "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13]") ? .developerID
            : .otherCertificate
        let notarized: Bool? = kind == .developerID ? satisfies(code, "notarized") : nil
        return CodeSignature(kind: kind, teamID: teamID, signingID: signingID, notarized: notarized)
    }

    private static func satisfies(_ code: SecStaticCode, _ text: String) -> Bool {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else { return false }
        return SecStaticCodeCheckValidity(code, offline, requirement) == errSecSuccess
    }
}
