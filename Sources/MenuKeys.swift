import AppKit
import SwiftUI

/// The view of a menu item with a custom view that takes the keys. The menu sends no action for Return on such an item.
/// It gives the key to the view that has the key focus. So the view of the highlighted item takes the key focus. The
/// menu moves the highlight for the arrow keys up and down itself, and then gives these keys to the view too.
/// The view also takes the clicks that act at the press of the mouse: the ⌃-click and the press on a ``MenuPressView``
/// of the content. The content gets none of them, see ``hitTest(_:)``.
/// The window of a press on the content lives for ``pressHold``, see ``holdWindow()``.
final class MenuItemKeyView: NSView {
	/// Return, Enter and Space, the keys that choose an item of a menu.
	static let chooseKeys: Set<UInt16> = [36, 76, 49]
	/// How long the window of a press on the content lives at least, in seconds. The tap of a SwiftUI row waits 0.75 s
	/// for the release.
	static let pressHold: TimeInterval = 2

	/// Handles a key while the view takes the keys, and tells whether it did. The menu gets the other keys.
	var handle: (NSEvent) -> Bool = { _ in false }
	/// Handles a ⌃-click on the view. `nil` gives the click to the content. An open menu gives no right-click to the view.
	var rightClick: ((NSEvent) -> Void)?
	/// The event that the app handles now. A test has no app, so it sets the event.
	var currentEvent: () -> NSEvent? = { NSApp?.currentEvent }
	/// Whether the view has the press on a ``MenuPressView``. Then it also takes the release.
	private var hasPress = false
	/// Whether the item is highlighted. Only then, the view takes the keys: a menu that opens highlights the item of
	/// the first view that takes them.
	var takesKeys = false {
		didSet {
			guard takesKeys != oldValue, let window else { return }
			if takesKeys {
				// The search of the menu keeps the key focus and gives the keys to the highlighted row.
				if MenuSearch.active?.holdsKeys(in: window) != true { window.makeFirstResponder(self) }
			} else if window.firstResponder === self {
				window.makeFirstResponder(nil)
				MenuSearch.active?.takeKeys(in: window)
			}
		}
	}

	/// - Parameter content: Fills the view. The view gets its size.
	init(content: NSView) {
		super.init(frame: content.frame)
		content.frame.origin = .zero
		content.autoresizingMask = [.width, .height]
		addSubview(content)
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) {
		fatalError("init(coder:) is not available")
	}

	override var acceptsFirstResponder: Bool { takesKeys }

	/// Handles `event` with ``handle`` if the view takes the keys, and tells whether it did. The search of the menu
	/// gets a key that ``handle`` leaves, see ``MenuSearch/handle(_:in:)``.
	func handleKey(_ event: NSEvent) -> Bool {
		takesKeys && event.type == .keyDown && (handle(event) || MenuSearch.active?.handle(event, in: window) == true)
	}

	/// A view of the content can have the key focus, e.g. in the highlighted card of a ``FlyoutCard``. It gives the
	/// keys that it does not handle to this view. So the search of the menu gets them also while this view does not
	/// take the keys.
	override func keyDown(with event: NSEvent) {
		if handleKey(event) || MenuSearch.active?.handle(event, in: window) == true { return }
		super.keyDown(with: event)
	}

	/// The view itself is the target of a ⌃-click and of a click on a ``MenuPressView`` of the content. The window gives
	/// a press first to the gestures around the view that the pointer hits, and a SwiftUI row has a tap gesture around
	/// its content. A gesture that has a press waits for the release. The app aborts when the window of the menu goes
	/// away before that. This view is above the content, so no gesture of the content gets these clicks.
	/// The content gets the other clicks, and the window of their press lives until a gesture waits no more.
	override func hitTest(_ point: NSPoint) -> NSView? {
		let event = currentEvent()
		if rightClick != nil, event.map(Self.isControlClick) == true, frame.contains(point) { return self }
		let hit = super.hitTest(point)
		if hit is MenuPressView { return self }
		if hit != nil, event?.type == .leftMouseDown { holdWindow() }
		return hit
	}

