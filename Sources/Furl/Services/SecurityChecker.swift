import Foundation

/// The macOS protections the Security screen reports on. Furl only reads them; it never changes one.
enum SecurityCheckID: String, CaseIterable, Identifiable, Sendable {
    case fileVault, firewall, gatekeeper, systemIntegrity, securityUpdates, xprotect
    case screenLock, remoteLogin, screenSharing

    var id: String { rawValue }

    enum Group: String, CaseIterable, Sendable {
        case protections = "Protections"
        case access = "Access to this Mac"
    }

    var group: Group {
        switch self {
        case .fileVault, .firewall, .gatekeeper, .systemIntegrity, .securityUpdates, .xprotect: return .protections
        case .screenLock, .remoteLogin, .screenSharing: return .access
        }
    }

    var title: String {
        switch self {
        case .fileVault: return "FileVault"
        case .firewall: return "Firewall"
        case .gatekeeper: return "Gatekeeper"
        case .systemIntegrity: return "System Integrity Protection"
        case .securityUpdates: return "Automatic security updates"
        case .xprotect: return "XProtect"
        case .screenLock: return "Screen lock"
        case .remoteLogin: return "Remote Login"
        case .screenSharing: return "Screen Sharing"
        }
    }

    var sentence: String {
        switch self {
        case .fileVault: return "Encrypts everything on this disk, so a lost or stolen Mac can’t be read."
        case .firewall: return "Blocks other computers from connecting to apps on this Mac without asking."
        case .gatekeeper: return "Only lets apps from the App Store and known developers open without a warning."
        case .systemIntegrity: return "Stops anything, even with your password, from changing macOS’s own files."
        case .securityUpdates: return "Installs Apple’s security fixes as soon as they come out."
        case .xprotect: return "Apple’s built-in malware scanner. macOS updates it on its own."
        case .screenLock: return "Asks for your password when the Mac wakes or the screen saver starts."
        case .remoteLogin: return "Lets people sign in to this Mac over the network with a terminal."
        case .screenSharing: return "Lets people see and control this screen from another Mac."
        }
    }

    /// Remote access reads the other way round: off is the safe state.
    var offIsSafe: Bool { self == .remoteLogin || self == .screenSharing }

    /// The System Settings pane that changes this. SIP needs Recovery and XProtect has no switch.
    var settingsURL: URL? {
        let pane: String
        switch self {
        case .fileVault: pane = "com.apple.settings.PrivacySecurity.extension?FileVault"
        case .gatekeeper: pane = "com.apple.settings.PrivacySecurity.extension?Security"
        case .firewall: pane = "com.apple.Network-Settings.extension?Firewall"
        case .securityUpdates: pane = "com.apple.Software-Update-Settings.extension"
        case .screenLock: pane = "com.apple.Lock-Screen-Settings.extension"
        case .remoteLogin, .screenSharing: pane = "com.apple.Sharing-Settings.extension"
        case .systemIntegrity, .xprotect: return nil
        }
        return URL(string: "x-apple.systempreferences:\(pane)")
    }
}

enum SecurityState: Equatable, Sendable {
    case on
    case off
    /// The output wasn't what Furl expects, or the check failed. Never a guess.
    case unknown
    /// Information only, such as XProtect's version.
    case info(String)
}

struct SecurityCheck: Identifiable, Equatable, Sendable {
    let id: SecurityCheckID
    let state: SecurityState
    /// A short extra fact, such as how soon the screen locks.
    var detail: String? = nil

    var isSafe: Bool {
        switch state {
        case .on: return !id.offIsSafe
        case .off: return id.offIsSafe
        case .unknown, .info: return false
        }
    }

    var needsAttention: Bool {
        switch state {
        case .on: return id.offIsSafe
        case .off: return !id.offIsSafe
        case .unknown, .info: return false
        }
    }

    var label: String {
        switch state {
        case .on: return "On"
        case .off: return "Off"
        case .unknown: return "Couldn’t check"
        case .info(let text): return text
        }
    }
}

