import AppKit
import Foundation
import Testing
@testable import ClaudeCodeNotifier

@MainActor @Suite struct MenuSearchTests {
	private func waiting(_ id: String, user: String, text: String) -> SlackWaiting {
		SlackWaiting(conversation: id, user: user, channel: "#dev", texts: [text], time: Date(timeIntervalSince1970: 1_000_000), ts: "1.0",
			channelID: "C1", threadTS: nil, permalink: "p")
	}

	@Test func eachWordOfTheQueryMustBeInATextOfTheRow() {
		#expect(MenuSearch.matches("", in: ["a"]))
		#expect(MenuSearch.matches("pr", in: ["Mui", "Can you look at the PR?"]))
		#expect(MenuSearch.matches("mui look", in: ["Mui", "Can you look at the PR?"]))
		#expect(MenuSearch.matches("uber", in: ["Über uns"]))
		#expect(!MenuSearch.matches("mui merge", in: ["Mui", "Can you look at the PR?"]))
		#expect(!MenuSearch.matches("x", in: []))
	}

	@Test func onlyAKeyWithACharacterWritesText() {
		#expect(MenuSearch.isText("a"))
		#expect(MenuSearch.isText("@"))
		#expect(!MenuSearch.isText(""))
		#expect(!MenuSearch.isText("\r"))
		#expect(!MenuSearch.isText("\u{1B}"))
		#expect(!MenuSearch.isText(String(UnicodeScalar(NSDownArrowFunctionKey)!)))
	}

	@Test func theSlackCardShowsTheConversationsThatFit() {
		let (a, b) = (waiting("a", user: "Mui", text: "Look at the PR"), waiting("b", user: "Ben", text: "Lunch?"))
		#expect(SlackCard.found([a, b], query: "lunch") == [.init(content: .header), .init(content: .row(b), isLast: true)])
		#expect(SlackCard.found([a, b], query: "dev") == [
			.init(content: .header), .init(content: .row(a)), .init(content: .row(b), hasDivider: true, isLast: true),
		])
		#expect(SlackCard.found([a, b], query: "zzz") == [
			.init(content: .header), .init(content: .text(MenuSearch.noMatch, full: nil), isLast: true),
		])
	}

	@Test func theSentryCardShowsTheIssuesThatFit() throws {
		let url = try #require(URL(string: "https://sentry.io/1"))
		let (a, b) = (Sentry.Issue(id: "1", shortID: "FRONTEND-1A", title: "TypeError", url: url), Sentry.Issue(id: "2", shortID: "API-2", title: "Timeout", url: url))
		let list = Sentry.List(count: .init(issues: 2), issues: [a, b])
		#expect(SentryCard.found(list, query: "api") == [.init(content: .header), .init(content: .row(b), isLast: true)])
		#expect(SentryCard.found(list, query: "zzz") == [.init(content: .header), .init(content: .text(MenuSearch.noMatch), isLast: true)])
	}

	@Test func aKeyOfAnotherWindowIsNotHandled() throws {
		let search = MenuSearch {}
		let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0, windowNumber: 0,
			context: nil, characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3))
		#expect(!search.handle(key, in: nil))
		#expect(!search.isShown)
	}

	@Test func theSessionCardShowsTheSessionsThatFitButNoRemovedOnes() throws {
		let fixture = try SessionCardFixture(states: [.working, .yourTurn, .asksYou], cwds: ["/tmp/alpha", "/tmp/beta", "/tmp/alpha"])
		fixture.store.hide("session-0")
		let found = SessionCard.foundParts(of: fixture.store, query: "ALPHA")
		#expect(found.compactMap(\.session?.id) == ["session-2"])
		#expect(found.first?.content == .header)
		#expect(!found.contains { $0.isFold })
		#expect(SessionCard.foundParts(of: fixture.store, query: "zzz").map(\.content) == [.header, .empty(hasHidden: true)])
		let running: [(title: String, started: Date?)] = [("DiDi", nil)]
		#expect(SessionCard.foundParts(of: fixture.store, running: running, query: "didi").map(\.content) == [.header, .report(title: "DiDi", started: nil)])
	}
}
