import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ClaudeCodeNotifier

/// A `stream-json` output with one `rate_limit_event`, like Claude Code 2.1 writes it.
private func output(sevenDay: String = #"{"utilization":0.405,"resetsAt":9000}"#, fable: String = #"{"utilization":0.12,"resetsAt":2000}"#) -> String {
	"""
	{"type":"system","subtype":"init","session_id":"s"}
	{"type":"assistant","message":{"content":[{"type":"text","text":"OK"}]}}
	{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","unifiedWindows":{"seven_day":\(sevenDay),"seven_day_overage_included":\(fable)}}}
	{"type":"result","subtype":"success"}
	"""
}

@Suite struct AccountUsageParseTests {
	@Test func readsBothWindows() {
		let usage = AccountUsage.parse(streamJSON: output(), now: Date(timeIntervalSince1970: 1000))
		#expect(usage == AccountUsage(sevenDay: .init(percent: 40.5, resetsAt: Date(timeIntervalSince1970: 9000)),
			fable: .init(percent: 12, resetsAt: Date(timeIntervalSince1970: 2000))))
	}

	@Test func takesTheResetTimeOfTheWeek() {
		#expect(AccountUsage.parse(streamJSON: output(), now: Date(timeIntervalSince1970: 1000))?.resetsAt == Date(timeIntervalSince1970: 9000))
		#expect(AccountUsage(fable: .init(percent: 1, resetsAt: Date(timeIntervalSince1970: 5))).resetsAt == Date(timeIntervalSince1970: 5))
	}

	@Test func countsAWindowAfterItsResetAsUnused() {
		let usage = AccountUsage.parse(streamJSON: output(), now: Date(timeIntervalSince1970: 5000))
		#expect(usage?.fable == .init(percent: 0))
		#expect(usage?.sevenDay?.percent == 40.5)
	}

	@Test func readsTheWindowOfThe5Hours() {
		let text = #"{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"five_hour":{"utilization":0.4,"resetsAt":3000},"#
			+ #""seven_day":{"utilization":0.1,"resetsAt":9000}}}}"#
		let usage = AccountUsage.parse(streamJSON: text, now: Date(timeIntervalSince1970: 1000))
		#expect(usage?.fiveHour == .init(percent: 40, resetsAt: Date(timeIntervalSince1970: 3000)))
		// The weekly limit gives the reset time of the row.
		#expect(usage?.resetsAt == Date(timeIntervalSince1970: 9000))
		#expect(AccountUsage.parse(streamJSON: output())?.fiveHour == nil)
	}

	@Test func leavesOutAMissingWindow() {
		let text = #"{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"seven_day":{"utilization":1}}}}"#
		#expect(AccountUsage.parse(streamJSON: text) == AccountUsage(sevenDay: .init(percent: 100)))
	}

	@Test func givesNilWithoutAnEvent() {
		#expect(AccountUsage.parse(streamJSON: #"{"type":"result"}"# + "\nnot json") == nil)
	}
}

