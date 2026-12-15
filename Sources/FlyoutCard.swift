import AppKit
import SwiftUI

/// A card of the menu that shows only a part of its rows: one menu item with one view. While the card has more rows, the
/// item has the full list as its submenu, the flyout. The menu opens the flyout while the pointer is on the card, and
/// for the → key on the card. The pointer can move into the flyout, and its rows are menu items of their own.
/// A click on a row of the card reaches the content. A ⌃-click does not: a row of the card has no item of its own. The
/// press on the bell of a row does not reach the content either: the view of the item takes it, see ``MenuItemKeyView``.
/// The flyout stays the submenu while it is open, also when the card has no more rows then.
/// The item has only one submenu. So the silence choices of a row of the card take the place of the flyout while they
/// are open, see ``replaceFlyout(with:)``.
@MainActor
final class FlyoutCard {
	let item = NSMenuItem()
	/// The menu with the full list. Its owner fills it.
	let flyout = NSMenu()
	/// Whether the flyout is open. The owner of the menu calls ``opened()`` and ``closed()``.
	private(set) var isOpen = false
	/// How often the flyout opened. So its owner knows a flyout that opened again after it closed.
	private(set) var opens = 0
	/// Tells whether the menu highlights the card now, by the pointer or by the arrow keys.
	var onHighlight: (Bool) -> Void = { _ in }
	private let content: () -> AnyView
	/// The view of the item, around the content. It takes the ⌃-click, so that this click opens no row of the card. It
	/// also takes the press on the bell of a row.
	private let view: MenuItemKeyView
	private var hasMore = false
	private var isHighlighted = false
	/// The menu in the place of the flyout, see ``replaceFlyout(with:)``.
	private var replacement: NSMenu?

	/// - Parameters:
	///   - title: For the type-select of the menu.
	///   - content: The view of the short card. It follows its model, and ``resize()`` gives the item its new height.
	init<Content: View>(title: String, content: @escaping () -> Content) {
		let erased = { AnyView(content()) }
		self.content = erased
		let hosting = NSHostingView(rootView: erased())
		// Measured before `sizingOptions` is empty: then the view leaves its size to the menu and measures 0.
		hosting.frame.size = hosting.fittingSize
		hosting.sizingOptions = []
		view = MenuItemKeyView(content: hosting)
		// The menu sets the width.
		view.autoresizingMask = [.width]
		// Only the bell of a row opens its silence choices. So a ⌃-click on the card does nothing.
		view.rightClick = { _ in }
		item.view = view
		item.title = title
		item.isEnabled = false
		// The rows of the flyout enable their items themselves, see ``SessionCardItems/add(to:)``.
		flyout.autoenablesItems = false
	}

	/// Gives the item the size of its content, and the flyout while the card has more rows than it shows.
	func show(hasMore: Bool) {
		self.hasMore = hasMore
		resize()
		attach()
	}

	/// Gives the view the size that its content needs now, with a height in whole points. The view cannot measure
	/// itself, because it leaves its size to the menu. So a second view with the same content measures it. The open
	/// menu keeps the width of the view.
	func resize() {
		let size = NSHostingView(rootView: content()).fittingSize
		let height = size.height.rounded(.up)
		if view.window?.isVisible == true {
			if view.frame.height != height { view.frame.size.height = height }
		} else {
			view.frame.size = NSSize(width: size.width, height: height)
		}
	}

	/// Tells the card which item the menu highlights now, see `menu(_:willHighlight:)`.
	func highlight(_ highlighted: NSMenuItem?) {
		let isHighlighted = highlighted === item
		// The menu tells the same highlight more than once.
		guard isHighlighted != self.isHighlighted else { return }
		self.isHighlighted = isHighlighted
		// The highlighted card has the key focus, so that the search of the menu gets ⌘F from it, see ``MenuSearch``.
		view.takesKeys = isHighlighted
		onHighlight(isHighlighted)
	}

	/// The flyout is open now.
	func opened() {
		isOpen = true
		opens += 1
	}

	/// The flyout is closed now, so a card without more rows loses it.
	func closed() {
		isOpen = false
		attach()
	}