	/// Keeps the window alive for ``pressHold``. A menu that closes between a press and its release gives the content
	/// no release, e.g. when the pointer moves to another item first. A tap of the content then still waits for the
	/// release, and the app aborts when the tap gives up after the window is gone. With the window, the tap only fails.
	private func holdWindow() {
		guard let window else { return }
		let timer = Timer(timeInterval: Self.pressHold, repeats: false) { _ in withExtendedLifetime(window) {} }
		// The `common` modes include the one the run loop uses while a menu is open.
		RunLoop.main.add(timer, forMode: .common)
	}

	override func mouseDown(with event: NSEvent) {
		// A menu that closes at the press gives the view no release.
		hasPress = false
		if let rightClick, Self.isControlClick(event) {
			rightClick(event)
		} else if let press = press(at: event) {
			BellLog.write("press on the bell")
			hasPress = true
			press.action()
		} else {
			super.mouseDown(with: event)
		}
	}

	/// The release after the press on a ``MenuPressView`` does nothing.
	override func mouseUp(with event: NSEvent) {
		if hasPress { hasPress = false } else { super.mouseUp(with: event) }
	}

	/// The control of the content at the place of the press `event`, see ``MenuPressView``.
	private func press(at event: NSEvent) -> MenuPressView? {
		guard event.type == .leftMouseDown else { return nil }
		// A hit test takes a point in the coordinates of the superview.
		let point = superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
		return super.hitTest(point) as? MenuPressView
	}

	/// A left click with ⌃ and no other modifier key, which macOS treats as a right-click.
	static func isControlClick(_ event: NSEvent) -> Bool {
		event.type == .leftMouseDown && event.modifierFlags.intersection([.command, .option, .control, .shift]) == .control
	}
}

/// A button in the view of a menu item, for the keys. See ``MenuButtonsItem``.
struct MenuKeyButton {
	let id: String
	let isEnabled: Bool
	let press: @MainActor () -> Void
}

/// The button of a menu item that the keys press. The view of the item draws a focus ring around it.
@MainActor
final class MenuButtonFocus: ObservableObject {
	/// The ID of the button with the ring. `nil` until a key moves the highlight to the item or a key is pressed on it.
	@Published var buttonID: String?
}

/// A menu item whose view shows a row of buttons. The arrow keys stop at the item. Then the left and right arrow keys
/// move the focus ring from button to button, and Return, Enter and Space press the button with the ring.
@MainActor
final class MenuButtonsItem {
	static let leftKey: UInt16 = 123
	static let rightKey: UInt16 = 124

	let item = NSMenuItem()
	let focus: MenuButtonFocus
	private let view: MenuItemKeyView
	private let main: String
	private let buttons: @MainActor () -> [MenuKeyButton]
	/// The row is in a submenu. Then the ← key on the first button goes to the menu, which closes the submenu.
	var leavesLeft = false

	/// - Parameters:
	///   - title: For the type-select of the menu.
	///   - content: The view with the buttons. It reads ``focus``.
	///   - main: The ID of the button that gets the ring first. If it is disabled, the first enabled button gets it.
	///   - buttons: The buttons of `content` from left to right, at the time of the key.
	init(title: String, content: NSView, focus: MenuButtonFocus, main: String, buttons: @escaping @MainActor () -> [MenuKeyButton]) {
		self.focus = focus
		self.main = main
		self.buttons = buttons
		view = MenuItemKeyView(content: content)
		// The menu sets the width.
		view.autoresizingMask = [.width]
		item.title = title
		item.view = view
		item.isEnabled = true
		view.handle = { [weak self] in self?.handle($0) ?? false }
	}

	/// Whether the view of the item takes the keys now.
	var takesKeys: Bool { view.takesKeys }

	/// Handles a ⌃-click on the item, see ``MenuItemKeyView/rightClick``.
	var rightClick: ((NSEvent) -> Void)? {
		get { view.rightClick }
		set { view.rightClick = newValue }
	}

