import XCTest
@testable import Furl

final class CommandBarTests: XCTestCase {
    private func catalog(canUndo: Bool = false) -> [CommandBarItem] {
        CommandBarCatalog.items(currentSection: .dashboard, isScanning: false, isCleaning: false, canUndo: canUndo)
    }

    private func top(_ query: String, in items: [CommandBarItem]? = nil) -> CommandBarItem? {
        CommandBarMatcher.results(query: query, items: items ?? catalog()).first?.items.first
    }

    func testEverySectionIsListedInSidebarOrder() {
        let sections = catalog().compactMap { item -> SidebarSection? in
            if case .section(let s) = item.action { return s } else { return nil }
        }
        XCTAssertEqual(sections, SidebarSection.allCases)
    }

    func testSectionShortcutsMatchTheMenu() {
        let items = catalog()
        for (index, section) in SidebarSection.allCases.enumerated() {
            let item = items.first { $0.action == .section(section) }
            XCTAssertEqual(item?.shortcut, index < 9 ? ["⌘", "\(index + 1)"] : [])
        }
    }

    func testEmptyQueryShowsEverythingGrouped() {
        let items = catalog()
        let groups = CommandBarMatcher.results(query: "  ", items: items)
        XCTAssertEqual(groups.map(\.group), [.sections, .actions, .settings])
        XCTAssertEqual(groups.flatMap(\.items), items)
    }

    func testKeywordsFindTheRightSection() {
        XCTAssertEqual(top("cache")?.action, .section(.junk))
        XCTAssertEqual(top("node_modules")?.action, .devTools)
        XCTAssertEqual(top("app")?.action, .section(.apps))
        XCTAssertEqual(top("uninstall")?.action, .section(.apps))
        XCTAssertEqual(top("dupes")?.action, .section(.duplicates))
        XCTAssertEqual(top("ram")?.action, .section(.processes))
    }

    func testTitleBeatsKeyword() {
        // A title prefix wins over any keyword.
        XCTAssertEqual(top("hist")?.action, .section(.activity))
        // "Scan Everything" title prefix beats the "scan" keyword on Rescan.
        XCTAssertEqual(top("scan")?.action, .scanAll)
    }

    func testBestGroupComesFirst() {
        let groups = CommandBarMatcher.results(query: "clean", items: catalog())
        XCTAssertEqual(groups.first?.group, .actions)
        XCTAssertEqual(groups.first?.items.first?.action, .cleanSafe)
        // Caches & Junk still shows, via its keyword.
        XCTAssertTrue(groups.contains { $0.items.contains { $0.action == .section(.junk) } })
    }

    func testLettersInOrderMatch() {
        XCTAssertEqual(top("lrg")?.action, .section(.largeFiles))
        XCTAssertEqual(top("gwt")?.action, .section(.worktrees))
        XCTAssertNotNil(CommandBarMatcher.subsequenceScore("lf", in: "large files"))
        XCTAssertNil(CommandBarMatcher.subsequenceScore("fl", in: "large"))
    }

    func testWordStartsAndRunsScoreHigher() {
        let wordStarts = CommandBarMatcher.subsequenceScore("lf", in: "large files")!
        let scattered = CommandBarMatcher.subsequenceScore("lf", in: "selfie")!
        XCTAssertGreaterThan(wordStarts, scattered)
    }

    func testCaseAndAccentsAreIgnored() {
        XCTAssertEqual(top("DUPLICATES")?.action, .section(.duplicates))
        XCTAssertEqual(top("dúplicates")?.action, .section(.duplicates))
    }

    func testEveryWordMustMatch() {
        XCTAssertEqual(top("large files")?.action, .section(.largeFiles))
        XCTAssertNil(top("large zebra"))
    }

    func testNoMatches() {
        XCTAssertTrue(CommandBarMatcher.results(query: "photoshop", items: catalog()).isEmpty)
    }

    func testSingleLetterDoesNotFuzzyMatch() {
        XCTAssertNil(CommandBarMatcher.score(token: "q", title: "Large Files", keywords: []))
    }

    func testUndoOnlyWhenThereIsSomethingToUndo() {
        XCTAssertFalse(catalog().contains { $0.action == .undoLastCleanup })
        XCTAssertTrue(catalog(canUndo: true).contains { $0.action == .undoLastCleanup })
    }

    func testCleaningActionsAlwaysOpenAConfirm() {
        // Every item that removes files is marked with "…": it opens its usual confirm, never runs straight away.
        for item in catalog(canUndo: true) where [.cleanSafe, .emptyFurlTrash].contains(item.action) {
            XCTAssertTrue(item.title.hasSuffix("…"), item.title)
        }
    }

    func testBusyStateDisablesActions() {
        let items = CommandBarCatalog.items(currentSection: .junk, isScanning: true, isCleaning: true, canUndo: true)
        XCTAssertFalse(items.first { $0.action == .scanAll }!.isEnabled)
        XCTAssertFalse(items.first { $0.action == .cleanSafe }!.isEnabled)
        XCTAssertEqual(items.first { $0.action == .rescanSection }?.subtitle, "Caches & Junk")
    }

    func testAccessibility() {
        let item = catalog().first { $0.action == .section(.junk) }!
        XCTAssertEqual(item.accessibilityLabel, "Caches & Junk, Free up space")
        XCTAssertEqual(item.spokenShortcut, "Command 3")
        let clean = catalog().first { $0.action == .cleanSafe }!
        XCTAssertEqual(clean.accessibilityLabel, "Clean Safe Items, Asks before anything moves")
    }
}