	/// Puts `menu` in the place of the flyout, e.g. the silence choices of a row of the card, see ``SilenceMenu``. `nil`
	/// gives the item the submenu back that it has without `menu`, see ``attach()``. The open menu closes the open
	/// submenu of the highlighted item itself when the item gets another submenu, and it opens the new one at once. The
	/// card does not call `cancelTracking()` on the flyout: that closes the full menu, not only the flyout.
	func replaceFlyout(with menu: NSMenu?) {
		replacement = menu
		attach()
	}

	/// The item has the flyout while the card has more rows, or while the flyout is open. A menu in the place of the
	/// flyout comes first. Only an item with a submenu is enabled, so only then the arrow keys stop at the card and the
	/// menu opens the submenu.
	private func attach() {
		let submenu = replacement ?? (hasMore || isOpen ? flyout : nil)
		if item.submenu !== submenu { item.submenu = submenu }
		if item.isEnabled != (submenu != nil) { item.isEnabled = submenu != nil }
	}
}

/// The hint at the bottom of a cut card: the count of the rows that the card does not show, and a chevron, e.g. »6 more ›«. It is
/// gray, and it has the text color while the menu highlights the card.
struct MoreHint: View {
	let text: String
	var isHighlighted = false

	init(text: String, isHighlighted: Bool = false) {
		self.text = text
		self.isHighlighted = isHighlighted
	}

	init(count: Int, isHighlighted: Bool) {
		self.init(text: MenuSplit.moreText(count), isHighlighted: isHighlighted)
	}

	var body: some View {
		HStack(spacing: Space.xs) {
			Text(text).monospacedDigit()
			Image(systemName: "chevron.right")
				.imageScale(.small)
		}
			.font(Typo.small)
			.foregroundStyle(isHighlighted ? .primary : .secondary)
			.frame(maxWidth: .infinity, alignment: .trailing)
			.padding(.horizontal, Space.s)
			.padding(.vertical, Space.xxs)
	}
}

/// The text of a card whose rows are all silent or gone. ``DoneText`` puts a check mark in front of it.
let inboxEmptyText = "Inbox empty"

/// A gray text of a card. The text ``inboxEmptyText`` gets a check mark in front of it.
struct DoneText: View {
	let text: String

	var body: some View {
		HStack(spacing: Space.xs) {
			if text == inboxEmptyText { Image(systemName: "checkmark").imageScale(.small) }
			Text(text).lineLimit(1)
		}
	}
}

/// Whether a card with a fold row shows its hidden rows, see ``FoldHint``.
@MainActor
final class FoldState: ObservableObject {
	@Published var isExpanded = false
}

/// The fold row of a cut card: the count of the rows that the card hides, and a chevron, e.g. »6 more ⌄«. A click on
/// it shows the hidden rows at their places in the card. The row then says »Show less ⌃«, and a second click hides
/// them again. It is gray, and it has the text color while the menu highlights it.
struct FoldHint: View {
	/// The ID of the row as a button of the keys, see ``MenuButtonsItem``.
	static let buttonID = "fold"

	/// The text while the card hides rows.
	let text: String
	let isExpanded: Bool
	var isHighlighted = false

	init(text: String, isExpanded: Bool, isHighlighted: Bool = false) {
		self.text = text
		self.isExpanded = isExpanded
		self.isHighlighted = isHighlighted
	}

	init(count: Int, isExpanded: Bool, isHighlighted: Bool = false) {
		self.init(text: MenuSplit.foldText(count), isExpanded: isExpanded, isHighlighted: isHighlighted)
	}

	var body: some View {
		HStack(spacing: Space.xs) {
			Text(isExpanded ? MenuSplit.unfoldedText : text).monospacedDigit()
			Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
				.imageScale(.small)
		}
		.font(Typo.small)
		.foregroundStyle(isHighlighted ? .primary : .secondary)
		.frame(maxWidth: .infinity, alignment: .trailing)
		.cardRow(isHighlighted: isHighlighted)
	}
}

/// The fold row of a card that is a stack of menu items, in an item of its own, see ``FoldHint``. The pointer and the
/// arrow keys highlight it.
struct FoldRow: View {
	let text: String
	@ObservedObject var fold: FoldState
	/// The row itself is the button ``FoldHint/buttonID`` of the keys, see ``MenuButtonsItem``.
	@ObservedObject var focus: MenuButtonFocus
	@State private var isHovered = false

	var body: some View {
		FoldHint(text: text, isExpanded: fold.isExpanded, isHighlighted: isHovered || focus.buttonID == FoldHint.buttonID)
			.onHover { isHovered = $0 }
	}
}
