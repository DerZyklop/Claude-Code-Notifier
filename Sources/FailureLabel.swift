import SwiftUI

/// How a failure looks in each card of the menu and in the setup window: an orange warning sign and the reason. Only
/// this view decides the look. In a card, the reason has one line, and its tooltip has the full reason.
struct FailureLabel: View {
	let text: String
	/// The text of the tooltip, for a `text` that is shorter than the reason.
	var full: String?
	var alignment = HorizontalAlignment.leading
	/// The reason wraps and has no tooltip, for a window with room for it.
	var wraps = false

	var body: some View {
		// Only the sign is orange. Orange text is hard to read on the light gray of the menu.
		let label = Label {
			Text(text).foregroundStyle(.primary)
		} icon: {
			Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Tint.warn)
		}
		if wraps {
			label.fixedSize(horizontal: false, vertical: true)
		} else {
			label.lineLimit(1).menuTooltip(full ?? text, alignment: alignment)
		}
	}
}
