import AppKit
import Security
import ShadesContext
import ShadesCore
import ShadesVoice

enum SystemHealth {
    @MainActor
    static func facts(skillsFolder: URL = Kittens.defaultFolder.appendingPathComponent("_skills"), settingsFile: URL = Settings.fileURL) async -> HealthFacts {
        var facts = HealthFacts()
        facts.isBundled = Bundle.main.bundleURL.pathExtension == "app"
        facts.shownName = NSRunningApplication.current.localizedName
        let signature = await Self.signature()
        facts.isSignedWithIdentity = signature.hasIdentity
        facts.signatureIsValid = signature.isValid
        facts.isSignedByTeam = signature.hasTeam
        facts.hasScreenRecording = Permissions.hasScreenRecording
        facts.hasAccessibility = Permissions.hasAccessibility
        facts.hasInputMonitoring = KeyHoldMonitor.hasPermission
        facts.microphoneDenied = MicrophoneSource.authorization == .denied
        facts.skillsInstalled = FileManager.default.fileExists(
            atPath: skillsFolder.appendingPathComponent("pstack/skills/poteto-mode/SKILL.md").path
        )
        facts.settingsBrokenOnDisk = Settings.load(from: settingsFile).couldntRead
        facts.unreadSettingsKept = Settings.unreadCopies(beside: settingsFile).map(\.lastPathComponent)
        facts.otherCopies = NSWorkspace.shared.runningApplications
            .filter { $0.processIdentifier != getpid() && $0.executableURL?.lastPathComponent.lowercased() == "shades" }
            .map(\.processIdentifier)
        return facts
    }

    static func signature() async -> (hasIdentity: Bool, isValid: Bool, hasTeam: Bool) {
        await Task.detached(priority: .utility) { readSignature() }.value
    }

    nonisolated private static func readSignature() -> (hasIdentity: Bool, isValid: Bool, hasTeam: Bool) {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return (false, false, false) }

        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return (false, false, false) }

        var info: CFDictionary?
        let readInfo = SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        let details = info as? [String: Any]
        let certificates = details?[kSecCodeInfoCertificates as String] as? [Any]
        let hasIdentity = readInfo == errSecSuccess && certificates?.isEmpty == false
        let hasTeam = (details?[kSecCodeInfoTeamIdentifier as String] as? String)?.isEmpty == false
        let isValid = SecStaticCodeCheckValidity(staticCode, [], nil) == errSecSuccess
        return (hasIdentity, isValid, hasTeam)
    }

    static func write(_ report: HealthReport, to file: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(report) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