	/// Tells the item which item the menu highlights now, see `menu(_:willHighlight:)`.
	/// - Parameter byKey: Whether a key moved the highlight. Only then, the main button gets the ring.
	func highlight(_ highlighted: NSMenuItem?, byKey: Bool) {
		let isHighlighted = highlighted === item
		// The menu tells the same highlight more than once.
		guard isHighlighted != view.takesKeys else { return }
		view.takesKeys = isHighlighted
		focus.buttonID = isHighlighted && byKey ? mainID(in: buttons().filter(\.isEnabled)) : nil
	}

	/// A key without a ring, or with the ring on a button that is disabled now, only puts the ring on the main button.
	private func handle(_ event: NSEvent) -> Bool {
		let isChoose = MenuItemKeyView.chooseKeys.contains(event.keyCode)
		guard isChoose || [Self.leftKey, Self.rightKey].contains(event.keyCode) else { return false }
		// The menu needs the → key to open the submenu of the item, see ``SilenceMenu/toggle(on:)``.
		if !isChoose, item.submenu != nil { return false }
		let enabled = buttons().filter(\.isEnabled)
		// Without a ring, the ← key also goes to the menu.
		if leavesLeft, event.keyCode == Self.leftKey, (enabled.firstIndex { $0.id == focus.buttonID } ?? 0) == 0 { return false }
		guard let index = enabled.firstIndex(where: { $0.id == focus.buttonID }) else {
			focus.buttonID = mainID(in: enabled)
			return true
		}
		if isChoose {
			enabled[index].press()
		} else {
			let next = index + (event.keyCode == Self.rightKey ? 1 : -1)
			if enabled.indices.contains(next) { focus.buttonID = enabled[next].id }
		}
		return true
	}

	private func mainID(in enabled: [MenuKeyButton]) -> String? {
		enabled.contains { $0.id == main } ? main : enabled.first?.id
	}
}

/// The highlights of a menu with submenus. Each menu tells its own highlight, see `menu(_:willHighlight:)`. So the
/// highlight of a menu goes only to the rows of this menu: the row that opens a submenu keeps the highlight of its
/// menu while a row of the submenu takes the keys.
@MainActor
final class MenuHighlights {
	private var cards: [(menu: NSMenu, card: SessionCardItems)] = []
	/// The rows of buttons of the open menu and of its submenus.
	var buttons: [MenuButtonsItem] = []

	/// Adds `card`, which puts its items into `menu`.
	func add(_ card: SessionCardItems, of menu: NSMenu) {
		cards.append((menu, card))
	}

	/// Tells the rows of `menu` which item the menu highlights now.
	/// - Parameter byKey: Whether a key moved the highlight, see ``MenuButtonsItem/highlight(_:byKey:)``.
	func highlight(_ item: NSMenuItem?, in menu: NSMenu, byKey: Bool) {
		for entry in cards where entry.menu === menu { entry.card.highlight(item) }
		for row in buttons where row.item.menu === menu { row.highlight(item, byKey: byKey) }
	}

	/// Takes the highlight from the rows of `menu`, for a menu that closes.
	func reset(_ menu: NSMenu) {
		highlight(nil, in: menu, byKey: false)
	}

	/// Takes the highlight from all rows.
	func resetAll() {
		for entry in cards { entry.card.highlight(nil) }
		for row in buttons { row.highlight(nil, byKey: false) }
	}

	/// Forgets the rows of buttons that are in no menu now.
	func prune() {
		buttons.removeAll { $0.item.menu == nil }
	}
}

extension View {
	/// The focus ring of the keys around a button, see ``MenuButtonsItem``. The button does not take the key focus of
	/// the system: else the menu highlights its item at once when it opens.
	func keyFocusRing(_ isFocused: Bool) -> some View {
		focusable(false).overlay {
			if isFocused {
				RoundedRectangle(cornerRadius: 6)
					.strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3)
					.padding(-3)
					.allowsHitTesting(false)
			}
		}
	}
}
