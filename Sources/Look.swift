import SwiftUI

/// The distances of the menu and the setup window: each padding and each spacing of a stack is one of them. Only
/// this code decides the scale.
enum Space {
	/// Between two parts that belong together, e.g. the lines of one row.
	static let xxs: CGFloat = 2
	/// Inside a card, e.g. above and below a row.
	static let xs: CGFloat = 4
	/// Between the parts of a row, and from the edge of a card to its content.
	static let s: CGFloat = 8
	static let m: CGFloat = 12
	/// Between the sections of a window.
	static let l: CGFloat = 16
	/// From the edge of a window to its content.
	static let xl: CGFloat = 20
}

/// The corner radii of the menu and the setup window.
enum Radius {
	/// A card.
	static let card: CGFloat = 8
	/// A shape in a card, e.g. the highlight of a row. With ``Space/xs`` around it, it follows the corner of the card.
	static let inner: CGFloat = 4
}

/// The grays of the menu and the setup window, as shares of the text color. So each one fits the light and the dark
/// look.
enum Shade {
	/// The fill of a card.
	static let fill = Color.primary.opacity(0.05)
	/// The empty part of a bar, a tag and the highlight of a row.
	static let track = Color.primary.opacity(0.12)
	/// A border and a line of a chart.
	static let line = Color.primary.opacity(0.2)
}

/// The colors of the menu and the setup window: the system colors of macOS, one for each meaning. So each one fits the
/// light and the dark look, and the colors of the lights, see ``Spinner/color`` and ``AttentionBubble/color``.
enum Tint {
	/// Done, reached or in order.
	static let good = Color.green
	/// Not sure, or not good and not bad.
	static let caution = Color.yellow
	/// Something waits for you, or a failure.
	static let warn = Color.orange
	/// An alarm, an error or a limit.
	static let bad = Color.red
	/// A note without urgency.
	static let info = Color.blue
	/// A measured value without a rating, e.g. a bar of hours. The teal of macOS is too pale on a light menu, so the
	/// light look has a darker teal.
	static let data = Color(nsColor: dynamic(light: NSColor(srgbRed: 0x17 / 255, green: 0xa2 / 255, blue: 0xb8 / 255, alpha: 1), dark: .systemTeal))
	/// A second measured value next to ``data``.
	static let dataDark = Color(nsColor: dynamic(
		light: NSColor(srgbRed: 0x11 / 255, green: 0x7a / 255, blue: 0x8b / 255, alpha: 1),
		dark: NSColor.systemTeal.blended(withFraction: 0.3, of: .black) ?? .systemTeal))

	/// A color that follows the look of macOS.
	private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
		NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
	}
}

/// The fonts of the menu and the setup window: three sizes, and semibold as the only other weight. Only this code
/// decides the sizes.
enum Typo {
	/// The size of ``micro``, for code that measures a text.
	static let microSize = NSFont.smallSystemFontSize - 1

	/// The title of a row.
	static let body = Font.system(size: NSFont.systemFontSize)
	/// A text of less weight, e.g. a header, a value or a hint.
	static let small = Font.system(size: NSFont.smallSystemFontSize)
	/// A headline in the size of ``small``.
	static let smallStrong = Font.system(size: NSFont.smallSystemFontSize, weight: .semibold)
	/// A label in a narrow place, e.g. on an axis of a chart or in a tag.
	static let micro = Font.system(size: microSize)
	/// A command or a file content.
	static let code = Font.system(size: NSFont.smallSystemFontSize, design: .monospaced)
}
