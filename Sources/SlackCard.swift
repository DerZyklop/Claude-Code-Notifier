import SwiftUI

/// The Slack conversations that wait for your reply, in the menu: a bordered card like ``SessionCard``, with a header
/// and one ``SlackReplyRow`` for each conversation. The alarms come first and the merges last, see
/// ``SlackReplies/shown``. A gray text says that nobody waits, and a line below the rows names a failure of
/// Slack, see ``FailureLabel``. The card is a stack of menu items, one for each ``Part``, so that the arrow keys reach each conversation.
/// A card with more conversations than ``MenuSplit/maxSlack``, or with a silent conversation, shows the first rows
/// that are not silent and a fold row, see ``FoldHint``. A click on the fold row shows all conversations, see
/// ``folded(_:isExpanded:max:isSilent:)``.
enum SlackCard {
	static let nobodyWaits = "Nobody waits for your reply"
	/// The text of a short card whose conversations are all silent.
	static let allSilent = inboxEmptyText

	/// One menu item of the card.
	struct Part: Equatable, CardPart {
		enum Content: Equatable {
			case header
			case row(SlackWaiting)
			/// A gray text. `full` is the text of its tooltip, for a text that the card cuts.
			case text(String, full: String?)
			/// The reason why the last update of Slack failed.
			case failure(String)
			/// The fold row of a cut card: the count of the conversations that the card hides.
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

		var isFold: Bool {
			if case .more = content { true } else { false }
		}

		/// The card has no headlines.
		func inPlace(of headline: Part) -> Part { self }

		static func more(_ count: Int) -> Part {
			Part(content: .more(count))
		}
	}

	/// The parts of the card from the top: the header, the text ``nobodyWaits`` when no conversation of `shown`
	/// reminds you and Slack has no failure, one row for each conversation, and the failure.
	static func parts(shown: [SlackWaiting], failure: String?) -> [Part] {
		var parts = [Part(content: .header)]
		let hasReminders = shown.contains { !$0.isQuiet }
		if !hasReminders && failure == nil { parts.append(Part(content: .text(nobodyWaits, full: nil))) }
		for (index, waiting) in shown.enumerated() { parts.append(Part(content: .row(waiting), hasDivider: index > 0)) }
		if let failure { parts.append(Part(content: .failure(failure))) }
		parts[parts.count - 1].isLast = true
		return parts
	}

	/// The parts of the card for a search: the header and one row for each conversation of `waiting` whose author,
	/// channel or text fits `query`, also a silent one. The card has no fold row then.
	static func found(_ waiting: [SlackWaiting], query: String) -> [Part] {
		let found = waiting.filter { MenuSearch.matches(query, in: [$0.user, $0.channel] + $0.texts) }
		var parts = [Part(content: .header)]
		if found.isEmpty { parts.append(Part(content: .text(MenuSearch.noMatch, full: nil))) }
		for (index, waiting) in found.enumerated() { parts.append(Part(content: .row(waiting), hasDivider: index > 0)) }
		parts[parts.count - 1].isLast = true
		return parts
	}

	/// `parts` as the short card: the first `max` conversations that are not silent, and the fold row with the count of
	/// the others. A silent conversation shows only in the expanded card, also a silent merge or reaction, see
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

	/// `parts` as the card with its fold row, see ``short(_:max:isSilent:)``. The card that is not expanded is the
	/// short card. The expanded card has all parts of `parts`, each conversation at its place, and the fold row as
	/// its last part.
	static func folded(_ parts: [Part], isExpanded: Bool, max: Int = MenuSplit.maxSlack, isSilent: (SlackWaiting) -> Bool) -> [Part] {
		let short = short(parts, max: max, isSilent: isSilent)
		guard isExpanded, let fold = short.last, fold.isFold else { return short }
		var all = parts
		for index in all.indices { all[index].isLast = false }
		return all + [fold]
	}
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
	/// Whether the card shows its hidden conversations. The fold row follows it.
	let fold: FoldState
	/// Opens the newest message of the conversation in Slack.
	var open: (SlackWaiting) -> Void = { _ in }
	/// Hides the conversation until a new message comes.
	var done: (SlackWaiting) -> Void = { _ in }
	/// Opens or closes the silence choices of the conversation, for the bell of its row.
	var silence: (SlackWaiting) -> Void = { _ in }
	/// Shows or hides the hidden conversations, for the fold row.
	var toggleFold: () -> Void = {}

	var body: some View {
		VStack(spacing: 0) {
			if part.hasDivider { Divider().padding(.horizontal, Space.s) }
			content
		}
		.cardPart(isFirst: isFirst, isLast: part.isLast)
		// The menu highlights the full item, so the full item of a row takes the click, except its buttons.
		.contentShape(Rectangle())
		.onTapGesture {
			if case .row(let waiting) = part.content { open(waiting) } else if part.isFold { toggleFold() }
		}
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
			DoneText(text: text)
				// An empty text shows no tooltip.
				.menuTooltip(full ?? "")
				.cardText()
		case .failure(let reason):
			FailureLabel(text: reason).cardFailure()
		case .more(let count):
			FoldRow(text: MenuSplit.foldText(count), fold: fold, focus: focus)
		}
	}
}

/// The header of the Slack card: the title and the update button.
struct SlackCardHeader: View {
	@ObservedObject var replies: SlackReplies
	@ObservedObject var clock: MenuClock

	var body: some View {
		HStack(spacing: Space.xs) {
			Text("Slack").cardTitle()
			Spacer(minLength: 16)
			RefreshButton(isLoading: replies.isRefreshing, updated: replies.updated, now: clock.now) {
				Task { await replies.refresh() }
			}
		}
		.cardHeader()
	}
}
