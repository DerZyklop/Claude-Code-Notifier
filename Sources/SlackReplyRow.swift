import SwiftUI

/// A Slack conversation that waits for your reply, as a row of the Slack card, see ``SlackCard``: who, where and how long ago, the start of the newest
/// message below it, and »Done« on the right. An alarm has a red bubble with an exclamation mark as its icon, because it counts in the bubble of the menu bar, see ``SlackReplies/alarmChannels``, a merge has gray merge arrows, see ``SlackReplies/mergeChannels``, and a reaction on a message of yours has its emoji, or a gray face for an emoji of the workspace. Else the icon is a filled orange bubble, and an outline while the conversation is silent. A click on the row opens the message in Slack, see ``SlackCardPart``. The tooltip of the texts
/// shows all messages since your last one. A silent conversation has pale texts and shows a bell with the time until its silence ends,
/// like a silent session. On hover, a bell takes the place of the icon and opens the silence choices of the conversation, see ``SilenceIcon``. A
/// merge and a reaction have the bell too. See ``SlackReplies``.
struct SlackReplyRow: View {
	static let openID = "open"
	static let doneID = "done"

	let item: SlackWaiting
	let title: String
	/// The button that the keys press, see ``MenuButtonsItem``. The row itself is the button »open«.
	@ObservedObject var focus: MenuButtonFocus
	@ObservedObject var replies: SlackReplies
	@ObservedObject var clock: MenuClock
	var done: () -> Void
	/// Opens or closes the silence choices of the conversation, for the bell.
	var silence: () -> Void
	@State private var isHovered = false

	var body: some View {
		let silenceEnd = replies.silenceEnd(of: item)
		HStack(spacing: Space.s) {
			SilenceIcon(kind: .slack, end: silenceEnd, isButton: isHovered, size: 13, toggle: silence) {
				if let emoji = item.reactionIcon {
					// The emoji of the reaction is the icon. A silent row shows it pale.
					Text(emoji).silentLook(silenceEnd != nil)
				} else {
					Image(systemName: item.isAlarm ? silenceEnd == nil ? "exclamationmark.bubble.fill" : "exclamationmark.bubble" : item.isMerge ? "arrow.triangle.merge" : item.isPost ? "number" : item.reaction != nil ? "face.smiling" : silenceEnd == nil ? "bubble.left.fill" : "bubble.left")
						.foregroundStyle(item.isAlarm ? AnyShapeStyle(Tint.bad) : item.isQuiet || silenceEnd != nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color(nsColor: AttentionBubble.color)))
				}
			}
			VStack(alignment: .leading, spacing: 1) {
				Text(title)
					.lineLimit(1)
				Text(SlackReplies.summary(of: item))
					.font(.system(size: NSFont.smallSystemFontSize))
					.foregroundStyle(.secondary)
					.lineLimit(1)
					.truncationMode(.tail)
			}
			.silentLook(silenceEnd != nil)
			// The menu gets no wider for a long text.
			.frame(maxWidth: cardRowTitleWidth, alignment: .leading)
			.menuTooltip(item.texts.joined(separator: "\n\n").cut(to: 1000))
			Spacer(minLength: 8)
			SilenceBell(kind: .slack, end: silenceEnd, now: clock.now, isButton: isHovered, toggle: silence)
			Button("Done", action: done)
				.controlSize(.small)
				.keyFocusRing(focus.buttonID == Self.doneID)
		}
		.cardRow(isHighlighted: isHovered || focus.buttonID == Self.openID)
		.onHover { isHovered = $0 }
	}

	/// The row and the button of a row with these actions, from left to right, for the keys.
	static func keyButtons(open: @escaping @MainActor () -> Void, done: @escaping @MainActor () -> Void) -> [MenuKeyButton] {
		[MenuKeyButton(id: openID, isEnabled: true, press: open), MenuKeyButton(id: doneID, isEnabled: true, press: done)]
	}
}
