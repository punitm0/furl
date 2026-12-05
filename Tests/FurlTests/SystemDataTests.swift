import XCTest
@testable import Furl

final class SystemDataTests: XCTestCase {

    // MARK: tmutil

    func testParsesModernTmutilOutput() {
        let text = """
        Snapshots for disk /:
        com.apple.TimeMachine.2026-12-04-091500.local
        com.apple.TimeMachine.2026-12-05-101530.local
        com.apple.TimeMachine.2026-12-03-235959.local

        """
        let result = SystemDataService.parseLocalSnapshots(text)
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result.names.first, "com.apple.TimeMachine.2026-12-04-091500.local")
        let newest = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: result.newest!)
        XCTAssertEqual(newest.day, 5)
        XCTAssertEqual(newest.hour, 10)
        XCTAssertEqual(newest.second, 30)
    }

    func testParsesHeaderOnlyAsNone() {
        let result = SystemDataService.parseLocalSnapshots("Snapshots for disk /:\n")
        XCTAssertEqual(result.count, 0)
        XCTAssertNil(result.newest)
    }

    func testParsesEmptyOutputAsNone() {
        XCTAssertEqual(SystemDataService.parseLocalSnapshots("").count, 0)
    }

    func testParsesOldBareDateFormat() {
        let result = SystemDataService.parseLocalSnapshots("2019-05-01-101530\n2019-05-02-111111\n")
        XCTAssertEqual(result.count, 2)
        XCTAssertNotNil(result.newest)
    }

    func testIgnoresUnrelatedLines() {
        let text = "Snapshots for disk /:\nsomething else\ncom.apple.TimeMachine.weird-name\n"
        let result = SystemDataService.parseLocalSnapshots(text)
        XCTAssertEqual(result.names, ["com.apple.TimeMachine.weird-name"])
        XCTAssertNil(result.newest)
    }

    func testSnapshotDateRejectsGarbage() {
        XCTAssertNil(SystemDataService.snapshotDate(in: "com.apple.TimeMachine.local"))
        XCTAssertNil(SystemDataService.snapshotDate(in: "2026-13-45-999999"))
    }

    // MARK: diskutil volume grouping

    func testGroupsVolumesByRole() {
        let volumes: [[String: Any]] = [
            ["Roles": ["System"], "CapacityInUse": Int64(13_000)],
            ["Roles": ["Preboot"], "CapacityInUse": 10_000],
            ["Roles": ["Recovery"], "CapacityInUse": Int64(1_500)],
            ["Roles": ["Update"], "CapacityInUse": Int64(80)],
            ["Roles": ["Data"], "CapacityInUse": Int64(999_999)],
            ["Roles": ["VM"], "CapacityInUse": Int64(1_073)],
            ["Roles": [String](), "CapacityInUse": Int64(5)]
        ]
        let grouped = SystemDataService.groupVolumes(volumes)
        XCTAssertEqual(grouped, SystemDataService.SystemVolumes(macOSBytes: 24_580, vmBytes: 1_073))
    }

    func testGroupVolumesNilWithoutSystemRoles() {
        XCTAssertNil(SystemDataService.groupVolumes([["Roles": ["Data"], "CapacityInUse": Int64(1)]]))
        XCTAssertNil(SystemDataService.groupVolumes([]))
    }

    // MARK: Application Support grouping

    private func folder(_ name: String, _ bytes: Int64) -> SystemDataService.FolderSize {
        SystemDataService.FolderSize(path: "/Users/me/Library/Application Support/\(name)", name: name, bytes: bytes)
    }

    func testSummarizeSortsBySizeThenName() {
        let summary = SystemDataService.summarize([folder("b", 10), folder("a", 10), folder("c", 50)], unreadableCount: 2)
        XCTAssertEqual(summary.folders.map(\.name), ["c", "a", "b"])
        XCTAssertEqual(summary.totalBytes, 70)
        XCTAssertEqual(summary.unreadableCount, 2)
    }

    func testGroupingFoldsTheRestAndKeepsLeftoversVisible() {
        let folders = (1...10).map { folder("App\($0)", Int64(1_000 - $0)) } + [folder("Gone", 1)]
        let summary = SystemDataService.summarize(folders, unreadableCount: 0)
        let grouping = AppDataGrouping(summary: summary,
                                       leftoverPaths: ["/Users/me/Library/Application Support/Gone/"],
                                       limit: 3)
        XCTAssertEqual(grouping.rows.map(\.folder.name), ["App1", "App2", "App3", "Gone"])
        XCTAssertEqual(grouping.rows.last?.isLeftover, true)
        XCTAssertEqual(grouping.hiddenCount, 7)
        XCTAssertEqual(grouping.hiddenBytes, (4...10).reduce(Int64(0)) { $0 + Int64(1_000 - $1) })
        XCTAssertEqual(grouping.leftoverCount, 1)
        XCTAssertEqual(grouping.leftoverBytes, 1)
    }

    func testGroupingWithoutLeftovers() {
        let summary = SystemDataService.summarize([folder("A", 5), folder("B", 3)], unreadableCount: 0)
        let grouping = AppDataGrouping(summary: summary, leftoverPaths: [])
        XCTAssertEqual(grouping.rows.count, 2)
        XCTAssertEqual(grouping.hiddenCount, 0)
        XCTAssertEqual(grouping.leftoverCount, 0)
    }

    // MARK: Walking Application Support

    func testApplicationSupportSkipsSymlinksAndSizesFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("furl-sysdata-\(UUID().uuidString)")
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("furl-sysdata-outside-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }
        let app = root.appendingPathComponent("SomeApp")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data(count: 64_000).write(to: app.appendingPathComponent("data.bin"))
        try Data(count: 500_000).write(to: outside.appendingPathComponent("big.bin"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Link"), withDestinationURL: outside)

        let summary = SystemDataService.applicationSupport(at: root)
        XCTAssertEqual(summary.folders.map(\.name), ["SomeApp"])
        XCTAssertGreaterThanOrEqual(summary.totalBytes, 64_000)
        XCTAssertLessThan(summary.totalBytes, 500_000)
        XCTAssertEqual(summary.unreadableCount, 0)
    }
}
