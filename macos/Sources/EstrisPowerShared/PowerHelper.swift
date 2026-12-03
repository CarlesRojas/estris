import Foundation
import Security

/// What Estris and its power helper share: the helper's names, what it can be asked to do,
/// and who may talk to whom.
public enum PowerHelper {
    /// The app's bundle identifier, the only client the helper accepts.
    public static let appIdentifier = "com.carlesrojas.Estris"
    /// The helper's launchd label, Mach service name and code signing identifier.
    public static let identifier = "com.carlesrojas.Estris.PowerHelper"
    /// The launchd property list in `Contents/Library/LaunchDaemons`.
    public static let plistName = "\(identifier).plist"

    /// The code signing requirement for the other side of the connection: its identifier, and
    /// signed by the same team as this process. Ad-hoc builds (local, unsigned) have no team,
    /// so only the identifier is checked.
    public static func requirement(forPeer identifier: String) -> String {
        guard let team = ownTeam else { return "identifier \"\(identifier)\"" }
        return "identifier \"\(identifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }

    /// The team that signed this process, if any.
    private static var ownTeam: String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }
}

/// What the helper, running as root, does for Estris: keep the Mac awake with the lid closed
/// (`pmset disablesleep`) for a while, and stop. Stopping, or the time running out, puts the
/// Mac to sleep if the lid is closed by then.
@objc(EstrisPowerHelperProtocol)
public protocol PowerHelperProtocol {
    func keepAwakeOnLidClose(seconds: Double, reply: @escaping (Bool) -> Void)
    func stopKeepingAwakeOnLidClose(reply: @escaping (Bool) -> Void)
}