/// Turns each tool's output into a state. The tools print English whatever the system language,
/// but anything unexpected (another wording, a localized build, an error) is `.unknown`.
enum SecurityParsers {
    private static func firstLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    }

    /// `fdesetup status`: "FileVault is On." / "FileVault is Off." plus in-progress lines.
    static func fileVault(_ output: String) -> SecurityCheck {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let line = firstLine(text)
        if line.hasPrefix("FileVault is On") { return SecurityCheck(id: .fileVault, state: .on) }
        if line.hasPrefix("FileVault is Off") {
            if text.contains("Encryption in progress") {
                return SecurityCheck(id: .fileVault, state: .on, detail: "Encrypting")
            }
            return SecurityCheck(id: .fileVault, state: .off)
        }
        if line.hasPrefix("Encryption in progress") { return SecurityCheck(id: .fileVault, state: .on, detail: "Encrypting") }
        if line.hasPrefix("Decryption in progress") { return SecurityCheck(id: .fileVault, state: .off, detail: "Turning off") }
        return SecurityCheck(id: .fileVault, state: .unknown)
    }

    /// `spctl --status`: "assessments enabled" / "assessments disabled".
    static func gatekeeper(_ output: String) -> SecurityCheck {
        switch firstLine(output) {
        case "assessments enabled": return SecurityCheck(id: .gatekeeper, state: .on)
        case "assessments disabled": return SecurityCheck(id: .gatekeeper, state: .off)
        default: return SecurityCheck(id: .gatekeeper, state: .unknown)
        }
    }

    /// `csrutil status`: "System Integrity Protection status: enabled." A custom configuration
    /// means some protections were turned off, so it counts as off.
    static func systemIntegrity(_ output: String) -> SecurityCheck {
        let prefix = "System Integrity Protection status:"
        let line = firstLine(output)
        guard line.hasPrefix(prefix) else { return SecurityCheck(id: .systemIntegrity, state: .unknown) }
        let value = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        if value.contains("Custom Configuration") {
            return SecurityCheck(id: .systemIntegrity, state: .off, detail: "Partly off")
        }
        switch value {
        case "enabled.", "enabled": return SecurityCheck(id: .systemIntegrity, state: .on)
        case "disabled.", "disabled": return SecurityCheck(id: .systemIntegrity, state: .off)
        default: return SecurityCheck(id: .systemIntegrity, state: .unknown)
        }
    }

    /// `socketfilterfw --getglobalstate`: "Firewall is enabled. (State = 1)". State 2 blocks
    /// everything, which is on too. The number wins over the words when both are present.
    static func firewall(_ output: String) -> SecurityCheck {
        let line = firstLine(output)
        if let range = line.range(of: #"\(State = (\d+)\)"#, options: .regularExpression) {
            let digits = line[range].filter(\.isNumber)
            switch digits {
            case "0": return SecurityCheck(id: .firewall, state: .off)
            case "1": return SecurityCheck(id: .firewall, state: .on)
            case "2": return SecurityCheck(id: .firewall, state: .on, detail: "Blocks all")
            default: return SecurityCheck(id: .firewall, state: .unknown)
            }
        }
        if line.hasPrefix("Firewall is enabled") { return SecurityCheck(id: .firewall, state: .on) }
        if line.hasPrefix("Firewall is disabled") { return SecurityCheck(id: .firewall, state: .off) }
        if line.hasPrefix("Firewall is blocking all") { return SecurityCheck(id: .firewall, state: .on, detail: "Blocks all") }
        return SecurityCheck(id: .firewall, state: .unknown)
    }

    /// `sysadminctl -screenLock status` logs (to stderr, after a timestamp) "screenLock delay is
    /// immediate", "screenLock delay is 300 seconds" or "screenLock is off".
    static func screenLock(_ output: String) -> SecurityCheck {
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            if line.contains("screenLock is off") {
                return SecurityCheck(id: .screenLock, state: .off)
            }
            guard let range = line.range(of: "screenLock delay is ") else { continue }
            let value = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
            if value == "immediate" { return SecurityCheck(id: .screenLock, state: .on, detail: "Right away") }
            let parts = value.split(separator: " ")
            if parts.count == 2, parts[1] == "seconds" || parts[1] == "second", let seconds = Int(parts[0]), seconds >= 0 {
                return SecurityCheck(id: .screenLock, state: .on, detail: delayText(seconds))
            }
            return SecurityCheck(id: .screenLock, state: .unknown)
        }
        return SecurityCheck(id: .screenLock, state: .unknown)
    }

    static func delayText(_ seconds: Int) -> String {
        if seconds == 0 { return "Right away" }
        if seconds < 60 { return seconds == 1 ? "After 1 second" : "After \(seconds) seconds" }
        if seconds < 3600 {
            let minutes = seconds / 60
            return minutes == 1 ? "After 1 minute" : "After \(minutes) minutes"
        }
        let hours = seconds / 3600
        return hours == 1 ? "After 1 hour" : "After \(hours) hours"
    }

    /// `launchctl print-disabled system`: lines like `"com.openssh.sshd" => enabled`. Older macOS
    /// wrote `=> true` for disabled and `=> false` for enabled. Returns label → enabled, or nil when
    /// the output isn't that list at all.
    static func launchdOverrides(_ output: String) -> [String: Bool]? {
        guard output.contains("disabled services = {") else { return nil }
        var result: [String: Bool] = [:]
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("\""), let arrow = line.range(of: "\" => ") else { continue }
            let label = String(line[line.index(after: line.startIndex)..<arrow.lowerBound])
            switch line[arrow.upperBound...].trimmingCharacters(in: .whitespaces) {
            case "enabled", "false": result[label] = true
            case "disabled", "true": result[label] = false
            default: continue
            }
        }
        return result
    }

    static let sshLabel = "com.openssh.sshd"
    static let screenSharingLabel = "com.apple.screensharing"

    /// Remote Login and Screen Sharing ship disabled; turning one on in System Settings writes an
    /// "enabled" override. No override (or a "disabled" one) is off.
    static func remoteAccess(_ id: SecurityCheckID, label: String, overrides: [String: Bool]?) -> SecurityCheck {
        guard let overrides else { return SecurityCheck(id: id, state: .unknown) }
        return SecurityCheck(id: id, state: overrides[label] == true ? .on : .off)
    }

    /// Security Responses and system files (`CriticalUpdateInstall`, `ConfigDataInstall`). Both on is
    /// on; either explicitly off is off; a key that isn't set can't be told apart, so it's unknown.
    static func securityUpdates(critical: Bool?, configData: Bool?) -> SecurityCheck {
        if critical == false || configData == false { return SecurityCheck(id: .securityUpdates, state: .off) }
        if critical == true && configData == true { return SecurityCheck(id: .securityUpdates, state: .on) }
        return SecurityCheck(id: .securityUpdates, state: .unknown)
    }

    /// XProtect's version from its bundle's Info.plist: digits and dots only.
    static func xprotect(infoPlist: [String: Any]?) -> SecurityCheck {
        guard let version = infoPlist?["CFBundleShortVersionString"] as? String,
              !version.isEmpty, version.count <= 20,
              version.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) else {
            return SecurityCheck(id: .xprotect, state: .unknown)
        }
        return SecurityCheck(id: .xprotect, state: .info("Version \(version)"))
    }
}

