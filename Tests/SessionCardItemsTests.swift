import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ClaudeCodeNotifier

@MainActor @Suite struct SessionCardPartsTests {
	private static let date = Date(timeIntervalSince1970: 1_000_000)

	private func session(_ id: String, _ cwd: String) -> Session {
		Session(id: id, cwd: cwd, started: Self.date, state: .yourTurn, updated: Self.date)
	}

	@Test func aTextTakesThePlaceOfTheRows() {
		#expect(SessionCard.parts(sessions: []) == [.init(content: .header), .init(content: .empty(hasHidden: false), isLast: true)])
		#expect(SessionCard.parts(sessions: [], hasHidden: true).last?.content == .empty(hasHidden: true))
	}

	@Test func eachSessionOfOneProjectIsAPartWithALineBetweenTheRows() {
		let (a, b, c) = (session("a", "/x/one"), session("b", "/x/one"), session("c", "/x/one"))
		#expect(SessionCard.parts(sessions: [a, b, c]) == [
			.init(content: .header),
			.init(content: .session(a)),
			.init(content: .session(b), hasDivider: true),
			.init(content: .session(c), hasDivider: true, isLast: true),
		])
	}

	@Test func eachProjectGetsAHeadline() {
		let (a, b, c) = (session("a", "/x/one"), session("b", "/x/two"), session("c", "/x/one"))
		#expect(SessionCard.parts(sessions: [a, b, c]) == [
			.init(content: .header),
			.init(content: .headline(project: "one", isFirst: true)),
			.init(content: .session(a)),
			.init(content: .session(c), hasDivider: true),
			.init(content: .headline(project: "two", isFirst: false)),
			.init(content: .session(b), isLast: true),
		])
	}

	@Test func runningReportsComeFirstWithALineBelow() {
		let (a, b) = (session("a", "/x/one"), session("b", "/x/two"))
		let running: [(title: String, started: Date?)] = [("Morning Overview", Self.date), ("DiDi", nil)]
		let reports: [SessionCard.Part] = [
			.init(content: .header),
			.init(content: .report(title: "Morning Overview", started: Self.date)),
			.init(content: .report(title: "DiDi", started: nil), hasDivider: true),
		]
		#expect(SessionCard.parts(sessions: [a], running: running) == reports + [.init(content: .session(a), hasDivider: true, isLast: true)])
		// With headlines, the line is above the first headline, and no headline is the first row of the card.
		#expect(SessionCard.parts(sessions: [a, b], running: running) == reports + [
			.init(content: .headline(project: "one", isFirst: false), hasDivider: true),
			.init(content: .session(a)),
			.init(content: .headline(project: "two", isFirst: false)),
			.init(content: .session(b), isLast: true),
		])
	}

	@Test func aReportWithoutSessionsIsTheLastPart() {
		#expect(SessionCard.parts(sessions: [], running: [("DiDi", nil)]) == [
			.init(content: .header),
			.init(content: .report(title: "DiDi", started: nil), isLast: true),
		])
	}

	@Test func onlyPartsOfTheSameKindAndPlaceHaveTheSameHeight() {
		let (a, b) = (session("a", "/x/one"), session("b", "/x/two"))
		let row = SessionCard.Part(content: .session(a))
		#expect(row.hasHeight(of: .init(content: .session(b))))
		#expect(!row.hasHeight(of: .init(content: .session(a), hasDivider: true)))
		#expect(!row.hasHeight(of: .init(content: .session(a), isLast: true)))
		#expect(!row.hasHeight(of: .init(content: .headline(project: "one", isFirst: true))))
		#expect(!SessionCard.Part(content: .headline(project: "one", isFirst: true)).hasHeight(of: .init(content: .headline(project: "one", isFirst: false))))
		#expect(SessionCard.Part(content: .headline(project: "one", isFirst: true)).hasHeight(of: .init(content: .headline(project: "two", isFirst: true))))
	}

	@Test func aCardWithoutAHeaderStartsWithItsFirstRow() {
		let (a, b) = (session("a", "/x/one"), session("b", "/x/one"))
		#expect(SessionCard.parts(sessions: [a, b], hasHeader: false) == [
			.init(content: .session(a)),
			.init(content: .session(b), hasDivider: true, isLast: true),
		])
		// With headlines, the first one is the first row of the card.
		let c = session("c", "/x/two")
		#expect(SessionCard.parts(sessions: [a, c], hasHeader: false) == [
			.init(content: .headline(project: "one", isFirst: true)),
			.init(content: .session(a)),
			.init(content: .headline(project: "two", isFirst: false)),
			.init(content: .session(c), isLast: true),
		])
	}

	@Test func theDefaultsGiveTheGroupedCardWithAHeader() {
		let (a, b) = (session("a", "/x/one"), session("b", "/x/two"))
		#expect(SessionCard.parts(sessions: [a, b], running: [], hasHidden: false, hasHeader: true)
			== SessionCard.parts(sessions: [a, b]))
		#expect(SessionCard.parts(sessions: [a, b]).first?.content == .header)
	}

	@Test func thePartsOfTheStoreMatchItsSessions() throws {
		let fixture = try SessionCardFixture(states: [.working, .yourTurn, .asksYou], cwds: ["/tmp/one", "/tmp/two", "/tmp/one"])
		let store = fixture.store
		#expect(SessionCard.parts(of: store) == SessionCard.parts(sessions: store.sortedSessions))
		let running: [(title: String, started: Date?)] = [("DiDi", nil)]
		#expect(SessionCard.parts(of: store, running: running, hasHeader: false)
			== SessionCard.parts(sessions: store.sortedSessions, running: running, hasHeader: false))
		// The text without sessions names the hidden ones.
		for id in store.sessions.keys { store.hide(id) }
		#expect(SessionCard.parts(of: store).map(\.content) == [.header, .empty(hasHidden: true)])
	}

	@Test func theCardWithoutAHeaderShowsAllSessions() throws {
		let count = 9
		let fixture = try SessionCardFixture(states: Array(repeating: .yourTurn, count: count),
			cwds: (0..<count).map { $0 < 6 ? "/tmp/one" : "/tmp/two" })
		let parts = SessionCard.parts(of: fixture.store, hasHeader: false)
		#expect(parts.compactMap(\.session).count == count)
		#expect(!parts.contains { $0.content == .header })
		// The headline of the first project is the top of the card.
		#expect(parts.first?.isHeadline == true)
		#expect(parts.filter(\.isHeadline).count == 2)
		#expect(parts.filter(\.isRow).count == count)
		#expect(parts.last?.isLast == true)
	}

	@Test func theCardWithoutAHeaderAndWithoutSessionsShowsTheEmptyText() throws {
		let fixture = try SessionCardFixture(states: [])
		#expect(SessionCard.parts(of: fixture.store, hasHeader: false) == [.init(content: .empty(hasHidden: false), isLast: true)])
		// The text names the hidden sessions.
		try fixture.set(.working, session: 0)
		fixture.store.hide("session-0")
		#expect(SessionCard.parts(of: fixture.store, hasHeader: false) == [.init(content: .empty(hasHidden: true), isLast: true)])
	}

	@Test func theHintIsAsHighAsAnotherHint() {
		let hint = SessionCard.Part.more(2)
		#expect(hint == .init(content: .more(2)))
		#expect(!hint.isRow && !hint.isHeadline)
		#expect(hint.hasHeight(of: .more(7)))
		#expect(!hint.hasHeight(of: .init(content: .more(2), isLast: true)))
		#expect(!hint.hasHeight(of: .init(content: .session(session("a", "/x/one")))))
		#expect(!hint.hasHeight(of: .init(content: .empty(hasHidden: false))))
	}

	@Test func theExpandedCardHasEachSessionAtItsPlace() throws {
		let fixture = try SessionCardFixture(states: Array(repeating: .yourTurn, count: 4), cwds: ["/tmp/one", "/tmp/one", "/tmp/two", "/tmp/two"])
		let store = fixture.store
		store.silence("session-1", for: 900)
		let short = SessionCard.shortParts(of: store)
		#expect(short.last == .init(content: .more(1), isLast: true))
		// The card that is not expanded is the short card.
		#expect(SessionCard.foldedParts(of: store, isExpanded: false) == short)
		// The expanded card is the full card, and the fold row is its last part.
		var all = SessionCard.parts(of: store)
		all[all.count - 1].isLast = false
		let expanded = SessionCard.foldedParts(of: store, isExpanded: true)
		#expect(expanded == all + [.init(content: .more(1), isLast: true)])
		// Each project has its headline only once.
		#expect(expanded.filter(\.isHeadline).count == 2)
		// A card that hides no session has no fold row.
		store.unsilence("session-1")
		#expect(SessionCard.foldedParts(of: store, isExpanded: true) == SessionCard.parts(of: store))
		#expect(SessionCard.Part.more(1).isFold && !SessionCard.Part(content: .header).isFold)
	}

	@Test func theShortCardKeepsASessionThatAsksYouInALaterProject() throws {
		let fixture = try SessionCardFixture(states: Array(repeating: .yourTurn, count: 5) + [.asksYou],
			cwds: Array(repeating: "/tmp/one", count: 5) + ["/tmp/two"])
		let store = fixture.store
		let asking = try #require(store.sessions["session-5"])
		// In the full card, the session that asks you is the last row: its project comes second.
		let parts = SessionCard.parts(of: store)
		try #require(parts.first(where: \.isHeadline)?.content == .headline(project: "one", isFirst: true))
		try #require(parts.last?.session == asking)
		let short = SessionCard.shortParts(of: store, max: MenuSplit.maxSessions)
		let kept = short.compactMap(\.session)
		#expect(kept.contains(asking))
		#expect(Set(kept.map(\.id)) == Set(store.sortedSessions.prefix(5).map(\.id)))
		// The rows keep their place in the card, below the headline of their project.
		#expect(short.map(\.content) == [.header, .headline(project: "one", isFirst: true)]
			+ kept.dropLast().map { SessionCard.Part.Content.session($0) }
			+ [.headline(project: "two", isFirst: false), .session(asking), .more(1)])
		#expect(short.map(\.isLast) == Array(repeating: false, count: short.count - 1) + [true])
		// A card that fits is the full card.
		#expect(SessionCard.shortParts(of: store, max: 6) == parts)
		#expect(SessionCard.shortParts(of: store, running: [("DiDi", nil)], max: 6) == SessionCard.parts(of: store, running: [("DiDi", nil)]))
	}

	@Test func theShortCardOfNineSessionsShowsFiveRowsAndTheHint() throws {
		let fixture = try SessionCardFixture(states: Array(repeating: .yourTurn, count: 9), cwds: Array(repeating: "/tmp/one", count: 9))
		let parts = SessionCard.parts(of: fixture.store)
		#expect(MenuSplit.rest(of: parts, max: MenuSplit.maxSessions) == 4)
		let short = SessionCard.shortParts(of: fixture.store, max: MenuSplit.maxSessions)
		#expect(short == MenuSplit.short(parts, max: MenuSplit.maxSessions))
		#expect(short.map(\.content) == [.header] + fixture.store.sortedSessions.prefix(5).map { SessionCard.Part.Content.session($0) } + [.more(4)])
		#expect(short.last?.isLast == true)
	}

	@Test func theShortCardHidesEachWorkingSession() throws {
		let fixture = try SessionCardFixture(states: [.working, .working, .yourTurn], cwds: Array(repeating: "/tmp/one", count: 3))
		let store = fixture.store
		let idle = try #require(store.sessions["session-2"])
		// In the full list, the idle session is the last row.
		#expect(store.sortedSessions.last == idle)
		// The working sessions go, also with fewer sessions than the limit.
		let short = SessionCard.shortParts(of: store)
		#expect(short.compactMap(\.session) == [idle])
		#expect(short.last?.content == .more(2))
		#expect(store.firstSessions == [idle])
		#expect(SessionCard.shortOrder(of: store.sortedSessions).first == idle)
	}

	@Test func aCardWithOnlyWorkingSessionsSaysThatNoSessionShows() throws {
		let store = try SessionCardFixture(states: [.working, .working], cwds: ["/tmp/one", "/tmp/one"]).store
		#expect(SessionCard.shortParts(of: store).map(\.content) == [.header, .empty(hasHidden: true), .more(2)])
	}

	// MARK: - Silent sessions

	/// The short card of `sessions` in this order, with the silent sessions `silent`.
	private func short(_ sessions: [Session], running: [(title: String, started: Date?)] = [], max: Int = MenuSplit.maxSessions,
		silent: Set<String>) -> [SessionCard.Part] {
		SessionCard.short(SessionCard.parts(sessions: sessions, running: running), order: sessions, max: max) { silent.contains($0.id) }
	}

	@Test func aSilentSessionIsNotInTheShortCard() {
		let sessions = ["a", "b", "c"].map { session($0, "/x/one") }
		let parts = SessionCard.parts(sessions: sessions)
		// A card that fits and has no silent session is the full card.
		#expect(short(sessions, silent: []) == parts)
		// One silent session makes the card short, also with fewer sessions than the limit.
		let short = short(sessions, silent: ["b"])
		#expect(short.map(\.content) == [.header, .session(sessions[0]), .session(sessions[2]), .more(1)])
		#expect(short.map(\.hasDivider) == [false, false, true, false])
		#expect(short.map(\.isLast) == [false, false, false, true])
	}

	@Test func aSilentSessionDoesNotCountForTheLimit() {
		let sessions = (0..<8).map { session("s\($0)", "/x/one") }
		// Two of the first five are silent, so the next two move up.
		let short = short(sessions, silent: ["s0", "s3"])
		#expect(short.compactMap(\.session?.id) == ["s1", "s2", "s4", "s5", "s6"])
		// The hint counts each session that the card leaves out: two silent ones and one above the limit.
		#expect(short.last?.content == .more(3))
		// A silent session below the limit only adds to the hint.
		let below = self.short(sessions, silent: ["s7"])
		#expect(below.compactMap(\.session?.id) == ["s0", "s1", "s2", "s3", "s4"])
		#expect(below.last?.content == .more(3))
		// Exactly the limit and one silent session: four rows and the hint.
		let five = self.short(Array(sessions.prefix(5)), silent: ["s4"])
		#expect(five.compactMap(\.session?.id) == ["s0", "s1", "s2", "s3"])
		#expect(five.last?.content == .more(1))
	}

	@Test func theFirstRowOfTheShortCardHasNoLineAboveIt() {
		let sessions = ["a", "b", "c"].map { session($0, "/x/one") }
		// The first session is silent, so the second one is the first row.
		let short = short(sessions, silent: ["a"])
		#expect(short.map(\.content) == [.header, .session(sessions[1]), .session(sessions[2]), .more(1)])
		#expect(short.map(\.hasDivider) == [false, false, true, false])
		// Below a report, the first session keeps its line.
		let below = self.short(sessions, running: [("DiDi", nil)], silent: ["a"])
		#expect(below.map(\.content) == [.header, .report(title: "DiDi", started: nil), .session(sessions[1]), .session(sessions[2]), .more(1)])
		#expect(below.map(\.hasDivider) == [false, false, true, true, false])
	}

	@Test func aProjectWithOnlySilentSessionsLosesItsHeadline() {
		let one = ["a", "b"].map { session($0, "/x/one") }
		let two = ["c", "d"].map { session($0, "/x/two") }
		let full = SessionCard.parts(sessions: one + two)
		#expect(full.filter(\.isHeadline).count == 2)
		// The first project goes, so the headline of the second one takes its place below the header.
		let first = short(one + two, silent: ["a", "b"])
		#expect(first.map(\.content) == [.header, .headline(project: "two", isFirst: true), .session(two[0]), .session(two[1]), .more(2)])
		#expect(first.map(\.hasDivider) == [false, false, false, true, false])
		// The last project goes.
		let last = short(one + two, silent: ["c", "d"])
		#expect(last.map(\.content) == [.header, .headline(project: "one", isFirst: true), .session(one[0]), .session(one[1]), .more(2)])
		// The first session of each project is silent: the rows below the headlines have no line.
		let both = short(one + two, silent: ["a", "c"])
		#expect(both.map(\.content) == [.header, .headline(project: "one", isFirst: true), .session(one[1]),
			.headline(project: "two", isFirst: false), .session(two[1]), .more(2)])
		#expect(both.allSatisfy { !$0.hasDivider })
		// Below a report, the headline that moves up has the line of the first headline.
		let report = short(one + two, running: [("DiDi", nil)], silent: ["a", "b"])
		#expect(report.map(\.content) == [.header, .report(title: "DiDi", started: nil), .headline(project: "two", isFirst: false),
			.session(two[0]), .session(two[1]), .more(2)])
		#expect(report.map(\.hasDivider) == [false, false, true, false, true, false])
	}

	@Test func aCardWithOnlySilentSessionsSaysThatNoSessionShows() {
		let sessions = ["a", "b"].map { session($0, "/x/one") }
		let short = short(sessions, silent: ["a", "b"])
		#expect(short.map(\.content) == [.header, .empty(hasHidden: true), .more(2)])
		#expect(short.map(\.isLast) == [false, false, true])
		// Sessions of two projects leave no headline.
		let projects = self.short([session("a", "/x/one"), session("b", "/x/two")], silent: ["a", "b"])
		#expect(projects.map(\.content) == [.header, .empty(hasHidden: true), .more(2)])
		// A running report is a row, so the card needs no text.
		let report = self.short(sessions, running: [("DiDi", nil)], silent: ["a", "b"])
		#expect(report.map(\.content) == [.header, .report(title: "DiDi", started: nil), .more(2)])
	}

	@Test func anImportantSessionThatDoesNotWorkAlwaysStaysInTheShortCard() {
		var sessions = ["a", "b", "c", "d"].map { session($0, "/x/one") }
		for index in 1...3 { sessions[index].state = .yourTurn }
		sessions[1].isImportant = true
		let ids = { (parts: [SessionCard.Part]) in parts.compactMap(\.session?.id) }
		// A silent important session stays, and a silent session without the mark goes.
		let silent = self.short(sessions, silent: ["b", "c"])
		#expect(ids(silent) == ["a", "b", "d"])
		#expect(silent.last?.content == .more(1))
		// Only the important session is silent: the card is the full card.
		#expect(self.short(sessions, silent: ["b"]) == SessionCard.parts(sessions: sessions))
		// More important sessions than the limit: all of them stay, and no other session gets a place.
		sessions[2].isImportant = true
		sessions[3].isImportant = true
		let many = self.short(sessions, max: 2, silent: ["d"])
		#expect(ids(many) == ["b", "c", "d"])
		#expect(many.last?.content == .more(1))
	}

	@Test func anImportantSessionThatWorksIsLikeEachOtherWorkingSession() {
		var sessions = ["a", "b", "c", "d"].map { session($0, "/x/one") }
		sessions[1].isImportant = true
		sessions[1].state = .working
		let ids = { (parts: [SessionCard.Part]) in parts.compactMap(\.session?.id) }
		// It is not on the short card, with or without a silence.
		let short = self.short(sessions, silent: [])
		#expect(ids(short) == ["a", "c", "d"])
		#expect(short.last?.content == .more(1))
		#expect(ids(self.short(sessions, silent: ["b"])) == ["a", "c", "d"])
		// It comes after the idle sessions.
		#expect(SessionCard.shortOrder(of: sessions).map(\.id) == ["a", "c", "d", "b"])
	}

	@Test func theShortCardFollowsTheStartAndTheEndOfASilence() throws {
		let fixture = try SessionCardFixture(states: Array(repeating: .yourTurn, count: 6), cwds: Array(repeating: "/tmp/one", count: 6))
		let store = fixture.store
		let sorted = store.sortedSessions
		let ids = { (parts: [SessionCard.Part]) in parts.compactMap(\.session?.id) }
		#expect(ids(SessionCard.shortParts(of: store)) == sorted.prefix(5).map(\.id))
		// An idle session gets silent: it leaves the card, and the sixth session moves up.
		try #require(sorted[1].shownState == .yourTurn)
		store.silence(sorted[1].id, for: .infinity)
		#expect(store.silences[sorted[1].id] != nil)
		var short = SessionCard.shortParts(of: store)
		#expect(ids(short) == [0, 2, 3, 4, 5].map { sorted[$0].id })
		#expect(short.last?.content == .more(1))
		// The full list keeps the silent session.
		#expect(ids(SessionCard.parts(of: store, hasHeader: false)) == sorted.map(\.id))
		// The silence ends: the session is back at its place.
		store.unsilence(sorted[1].id)
		short = SessionCard.shortParts(of: store)
		#expect(ids(short) == sorted.prefix(5).map(\.id))
		#expect(short.last?.content == .more(1))
	}

	@Test func aNewStateEndsTheSilenceAndBringsTheSessionBack() throws {
		let fixture = try SessionCardFixture(states: [.yourTurn, .yourTurn, .yourTurn], cwds: Array(repeating: "/tmp/one", count: 3))
		let store = fixture.store
		#expect(SessionCard.shortParts(of: store) == SessionCard.parts(of: store))
		store.silence("session-1", for: .infinity)
		let short = SessionCard.shortParts(of: store)
		#expect(!short.contains { $0.session?.id == "session-1" })
		#expect(short.last?.content == .more(1))
		// The session asks you, so its silence ends and the card is the full card.
		try fixture.set(.asksYou, session: 1, cwd: "/tmp/one")
		#expect(store.silences.isEmpty)
		#expect(SessionCard.shortParts(of: store) == SessionCard.parts(of: store))
	}

	@Test func aSilenceWithLessThanThreeMinutesLeftKeepsTheSessionInTheShortCard() throws {
		let store = try SessionCardFixture(states: [.yourTurn, .asksYou], cwds: ["/tmp/one", "/tmp/one"]).store
		let id = try #require(store.sessions.keys.sorted().first)
		let start = Date()
		store.silence(id, for: 900)
		#expect(!SessionCard.shortParts(of: store, now: start).compactMap(\.session?.id).contains(id))
		#expect(!SessionCard.shortParts(of: store, now: start.addingTimeInterval(700)).compactMap(\.session?.id).contains(id))
		#expect(SessionCard.shortParts(of: store, now: start.addingTimeInterval(730)) == SessionCard.parts(of: store))
	}

	@Test func theShortCardWithOnlySilentSessionsHasAHeight() throws {
		let fixture = try SessionCardFixture(states: [.yourTurn, .asksYou], cwds: ["/tmp/one", "/tmp/one"])
		for id in fixture.store.sessions.keys { fixture.store.silence(id, for: 900) }
		let model = SessionCardModel()
		model.parts = SessionCard.shortParts(of: fixture.store)
		#expect(model.parts.map(\.content) == [.header, .empty(hasHidden: true), .more(2)])
		let heights = model.parts.indices.map {
			NSHostingView(rootView: SessionCard(model: model, slot: $0, setup: fixture.setup, clock: MenuClock())).fittingSize.height
		}
		#expect(heights.allSatisfy { $0 > 0 })
	}
}

