import Foundation
import Testing
@testable import ClaudeCodeNotifier

@MainActor @Suite struct MenuSplitTests {
	private static let date = Date(timeIntervalSince1970: 1_000_000)

	private func session(_ id: String, _ cwd: String = "/x/one") -> Session {
		Session(id: id, cwd: cwd, started: Self.date, state: .working, updated: Self.date)
	}

	/// `count` sessions of `cwd`, with the IDs `<prefix>0`, `<prefix>1` and so on.
	private func sessions(_ count: Int, _ cwd: String = "/x/one", prefix: String = "s") -> [Session] {
		(0..<count).map { session("\(prefix)\($0)", cwd) }
	}

	private func waiting(_ id: String, isAlarm: Bool = false, isMerge: Bool = false) -> SlackWaiting {
		SlackWaiting(conversation: id, user: "Mui", channel: "DM", texts: ["Can you look at the PR?"], time: Self.date, ts: "1.0",
			channelID: "C1", threadTS: nil, permalink: "p", isAlarm: isAlarm, isMerge: isMerge)
	}

	/// The conversations of the rows of `parts`.
	private func conversations(_ parts: [SlackCard.Part]) -> [String] {
		parts.compactMap { if case .row(let waiting) = $0.content { waiting.conversation } else { nil } }
	}

	// MARK: - Sessions

	@Test func aCardThatFitsStaysAsItIs() {
		let parts = SessionCard.parts(sessions: sessions(5))
		#expect(MenuSplit.rest(of: parts, max: MenuSplit.maxSessions) == 0)
		#expect(MenuSplit.short(parts, max: MenuSplit.maxSessions) == parts)
		let empty = SessionCard.parts(sessions: [])
		#expect(MenuSplit.short(empty, max: MenuSplit.maxSessions) == empty)
	}

	@Test func theCardKeepsTheFirstFiveSessionsAndNamesTheRest() {
		let all = sessions(7)
		let parts = SessionCard.parts(sessions: all)
		#expect(MenuSplit.rest(of: parts, max: MenuSplit.maxSessions) == 2)
		let short = MenuSplit.short(parts, max: MenuSplit.maxSessions)
		#expect(short.first?.content == .header)
		#expect(short.compactMap(\.session) == Array(all.prefix(5)))
		#expect(short.last?.content == .more(2))
		// Only the hint has the bottom edge of the card.
		#expect(short.map(\.isLast) == [false, false, false, false, false, false, true])
		// The rows keep their lines.
		#expect(short.dropLast() == parts.prefix(6))
	}

