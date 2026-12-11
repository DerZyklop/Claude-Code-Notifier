import AppKit
import Foundation
import Testing
@testable import ClaudeCodeNotifier

@MainActor @Suite struct ReportMenuTests {
	private static let date = Date(timeIntervalSince1970: 1_000_000)

	/// The items of the submenu that show.
	private func items(of menu: ReportMenu) -> [NSMenuItem] {
		(menu.item.submenu?.items ?? []).filter { !$0.isHidden }
	}

	private func item(_ title: String, of menu: ReportMenu) throws -> NSMenuItem {
		try #require(menu.item.submenu?.items.first { $0.title == title })
	}

	/// What the menu does for a click on `item`.
	private func click(_ item: NSMenuItem) throws {
		let action: Selector = try #require(item.action)
		_ = try #require(item.target).perform(action, with: item)
	}

	/// Checks the condition every 10 ms until it is true or 3 seconds are over.
	private func waitUntil(_ condition: () -> Bool) async -> Bool {
		let end = Date().addingTimeInterval(3)
		while !condition() {
			guard Date() < end else { return false }
			try? await Task.sleep(nanoseconds: 10_000_000)
		}
		return true
	}

	@Test(arguments: [
		(false, false, false, false, "DiDi"),
		(false, false, false, true, "DiDi ●"),
		(false, false, true, false, "DiDi – failed"),
		(false, false, true, true, "DiDi – failed ●"),
		(true, true, false, false, "DiDi – updating … 3m"),
		(true, false, false, false, "DiDi – updating …"),
		// A running report shows no failure.
		(true, true, true, false, "DiDi – updating … 3m"),
		(true, true, false, true, "DiDi – updating … 3m ●"),
		// No run, so the start does not count.
		(false, true, false, false, "DiDi"),
	])
	func theTitleNamesTheState(isRunning: Bool, hasStart: Bool, hasFailure: Bool, isUnread: Bool, expected: String) {
		let now = Self.date.addingTimeInterval(200)
		#expect(ReportMenu.title("DiDi", isRunning: isRunning, started: hasStart ? Self.date : nil, hasFailure: hasFailure,
			isUnread: isUnread, now: now) == expected)
	}

	@Test func onlyTheDotHasTheReportColor() throws {
		#expect(ReportMenu.coloredTitle("DiDi – failed") == nil)
		let title = try #require(ReportMenu.coloredTitle("DiDi ●"))
		#expect(title.string == "DiDi ●")
		var range = NSRange()
		#expect(title.attribute(.foregroundColor, at: title.length - 1, effectiveRange: &range) as? NSColor == Spinner.reportColor)
		#expect(range == NSRange(location: title.length - 1, length: 1))
		#expect(title.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil)
		#expect(title.attribute(.font, at: 0, longestEffectiveRange: &range, in: NSRange(location: 0, length: title.length)) as? NSFont
			== NSFont.menuFont(ofSize: 0))
		#expect(range.length == title.length)
	}

	@Test func theUpdateItemNamesWhatAClickDoes() {
		#expect(ReportMenu.updateTitle(isRunning: false, hasFailure: false) == "Update Now")
		#expect(ReportMenu.updateTitle(isRunning: false, hasFailure: true) == "Try Again")
		#expect(ReportMenu.updateTitle(isRunning: true, hasFailure: false) == "Stop It!")
		// A running report shows no failure.
		#expect(ReportMenu.updateTitle(isRunning: true, hasFailure: true) == ReportMenu.stopTitle)
	}

	@Test func theSubmenuHasNormalItemsOneBelowTheOther() throws {
		let overview = try ReportFixture()
		defer { overview.cleanUp() }
		let menu = ReportMenu(report: overview.report)
		#expect(menu.item.title == "Morning Overview")
		#expect(menu.item.view == nil)
		#expect(menu.item.isEnabled)
		let submenu = try #require(menu.item.submenu)
		#expect(!submenu.autoenablesItems)
		#expect(items(of: menu).map(\.title) == ["Update Now", "Open", "Stats"])
		#expect(submenu.items.allSatisfy { $0.view == nil })
		// Each item that does something has its action.
		#expect(items(of: menu).allSatisfy { $0.target === menu && $0.action != nil })
		// A kind without a stats file has no »Stats«.
		let didi = try ReportFixture(kind: .didi, claudeOutput: "", body: { _ in Data() })
		defer { didi.cleanUp() }
		let other = ReportMenu(report: didi.report)
		#expect(other.item.title == "DiDi")
		#expect(items(of: other).map(\.title) == ["Update Now", "Open"])
	}

	@Test func openIsDisabledWithoutAFile() async throws {
		let fixture = try ReportFixture()
		defer { fixture.cleanUp() }
		let menu = ReportMenu(report: fixture.report)
		#expect(try item("Update Now", of: menu).isEnabled)
		#expect(try !item("Open", of: menu).isEnabled)
		#expect(try !item("Stats", of: menu).isEnabled)
		await fixture.report.update()
		menu.refresh(now: Self.date)
		#expect(try item("Open ●", of: menu).isEnabled)
		#expect(try item("Stats", of: menu).isEnabled)
	}

	@Test func openOpensTheFileAndTakesTheDotAway() async throws {
		let fixture = try ReportFixture()
		defer { fixture.cleanUp() }
		let menu = ReportMenu(report: fixture.report)
		await fixture.report.update()
		menu.refresh(now: Self.date)
		#expect(menu.item.title == "Morning Overview ●")
		#expect(menu.item.attributedTitle?.string == "Morning Overview ●")
		#expect(items(of: menu).map(\.title) == ["Update Now", "Open ●", "Stats"])
		let open = try item("Open ●", of: menu)
		#expect(open.attributedTitle == ReportMenu.coloredTitle("Open ●"))
		try click(open)
		#expect(fixture.log.opened == [fixture.fileURL])
		menu.refresh(now: Self.date)
		#expect(menu.item.title == "Morning Overview")
		#expect(menu.item.attributedTitle == nil)
		#expect(open.title == "Open")
		#expect(open.attributedTitle == nil)
		#expect(open.isEnabled)
	}

	@Test func aClickOnTheRowOpensTheFile() async throws {
		let fixture = try ReportFixture()
		defer { fixture.cleanUp() }
		let menu = ReportMenu(report: fixture.report)
		#expect(menu.item.submenu != nil)
		// No file yet, so the click opens nothing.
		try click(menu.item)
		#expect(fixture.log.opened.isEmpty)
		await fixture.report.update()
		menu.refresh(now: Self.date)
		#expect(menu.item.title == "Morning Overview ●")
		try click(menu.item)
		#expect(fixture.log.opened == [fixture.fileURL])
		menu.refresh(now: Self.date)
		#expect(menu.item.title == "Morning Overview")
	}

	@Test func statsOpensTheStatsFile() async throws {
		let fixture = try ReportFixture()
		defer { fixture.cleanUp() }
		let menu = ReportMenu(report: fixture.report)
		await fixture.report.update()
		menu.refresh(now: Self.date)
		try click(item("Stats", of: menu))
		#expect(fixture.log.opened == [fixture.overviewFolder.appendingPathComponent("stats.md")])
		// The mark of a new file stays.
		menu.refresh(now: Self.date)
		#expect(menu.item.title == "Morning Overview ●")
	}

	@Test func updateNowStartsARun() async throws {
		let fixture = try ReportFixture()
		defer { fixture.cleanUp() }
		let menu = ReportMenu(report: fixture.report)
		try click(item("Update Now", of: menu))
		#expect(await waitUntil { fixture.claudeRun != nil && !fixture.report.isRunning })
		#expect(fixture.log.commands.filter(\.isClaudeRun).count == 1)
		#expect(!fixture.report.isStopped)
		#expect(FileManager.default.fileExists(atPath: fixture.fileURL.path))
		menu.refresh(now: Self.date)
		#expect(try item("Open ●", of: menu).isEnabled)
	}

	@Test func stopItStopsTheRunAndStartsNoSecondOne() async throws {
		let fixture = try ReportFixture()
		defer { fixture.cleanUp() }
		let shared = Locked<ReportMenu?>(nil)
		// The title of the first item during the run.
		let titleInRun = Locked<String?>(nil)
		let claudeRuns = Locked(0)
		var system = fixture.report.system
		let run = system.run
		system.run = { command in
			guard command.isClaudeRun else { return await run(command) }
			claudeRuns.update { $0 += 1 }
			await MainActor.run {
				guard let menu = shared.update({ $0 }), let first = menu.item.submenu?.items.first else { return }
				menu.refresh(now: Self.date)
				titleInRun.update { $0 = first.title }
				if let action = first.action { _ = first.target?.perform(action, with: first) }
			}
			return .init(status: 143, output: "", error: "")
		}
		let report = Report(kind: .morningOverview, system: system)
		let menu = ReportMenu(report: report)
		shared.update { $0 = menu }
		await report.update()
		#expect(titleInRun.update { $0 } == ReportMenu.stopTitle)
		#expect(report.isStopped)
		#expect(!report.isRunning)
		#expect(report.failure == nil)
		// The click starts no run.
		#expect(claudeRuns.update { $0 } == 1)
		menu.refresh(now: Self.date)
		#expect(items(of: menu).first?.title == "Update Now")
	}

	@Test func theReasonItemCutsALongFailureAndItsTooltipKeepsIt() async throws {
		let text = String(repeating: "The files of the project have no text that I can read. ", count: 3)
		let fixture = try ReportFixture(claudeOutput: text)
		defer { fixture.cleanUp() }
		let menu = ReportMenu(report: fixture.report)
		await fixture.report.update()
		menu.refresh(now: Self.date)
		let failure = try #require(fixture.report.failure)
		try #require(failure.count > 80)
		let reason = try #require(menu.item.submenu?.items.last)
		#expect(reason.title == failure.cut(to: 80))
		#expect(reason.title.count == 81)
		#expect(reason.title != failure)
		#expect(reason.toolTip == failure)
		#expect(menu.item.toolTip == failure)
		#expect(!reason.isHidden)
	}

	@Test func theReasonShowsOnlyAfterAFailure() async throws {
		let fixture = try ReportFixture(status: 401)
		defer { fixture.cleanUp() }
		let menu = ReportMenu(report: fixture.report)
		let reason = try #require(menu.item.submenu?.items.last)
		#expect(reason.isHidden)
		#expect(!reason.isEnabled)
		#expect(menu.item.toolTip == nil)
		await fixture.report.update()
		menu.refresh(now: Self.date)
		let failure = try #require(fixture.report.failure)
		#expect(menu.item.title == "Morning Overview – failed")
		#expect(menu.item.toolTip == failure)
		#expect(items(of: menu).map(\.title) == ["Try Again", "Open", "Stats", failure])
		#expect(!reason.isHidden)
		#expect(!reason.isEnabled)
		#expect(reason.toolTip == failure)
		#expect(reason.action == nil)
	}
}
