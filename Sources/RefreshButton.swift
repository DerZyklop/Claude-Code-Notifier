import SwiftUI

/// The update button in the header of a card: a gray arrow that starts an update of the data of the card. While an
/// update runs, the arrow turns and a click does nothing. Data that is older than ``labelAge`` shows its age as a text before the arrow,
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
	/// The start of the update that runs, or `nil`.
	@State private var start: Date?

	var body: some View {
		Button(action: action) {
			HStack(spacing: Space.xs) {
				if !isLoading, let label = Self.label(updated: updated, now: now, showsLabel: showsLabel) {
					Text(label).monospacedDigit()
				}
				TimelineView(.animation(paused: start == nil)) { timeline in
					Image(nsImage: Self.arrow)
						.renderingMode(.template)
						.frame(width: 14, height: 14)
						.rotationEffect(.degrees(start.map { Self.angle(from: $0, to: timeline.date) } ?? 0))
				}
			}
			.contentShape(Rectangle())
		}
		.onAppear { start = isLoading ? Date() : nil }
		.onChange(of: isLoading) { start = $0 ? Date() : nil }
		.buttonStyle(.plain)
		.foregroundStyle(.secondary)
		.disabled(isLoading)
		.menuTooltip(Self.tooltip(updated: updated, now: now, showsLabel: showsLabel, note: note), alignment: .trailing)
	}

	/// The time of one full turn of the arrow.
	static let turnDuration: TimeInterval = 1

	/// The angle of the arrow in degrees, for an update that started at `start`. It starts at 0, the angle of the still arrow.
	static func angle(from start: Date, to date: Date) -> Double {
		max(0, date.timeIntervalSince(start)).truncatingRemainder(dividingBy: turnDuration) / turnDuration * 360
	}

	/// The height of the middle of the circle of `arrow.clockwise`, as a share of the height of the symbol image from its
	/// top. The middle is not the middle of the image, because the arrowhead is above the circle.
	static let circleMiddle = 0.568

	/// The arrow in a square image, with the middle of its circle in the middle of the image. Thus the arrow turns
	/// around the middle of its circle.
	static let arrow: NSImage = {
		let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
		guard let symbol = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)?
			.withSymbolConfiguration(configuration) else { return NSImage() }
		let side = max(symbol.size.width, symbol.size.height) + 2
		let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
			let origin = NSPoint(x: (side - symbol.size.width) / 2, y: side / 2 - (1 - circleMiddle) * symbol.size.height)
			symbol.draw(in: NSRect(origin: origin, size: symbol.size))
			return true
		}
		image.isTemplate = true
		return image
	}()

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
