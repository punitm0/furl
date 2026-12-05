import XCTest
@testable import Furl

final class StartupPlistParsingTests: XCTestCase {
    private func xml(_ body: String) -> Data {
        Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>\(body)</dict></plist>
        """.utf8)
    }

    func testReadsTheFieldsThatMatter() throws {
        let plist = try XCTUnwrap(StartupItemsService.parse(xml("""
        <key>Label</key><string>com.vendor.helper</string>
        <key>ProgramArguments</key><array><string>/Applications/Vendor.app/Contents/MacOS/helper</string><string>--bg</string></array>
        <key>RunAtLoad</key><true/>
        <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
        <key>StartInterval</key><integer>14400</integer>
        <key>AssociatedBundleIdentifiers</key><string>com.vendor.app</string>
        """)))
        XCTAssertEqual(plist.label, "com.vendor.helper")
        XCTAssertEqual(plist.executable, "/Applications/Vendor.app/Contents/MacOS/helper")
        XCTAssertTrue(plist.runAtLoad)
        XCTAssertTrue(plist.keepAlive, "a KeepAlive dictionary means launchd may restart it")
        XCTAssertEqual(plist.startInterval, 14400)
        XCTAssertEqual(plist.associatedBundleIDs, ["com.vendor.app"])
    }

    func testBinaryPlistsParse() throws {
        let data = try PropertyListSerialization.data(fromPropertyList: ["Label": "com.x.y", "Program": "/usr/bin/true"],
                                                      format: .binary, options: 0)
        XCTAssertEqual(StartupItemsService.parse(data)?.program, "/usr/bin/true")
    }

    func testRejectsWhatIsNotADictionaryPlist() {
        XCTAssertNil(StartupItemsService.parse(Data()))
        XCTAssertNil(StartupItemsService.parse(Data("not a plist at all".utf8)))
        XCTAssertNil(StartupItemsService.parse(Data("<plist version=\"1.0\"><array><string>a</string></array></plist>".utf8)))
        XCTAssertNil(StartupItemsService.parse(Data("<plist version=\"1.0\"><dict><key>Label</key>".utf8)), "truncated")
        let huge = Data(repeating: 0x20, count: StartupItemsService.maxPlistBytes + 1)
        XCTAssertNil(StartupItemsService.parse(huge))
    }

    func testIgnoresFieldsOfTheWrongType() throws {
        let plist = try XCTUnwrap(StartupItemsService.parse(xml("""
        <key>Label</key><integer>7</integer>
        <key>Program</key><array/>
        <key>ProgramArguments</key><array><string>/bin/echo</string><integer>3</integer><string>after</string></array>
        <key>RunAtLoad</key><string>yes</string>
        <key>StartInterval</key><integer>-5</integer>
        """)))
        XCTAssertNil(plist.label)
        XCTAssertNil(plist.program)
        XCTAssertEqual(plist.programArguments, ["/bin/echo"], "stops at the first non-string")
        XCTAssertFalse(plist.runAtLoad)
        XCTAssertNil(plist.startInterval)
    }

    func testDropsStringsWithControlCharacters() throws {
        let plist = try XCTUnwrap(StartupItemsService.parse(xml("<key>Label</key><string>com.x&#10;y</string>")))
        XCTAssertNil(plist.label)
    }

    func testOnlyReverseDNSLabelsAreUsedAsServiceTargets() {
        XCTAssertTrue(StartupItemsService.isUsableLabel("com.vendor.app-helper_2"))
        XCTAssertTrue(StartupItemsService.isUsableLabel("homebrew.mxcl.postgresql@16"))
        XCTAssertFalse(StartupItemsService.isUsableLabel("../../system/com.apple.x"))
        XCTAssertFalse(StartupItemsService.isUsableLabel("a b"))
        XCTAssertFalse(StartupItemsService.isUsableLabel(""))
        XCTAssertFalse(StartupItemsService.isUsableLabel(String(repeating: "a", count: 300)))
    }

    func testRunningComesFromLaunchctlPrint() {
        XCTAssertTrue(StartupItemsService.parseRunning("gui/501/com.x = {\n\tactive count = 1\n\tstate = running\n\tpid = 42\n}"))
        XCTAssertFalse(StartupItemsService.parseRunning("gui/501/com.x = {\n\tstate = not running\n}"))
    }
}

final class StartupOwnerTests: XCTestCase {
    private let docker = StartupItemsService.AppRecord(bundleID: "com.docker.docker", name: "Docker", path: "/Applications/Docker.app")
    private let chrome = StartupItemsService.AppRecord(bundleID: "com.google.Chrome", name: "Google Chrome", path: "/Applications/Google Chrome.app")

    private func owner(_ plist: LaunchPlist, existing: Set<String> = [], apps: [StartupItemsService.AppRecord]? = nil)
        -> StartupItem.Owner {
        StartupItemsService.owner(of: plist, apps: apps ?? [docker, chrome], fileExists: { existing.contains($0) })
    }

    func testProgramInsideAnInstalledApp() {
        let plist = LaunchPlist(label: "com.docker.helper",
                                programArguments: ["/Applications/Docker.app/Contents/Library/LaunchServices/helper"])
        XCTAssertEqual(owner(plist, existing: ["/Applications/Docker.app"]),
                       .app(name: "Docker", bundlePath: "/Applications/Docker.app"))
    }

    func testProgramInsideARemovedAppIsAnOrphan() {
        let plist = LaunchPlist(label: "com.adobe.ARMDCHelper",
                                program: "/Applications/Adobe Acrobat.app/Contents/Helpers/ARMDCHelper")
        XCTAssertEqual(owner(plist), .missing(appName: "Adobe Acrobat"))
    }

    func testLabelMatchingAnInstalledAppIDIsNotAnOrphan() {
        let plist = LaunchPlist(label: "com.docker.docker.updater", program: "/Users/x/Library/gone/updater")
        XCTAssertEqual(owner(plist), .app(name: "Docker", bundlePath: "/Applications/Docker.app"))
    }

    func testAssociatedBundleIdentifiersWin() {
        let plist = LaunchPlist(label: "net.other.thing", bundleProgram: "Contents/MacOS/agent",
                                associatedBundleIDs: ["com.docker.docker"])
        XCTAssertEqual(owner(plist), .app(name: "Docker", bundlePath: "/Applications/Docker.app"))
    }

    func testLaunchServicesFindsAppsOutsideApplications() {
        let elsewhere = StartupItemsService.AppRecord(bundleID: "com.example.tool", name: "Tool", path: "/Volumes/X/Tool.app")
        let plist = LaunchPlist(label: "com.example.tool", program: "/nowhere/agent")
        let found = StartupItemsService.owner(of: plist, apps: [], appForBundleID: { $0 == "com.example.tool" ? elsewhere : nil },
                                              fileExists: { _ in false })
        XCTAssertEqual(found, .app(name: "Tool", bundlePath: "/Volumes/X/Tool.app"))
    }

    func testAProgramStillOnDiskIsATool() {
        let path = "/opt/homebrew/opt/postgresql@16/bin/postgres"
        let plist = LaunchPlist(label: "homebrew.mxcl.postgresql@16", programArguments: [path])
        XCTAssertEqual(owner(plist, existing: [path]), .program(path: path))
    }

    func testSameVendorAsAnInstalledAppIsNotAnOrphan() {
        // Google's updater can serve any Google app; it must never read as Safe while Chrome is here.
        let plist = LaunchPlist(label: "com.google.keystone.agent", program: "/Users/x/Library/Google/gone/agent")
        XCTAssertEqual(owner(plist), .app(name: "Google Chrome", bundlePath: "/Applications/Google Chrome.app"))
    }

    func testMissingProgramAndNoMatchingAppIsAnOrphan() {
        let plist = LaunchPlist(label: "com.spotify.webhelper", program: "/Users/x/Library/Spotify/webhelper")
        XCTAssertEqual(owner(plist), .missing(appName: nil))
    }

    func testNoProgramToCheckIsUnknownNotOrphan() {
        XCTAssertEqual(owner(LaunchPlist(label: "com.someone.thing")), .unknown)
        XCTAssertEqual(owner(LaunchPlist(label: "com.someone.thing", program: "relative/path")), .unknown)
    }

    func testDotDotInAProgramPathCantPointAtAnotherApp() {
        let plist = LaunchPlist(label: "com.evil.x", program: "/Applications/Docker.app/../Gone.app/Contents/MacOS/x")
        // The first ".app/" decides, so a path through an installed app is attributed to it, never Safe.
        if case .missing = owner(plist, existing: ["/Applications/Docker.app"]) {
            XCTFail("a path through an installed app must not read as an orphan")
        }
    }

    func testVendorKey() {
        XCTAssertEqual(StartupItemsService.vendorKey("com.google.keystone.agent"), "com.google")
        XCTAssertNil(StartupItemsService.vendorKey("com.app.x"), "generic second part")
        XCTAssertNil(StartupItemsService.vendorKey("homebrew.mxcl.redis"))
        XCTAssertNil(StartupItemsService.vendorKey("com.vendor"))
    }

    /// A missing program on another volume or in a protected folder isn't proof its app is gone.
    func testUnreachableProgramIsNotAnOrphan() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        XCTAssertTrue(StartupItemsService.mayBeUnreachable("/Volumes/Work/Tools/agent"))
        XCTAssertTrue(StartupItemsService.mayBeUnreachable(home + "/Documents/bin/agent"))
        XCTAssertFalse(StartupItemsService.mayBeUnreachable("/Applications/Gone.app/Contents/MacOS/Gone"))
        XCTAssertFalse(StartupItemsService.mayBeUnreachable(home + "/Library/Application Support/Gone/agent"))
    }
}

final class StartupFolderScanTests: XCTestCase {
    private func write(_ dir: TempDir, _ name: String, _ dict: [String: Any]) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        try data.write(to: URL(fileURLWithPath: dir.file(name)))
    }

    private func scan(_ dir: TempDir, domain: StartupItem.Domain = .user,
                      existing: Set<String> = []) -> [String: StartupItem] {
        let items = StartupItemsService.items(in: URL(fileURLWithPath: dir.path), domain: domain, apps: [],
                                              fileExists: { existing.contains($0) },
                                              loadState: { _, _ in .init(loaded: true, running: true) })
        return Dictionary(uniqueKeysWithValues: items.map { ($0.fileName, $0) })
    }

    func testOrphanIsSafeAndCanBeTurnedOff() throws {
        let dir = try TempDir()
        try write(dir, "com.gone.agent.plist", ["Label": "com.gone.agent", "Program": "/nowhere/agent", "RunAtLoad": true])
        let item = try XCTUnwrap(scan(dir)["com.gone.agent.plist"])
        XCTAssertTrue(item.isOrphan)
        XCTAssertEqual(item.tier, .safe)
        XCTAssertTrue(item.canTurnOff)
        XCTAssertTrue(item.isRunning)
        XCTAssertNotNil(item.stamp)
    }

    func testToolIsCheckFirst() throws {
        let dir = try TempDir()
        try write(dir, "tool.plist", ["Label": "org.tool.daemon", "Program": "/usr/bin/true"])
        let item = try XCTUnwrap(scan(dir, existing: ["/usr/bin/true"])["tool.plist"])
        XCTAssertEqual(item.tier, .checkFirst)
        XCTAssertTrue(item.canTurnOff)
    }

    func testAppleLabelsAreReadOnly() throws {
        let dir = try TempDir()
        try write(dir, "com.apple.x.plist", ["Label": "com.apple.x", "Program": "/nowhere"])
        let item = try XCTUnwrap(scan(dir)["com.apple.x.plist"])
        XCTAssertEqual(item.readOnly, .partOfMacOS)
        XCTAssertFalse(item.canTurnOff)
        XCTAssertNil(item.tier)
    }

    func testSystemFoldersAreReadOnlyEvenForOrphans() throws {
        let dir = try TempDir()
        try write(dir, "d.plist", ["Label": "com.paragon.ntfs.daemon", "Program": "/nowhere/ntfs"])
        let item = try XCTUnwrap(scan(dir, domain: .systemDaemon)["d.plist"])
        XCTAssertTrue(item.isOrphan)
        XCTAssertEqual(item.readOnly, .needsAdmin)
        XCTAssertFalse(item.canTurnOff)
        XCTAssertEqual(item.tier, .safe, "still shown as Safe, just not actionable")
    }

    func testBrokenFilesAndShortcutsAreListedReadOnly() throws {
        let dir = try TempDir()
        try dir.write("broken.plist", "<plist><dict><key>Label")
        try write(dir, "nolabel.plist", ["Program": "/bin/sh"])
        try write(dir, "badlabel.plist", ["Label": "../escape", "Program": "/nowhere"])
        try write(dir, "real.plist", ["Label": "com.real.x", "Program": "/nowhere"])
        try FileManager.default.createSymbolicLink(atPath: dir.file("link.plist"), withDestinationPath: dir.file("real.plist"))
        try dir.write("notes.txt", "ignored")
        try dir.write(".hidden.plist", "ignored")

        let items = scan(dir)
        XCTAssertEqual(items["broken.plist"]?.readOnly, .unreadable)
        XCTAssertEqual(items["nolabel.plist"]?.readOnly, .unreadable)
        XCTAssertEqual(items["badlabel.plist"]?.readOnly, .unreadable)
        XCTAssertEqual(items["link.plist"]?.readOnly, .shortcut)
        XCTAssertNil(items["notes.txt"])
        XCTAssertNil(items[".hidden.plist"])
        XCTAssertEqual(items["real.plist"]?.canTurnOff, true)
    }

    func testReadingNeverFollowsASymlink() throws {
        let dir = try TempDir()
        try write(dir, "real.plist", ["Label": "com.real.x"])
        try FileManager.default.createSymbolicLink(atPath: dir.file("link.plist"), withDestinationPath: dir.file("real.plist"))
        XCTAssertNotNil(StartupItemsService.readPlistFile(at: dir.file("real.plist")))
        XCTAssertNil(StartupItemsService.readPlistFile(at: dir.file("link.plist")))
    }

    func testTurnOffRefusesAnythingOutsideTheUserFolder() throws {
        let dir = try TempDir()
        try write(dir, "com.gone.agent.plist", ["Label": "com.gone.agent", "Program": "/nowhere/agent"])
        let item = try XCTUnwrap(scan(dir)["com.gone.agent.plist"])
        // The temp folder isn't ~/Library/LaunchAgents, so nothing is stopped or moved.
        XCTAssertEqual(StartupItemsService.turnOff(item).failureValue, .notAllowed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.path))
    }

    func testUserFolderCheck() {
        let folder = StartupItemsService.userAgentsFolder.path
        XCTAssertTrue(StartupItemsService.isInUserAgentsFolder(folder + "/com.x.plist"))
        XCTAssertFalse(StartupItemsService.isInUserAgentsFolder(folder + "/sub/com.x.plist"))
        XCTAssertFalse(StartupItemsService.isInUserAgentsFolder(folder + "/../com.x.plist"))
        XCTAssertFalse(StartupItemsService.isInUserAgentsFolder("/Library/LaunchAgents/com.x.plist"))
        XCTAssertFalse(StartupItemsService.isInUserAgentsFolder(folder + "/com.x.txt"))
    }
}

private extension Result {
    var failureValue: Failure? { if case .failure(let error) = self { error } else { nil } }
}