/// The card items of a ``SessionCardFixture`` in a menu, with one more item below them.
@MainActor
private struct ItemsFixture {
	let sessions: SessionCardFixture
	let items: SessionCardItems
	let menu = NSMenu()
	let below = NSMenuItem(title: "Below", action: nil, keyEquivalent: "")
	let opened = Opened()
	let running = Running()

	final class Opened {
		var ids: [String] = []
	}

	/// The running reports of the card.
	final class Running {
		var reports: [(title: String, started: Date?)] = []
	}

	init(states: [SessionState], cwds: [String]? = nil, folds: Bool = false) throws {
		sessions = try SessionCardFixture(states: states, cwds: cwds)
		items = SessionCardItems(store: sessions.store, setup: sessions.setup, clock: MenuClock(), running: { [running] in running.reports },
			open: { [opened] in opened.ids.append($0.id) }, folds: folds)
		menu.addItem(NSMenuItem(title: "Above", action: nil, keyEquivalent: ""))
		items.add(to: menu)
		menu.addItem(below)
	}

	func view(of item: NSMenuItem) throws -> MenuItemKeyView {
		try #require(item.view as? MenuItemKeyView)
	}

	/// What the menu does for a key: it gives the key to the view of `item`, if this view takes the keys.
	func press(_ keyCode: UInt16, on item: NSMenuItem) throws {
		let view = try view(of: item)
		// Not `keyDown(with:)`: a view outside a window beeps for a key that it passes on.
		_ = try view.handleKey(Self.key(keyCode))
	}

