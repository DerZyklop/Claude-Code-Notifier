import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ClaudeCodeNotifier

@MainActor @Suite struct SlackCardTests {
	private static let date = Date(timeIntervalSince1970: 1_000_000)

	private func waiting(_ id: String, isAlarm: Bool = false, isMerge: Bool = false) -> SlackWaiting {
		SlackWaiting(conversation: id, user: "Mui", channel: "DM", texts: ["Can you look at the PR?"], time: Self.date, ts: "1.0",
			channelID: "C1", threadTS: nil, permalink: "p", isAlarm: isAlarm, isMerge: isMerge)
	}

	/// Slack without a token. No test asks it for messages.
	private func replies() -> SlackReplies {
		SlackReplies(client: { throw CancellationError() }, defaults: MemoryDefaults(), openURL: { _ in }, hasApp: { false })
	}

	@Test func theCardHasAHeaderAndOneRowForEachConversation() {
		let (a, b, c) = (waiting("a", isAlarm: true), waiting("b"), waiting("c", isMerge: true))
		#expect(SlackCard.parts(shown: [a, b, c], failure: nil) == [
			.init(content: .header),
			.init(content: .row(a)),
			.init(content: .row(b), hasDivider: true),
			.init(content: .row(c), hasDivider: true, isLast: true),
		])
		#expect(SlackCard.Part(content: .row(a)).isRow)
		#expect(!SlackCard.Part(content: .header).isRow)
		#expect(!SlackCard.Part(content: .text("x", full: nil)).isRow)
		#expect(SlackCard.Part.more(4) == .init(content: .more(4)))
	}

	@Test func withoutRemindersTheCardSaysThatNobodyWaits() {
		#expect(SlackCard.parts(shown: [], failure: nil) == [
			.init(content: .header),
			.init(content: .text(SlackCard.nobodyWaits, full: nil), isLast: true),
		])
		// A merge reminds of nothing, so the text stays above the merges.
		let merge = waiting("merge", isMerge: true)
		#expect(SlackCard.parts(shown: [merge], failure: nil) == [
			.init(content: .header),
			.init(content: .text(SlackCard.nobodyWaits, full: nil)),
			.init(content: .row(merge), isLast: true),
		])
	}

	@Test func aFailureTakesThePlaceOfTheText() {
		let failure = String(repeating: "x", count: 90)
		#expect(SlackCard.parts(shown: [], failure: failure) == [
			.init(content: .header),
			.init(content: .failure(failure), isLast: true),
		])
		// The failure is below the rows.
		let a = waiting("a")
		#expect(SlackCard.parts(shown: [a], failure: "No network").map(\.content) == [.header, .row(a), .failure("No network")])
	}

	@Test func theShortCardHasNoSilentConversation() {
		let shown = (0..<4).map { waiting("reply-\($0)") }
		let parts = SlackCard.parts(shown: shown, failure: nil)
		// Without a silent conversation, the first rows stay.
		#expect(SlackCard.short(parts) { _ in false } == MenuSplit.short(parts, max: MenuSplit.maxSlack))
		let few = SlackCard.parts(shown: Array(shown.prefix(3)), failure: nil)
		#expect(SlackCard.short(few) { _ in false } == few)

		// The fold row counts a silent conversation, and the next one moves up.
		let short = SlackCard.short(parts) { $0.conversation == shown[0].conversation }
		#expect(short == [
			.init(content: .header),
			.init(content: .row(shown[1])),
			.init(content: .row(shown[2]), hasDivider: true),
			.init(content: .row(shown[3]), hasDivider: true),
			.init(content: .more(1), isLast: true),
		])
		// Also in a card with few conversations.
		#expect(SlackCard.short(few) { $0.conversation == shown[1].conversation }.map(\.content) == [
			.header, .row(shown[0]), .row(shown[2]), .more(1),
		])
		// A card with only silent conversations says that it shows none.
		#expect(SlackCard.short(few) { _ in true }.map(\.content) == [.header, .text(SlackCard.allSilent, full: nil), .more(3)])
	}

	@Test func theExpandedCardHasEachConversationAtItsPlace() {
		let shown = (0..<5).map { waiting("reply-\($0)") }
		let parts = SlackCard.parts(shown: shown, failure: "No network")
		let isSilent = { (waiting: SlackWaiting) in waiting.conversation == shown[1].conversation }
		// The card that is not expanded is the short card.
		#expect(SlackCard.folded(parts, isExpanded: false, isSilent: isSilent) == SlackCard.short(parts, isSilent: isSilent))
		// The expanded card is the full card, and the fold row is its last part.
		var all = parts
		all[all.count - 1].isLast = false
		#expect(SlackCard.folded(parts, isExpanded: true, isSilent: isSilent) == all + [.init(content: .more(2), isLast: true)])
		#expect(all.compactMap { part in if case .row(let waiting) = part.content { waiting } else { nil } } == shown)
		// A card that hides no conversation has no fold row.
		let few = SlackCard.parts(shown: Array(shown.prefix(3)), failure: nil)
		#expect(SlackCard.folded(few, isExpanded: true) { _ in false } == few)
		#expect(SlackCard.Part.more(2).isFold)
		#expect(!SlackCard.Part(content: .header).isFold)
	}

	@Test func aSilentMergeOrReactionShowsOnlyInTheExpandedCard() {
		var reaction = waiting("reaction")
		reaction.reaction = "👍"
		let (a, b, c, merge) = (waiting("a"), waiting("b"), waiting("c"), waiting("merge", isMerge: true))
		// The silent merge does not count to the limit: the three other rows stay, and the fold row counts the merge.
		let four = SlackCard.parts(shown: [a, b, c, merge], failure: nil)
		#expect(SlackCard.short(four) { $0.isMerge }.map(\.content) == [.header, .row(a), .row(b), .row(c), .more(1)])
		// A merge that is not silent moves up into the place of a silent one.
		let other = waiting("merge-2", isMerge: true)
		let merges = SlackCard.parts(shown: [a, b, merge, other], failure: nil)
		#expect(SlackCard.short(merges) { $0.conversation == "merge" }.map(\.content) == [.header, .row(a), .row(b), .row(other), .more(1)])
		// A silent reaction leaves a card with few rows too.
		let few = SlackCard.parts(shown: [a, merge, reaction], failure: nil)
		#expect(SlackCard.short(few) { $0.reaction != nil }.map(\.content) == [.header, .row(a), .row(merge), .more(1)])
		// Only silent merges and reactions: the text that nobody waits stays.
		let quiet = SlackCard.parts(shown: [merge, reaction], failure: nil)
		#expect(SlackCard.short(quiet) { _ in true }.map(\.content) == [.header, .text(SlackCard.nobodyWaits, full: nil), .more(2)])
	}

	@Test func theFoldRowIsLowerThanARow() {
		let replies = replies()
		let clock = MenuClock()
		let fold = FoldState()
		let shown = (0..<5).map { waiting("reply-\($0)") }
		let parts = MenuSplit.short(SlackCard.parts(shown: shown, failure: "No network"), max: MenuSplit.maxSlack)
		#expect(parts.count == 6)
		let measure = {
			parts.enumerated().map { index, part in
				NSHostingView(rootView: SlackCardPart(part: part, isFirst: index == 0, replies: replies, clock: clock, focus: MenuButtonFocus(),
					fold: fold)).fittingSize
			}
		}
		let sizes = measure()
		let heights = sizes.map(\.height)
		#expect(heights.allSatisfy { $0 > 0 })
		#expect(sizes.allSatisfy { $0.width >= 300 })
		// A row is higher than the fold row.
		#expect(heights[1] > heights[5])
		// The fold row of the expanded card is as high.
		fold.isExpanded = true
		#expect(measure()[5].height == heights[5])
	}

	@Test func theKeysPressTheRowAndDone() {
		var pressed: [String] = []
		let buttons = SlackReplyRow.keyButtons(open: { pressed.append("open") }, done: { pressed.append("done") })
		#expect(buttons.map(\.id) == [SlackReplyRow.openID, SlackReplyRow.doneID])
		#expect(buttons.map(\.isEnabled) == [true, true])
		for button in buttons { button.press() }
		#expect(pressed == ["open", "done"])
	}
}
