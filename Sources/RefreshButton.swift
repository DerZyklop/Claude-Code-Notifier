import SwiftUI

/// The update button in the header of a card: a gray arrow that starts an update of the data of the card. While an
/// update runs, a click does nothing. Data that is older than ``labelAge`` shows its age as a text before the arrow,
/// e.g. »Updated 3m ago«. Before that, the tooltip names the age, see ``tooltip(updated:now:showsLabel:note:)``.
struct RefreshButton: View {
	/// From this age of the data on, the age is a text and not a part of the tooltip.
	static let labelAge: TimeInterval = 60

	let isLoading: Bool
	/// The time of the last update, or `nil` before the first one.
	let updated: Date?
	let now: Date
	/// The button has the space for the text. Without it, the tooltip always names the age.
	var showsLabel = true
	/// A sentence for the end of the tooltip.
	var note: String?
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			HStack(spacing: 4) {
				if !isLoading, let label = Self.label(updated: updated, now: now, showsLabel: showsLabel) {
					Text(label).monospacedDigit()
				}
				Image(systemName: "arrow.clockwise")
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.foregroundStyle(.secondary)
		.disabled(isLoading)
		.menuTooltip(Self.tooltip(updated: updated, now: now, showsLabel: showsLabel, note: note), alignment: .trailing)
	}

	/// The text before the arrow, or `nil` for data that is younger than ``labelAge`` and without `showsLabel`.
	static func label(updated: Date?, now: Date, showsLabel: Bool = true) -> String? {
		guard showsLabel, let updated, now.timeIntervalSince(updated) >= labelAge else { return nil }
		return age(from: updated, to: now)
	}

	/// The text of the tooltip: the age if no text shows it, then »Click to update now.«, then `note`.
	static func tooltip(updated: Date?, now: Date, showsLabel: Bool = true, note: String? = nil) -> String {
		let age = label(updated: updated, now: now, showsLabel: showsLabel) == nil ? updated.map { age(from: $0, to: now) + "." } : nil
		return [age, "Click to update now.", note].compactMap { $0 }.joined(separator: " ")
	}

	/// The age of the data in its largest unit, rounded down: »Updated 3m ago«, »Updated 2h ago«, »Updated 4d ago«.
	/// Below 1 minute, it is »Updated less than 1m ago«.
	static func age(from updated: Date, to now: Date) -> String {
		let minutes = Int(max(0, now.timeIntervalSince(updated)) / 60)
		if minutes < 1 { return "Updated less than 1m ago" }
		let value = minutes < 60 ? "\(minutes)m" : minutes < 1440 ? "\(minutes / 60)h" : "\(minutes / 1440)d"
		return "Updated \(value) ago"
	}
}