	static func key(_ keyCode: UInt16) throws -> NSEvent {
		try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
			characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: keyCode))
	}

	/// The heights of the item views, from the top.
	var heights: [CGFloat] { items.items.map { $0.view?.frame.height ?? 0 } }
}

/// Puts the views of `items` into a window that is not on the screen, like an open menu does.
@MainActor
private func show(_ items: [NSMenuItem]) -> NSWindow {
	let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: [], backing: .buffered, defer: true)
	window.isReleasedWhenClosed = false
	for item in items { item.view.map { window.contentView?.addSubview($0) } }
	return window
}

@MainActor @Suite struct SessionCardItemsTests {
	@Test func theCardIsAStackOfItemsInTheMenu() throws {
		let fixture = try ItemsFixture(states: [.working, .yourTurn], cwds: ["/tmp/one", "/tmp/one"])
		#expect(fixture.items.items.count == fixture.sessions.parts.count)
		// The title of a session item is for the type-select. The other parts have none.
		#expect(fixture.menu.items.map(\.title) == ["Above", "", "one", "one", "Below"])
		#expect(fixture.items.items.allSatisfy { $0.view is MenuItemKeyView })
		#expect(fixture.heights.allSatisfy { $0 > 0 && $0 == $0.rounded() })
	}

	@Test func theFoldRowShowsAndHidesTheHiddenSessions() throws {
		let fixture = try ItemsFixture(states: Array(repeating: .yourTurn, count: 7), cwds: Array(repeating: "/tmp/one", count: 7), folds: true)
		let items = fixture.items
		// The header, five sessions and the fold row.
		#expect(items.model.parts.map(\.content).last == .more(2))
		#expect(items.items.count == 7)
		// The arrow keys stop at the sessions and at the fold row.
		#expect(items.items.map(\.isEnabled) == [false, true, true, true, true, true, true])
		// Return on the fold row shows all sessions. The fold row is the last part again.
		items.highlight(items.items[6])
		#expect(items.model.highlightedSlot == 6)
		try fixture.press(36, on: items.items[6])
		#expect(items.model.isExpanded)
		#expect(items.items.count == 9)
		#expect(items.model.parts.map(\.content).last == .more(2))
		#expect(items.model.parts.compactMap(\.session) == fixture.sessions.store.sortedSessions)
		#expect(items.items.map(\.isEnabled) == [false] + Array(repeating: true, count: 8))
		#expect(fixture.opened.ids.isEmpty)
		#expect(fixture.menu.items.last === fixture.below)
		// Return on the fold row hides them again.
		items.highlight(items.items[8])
		try fixture.press(36, on: items.items[8])
		#expect(!items.model.isExpanded)
		#expect(items.items.count == 7)
		#expect(fixture.menu.items.count == 9)
		// The card folds again when the menu closes.
		items.toggleFold()
		items.close()
		#expect(!items.model.isExpanded)
	}

