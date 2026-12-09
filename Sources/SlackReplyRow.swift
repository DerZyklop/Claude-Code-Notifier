import SwiftUI

/// A Slack conversation that waits for your reply, in the menu: who, where and how long ago, the start of the newest
/// message below it, and »Done« on the right. An alarm has a red flame as its icon, see ``SlackReplies/alarmChannels``, and a merge has gray merge arrows, see ``SlackReplies/mergeChannels``. Else the icon is a filled orange bubble, and an outline while the conversation is silent. A click on the row opens the message in Slack. The tooltip of the texts
/// shows all messages since your last one. A silent conversation shows a bell with the time until its silence ends,
/// like a silent session. See ``SlackReplies``.
struct SlackReplyRow: View {
	static let openID = "open"
	static let doneID = "done"

	let item: SlackWaiting
	let title: String
	/// The button that the keys press, see ``MenuButtonsItem``. The row itself is the button »open«.
	@ObservedObject var focus: MenuButtonFocus
	@ObservedObject var replies: SlackReplies
	@ObservedObject var clock: MenuClock
	var open: () -> Void
	var done: () -> Void
	@State private var isHovered = false

	var body: some View {
		let silenceEnd = replies.silenceEnd(of: item)
		HStack(spacing: 8) {
			Image(systemName: item.isAlarm ? "flame.fill" : item.isMerge ? "arrow.triangle.merge" : silenceEnd == nil ? "bubble.left.fill" : "bubble.left")
				.foregroundStyle(item.isAlarm ? AnyShapeStyle(.red) : item.isMerge || silenceEnd != nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color(nsColor: AttentionBubble.color)))
			VStack(alignment: .leading, spacing: 1) {
				Text(title)
					.lineLimit(1)
				Text(SlackReplies.summary(of: item))
					.font(.system(size: NSFont.smallSystemFontSize))
					.foregroundStyle(.secondary)
					.lineLimit(1)
					.truncationMode(.tail)
			}
			// The menu gets no wider for a long text.
			.frame(maxWidth: 300, alignment: .leading)
			.menuTooltip(item.texts.joined(separator: "\n\n").cut(to: 1000))
			Spacer(minLength: 8)
			if let end = silenceEnd { SilenceCountdown(end: end, now: clock.now, kind: .slack) }
			Button("Done", action: done)
				.controlSize(.small)
				.keyFocusRing(focus.buttonID == Self.doneID)
		}
		.padding(.horizontal, 9)
		.padding(.vertical, 3)
		.background(
			RoundedRectangle(cornerRadius: 5, style: .continuous)
				.fill(Color.primary.opacity(isHovered || focus.buttonID == Self.openID ? 0.07 : 0))
		)
		.padding(.horizontal, 5)
		// The full row takes the click, except the button.
		.contentShape(Rectangle())
		.onTapGesture(perform: open)
		.onHover { isHovered = $0 }
	}

	/// The row and the button, from left to right, for the keys.
	var keyButtons: [MenuKeyButton] {
		[MenuKeyButton(id: Self.openID, isEnabled: true, press: open), MenuKeyButton(id: Self.doneID, isEnabled: true, press: done)]
	}
}