/// Runs the checks. No admin, no network: system tools via `ShellRunner` argument arrays, prefs via
/// CFPreferences, XProtect's version from its plist.
enum SecurityChecker {
    private static let timeout: TimeInterval = 10

    private static func output(_ executable: String, _ arguments: [String]) -> String? {
        let result = ShellRunner.run(executable, arguments: arguments, timeout: timeout)
        guard !result.timedOut, !result.stdoutUndecodable, result.exitCode >= 0 else { return nil }
        return result.stdout + "\n" + result.stderr
    }

    static func check(_ id: SecurityCheckID) -> SecurityCheck {
        switch id {
        case .fileVault:
            return output("/usr/bin/fdesetup", ["status"]).map(SecurityParsers.fileVault) ?? SecurityCheck(id: id, state: .unknown)
        case .gatekeeper:
            return output("/usr/sbin/spctl", ["--status"]).map(SecurityParsers.gatekeeper) ?? SecurityCheck(id: id, state: .unknown)
        case .systemIntegrity:
            return output("/usr/bin/csrutil", ["status"]).map(SecurityParsers.systemIntegrity) ?? SecurityCheck(id: id, state: .unknown)
        case .firewall:
            return output("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"]).map(SecurityParsers.firewall)
                ?? SecurityCheck(id: id, state: .unknown)
        case .screenLock:
            return output("/usr/sbin/sysadminctl", ["-screenLock", "status"]).map(SecurityParsers.screenLock)
                ?? SecurityCheck(id: id, state: .unknown)
        case .remoteLogin, .screenSharing:
            let overrides = output("/bin/launchctl", ["print-disabled", "system"]).flatMap(SecurityParsers.launchdOverrides)
            let label = id == .remoteLogin ? SecurityParsers.sshLabel : SecurityParsers.screenSharingLabel
            return SecurityParsers.remoteAccess(id, label: label, overrides: overrides)
        case .securityUpdates:
            let domain = "com.apple.SoftwareUpdate" as CFString
            let read = { (key: String) -> Bool? in
                CFPreferencesCopyAppValue(key as CFString, domain) as? Bool
            }
            return SecurityParsers.securityUpdates(critical: read("CriticalUpdateInstall"), configData: read("ConfigDataInstall"))
        case .xprotect:
            let url = URL(fileURLWithPath: "/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Info.plist")
            let plist = (try? Data(contentsOf: url)).flatMap {
                try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
            }
            return SecurityParsers.xprotect(infoPlist: plist)
        }
    }

    /// All checks at once, each on its own thread, in the screen's order.
    static func checkAll() async -> [SecurityCheck] {
        await withTaskGroup(of: SecurityCheck.self) { group in
            for id in SecurityCheckID.allCases {
                group.addTask { await Task.detached(priority: .userInitiated) { check(id) }.value }
            }
            var found: [SecurityCheckID: SecurityCheck] = [:]
            for await result in group { found[result.id] = result }
            return SecurityCheckID.allCases.map { found[$0] ?? SecurityCheck(id: $0, state: .unknown) }
        }
    }
}