	@Test func aSessionThatGetsSilentLeavesTheCardThatIsNotExpanded() throws {
		let fixture = try ItemsFixture(states: [.yourTurn, .yourTurn, .yourTurn], cwds: Array(repeating: "/tmp/one", count: 3), folds: true)
		let items = fixture.items
		#expect(items.items.count == 4)
		fixture.sessions.store.silence("session-1", for: 900)
		items.sync()
		#expect(items.model.parts.map(\.content).last == .more(1))
		#expect(items.items.compactMap { items.session(of: $0)?.id }.sorted() == ["session-0", "session-2"])
		items.toggleFold()
		#expect(items.items.compactMap { items.session(of: $0)?.id }.sorted() == ["session-0", "session-1", "session-2"])
		// The silence ends: the card has no fold row.
		fixture.sessions.store.unsilence("session-1")
		items.sync()
		#expect(items.model.parts == SessionCard.parts(of: fixture.sessions.store))
	}

	@Test func aRightClickGivesTheRowTheSilenceChoicesAsItsSubmenu() throws {
		let fixture = try ItemsFixture(states: [.yourTurn, .yourTurn], cwds: ["/tmp/one", "/tmp/one"])
		let item = fixture.items.items[1]
		fixture.items.silenceMenu.toggle(on: item)
		let submenu = try #require(item.submenu)
		#expect(submenu.items.map(\.title) == ["Silence This Session", "For 3 Minutes", "For 15 Minutes", "For 30 Minutes", "For 1 Hour",
			"Tomorrow at 09:00", "Next Monday at 09:00", "Until Its State Changes"])
		#expect(submenu.items.map(\.isEnabled) == [false, true, true, true, true, true, true, true])
		// The card keeps its rows.
		#expect(fixture.menu.items.count == 5)
		fixture.items.silenceMenu.openChoices()
		fixture.items.silenceMenu.toggle(on: item)
		#expect(item.submenu == nil)
		// The header of the card is no row of a session.
		fixture.items.silenceMenu.toggle(on: fixture.items.items[0])
		#expect(fixture.items.items[0].submenu == nil)
	}

	@Test func onlyOneRowHasTheSilenceChoices() throws {
		let fixture = try ItemsFixture(states: [.yourTurn, .yourTurn], cwds: ["/tmp/one", "/tmp/one"])
		fixture.items.silenceMenu.toggle(on: fixture.items.items[1])
		fixture.items.silenceMenu.toggle(on: fixture.items.items[2])
		#expect(fixture.items.items.map { $0.submenu != nil } == [false, false, true])
		fixture.items.silenceMenu.close()
		#expect(fixture.items.items.allSatisfy { $0.submenu == nil })
	}

	@Test func aSilenceChoiceSilencesOnlyItsSessionAndTheRowShowsTheEnd() throws {
		let fixture = try ItemsFixture(states: [.yourTurn, .yourTurn], cwds: ["/tmp/one", "/tmp/one"])
		let session = try #require(fixture.items.model.parts[1].session)
		let item = fixture.items.items[1]
		fixture.items.silenceMenu.toggle(on: item)
		fixture.items.silenceMenu.choose(try #require(item.submenu?.items.first { $0.title == "For 30 Minutes" }))
		let end = try #require(fixture.sessions.store.silences[session.id]?.end)
		#expect(abs(end.timeIntervalSinceNow - 1800) < 5)
		#expect(fixture.sessions.store.silences.count == 1)
		fixture.items.sync()
		#expect(fixture.items.model.silenceEnds == [session.id: end])
		// The choices of a silent session name the end of the silence and can end it.
		fixture.items.silenceMenu.openChoices()
		fixture.items.silenceMenu.toggle(on: item)
		fixture.items.silenceMenu.toggle(on: item)
		let submenu = try #require(item.submenu)
		#expect(submenu.items.first?.title == SilenceKind.session.text(end: end))
		fixture.items.silenceMenu.choose(try #require(submenu.items.first { $0.title == "End Silence" }))
		#expect(fixture.sessions.store.silences.isEmpty)
	}

	@Test func theSilenceTextNamesTheEnd() {
		#expect(SilenceKind.session.text(end: .distantFuture) == "Silent until its state changes")
		#expect(SilenceKind.slack.text(end: .distantFuture) == "Silent until a new message comes")
		#expect(SilenceKind.session.text(end: Date()).hasPrefix("Silent until "))
		let now = Date(timeIntervalSince1970: 1_800_000_000)
		let tomorrow = SilenceKind.tomorrowMorning(after: now, calendar: utcCalendar)
		#expect(SilenceKind.session.text(end: tomorrow, calendar: utcCalendar).hasPrefix("Silent until "))
		#expect(!SilenceKind.session.text(end: now, calendar: utcCalendar).contains("tomorrow"))
		// A later end has its weekday: 1 800 000 000 is a Friday.
		let monday = SilenceKind.nextMondayMorning(after: now, calendar: utcCalendar)
		#expect(SilenceKind.session.text(end: monday, calendar: utcCalendar).hasPrefix("Silent until Monday at "))
	}

	@Test func theCountdownShowsMinutesAndSeconds() {
		let now = Date(timeIntervalSince1970: 1_000)
		#expect(SessionCard.countdown(to: now.addingTimeInterval(1800), now: now) == "30:00")
		#expect(SessionCard.countdown(to: now.addingTimeInterval(59.2), now: now) == "1:00")
		#expect(SessionCard.countdown(to: now.addingTimeInterval(3900), now: now) == "1:05:00")
		#expect(SessionCard.countdown(to: now.addingTimeInterval(-5), now: now) == "0:00")
	}

	@Test func theArrowKeysStopOnlyAtTheSessions() throws {
		let fixture = try ItemsFixture(states: [.working, .yourTurn], cwds: ["/tmp/one", "/tmp/two"])
		// The header and the two headlines are not enabled.
		#expect(fixture.items.items.map(\.isEnabled) == [false, false, true, false, true])
		// The menu does not enable the items without an action again.
		#expect(!fixture.menu.autoenablesItems)
		let empty = try ItemsFixture(states: [])
		#expect(empty.items.items.map(\.isEnabled) == [false, false])
	}

	@Test(arguments: [36, 76, 49] as [UInt16])
	func returnEnterAndSpaceOpenTheHighlightedSession(keyCode: UInt16) throws {
		let fixture = try ItemsFixture(states: [.working, .yourTurn], cwds: ["/tmp/one", "/tmp/one"])
		let items = fixture.items.items
		fixture.items.highlight(items[2])
		try fixture.press(keyCode, on: items[2])
		#expect(fixture.opened.ids == ["session-1"])
		// The view of another item does not take the key.
		try fixture.press(keyCode, on: items[1])
		#expect(fixture.opened.ids == ["session-1"])
	}

	@Test func otherKeysOpenNothing() throws {
		let fixture = try ItemsFixture(states: [.working])
		let item = fixture.items.items[1]
		fixture.items.highlight(item)
		// Arrow down, arrow right, Escape and the letter a go to the menu.
		for keyCode in [125, 124, 53, 0] as [UInt16] { #expect(try !fixture.view(of: item).handleKey(ItemsFixture.key(keyCode))) }
		#expect(fixture.opened.ids == [])
		#expect(try fixture.view(of: item).handleKey(ItemsFixture.key(36)))
		#expect(fixture.opened.ids == ["session-0"])
	}

	@Test func theCardKnowsTheHighlightedItem() throws {
		let fixture = try ItemsFixture(states: [.working, .yourTurn], cwds: ["/tmp/one", "/tmp/one"])
		let items = fixture.items.items
		let takesKeys = { try items.map { try fixture.view(of: $0).takesKeys } }
		#expect(try takesKeys() == [false, false, false])
		fixture.items.highlight(items[2])
		#expect(fixture.items.model.highlightedSlot == 2)
		// Only the view of the highlighted item takes the keys.
		#expect(try takesKeys() == [false, false, true])
		#expect(try fixture.view(of: items[2]).acceptsFirstResponder)
		#expect(try !fixture.view(of: items[1]).acceptsFirstResponder)
		fixture.items.highlight(fixture.below)
		#expect(fixture.items.model.highlightedSlot == nil)
		#expect(try takesKeys() == [false, false, false])
		fixture.items.highlight(items[1])
		fixture.items.highlight(nil)
		#expect(fixture.items.model.highlightedSlot == nil)
		fixture.items.highlight(items[1])
		fixture.items.close()
		#expect(fixture.items.model.highlightedSlot == nil)
		#expect(try takesKeys() == [false, false, false])
	}

	@Test func aPartWithoutASessionGetsNoHighlight() throws {
		let fixture = try ItemsFixture(states: [.working, .yourTurn], cwds: ["/tmp/one", "/tmp/one"])
		let items = fixture.items.items
		fixture.items.highlight(items[0])
		#expect(fixture.items.model.highlightedSlot == nil)
		fixture.items.highlight(items[1])
		// A session of a second project puts a headline at the place of the highlighted row.
		try fixture.sessions.set(.yourTurn, session: 2, cwd: "/tmp/two")
		fixture.items.sync()
		#expect(fixture.items.session(of: items[1]) == nil)
		#expect(fixture.items.model.highlightedSlot == nil)
		#expect(try !fixture.view(of: items[1]).takesKeys)
		try fixture.press(36, on: items[1])
		#expect(fixture.opened.ids == [])
	}

	@Test func aNewSessionAddsAnItemBelowTheOthers() throws {
		let fixture = try ItemsFixture(states: [.yourTurn])
		let old = fixture.items.items
		let window = show(old)
		defer { window.close() }
		let title = String(repeating: "long title ", count: 20)
		try fixture.sessions.set(.working, session: 1, cwd: "/tmp/project-0", title: title)
		fixture.items.sync()
		#expect(fixture.items.items.count == old.count + 1)
		// The header keeps its item. The row that is not the bottom of the card now has another height, so it gets a
		// new item: the open menu does not always follow a new height of a view.
		#expect(fixture.items.items[0] === old[0])
		#expect(fixture.items.items[1] !== old[1])
		#expect(old[1].menu == nil)
		#expect(fixture.menu.items.map(\.title) == ["Above", "", title, "project-0", "Below"])
		// The new item does not make the menu wider.
		#expect(fixture.items.items.map { $0.view?.frame.width } == [300, 300, 300])
		// The working session is the first row now.
		#expect(fixture.items.session(of: fixture.items.items[1])?.id == "session-1")
		#expect(fixture.items.items.map(\.isEnabled) == [false, true, true])
	}

	@Test func theItemsStayWhenTheOrderChanges() throws {
		let fixture = try ItemsFixture(states: [])
		try fixture.sessions.set(.working, session: 0, cwd: "/tmp/one", title: "Alpha")
		try fixture.sessions.set(.yourTurn, session: 1, cwd: "/tmp/one", title: "Beta")
		fixture.items.sync()
		let old = fixture.items.items
		#expect(old.map { fixture.items.session(of: $0)?.id } == [nil, "session-0", "session-1"])
		#expect(old.map(\.title) == ["", "Alpha", "Beta"])
		fixture.items.highlight(old[1])
		try fixture.sessions.set(.asksYou, session: 1)
		fixture.items.sync()
		#expect(fixture.items.items.elementsEqual(old) { $0 === $1 })
		#expect(old.map { fixture.items.session(of: $0)?.id } == [nil, "session-1", "session-0"])
		#expect(old.map(\.title) == ["", "Beta", "Alpha"])
		// The highlight keeps its place, and Return opens the session that the item shows now.
		#expect(fixture.items.model.highlightedSlot == 1)
		try fixture.press(36, on: old[1])
		#expect(fixture.opened.ids == ["session-1"])
	}

	@Test func aHiddenSessionRemovesItsItem() throws {
		let fixture = try ItemsFixture(states: [.working, .yourTurn], cwds: ["/tmp/one", "/tmp/one"])
		fixture.items.highlight(fixture.items.items[2])
		fixture.sessions.store.hide("session-1")
		fixture.items.sync()
		#expect(fixture.items.items.count == 2)
		#expect(fixture.menu.items.map(\.title) == ["Above", "", "one", "Below"])
		// The highlighted item is gone.
		#expect(fixture.items.model.highlightedSlot == nil)
		fixture.sessions.store.hide("session-0")
		fixture.items.sync()
		#expect(fixture.items.model.parts.map(\.content) == [.header, .empty(hasHidden: true)])
		#expect(fixture.items.items.map(\.isEnabled) == [false, false])
		#expect(fixture.menu.items.map(\.title) == ["Above", "", "", "Below"])
	}

	@Test func aRunningReportGetsAnItemAboveTheSessions() throws {
		let fixture = try ItemsFixture(states: [.working])
		fixture.running.reports = [("Morning Overview", Date())]
		fixture.items.sync()
		#expect(fixture.items.model.parts.map(\.content) == [.header, .report(title: "Morning Overview", started: fixture.running.reports[0].started),
			.session(try #require(fixture.sessions.store.sessions["session-0"]))])
		// The arrow keys skip the report.
		#expect(fixture.items.items.map(\.isEnabled) == [false, false, true])
		fixture.running.reports = []
		fixture.items.sync()
		#expect(fixture.items.items.map(\.isEnabled) == [false, true])
	}

	@Test func eachItemGetsTheHeightOfItsNewPart() throws {
		let fixture = try ItemsFixture(states: [.working, .yourTurn, .yourTurn], cwds: ["/tmp/one", "/tmp/one", "/tmp/two"])
		// One project is left, so the headlines go away and other parts take their places.
		fixture.sessions.store.hide("session-2")
		fixture.items.sync()
		let fresh = try ItemsFixture(states: [.working, .yourTurn], cwds: ["/tmp/one", "/tmp/one"])
		#expect(fixture.heights == fresh.heights)
		// The last part has the bottom edge of the card, so it is higher than the same row above it.
		#expect(fixture.heights[2] > fixture.heights[1])
	}

	@Test func aClosedMenuKeepsItsItems() throws {
		let fixture = try ItemsFixture(states: [.working])
		fixture.items.close()
		try fixture.sessions.set(.working, session: 1, cwd: "/tmp/project-0")
		fixture.items.sync()
		#expect(fixture.items.items.count == 2)
		// The next menu gets new items.
		let menu = NSMenu()
		fixture.items.add(to: menu)
		#expect(menu.items.count == 3)
		#expect(menu.items.elementsEqual(fixture.items.items) { $0 === $1 })
	}
}

/// The two session cards of a menu for the sessions of a ``SessionCardFixture``: the card of the menu with one more item
/// below it, and the card without a header in a submenu, like the flyout. They share the silence choices.
@MainActor
private struct TwoCardsFixture {
	let sessions: SessionCardFixture
	let silenceMenu = SilenceMenu()
	let top: SessionCardItems
	let rest: SessionCardItems
	let menu = NSMenu()
	let submenu = NSMenu()
	let below = NSMenuItem(title: "Below", action: nil, keyEquivalent: "")

	/// Beta works and Alpha waits for you, both in the same project.
	init() throws {
		sessions = try SessionCardFixture(states: [])
		try sessions.set(.yourTurn, session: 0, cwd: "/tmp/one", title: "Alpha")
		try sessions.set(.working, session: 1, cwd: "/tmp/one", title: "Beta")
		top = SessionCardItems(store: sessions.store, setup: sessions.setup, clock: MenuClock(), silenceMenu: silenceMenu, open: { _ in })
		rest = SessionCardItems(store: sessions.store, setup: sessions.setup, clock: MenuClock(), silenceMenu: silenceMenu, open: { _ in },
			hasHeader: false)
		top.add(to: menu)
		menu.addItem(below)
		rest.add(to: submenu)
	}

	func sync() {
		top.sync()
		rest.sync()
	}
}

@MainActor @Suite struct TwoSessionCardsTests {
	@Test func bothCardsShowAllSessions() throws {
		let fixture = try TwoCardsFixture()
		#expect(fixture.menu.items.map(\.title) == ["", "Beta", "Alpha", "Below"])
		// The card of the submenu has no header, so its first row is the top of the card.
		#expect(fixture.submenu.items.map(\.title) == ["Beta", "Alpha"])
		#expect(fixture.rest.items.map(\.isEnabled) == [true, true])
		#expect(!fixture.submenu.autoenablesItems)
		// A new session gets a row in both cards.
		try fixture.sessions.set(.asksYou, session: 2, cwd: "/tmp/one", title: "Gamma")
		fixture.sync()
		#expect(fixture.menu.items.map(\.title) == ["", "Gamma", "Beta", "Alpha", "Below"])
		#expect(fixture.submenu.items.map(\.title) == ["Gamma", "Beta", "Alpha"])
		// Without sessions, the card of the submenu keeps one item with the text.
		for id in ["session-0", "session-1", "session-2"] { fixture.sessions.store.hide(id) }
		fixture.sync()
		#expect(fixture.rest.model.parts == [.init(content: .empty(hasHidden: true), isLast: true)])
		#expect(fixture.submenu.items.map(\.isEnabled) == [false])
	}

	@Test func aClosedSubmenuGivesEachViewTheSizeOfItsPart() throws {
		let fixture = try TwoCardsFixture()
		let sizes = { fixture.rest.items.map { $0.view?.frame.size } }
		// The sizes of the same parts in a new menu.
		let fresh = {
			let card = SessionCardItems(store: fixture.sessions.store, setup: fixture.sessions.setup, clock: MenuClock(), open: { _ in },
				hasHeader: false)
			card.add(to: NSMenu())
			return card.items.map { $0.view?.frame.size }
		}
		let title = String(repeating: "long title ", count: 20)
		let short = try #require(sizes().first??.width)
		// A session with a long title takes the place of both sessions.
		fixture.sessions.store.hide("session-0")
		fixture.sessions.store.hide("session-1")
		try fixture.sessions.set(.working, session: 2, cwd: "/tmp/one", title: title)
		fixture.sync()
		#expect(fixture.rest.model.parts.compactMap(\.session).map(\.id) == ["session-2"])
		#expect(sizes() == fresh())
		#expect(sizes().allSatisfy { ($0?.width ?? 0) > short })
		// The text takes the place of the row.
		fixture.sessions.store.hide("session-2")
		fixture.sync()
		#expect(fixture.rest.model.parts.map(\.content) == [.empty(hasHidden: true)])
		#expect(sizes() == fresh())
		let text = try #require(sizes().first??.width)
		// Two sessions with long titles start to work. The view of the text shows the first one now.
		try fixture.sessions.set(.working, session: 3, cwd: "/tmp/one", title: title)
		try fixture.sessions.set(.working, session: 4, cwd: "/tmp/one", title: title)
		fixture.sync()
		#expect(sizes().count == 2)
		#expect(sizes() == fresh())
		#expect(sizes().allSatisfy { ($0?.width ?? 0) > text })
	}

	@Test func aRowOfTheSubmenuHasItsSilenceChoices() throws {
		let fixture = try TwoCardsFixture()
		let item = fixture.rest.items[0]
		fixture.silenceMenu.toggle(on: item)
		#expect(item.submenu?.items.first?.title == "Silence This Session")
		fixture.silenceMenu.choose(try #require(item.submenu?.items.first { $0.title == "For 30 Minutes" }))
		#expect(Array(fixture.sessions.store.silences.keys) == ["session-1"])
		// A row of the menu takes the choices away from the row of the submenu.
		fixture.silenceMenu.toggle(on: fixture.top.items[1])
		#expect(item.submenu == nil)
		#expect(fixture.top.items[1].submenu != nil)
		fixture.silenceMenu.close()
		#expect(fixture.top.items[1].submenu == nil)
	}

	@Test func eachCardHasItsOwnHighlight() throws {
		let fixture = try TwoCardsFixture()
		fixture.rest.highlight(fixture.rest.items[0])
		#expect(fixture.rest.model.highlightedSlot == 0)
		#expect(fixture.top.model.highlightedSlot == nil)
		#expect(!fixture.top.model.hasHighlight)
		fixture.top.highlight(fixture.top.items[1])
		#expect(fixture.top.model.highlightedSlot == 1)
		#expect(fixture.rest.model.highlightedSlot == 0)
		// The menu highlights the row that opens the submenu.
		fixture.top.highlight(fixture.below)
		#expect(fixture.top.model.highlightedSlot == nil)
		#expect(fixture.rest.model.highlightedSlot == 0)
		#expect((fixture.rest.items[0].view as? MenuItemKeyView)?.takesKeys == true)
	}
}
