import XCTest
@testable import Furl

final class SecurityParsersTests: XCTestCase {
    // MARK: FileVault

    func testFileVault() {
        XCTAssertEqual(SecurityParsers.fileVault("FileVault is On.\n").state, .on)
        XCTAssertEqual(SecurityParsers.fileVault("FileVault is Off.\n").state, .off)
        let encrypting = SecurityParsers.fileVault("FileVault is On.\nEncryption in progress: Percent completed = 40\n")
        XCTAssertEqual(encrypting.state, .on)
        XCTAssertEqual(SecurityParsers.fileVault("Encryption in progress: Percent completed = 12").detail, "Encrypting")
        let decrypting = SecurityParsers.fileVault("Decryption in progress: Percent completed = 3")
        XCTAssertEqual(decrypting.state, .off)
        XCTAssertEqual(decrypting.detail, "Turning off")
    }

    func testFileVaultUnexpectedIsUnknown() {
        XCTAssertEqual(SecurityParsers.fileVault("").state, .unknown)
        XCTAssertEqual(SecurityParsers.fileVault("FileVault ist aktiviert.").state, .unknown)
        XCTAssertEqual(SecurityParsers.fileVault("Error: This command must be run as root.").state, .unknown)
    }

    // MARK: Gatekeeper

    func testGatekeeper() {
        XCTAssertEqual(SecurityParsers.gatekeeper("assessments enabled\n").state, .on)
        XCTAssertEqual(SecurityParsers.gatekeeper("assessments disabled\n").state, .off)
        XCTAssertEqual(SecurityParsers.gatekeeper("Bewertungen aktiviert").state, .unknown)
        XCTAssertEqual(SecurityParsers.gatekeeper("assessments enabled-ish").state, .unknown)
        XCTAssertEqual(SecurityParsers.gatekeeper("").state, .unknown)
    }

    // MARK: SIP

    func testSystemIntegrity() {
        XCTAssertEqual(SecurityParsers.systemIntegrity("System Integrity Protection status: enabled.\n").state, .on)
        XCTAssertEqual(SecurityParsers.systemIntegrity("System Integrity Protection status: disabled.\n").state, .off)
        let custom = SecurityParsers.systemIntegrity("""
        System Integrity Protection status: unknown (Custom Configuration).

        Configuration:
            Apple Internal: disabled
            Kext Signing: disabled
        """)
        XCTAssertEqual(custom.state, .off)
        XCTAssertEqual(custom.detail, "Partly off")
        XCTAssertEqual(SecurityParsers.systemIntegrity("System Integrity Protection status: enabled (Custom Configuration).").state, .off)
    }

    func testSystemIntegrityUnexpectedIsUnknown() {
        XCTAssertEqual(SecurityParsers.systemIntegrity("System Integrity Protection status: maybe.").state, .unknown)
        XCTAssertEqual(SecurityParsers.systemIntegrity("csrutil: command not found").state, .unknown)
        XCTAssertEqual(SecurityParsers.systemIntegrity("").state, .unknown)
    }

    // MARK: Firewall

    func testFirewall() {
        XCTAssertEqual(SecurityParsers.firewall("Firewall is enabled. (State = 1)\n").state, .on)
        XCTAssertEqual(SecurityParsers.firewall("Firewall is disabled. (State = 0)\n").state, .off)
        let blockAll = SecurityParsers.firewall("Firewall is blocking all non-essential incoming connections. (State = 2)")
        XCTAssertEqual(blockAll.state, .on)
        XCTAssertEqual(blockAll.detail, "Blocks all")
        // Older output without the number.
        XCTAssertEqual(SecurityParsers.firewall("Firewall is enabled.").state, .on)
        XCTAssertEqual(SecurityParsers.firewall("Firewall is disabled.").state, .off)
    }

    func testFirewallNumberWinsAndUnexpectedIsUnknown() {
        // A translated sentence still carries the state number.
        XCTAssertEqual(SecurityParsers.firewall("Die Firewall ist deaktiviert. (State = 0)").state, .off)
        XCTAssertEqual(SecurityParsers.firewall("Firewall is enabled. (State = 7)").state, .unknown)
        XCTAssertEqual(SecurityParsers.firewall("Die Firewall ist aktiviert.").state, .unknown)
        XCTAssertEqual(SecurityParsers.firewall("").state, .unknown)
    }