@Suite struct AccountUsageDirectoryTests {
	@Test func findsTheFoldersOfClaudeCode() throws {
		let home = FileManager.default.temporaryDirectory.appendingPathComponent("AccountUsageTests-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: home) }
		for name in [".claude", ".claude-work", ".claude-b", ".claude-tool", ".other"] {
			try FileManager.default.createDirectory(at: home.appendingPathComponent(name), withIntermediateDirectories: true)
		}
		for name in [".claude-work", ".claude-b", ".other"] {
			FileManager.default.createFile(atPath: home.appendingPathComponent("\(name)/.claude.json").path, contents: Data("{}".utf8))
		}
		let directories = AccountUsageStore.configDirectories(home: home, defaultDirectory: home.appendingPathComponent(".claude"))
		#expect(directories.map(\.lastPathComponent) == [".claude", ".claude-b", ".claude-work"])
	}

	@Test func readsTheAccountIDOfAFolder() throws {
		let home = FileManager.default.temporaryDirectory.appendingPathComponent("AccountUsageTests-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: home) }
		let other = home.appendingPathComponent(".claude-b")
		try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
		FileManager.default.createFile(atPath: home.appendingPathComponent(".claude.json").path,
			contents: Data(#"{"oauthAccount":{"accountUuid":"default"}}"#.utf8))
		FileManager.default.createFile(atPath: other.appendingPathComponent(".claude.json").path, contents: Data("{}".utf8))
		#expect(AccountUsageStore.accountID(of: home.appendingPathComponent(".claude"), home: home) == "default")
		#expect(AccountUsageStore.accountID(of: other, home: home) == nil)
	}

	@Test func readsThePlanOfAFolder() throws {
		let home = FileManager.default.temporaryDirectory.appendingPathComponent("AccountUsageTests-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: home) }
		func folder(_ name: String, _ json: String?) throws -> URL {
			let directory = home.appendingPathComponent(name)
			try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
			if let json { FileManager.default.createFile(atPath: directory.appendingPathComponent(".claude.json").path, contents: Data(json.utf8)) }
			return directory
		}
		try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
		FileManager.default.createFile(atPath: home.appendingPathComponent(".claude.json").path, contents: Data(#"""
			{"oauthAccount":{"planDisplayName":"Ultra","organizationType":"claude_max","organizationRateLimitTier":"default_claude_max_20x",
			"hasExtraUsageEnabled":false,"billingType":"stripe_subscription","seatTier":null}}
			"""#.utf8))
		let max20 = AccountUsageStore.plan(of: home.appendingPathComponent(".claude"), home: home)
		#expect(max20 == AccountPlan(planDisplayName: "Ultra", organizationType: "claude_max",
			organizationRateLimitTier: "default_claude_max_20x", hasExtraUsageEnabled: false))
		#expect(max20?.name == "Ultra")
		#expect(max20?.tier == "Max 20x")

		let max5 = AccountUsageStore.plan(of: try folder(".claude-b",
			#"{"oauthAccount":{"organizationType":"claude_max","organizationRateLimitTier":"default_claude_max_5x","hasExtraUsageEnabled":true}}"#), home: home)
		#expect(max5?.name == "Claude Max")
		#expect(max5?.tier == "Max 5x")

		let bare = AccountUsageStore.plan(of: try folder(".claude-c", #"{"oauthAccount":{"organizationRateLimitTier":"default_claude_ai"}}"#), home: home)
		#expect(bare == AccountPlan(organizationRateLimitTier: "default_claude_ai"))
		#expect(bare?.name == nil)
		#expect(bare?.tier == nil)

		#expect(AccountUsageStore.plan(of: try folder(".claude-d", "{}"), home: home) == nil)
		#expect(AccountUsageStore.plan(of: try folder(".claude-e", nil), home: home) == nil)
	}
}

@MainActor @Suite struct AccountUsageStoreTests {
	private let usage = AccountUsage(sevenDay: .init(percent: 5))

	@Test func marksTheFolderWithTheLoginOfTheSessions() {
		let ids = ["/s": "x", "/a": "y", "/b": "x"]
		let store = AccountUsageStore(directories: { ["/a", "/b"].map { URL(fileURLWithPath: $0) } }, fetch: { _ in .init() },
			accountID: { ids[$0.path] }, sessionDirectory: URL(fileURLWithPath: "/s"))
		store.refreshIfStale()
		#expect(store.entries.map(\.isSessionAccount) == [false, true])
	}

	/// The folder of the sessions leaves the list when another folder has its account.
	@Test func showsTheFolderOfTheSessionsOnlyWithoutAnotherFolderOfItsAccount() {
		var ids = ["/s": "x", "/a": "y", "/b": "x"]
		let store = AccountUsageStore(directories: { ["/s", "/a", "/b"].map { URL(fileURLWithPath: $0) } }, fetch: { _ in .init() },
			accountID: { ids[$0.path] }, sessionDirectory: URL(fileURLWithPath: "/s"))
		store.refreshIfStale()
		#expect(store.entries.map(\.directory.path) == ["/a", "/b"])
		#expect(store.entries.map(\.isSessionAccount) == [false, true])
		// The sessions change to an account without its own folder.
		ids["/s"] = "z"
		store.refreshIfStale()
		#expect(store.entries.map(\.directory.path) == ["/s", "/a", "/b"])
		#expect(store.entries.map(\.isSessionAccount) == [true, false, false])
		// The folder of the sessions has no login.
		ids["/s"] = nil
		store.refreshIfStale()
		#expect(store.entries.map(\.directory.path) == ["/s", "/a", "/b"])
	}

	@Test func updatesOnlyStaleAccounts() async throws {
		var fetched: [String] = []
		let store = AccountUsageStore(directories: { [URL(fileURLWithPath: "/a"), URL(fileURLWithPath: "/b")] }, fetch: { url in
			fetched.append(url.path)
			return .init(email: "\(url.lastPathComponent)@example.com", usage: AccountUsage(sevenDay: .init(percent: 5)))
		})
		store.refreshIfStale()
		try await waitUntil { !store.isLoading }
		#expect(fetched.sorted() == ["/a", "/b"])
		#expect(store.entries.map(\.name) == ["a@example.com", "b@example.com"])
		#expect(store.entries.map(\.shortName) == ["a", "b"])
		#expect(store.entries.allSatisfy { $0.usage == usage })

		store.refreshIfStale()
		#expect(!store.isLoading)
		store.refreshIfStale(now: Date().addingTimeInterval(AccountUsageStore.maxAge + 1))
		try await waitUntil { !store.isLoading }
		#expect(fetched.count == 4)
	}

	@Test func keepsTheOldUsageAfterAFailure() async throws {
		var result = AccountUsageStore.Fetch(usage: AccountUsage(sevenDay: .init(percent: 5)))
		let store = AccountUsageStore(directories: { [URL(fileURLWithPath: "/a")] }, fetch: { _ in result })
		store.refreshAll()
		try await waitUntil { !store.isLoading }
		result = .init(failure: "offline")
		store.refreshAll()
		try await waitUntil { !store.isLoading }
		#expect(store.entries.first?.usage == usage)
		#expect(store.entries.first?.failure == "offline")
	}

	private struct Timeout: Error {}

	private func waitUntil(_ condition: () -> Bool) async throws {
		let deadline = Date().addingTimeInterval(5)
		while !condition() {
			guard Date() < deadline else { throw Timeout() }
			try await Task.sleep(nanoseconds: 10_000_000)
		}
	}
}

@Suite struct AccountUsageNewDirectoryTests {
	@Test func namesTheFolderByTheEmailAndMarksIt() throws {
		let home = FileManager.default.temporaryDirectory.appendingPathComponent("AccountUsageTests-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: home) }
		try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude-account-1"), withIntermediateDirectories: true)
		let directory = try #require(AccountUsageStore.directory(forEmail: " Mui@Example.com ", home: home))
		#expect(directory.lastPathComponent == ".claude-mui@example.com")
		try AccountUsageStore.createDirectory(directory)
		#expect(AccountUsageStore.isCreatedByApp(directory))
		#expect(!AccountUsageStore.isCreatedByApp(home.appendingPathComponent(".claude-account-1")))
	}

	@Test(arguments: ["", "mui", "mui@example", "a/b@example.com", "a b@example.com", "a@b@example.com"])
	func givesNoFolderWithoutAnEmail(text: String) {
		#expect(AccountUsageStore.directory(forEmail: text) == nil)
	}
}

@MainActor @Suite struct AccountUsageRemoveTests {
	/// A folder without the marker of the app only leaves the list, also after the next read of the folders.
	@Test func hidesAFolderOfClaudeCode() async throws {
		let home = FileManager.default.temporaryDirectory.appendingPathComponent("AccountUsageTests-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: home) }
		let folder = home.appendingPathComponent(".claude-work")
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		let defaults = MemoryDefaults()
		let store = AccountUsageStore(directories: { [URL(fileURLWithPath: "/a"), folder] }, fetch: { _ in .init() }, defaults: defaults)
		store.refreshIfStale()
		#expect(store.entries.count == 2)
		await store.remove(folder)
		store.refreshAll()
		#expect(store.entries.map(\.directory.path) == ["/a"])
		#expect(FileManager.default.fileExists(atPath: folder.path))
		#expect(defaults.stringArray(forKey: AccountUsageStore.hiddenKey) == [folder.path])
	}
}

@MainActor @Suite struct AccountUsageCardTests {
	@Test func sortsTheAccountOfVSCodeFirstThenBySoonestReset() {
		func entry(_ name: String, reset: Double?, vsCode: Bool = false) -> AccountUsageEntry {
			var entry = AccountUsageEntry(directory: URL(fileURLWithPath: "/\(name)"))
			entry.usage = reset.map { AccountUsage(sevenDay: .init(percent: 1, resetsAt: Date(timeIntervalSince1970: $0))) }
			entry.isSessionAccount = vsCode
			return entry
		}
		let entries = [entry("a", reset: nil), entry("b", reset: 300), entry("c", reset: 100), entry("d", reset: 900, vsCode: true),
			entry("e", reset: 100), entry("f", reset: nil)]
		#expect(AccountUsageCard.sorted(entries).map(\.directory.lastPathComponent) == ["d", "c", "e", "b", "a", "f"])
	}

	@Test func theShortCardShowsOnlyTheAccountOfVSCode() {
		func entry(_ name: String, vsCode: Bool = false) -> AccountUsageEntry {
			var entry = AccountUsageEntry(directory: URL(fileURLWithPath: "/\(name)"))
			entry.isSessionAccount = vsCode
			return entry
		}
		let entries = [entry("a"), entry("b", vsCode: true), entry("c")]
		#expect(AccountUsageCard.short(entries).map(\.directory.lastPathComponent) == ["b"])
		#expect(AccountUsageCard.rest(entries) == 2)
		// Two folders can have the login of VS Code.
		let twice = [entry("a", vsCode: true), entry("b"), entry("c", vsCode: true)]
		#expect(AccountUsageCard.short(twice).map(\.directory.lastPathComponent) == ["a", "c"])
		#expect(AccountUsageCard.rest(twice) == 1)
		// One account: the card has no hint.
		#expect(AccountUsageCard.rest([entry("a", vsCode: true)]) == 0)
		// Without an account of VS Code, the card shows all accounts.
		let none = [entry("a"), entry("b")]
		#expect(AccountUsageCard.short(none) == AccountUsageCard.sorted(none))
		#expect(AccountUsageCard.rest(none) == 0)
		#expect(AccountUsageCard.rest([]) == 0)
	}

	/// The short card has one row and the hint. The list of the flyout has all rows and no header.
	@Test func theShortCardIsLowerThanTheFullList() {
		let folders = ["/a", "/b", "/c", "/d"].map { URL(fileURLWithPath: $0) }
		let store = AccountUsageStore(directories: { folders }, fetch: { _ in .init() }, accountID: { _ in nil }, sessionDirectory: folders[1])
		store.refreshIfStale()
		#expect(store.entries.map(\.isSessionAccount) == [false, true, false, false])
		let one = AccountUsageStore(directories: { [folders[1]] }, fetch: { _ in .init() }, accountID: { _ in nil }, sessionDirectory: folders[1])
		one.refreshIfStale()
		let card = { (store: AccountUsageStore) in NSHostingView(rootView: AccountUsageCard(store: store, clock: MenuClock())).fittingSize.height }
		let list = NSHostingView(rootView: AccountUsageList(store: store, clock: MenuClock())).fittingSize.height
		// The hint adds a line to the card of one account.
		#expect(card(store) > card(one))
		#expect(card(store) < card(one) + 30)
		#expect(list > card(store))
	}

	@Test func theStoreNamesTheMostUsedLimitOfTheVSCodeAccount() async {
		#expect(AccountUsage().percent == nil)
		#expect(AccountUsage(sevenDay: .init(percent: 10), fable: .init(percent: 96)).percent == 96)
		#expect(AccountUsage.Window(percent: 80).isNearLimit)
		#expect(!AccountUsage.Window(percent: 79.9).isNearLimit)
		let folders = ["/a", "/b"].map { URL(fileURLWithPath: $0) }
		// Only the account of VS Code counts.
		let store = AccountUsageStore(directories: { folders }, fetch: { folder in
			.init(usage: AccountUsage(sevenDay: .init(percent: folder.path == "/a" ? 97 : 99)))
		}, accountID: { _ in nil }, sessionDirectory: folders[0])
		#expect(store.sessionPercent == nil)
		store.refreshAll()
		for _ in 0..<200 where store.isLoading { try? await Task.sleep(for: .milliseconds(10)) }
		#expect(store.sessionPercent == 97)
	}

	@Test func namesThePercentageOfEachHalf() {
		let now = Date(timeIntervalSince1970: 0)
		let week = AccountUsage.Window(percent: 24.6, resetsAt: Date(timeIntervalSince1970: 3600))
		#expect(UsagePipe.tooltip("Week", week, hasData: true, reset: nil, now: now) == "Week: 25 %, reset in 1h")
		#expect(AccountUsageCard.resetText(week.resetsAt!, now: now) == "Reset in 1h")
		#expect(UsagePipe.tooltip("Fable", week, hasData: true, reset: week.resetsAt, now: now) == "Fable: 25 %")
		#expect(UsagePipe.tooltip("Fable", nil, hasData: true, reset: nil, now: now) == "No Fable limit")
		#expect(UsagePipe.tooltip("Week", nil, hasData: false, reset: nil, now: now) == "Week: no data yet")
		#expect(UsagePipe.tooltip(AccountUsage(sevenDay: week), now: now) == "Week: 25 %\nNo Fable limit")
		// Only an account with a limit of 5 hours has its line. The limit has its own reset time, so the line names it.
		let session = AccountUsage.Window(percent: 40, resetsAt: now.addingTimeInterval(2 * 3600))
		#expect(UsagePipe.tooltip(AccountUsage(sevenDay: week, fiveHour: session), now: now)
			== "Week: 25 %\nNo Fable limit\n5 hours: 40 %, reset in 2h")
		#expect(UsagePipe.tooltip(nil, now: now) == "No data yet")
	}

	@Test func namesThePlanBelowTheEmail() {
		var entry = AccountUsageEntry(directory: URL(fileURLWithPath: "/a"), email: "mui@example.com")
		#expect(AccountUsageCard.nameTooltip(entry) == "mui@example.com")
		entry.plan = AccountPlan(planDisplayName: "Ultra", organizationType: "claude_max",
			organizationRateLimitTier: "default_claude_max_20x", hasExtraUsageEnabled: false)
		#expect(AccountUsageCard.nameTooltip(entry) == "mui@example.com\nPlan: Ultra (Max 20x)\nExtra usage: off")
		entry.plan = AccountPlan(organizationType: "claude_pro", organizationRateLimitTier: "default_claude_ai", hasExtraUsageEnabled: true)
		#expect(AccountUsageCard.nameTooltip(entry) == "mui@example.com\nPlan: Claude Pro\nExtra usage: on")
		entry.plan = AccountPlan(organizationRateLimitTier: "default_claude_max_5x")
		#expect(AccountUsageCard.nameTooltip(entry) == "mui@example.com")
	}

	@Test func readsThePlanOfEachFolder() {
		let plan = AccountPlan(planDisplayName: "Ultra")
		let store = AccountUsageStore(directories: { ["/a", "/b"].map { URL(fileURLWithPath: $0) } }, fetch: { _ in .init() },
			accountID: { _ in nil }, plan: { $0.path == "/a" ? plan : nil })
		store.refreshIfStale()
		#expect(store.entries.map(\.plan) == [plan, nil])
	}

	/// The menu measures the card before it gives the size to the menu. A card of height 0 does not show.
	@Test func hasTheHeightOfItsRows() {
		let store = AccountUsageStore(directories: { [URL(fileURLWithPath: "/a"), URL(fileURLWithPath: "/b")] }, fetch: { _ in .init() })
		store.refreshIfStale()
		let one = AccountUsageStore(directories: { [URL(fileURLWithPath: "/a")] }, fetch: { _ in .init() })
		one.refreshIfStale()
		let height = { (store: AccountUsageStore) in NSHostingView(rootView: AccountUsageCard(store: store, clock: MenuClock())).fittingSize.height }
		#expect(height(one) > 40)
		#expect(height(store) > height(one))
	}
}

@Suite struct AccountLoginTests {
	@Test(arguments: [
		("Opening browser to sign in…\nPaste code here if prompted > Login failed: Request failed with status code 400\n",
			"The login failed: Request failed with status code 400."),
		("\u{1B}[31mError: timed out.\u{1B}[0m\n\n", "The login failed: Error: timed out."),
		("", "The login failed. Try again."),
	])
	func namesTheLastLine(output: String, expected: String) {
		#expect(AccountLogin.failureText(output: output) == expected)
	}

	@Test(arguments: [
		("Opening browser to sign in…\nIf the browser didn't open, visit: https://x\nPaste code here if prompted > ", nil),
		("Paste code here if prompted > Invalid code. Please make sure the full code was copied.\n",
			"Invalid code. Please make sure the full code was copied."),
		("Paste code here if prompted > \u{1B}[31mInvalid code.\u{1B}[0m\nLogin failed: 400\n", "Login failed: 400"),
		("Opening browser to sign in…\n", nil),
	] as [(String, String?)])
	func namesTheAnswerToTheCode(output: String, expected: String?) {
		#expect(AccountLogin.promptAnswer(output: output) == expected)
	}
}
