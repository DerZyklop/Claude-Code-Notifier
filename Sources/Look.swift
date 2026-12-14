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
