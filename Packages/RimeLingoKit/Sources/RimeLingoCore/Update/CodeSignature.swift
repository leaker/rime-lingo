public import Foundation
import Security

/// What a code signature says about a bundle or the running process.
public struct SignatureInfo: Equatable, Sendable {
    /// The signature, every nested code and all sealed resources are intact.
    public var isValid: Bool
    /// Signed with a Developer ID Application certificate of RimeLingo's team.
    public var satisfiesDeveloperID: Bool
    public var teamID: String?
    public var bundleID: String?
    public var version: String?
    public var build: Int?

    public init(isValid: Bool, satisfiesDeveloperID: Bool, teamID: String? = nil, bundleID: String? = nil,
                version: String? = nil, build: Int? = nil) {
        self.isValid = isValid
        self.satisfiesDeveloperID = satisfiesDeveloperID
        self.teamID = teamID
        self.bundleID = bundleID
        self.version = version
        self.build = build
    }

    public static let unsigned = SignatureInfo(isValid: false, satisfiesDeveloperID: false)
}

public protocol CodeSignatureEvaluating: Sendable {
    /// Full static validation of a bundle on disk, nested code included.
    func evaluate(bundle: URL) -> SignatureInfo
    /// The signature of the process asking.
    func evaluateRunningProcess() -> SignatureInfo
}

/// Security.framework implementation.
public struct SecCodeSignatureEvaluator: CodeSignatureEvaluating {
    /// Code the bundle seal covers only as resources; checked on its own as well.
    static let nestedCode = ["Contents/Applications/RimeLingo Settings.app", "Contents/Helpers/rimelingo"]

    /// How much `evaluate(bundle:)` checks. The updater keeps the default.
    public enum Depth: Sendable {
        /// Everything, and nothing in the bundle that a signature does not account for.
        case strict
        /// Every architecture, all nested code and all sealed resources, without the
        /// strict rules. For a copy the user just moved by hand or with the installer:
        /// Finder metadata on it is not a reason to call it damaged.
        case complete
    }

    public var depth: Depth

    public init(depth: Depth = .strict) { self.depth = depth }

    private var flags: UInt32 {
        switch depth {
        case .strict: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate
        case .complete: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode
        }
    }

    public func evaluate(bundle: URL) -> SignatureInfo {
        var info = Self.evaluate(path: bundle, flags: flags)
        for relative in Self.nestedCode {
            let nested = bundle.appendingPathComponent(relative)
            guard FileManager.default.fileExists(atPath: nested.path) else { continue }
            let inner = Self.evaluate(path: nested, flags: flags)
            info.isValid = info.isValid && inner.isValid
            info.satisfiesDeveloperID = info.satisfiesDeveloperID && inner.satisfiesDeveloperID
        }
        return info
    }

    public func evaluateRunningProcess() -> SignatureInfo {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return .unsigned }
        let valid = SecCodeCheckValidity(code, [], nil) == errSecSuccess
        let developerID = Self.requirement.map { SecCodeCheckValidity(code, [], $0) == errSecSuccess } ?? false
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else {
            return SignatureInfo(isValid: valid, satisfiesDeveloperID: valid && developerID)
        }
        var info = Self.describe(staticCode)
        info.isValid = valid
        info.satisfiesDeveloperID = valid && developerID
        return info
    }

    /// A quick answer for display: the requirement is checked without hashing resources.
    public static func isDeveloperIDSigned(_ bundle: URL) -> Bool {
        evaluate(path: bundle, flags: kSecCSDoNotValidateResources).satisfiesDeveloperID
    }

    private static var requirement: SecRequirement? {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(UpdateConfiguration.developerIDRequirement as CFString, [], &requirement) == errSecSuccess
        else { return nil }
        return requirement
    }

    private static func evaluate(path: URL, flags raw: UInt32) -> SignatureInfo {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(path as CFURL, [], &code) == errSecSuccess, let code else { return .unsigned }
        let flags = SecCSFlags(rawValue: raw)
        let valid = SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
        let developerID = requirement.map { SecStaticCodeCheckValidity(code, flags, $0) == errSecSuccess } ?? false
        var info = describe(code)
        info.isValid = valid
        info.satisfiesDeveloperID = valid && developerID
        return info
    }

    /// Identity and version as sealed in the signature (its Info.plist), not as a file
    /// beside it claims.
    private static func describe(_ code: SecStaticCode) -> SignatureInfo {
        var copied: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &copied) == errSecSuccess,
              let dictionary = copied as? [String: Any] else { return .unsigned }
        let plist = dictionary[kSecCodeInfoPList as String] as? [String: Any]
        return SignatureInfo(
            isValid: false, satisfiesDeveloperID: false,
            teamID: dictionary[kSecCodeInfoTeamIdentifier as String] as? String,
            bundleID: plist?["CFBundleIdentifier"] as? String ?? dictionary[kSecCodeInfoIdentifier as String] as? String,
            version: plist?["CFBundleShortVersionString"] as? String,
            build: (plist?["CFBundleVersion"] as? String).flatMap { Int($0) })
    }
}

