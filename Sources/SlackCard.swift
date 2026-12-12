import SwiftUI

/// The Slack conversations that wait for your reply, in the menu: a bordered card like ``SessionCard``, with a header
/// and one ``SlackReplyRow`` for each conversation. The alarms come first and the merges last, see
/// ``SlackReplies/shown``. A gray text says that nobody waits, and a line below the rows names a failure of
/// Slack, see ``FailureLabel``. The card is a stack of menu items, one for each ``Part``, so that the arrow keys reach each conversation.
/// A card with more conversations than ``MenuSplit/maxSlack``, or with a silent conversation, is one view with the
/// first rows that are not silent and a hint, see ``ShortSlackCard``. The full list is then in a submenu, see
/// ``FlyoutCard``.
enum SlackCard {
	static let nobodyWaits = "Nobody waits for your reply"
	/// The text of a short card whose conversations are all silent.
	static let allSilent = "No conversations to show"

	/// One menu item of the card.
	struct Part: Equatable, CardPart {
		enum Content: Equatable {
			case header
			case row(SlackWaiting)
			/// A gray text. `full` is the text of its tooltip, for a text that the card cuts.
			case text(String, full: String?)
			/// The reason why the last update of Slack failed.
			case failure(String)
			/// The hint of a cut card: the count of the conversations that the card does not show.
			case more(Int)
		}

		var content: Content
		/// A line above the part, between two rows.
		var hasDivider = false
		/// The last part has the bottom edge of the card.
		var isLast = false

		var isRow: Bool {
			if case .row = content { true } else { false }
		}

		var isHeadline: Bool { false }

		/// The card has no headlines.
		func inPlace(of headline: Part) -> Part { self }

		static func more(_ count: Int) -> Part {
			Part(content: .more(count))
		}
	}

	/// The parts of the card from the top: the header, the text ``nobodyWaits`` when no conversation of `shown`
	/// reminds you and Slack has no failure, one row for each conversation, and the failure.
	/// - Parameter rowsOnly: For the flyout: no header and no failure. Without conversations, it has only the text.
	static func parts(shown: [SlackWaiting], failure: String?, rowsOnly: Bool = false) -> [Part] {
		var parts = rowsOnly ? [] : [Part(content: .header)]
		let hasReminders = shown.contains { !$0.isQuiet }
		if rowsOnly ? shown.isEmpty : !hasReminders && failure == nil { parts.append(Part(content: .text(nobodyWaits, full: nil))) }
		for (index, waiting) in shown.enumerated() { parts.append(Part(content: .row(waiting), hasDivider: index > 0)) }
		if !rowsOnly, let failure { parts.append(Part(content: .failure(failure))) }
		parts[parts.count - 1].isLast = true
		return parts
	}

	/// `parts` as the short card: the first `max` conversations that are not silent, and the hint with the count of
	/// the others. A silent conversation is only in the full list, also a silent merge or reaction, see
	/// ``SlackReplies/leavesShortCard(_:)``. A card without a
	/// row and without a text has the text ``allSilent``. Parts without a silent conversation and with `max` rows or fewer stay as they are.
	static func short(_ parts: [Part], max: Int = MenuSplit.maxSlack, isSilent: (SlackWaiting) -> Bool) -> [Part] {
		let silent = parts.filter { part in
			if case .row(let waiting) = part.content { isSilent(waiting) } else { false }
		}
		guard !silent.isEmpty || MenuSplit.rest(of: parts, max: max) > 0 else { return parts }
		var rows = 0
		// A limit of 0 lets the rule decide for each row.
		var short = MenuSplit.short(parts, max: 0) { part in
			guard !silent.contains(part) else { return false }
			rows += 1
			return rows <= max
		}
		// The first row has no line above it.
		if let first = short.firstIndex(where: \.isRow) { short[first].hasDivider = false }
		let hasContent = short.contains { part in
			if case .header = part.content { false } else if case .more = part.content { false } else { true }
		}
		if !hasContent { short.insert(Part(content: .text(allSilent, full: nil)), at: short.count - 1) }
		return short
	}
}