    // MARK: Screen lock

    func testScreenLock() {
        let immediate = SecurityParsers.screenLock("2026-12-05 10:56:06.419 sysadminctl[41669:409253] screenLock delay is immediate\n")
        XCTAssertEqual(immediate.state, .on)
        XCTAssertEqual(immediate.detail, "Right away")
        let five = SecurityParsers.screenLock("2026-12-05 10:56:06.419 sysadminctl[1:2] screenLock delay is 300 seconds")
        XCTAssertEqual(five.state, .on)
        XCTAssertEqual(five.detail, "After 5 minutes")
        XCTAssertEqual(SecurityParsers.screenLock("sysadminctl[1:2] screenLock delay is 5 seconds").detail, "After 5 seconds")
        XCTAssertEqual(SecurityParsers.screenLock("2026-12-05 sysadminctl[1:2] screenLock is off").state, .off)
    }

    func testScreenLockUnexpectedIsUnknown() {
        XCTAssertEqual(SecurityParsers.screenLock("").state, .unknown)
        XCTAssertEqual(SecurityParsers.screenLock("screenLock delay is soon").state, .unknown)
        XCTAssertEqual(SecurityParsers.screenLock("screenLock delay is -4 seconds").state, .unknown)
        XCTAssertEqual(SecurityParsers.screenLock("Bildschirmsperre ist aus").state, .unknown)
    }

    func testDelayText() {
        XCTAssertEqual(SecurityParsers.delayText(0), "Right away")
        XCTAssertEqual(SecurityParsers.delayText(1), "After 1 second")
        XCTAssertEqual(SecurityParsers.delayText(60), "After 1 minute")
        XCTAssertEqual(SecurityParsers.delayText(3600), "After 1 hour")
        XCTAssertEqual(SecurityParsers.delayText(7200), "After 2 hours")
    }

    // MARK: Remote Login and Screen Sharing

    private let listing = """
    \tdisabled services = {
    \t\t"com.apple.ftpd" => disabled
    \t\t"com.openssh.sshd" => enabled
    \t\t"com.apple.screensharing" => disabled
    \t\t"com.apple.bootpd" => disabled
    \t}
    """

    func testLaunchdOverrides() {
        let overrides = SecurityParsers.launchdOverrides(listing)
        XCTAssertEqual(overrides?["com.openssh.sshd"], true)
        XCTAssertEqual(overrides?["com.apple.screensharing"], false)
        XCTAssertEqual(SecurityParsers.remoteAccess(.remoteLogin, label: SecurityParsers.sshLabel, overrides: overrides).state, .on)
        XCTAssertEqual(SecurityParsers.remoteAccess(.screenSharing, label: SecurityParsers.screenSharingLabel, overrides: overrides).state, .off)
    }

    func testLaunchdOldBooleanForm() {
        let old = "disabled services = {\n\t\"com.openssh.sshd\" => false\n\t\"com.apple.screensharing\" => true\n}"
        let overrides = SecurityParsers.launchdOverrides(old)
        XCTAssertEqual(SecurityParsers.remoteAccess(.remoteLogin, label: SecurityParsers.sshLabel, overrides: overrides).state, .on)
        XCTAssertEqual(SecurityParsers.remoteAccess(.screenSharing, label: SecurityParsers.screenSharingLabel, overrides: overrides).state, .off)
    }

    func testLaunchdMissingEntryIsOffAndGarbageIsUnknown() {
        let empty = SecurityParsers.launchdOverrides("\tdisabled services = {\n\t}\n")
        XCTAssertEqual(SecurityParsers.remoteAccess(.remoteLogin, label: SecurityParsers.sshLabel, overrides: empty).state, .off)
        XCTAssertNil(SecurityParsers.launchdOverrides("Bad request.\nCould not find domain"))
        XCTAssertNil(SecurityParsers.launchdOverrides(""))
        XCTAssertEqual(SecurityParsers.remoteAccess(.remoteLogin, label: SecurityParsers.sshLabel, overrides: nil).state, .unknown)
        // A value Furl doesn't know is skipped, not guessed.
        let odd = SecurityParsers.launchdOverrides("disabled services = {\n\"com.openssh.sshd\" => maybe\n}")
        XCTAssertNil(odd?["com.openssh.sshd"])
    }