/// Whether the running build may update itself at all.
public enum UpdateEligibility: Equatable, Sendable {
    case eligible(bundle: URL)
    /// No manifest key yet: the feature is inert.
    case notConfigured
    /// A development build (Apple Development or ad-hoc signature) installed in an Input
    /// Methods folder the user can write to. Nothing happens by itself: no daily check, no
    /// background download, no install when idle. The user's own "check" and "install"
    /// replace it with the latest release, whatever its version, so that going back to a
    /// release needs no manual install.
    case manualOnly(bundle: URL)
    /// A development build anywhere else (a build folder), or one whose own signature is
    /// broken: never updated, never offered an update.
    case developmentBuild
    /// The bundle is not where the current user can replace its files.
    case unsupportedLocation(String)

    public static func evaluate(bundle: URL, signature: any CodeSignatureEvaluating, fs: any UpdateFileSystem,
                                keys: ManifestKeys = .shipped) -> UpdateEligibility {
        guard keys.isConfigured else { return .notConfigured }
        let running = signature.evaluateRunningProcess()
        guard running.isValid, running.satisfiesDeveloperID, running.teamID == UpdateConfiguration.teamID else {
            guard running.isValid, isInstalledInputMethod(bundle), isReplaceable(bundle, fs: fs) else { return .developmentBuild }
            return .manualOnly(bundle: bundle)
        }
        guard isReplaceable(bundle, fs: fs) else { return .unsupportedLocation(bundle.path) }
        return .eligible(bundle: bundle)
    }

    /// In an Input Methods folder, where the system runs input methods from: a build
    /// product started from a build folder is not something to replace with a release.
    static func isInstalledInputMethod(_ bundle: URL) -> Bool {
        bundle.standardizedFileURL.deletingLastPathComponent().lastPathComponent == "Input Methods"
    }

    /// Whether the current user can replace the files of the bundle where it lies.
    static func isReplaceable(_ bundle: URL, fs: any UpdateFileSystem) -> Bool {
        !bundle.path.contains("/AppTranslocation/") && fs.isUserWritable(bundle)
            && fs.isUserWritable(bundle.appendingPathComponent("Contents"))
    }

    public var failure: UpdateFailure? {
        switch self {
        case .eligible, .manualOnly: nil
        case .notConfigured: .notConfigured
        case .developmentBuild: .developmentBuild
        case let .unsupportedLocation(path): .unsupportedLocation(path)
        }
    }
}

/// The checks a bundle must pass, in order, before and after it replaces the installed one.
public enum BundleVerification {
    public static func verify(_ info: SignatureInfo, release: AppRelease, bundleID: String, installed: AppVersion?) throws {
        guard info.isValid, info.satisfiesDeveloperID, info.teamID == UpdateConfiguration.teamID else {
            throw UpdateFailure.untrustedBundle
        }
        guard info.bundleID == bundleID else { throw UpdateFailure.wrongBundle }
        guard info.version == release.version, info.build == release.build else { throw UpdateFailure.versionMismatch }
        if let installed, !(installed < release.appVersion) { throw UpdateFailure.notNewer }
    }
}