	@Test func aCutGroupKeepsItsHeadline() {
		let (one, two) = (sessions(3, "/x/one", prefix: "a"), sessions(4, "/x/two", prefix: "b"))
		let short = MenuSplit.short(SessionCard.parts(sessions: one + two), max: MenuSplit.maxSessions)
		#expect(short.map(\.content) == [
			.header, .headline(project: "one", isFirst: true), .session(one[0]), .session(one[1]), .session(one[2]),
			.headline(project: "two", isFirst: false), .session(two[0]), .session(two[1]), .more(2),
		])
	}

	@Test func aHeadlineWithoutRowsGoes() {
		let (one, two, three) = (sessions(5, "/x/one", prefix: "a"), sessions(2, "/x/two", prefix: "b"), sessions(1, "/x/three", prefix: "c"))
		let short = MenuSplit.short(SessionCard.parts(sessions: one + two + three), max: MenuSplit.maxSessions)
		#expect(short.map(\.content) == [.header, .headline(project: "one", isFirst: true)] + one.map { SessionCard.Part.Content.session($0) } + [.more(3)])
		#expect(short.filter(\.isHeadline).count == 1)
	}

	@Test func theRowsThatStayCanBeInALaterGroup() {
		// The first group has five rows. The row that needs the user is in the second group.
		let (one, two) = (sessions(5, "/x/one", prefix: "a"), sessions(1, "/x/two", prefix: "b"))
		let parts = SessionCard.parts(sessions: one + two, order: ["one", "two"])
		let first = Set((two + one.prefix(4)).map(\.id))
		let short = MenuSplit.short(parts, max: MenuSplit.maxSessions) { $0.session.map { first.contains($0.id) } == true }
		#expect(short.map(\.content) == [.header, .headline(project: "one", isFirst: true)]
			+ one.prefix(4).map { SessionCard.Part.Content.session($0) }
			+ [.headline(project: "two", isFirst: false), .session(two[0]), .more(1)])
		#expect(short.map(\.isLast) == [false, false, false, false, false, false, false, false, true])
		#expect(MenuSplit.moreText(1) == "1 more ›")
		// Without the rule, the first rows stay.
		#expect(MenuSplit.short(parts, max: MenuSplit.maxSessions).compactMap(\.session) == one)
		// Parts that fit ignore the rule.
		#expect(MenuSplit.short(parts, max: 6) { _ in false } == parts)
	}

	@Test func aHeadlineThatBecomesTheFirstOneTakesItsPlace() {
		// No row of the first group stays.
		let (one, two) = (sessions(2, "/x/one", prefix: "a"), sessions(5, "/x/two", prefix: "b"))
		let keeps = { (part: SessionCard.Part) in part.session?.project == "two" }
		let short = MenuSplit.short(SessionCard.parts(sessions: one + two, order: ["one", "two"]), max: MenuSplit.maxSessions, keeps: keeps)
		#expect(Array(short.prefix(3)) == [
			.init(content: .header),
			.init(content: .headline(project: "two", isFirst: true)),
			.init(content: .session(two[0])),
		])
		#expect(short.last == .init(content: .more(2), isLast: true))
		// Below a running report, the headline also takes the line above the first headline.
		let running: [(title: String, started: Date?)] = [("DiDi", nil)]
		let below = MenuSplit.short(SessionCard.parts(sessions: one + two, order: ["one", "two"], running: running), max: MenuSplit.maxSessions, keeps: keeps)
		#expect(Array(below.prefix(3)) == [
			.init(content: .header),
			.init(content: .report(title: "DiDi", started: nil)),
			.init(content: .headline(project: "two", isFirst: false), hasDivider: true),
		])
		// A first headline that stays keeps its place, and the second headline does not change.
		let both = MenuSplit.short(SessionCard.parts(sessions: one + two, order: ["one", "two"]), max: MenuSplit.maxSessions)
		#expect(both.filter(\.isHeadline) == [.init(content: .headline(project: "one", isFirst: true)), .init(content: .headline(project: "two", isFirst: false))])
	}

	@Test func aLimitOfZeroLetsTheRuleDecide() {
		let (one, two) = (sessions(2, "/x/one", prefix: "a"), sessions(2, "/x/two", prefix: "b"))
		let parts = SessionCard.parts(sessions: one + two, order: ["one", "two"])
		// Four rows fit the limit of the card, and the rule still takes rows away.
		let short = MenuSplit.short(parts, max: 0) { $0.session?.id != "a0" && $0.session?.id != "b1" }
		#expect(short.compactMap(\.session?.id) == ["a1", "b0"])
		#expect(short.filter(\.isHeadline).count == 2)
		#expect(short.last?.content == .more(2))
		// A rule that keeps no row leaves no headline.
		let none = MenuSplit.short(parts, max: 0) { _ in false }
		#expect(none.map(\.content) == [.header, .more(4)])
	}

	@Test func theRunningReportsStayAndDoNotCount() {
		let all = sessions(6)
		let running: [(title: String, started: Date?)] = [("Morning Overview", Self.date), ("DiDi", nil)]
		let parts = SessionCard.parts(sessions: all, running: running)
		#expect(MenuSplit.rest(of: parts, max: MenuSplit.maxSessions) == 1)
		let short = MenuSplit.short(parts, max: MenuSplit.maxSessions)
		#expect(short.prefix(3).map(\.content) == [.header, .report(title: "Morning Overview", started: Self.date), .report(title: "DiDi", started: nil)])
		#expect(short.compactMap(\.session).count == 5)
		#expect(short.last?.content == .more(1))
		// With five sessions, the reports cut nothing.
		let fits = SessionCard.parts(sessions: sessions(5), running: running)
		#expect(MenuSplit.short(fits, max: MenuSplit.maxSessions) == fits)
	}

	@Test func theTextWithoutSessionsStays() {
		// A limit of 0 cuts each row, and the text is no row.
		let empty = SessionCard.parts(sessions: [], hasHidden: true)
		#expect(MenuSplit.rest(of: empty, max: 0) == 0)
		#expect(MenuSplit.short(empty, max: 0) == empty)
		let short = MenuSplit.short(SessionCard.parts(sessions: sessions(2)), max: 0)
		#expect(short.map(\.content) == [.header, .more(2)])
	}

	// MARK: - Slack

	@Test func theSlackCardKeepsThreeRowsItsHeaderAndItsFailure() {
		let shown = (0..<5).map { waiting("reply-\($0)") }
		let parts = SlackCard.parts(shown: shown, failure: "No network")
		#expect(MenuSplit.rest(of: parts, max: MenuSplit.maxSlack) == 2)
		let short = MenuSplit.short(parts, max: MenuSplit.maxSlack)
		#expect(short.first?.content == .header)
		#expect(conversations(short) == ["reply-0", "reply-1", "reply-2"])
		// The failure is above the hint.
		#expect(short.suffix(2).map(\.content) == [.text("No network", full: "No network"), .more(2)])
		#expect(short.map(\.isLast) == [false, false, false, false, false, true])
		let fits = SlackCard.parts(shown: Array(shown.prefix(3)), failure: nil)
		#expect(MenuSplit.rest(of: fits, max: MenuSplit.maxSlack) == 0)
		#expect(MenuSplit.short(fits, max: MenuSplit.maxSlack) == fits)
	}

	@Test func theAlarmsStayAndTheMergesGoFirst() {
		// The order of ``SlackReplies/shown``: the alarms first, the merges last.
		let shown = [waiting("alarm", isAlarm: true), waiting("a"), waiting("b"), waiting("merge-0", isMerge: true), waiting("merge-1", isMerge: true)]
		let short = MenuSplit.short(SlackCard.parts(shown: shown, failure: nil), max: MenuSplit.maxSlack)
		#expect(conversations(short) == ["alarm", "a", "b"])
		#expect(short.last?.content == .more(2))
	}

	@Test func theHintNamesTheCount() {
		#expect(MenuSplit.moreText(1) == "1 more ›")
		#expect(MenuSplit.moreText(6) == "6 more ›")
	}
}
