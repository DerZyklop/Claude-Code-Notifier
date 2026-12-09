import AppKit

/// A group of items that can change while its menu is open, e.g. the Slack rows after »Done«. A hidden item marks
/// the place of the group, so that an empty group keeps its place between the other items.
@MainActor
final class MenuSection {
	/// Marks the place: the items of the group follow it.
	let anchor = NSMenuItem()
	/// The items of the last ``replace(with:)``.
	private(set) var items: [NSMenuItem] = []

	init() {
		anchor.isHidden = true
		anchor.isEnabled = false
	}

	/// Puts the place of the group at the end of `menu`. The group is empty then.
	func add(to menu: NSMenu) {
		anchor.menu?.removeItem(anchor)
		items = []
		menu.addItem(anchor)
	}

	/// Puts `new` in the place of the items of the group. A group in no menu only keeps them.
	func replace(with new: [NSMenuItem]) {
		defer { items = new }
		guard let menu = anchor.menu else { return }
		for item in items where item.menu === menu { menu.removeItem(item) }
		let first = menu.index(of: anchor) + 1
		for (offset, item) in new.enumerated() { menu.insertItem(item, at: first + offset) }
	}
}
