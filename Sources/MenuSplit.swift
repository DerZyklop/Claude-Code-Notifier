import Foundation

/// A part of a card that ``MenuSplit`` can cut.
protocol CardPart {
	/// A row counts for the limit of the card.
	var isRow: Bool { get }
	/// A headline names the rows directly below it.
	var isHeadline: Bool { get }
	/// The last part has the bottom edge of the card.
	var isLast: Bool { get set }
	/// The part at the place of `headline`, the first headline of the card. So it has the space and the line above it
	/// that `headline` has.
	func inPlace(of headline: Self) -> Self
	/// The hint at the bottom of a cut card, with the count of the rows that the card does not show.
	static func more(_ count: Int) -> Self
}

/// The cut of a card of the menu, see ``StatusMenu``. A card shows only a part of its rows, so that the menu stays short.
/// A hint at its bottom names the count of the other rows. The hint of the session card, the Slack card and the Sentry
/// card is a fold row: it shows the other rows at their places in the card, see ``FoldHint``. The full list of the usage card opens next
/// to the menu, see ``FlyoutCard``.
enum MenuSplit {
	/// The most session rows in the session card.
	static let maxSessions = 5
	/// The most conversations in the Slack card.
	static let maxSlack = 3
	/// A silence with less time left than this keeps its owner in the short card.
	static let shortSilence = 180.0

	/// The count of the rows of `parts` above `max`.
	static func rest<Part: CardPart>(of parts: [Part], max: Int) -> Int {
		Swift.max(0, parts.filter(\.isRow).count - max)
	}

	/// `parts` with only `max` rows, and the hint as the last part. The parts that are no rows stay. A headline without a
	/// row directly below it goes. If the first headline goes, the first headline that stays takes its place. Parts
	/// with `max` rows or fewer stay as they are.
	/// - Parameter keeps: Tells whether a row stays, for a card whose first rows are not the rows that need the user
	///   most, or with silent rows that only the expanded card shows. It keeps `max` rows at most. With a `max` of 0, it
	///   alone decides. Without it, the first `max` rows stay.
	static func short<Part: CardPart>(_ parts: [Part], max: Int, keeps: ((Part) -> Bool)? = nil) -> [Part] {
		guard rest(of: parts, max: max) > 0 else { return parts }
		var rows = 0
		let kept = parts.filter { part in
			guard part.isRow else { return true }
			rows += 1
			return keeps?(part) ?? (rows <= max)
		}
		var short = kept.enumerated().filter { index, part in
			!part.isHeadline || kept.indices.contains(index + 1) && kept[index + 1].isRow
		}.map(\.element)
		if let top = kept.first(where: \.isHeadline), let index = short.firstIndex(where: \.isHeadline) {
			short[index] = short[index].inPlace(of: top)
		}
		// Only rows went from `kept`.
		short.append(.more(parts.count - kept.count))
		for index in short.indices { short[index].isLast = index == short.count - 1 }
		return short
	}

	/// The text of the hint of a card with a flyout, e.g. »6 more«. A chevron follows it, see ``MoreHint``.
	static func moreText(_ count: Int) -> String {
		"\(count) more"
	}

	/// The text of a fold row, e.g. »6 more«. A chevron follows it, see ``FoldHint``.
	static func foldText(_ count: Int) -> String {
		"\(count) more"
	}

	/// The text of the fold row of a card that shows all its rows.
	static let unfoldedText = "Show less"
}
