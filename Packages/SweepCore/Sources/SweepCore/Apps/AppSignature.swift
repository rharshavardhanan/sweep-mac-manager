import Foundation
import Security

/// Reads an app's code signature without running it: its Team ID and the app groups it's entitled to.
public enum AppSignature {
    public static func read(path: String) -> (teamID: String?, groups: [String]) {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else {
            return (nil, [])
        }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation | kSecCSRequirementInformation)
        guard SecCodeCopySigningInformation(code, flags, &info) == errSecSuccess,
              let info = info as? [String: Any] else { return (nil, []) }
        let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        let groups = entitlements?["com.apple.security.application-groups"] as? [String] ?? []
        return (info[kSecCodeInfoTeamIdentifier as String] as? String, groups)
    }
}