    // MARK: Updates and XProtect

    func testSecurityUpdates() {
        XCTAssertEqual(SecurityParsers.securityUpdates(critical: true, configData: true).state, .on)
        XCTAssertEqual(SecurityParsers.securityUpdates(critical: false, configData: true).state, .off)
        XCTAssertEqual(SecurityParsers.securityUpdates(critical: true, configData: false).state, .off)
        XCTAssertEqual(SecurityParsers.securityUpdates(critical: nil, configData: false).state, .off)
        XCTAssertEqual(SecurityParsers.securityUpdates(critical: true, configData: nil).state, .unknown)
        XCTAssertEqual(SecurityParsers.securityUpdates(critical: nil, configData: nil).state, .unknown)
    }

    func testXProtect() {
        XCTAssertEqual(SecurityParsers.xprotect(infoPlist: ["CFBundleShortVersionString": "5377"]).state, .info("Version 5377"))
        XCTAssertEqual(SecurityParsers.xprotect(infoPlist: ["CFBundleShortVersionString": "2.1.3"]).state, .info("Version 2.1.3"))
        XCTAssertEqual(SecurityParsers.xprotect(infoPlist: ["CFBundleShortVersionString": "５３７７"]).state, .unknown)
        XCTAssertEqual(SecurityParsers.xprotect(infoPlist: ["CFBundleShortVersionString": "<b>1</b>"]).state, .unknown)
        XCTAssertEqual(SecurityParsers.xprotect(infoPlist: ["CFBundleShortVersionString": 5377]).state, .unknown)
        XCTAssertEqual(SecurityParsers.xprotect(infoPlist: [:]).state, .unknown)
        XCTAssertEqual(SecurityParsers.xprotect(infoPlist: nil).state, .unknown)
    }

    // MARK: Attention

    func testAttentionReadsRemoteAccessTheOtherWay() {
        XCTAssertTrue(SecurityCheck(id: .firewall, state: .off).needsAttention)
        XCTAssertFalse(SecurityCheck(id: .firewall, state: .on).needsAttention)
        XCTAssertTrue(SecurityCheck(id: .remoteLogin, state: .on).needsAttention)
        XCTAssertTrue(SecurityCheck(id: .screenSharing, state: .off).isSafe)
        XCTAssertFalse(SecurityCheck(id: .fileVault, state: .unknown).needsAttention)
        XCTAssertFalse(SecurityCheck(id: .fileVault, state: .unknown).isSafe)
        XCTAssertEqual(SecurityCheck(id: .fileVault, state: .unknown).label, "Couldn’t check")
    }

    func testSettingsPanes() {
        XCTAssertNil(SecurityCheckID.systemIntegrity.settingsURL)
        XCTAssertNil(SecurityCheckID.xprotect.settingsURL)
        for id in SecurityCheckID.allCases where id != .systemIntegrity && id != .xprotect {
            XCTAssertEqual(id.settingsURL?.scheme, "x-apple.systempreferences", id.rawValue)
        }
    }

    func testMacHealthGroup() {
        XCTAssertEqual(SidebarGroup.macHealth.sections, [.startupItems, .security])
    }

    /// Runs the real checks on this Mac: every row comes back, in order, and nothing crashes.
    func testCheckAllOnThisMac() async throws {
        // CI runners are VMs where these system tools can block; the parsers above cover the logic.
        if ProcessInfo.processInfo.environment["CI"] != nil { throw XCTSkip("needs a real Mac") }
        let checks = await SecurityChecker.checkAll()
        XCTAssertEqual(checks.map(\.id), SecurityCheckID.allCases)
        for check in checks { print("security-check", check.id.rawValue, check.label, check.detail ?? "") }
    }
}