/// The parts of the short Slack card, see ``ShortSlackCard``.
@MainActor
final class SlackCardModel: ObservableObject {
	@Published var parts: [SlackCard.Part] = []
	/// Whether the menu highlights the item of the card. Then the hint of the card has the text color, see ``MoreHint``.
	@Published var isMoreHighlighted = false
	/// No key reaches a row of the short card, so its rows share a focus that never has a button.
	let focus = MenuButtonFocus()
}

/// One part of the Slack card. Alone in a menu item, it fills the item.
struct SlackCardPart: View {
	let part: SlackCard.Part
	/// The first part has the top edge of the card.
	let isFirst: Bool
	let replies: SlackReplies
	@ObservedObject var clock: MenuClock
	/// The button of a row that the keys press, see ``MenuButtonsItem``.
	let focus: MenuButtonFocus
	var isMoreHighlighted = false
	/// Opens the newest message of the conversation in Slack.
	var open: (SlackWaiting) -> Void = { _ in }
	/// Hides the conversation until a new message comes.
	var done: (SlackWaiting) -> Void = { _ in }
	/// Opens or closes the silence choices of the conversation, for the bell of its row.
	var silence: (SlackWaiting) -> Void = { _ in }

	var body: some View {
		VStack(spacing: 0) {
			if part.hasDivider { Divider().padding(.horizontal, 6) }
			content
		}
		.cardPart(isFirst: isFirst, isLast: part.isLast)
		// The menu highlights the full item, so the full item of a row takes the click, except its buttons.
		.contentShape(Rectangle())
		.onTapGesture { if case .row(let waiting) = part.content { open(waiting) } }
	}

	@ViewBuilder
	private var content: some View {
		switch part.content {
		case .header:
			SlackCardHeader(replies: replies, clock: clock)
		case .row(let waiting):
			SlackReplyRow(item: waiting, title: SlackReplies.title(of: waiting, now: clock.now), focus: focus, replies: replies,
				clock: clock, done: { done(waiting) }, silence: { silence(waiting) })
		case .text(let text, let full):
			Text(text)
				.lineLimit(1)
				// An empty text shows no tooltip.
				.menuTooltip(full ?? "")
				.cardText()
		case .failure(let reason):
			FailureLabel(text: reason)
				.font(.system(size: NSFont.smallSystemFontSize))
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(.horizontal, 6)
				.padding(.vertical, 4)
		case .more(let count):
			MoreHint(count: count, isHighlighted: isMoreHighlighted)
		}
	}
}

/// The header of the Slack card: the title, then a spinner while an update runs, and the update button.
struct SlackCardHeader: View {
	@ObservedObject var replies: SlackReplies
	@ObservedObject var clock: MenuClock

	var body: some View {
		HStack(spacing: 4) {
			Text("Slack").cardTitle()
			Spacer(minLength: 16)
			if replies.isRefreshing { ProgressView().controlSize(.mini) }
			RefreshButton(isLoading: replies.isRefreshing, updated: replies.updated, now: clock.now) {
				Task { await replies.refresh() }
			}
		}
		.cardHeader()
	}
}

/// The Slack card as one view: the parts of `model` from the top. The menu shows it in place of the stack of items
/// when the card has more conversations than ``MenuSplit/maxSlack``, see ``FlyoutCard``. A click on a row, its bell
/// and »Done« work as in the stack.
struct ShortSlackCard: View {
	@ObservedObject var model: SlackCardModel
	let replies: SlackReplies
	let clock: MenuClock
	var open: (SlackWaiting) -> Void = { _ in }
	var done: (SlackWaiting) -> Void = { _ in }
	var silence: (SlackWaiting) -> Void = { _ in }

	var body: some View {
		VStack(spacing: 0) {
			ForEach(Array(model.parts.enumerated()), id: \.offset) { index, part in
				SlackCardPart(part: part, isFirst: index == 0, replies: replies, clock: clock, focus: model.focus,
					isMoreHighlighted: model.isMoreHighlighted, open: open, done: done, silence: silence)
					// Each part keeps its own height. Alone in a menu item, a part fills the item.
					.fixedSize(horizontal: false, vertical: true)
			}
		}
		// The item has a height in whole points. The parts stay at its top.
		.frame(maxHeight: .infinity, alignment: .top)
	}
}
