import SwiftUI

/// Two cards of the menu side by side in one menu item: the first one gets ``StatsLayout/share`` of the width. The
/// menu shows the Slack response time and the usage of the Claude accounts like this, see ``SlackResponseCard`` and
/// ``AccountUsageCard``. Both cards have the same height.
struct StatsPair<First: View, Second: View>: View {
	@ViewBuilder var first: First
	@ViewBuilder var second: Second

	var body: some View {
		StatsLayout {
			first
			second
		}
		.padding(.horizontal, 10)
		.padding(.vertical, 4)
	}
}

/// Two views side by side: the first one gets ``share`` of the width without the space between them, the second one
/// the rest. Both get the height of the higher one.
struct StatsLayout: Layout {
	/// The part of the width for the first view.
	static let share: CGFloat = 0.7
	static let spacing: CGFloat = 6
	/// The width without a proposal, e.g. when the menu measures the item.
	static let idealWidth: CGFloat = 300

	/// The widths of both views in `width`.
	static func widths(in width: CGFloat) -> (first: CGFloat, second: CGFloat) {
		let free = max(0, width - spacing)
		let first = (free * share).rounded()
		return (first, free - first)
	}

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		let width = proposal.width ?? Self.idealWidth
		return CGSize(width: width, height: height(of: subviews, in: width))
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		let widths = Self.widths(in: bounds.width)
		var x = bounds.minX
		for (subview, width) in zip(subviews, [widths.first, widths.second]) {
			subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
			x += width + Self.spacing
		}
	}

	/// The height of the higher view at its width.
	private func height(of subviews: Subviews, in width: CGFloat) -> CGFloat {
		let widths = Self.widths(in: width)
		return zip(subviews, [widths.first, widths.second]).map { subview, width in
			subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
		}.max() ?? 0
	}
}

/// The content of the menu item with the usage card. With a Slack token, the card of the Slack response time is left
/// of a narrow usage card, see ``StatsPair``. Without one, the usage card fills the item.
struct StatsItem<Usage: View>: View {
	@ObservedObject var replies: SlackReplies
	@ObservedObject var clock: MenuClock
	/// The usage card, narrow or not.
	let usage: (_ isCompact: Bool) -> Usage

	var body: some View {
		if replies.hasToken {
			StatsPair {
				SlackResponseCard(replies: replies, now: clock.now, inPair: true)
			} second: {
				usage(true)
			}
		} else {
			usage(false)
		}
	}
}
