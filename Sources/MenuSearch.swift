import AppKit

/// The search of the menu. ⌘F in the open menu shows a search field at the top. While the field has a text, the
/// session card, the Slack card and the Sentry card show each row that fits the text, also the silent rows and the
/// rows behind a fold row, and no other row. A Slack conversation that is done and a session that the user removed from
/// the card stay out. The search ends when the menu closes.
/// An open menu gives ⌘F only to the view with the key focus. So an item without content at the top of the menu takes
/// the key focus while the menu highlights no item, see ``MenuKeyCatcher``. A highlighted row or card has the key focus
/// itself and gives the search the keys that it does not handle, so a key with a character goes to the field from
/// each row. While the menu highlights an item without a view, its window has the key focus and ⌘F does nothing.
@MainActor
final class MenuSearch: NSObject, NSSearchFieldDelegate {
	/// The search of the menu of the app. The rows give it the keys that they do not handle, see ``MenuItemKeyView``.
	static weak var active: MenuSearch?

	/// The text of a card without a row that fits the search.
	nonisolated static let noMatch = "No match"
	static let fieldHeight: CGFloat = 22
	/// The Delete key.
	static let deleteKey: UInt16 = 51

	/// The text of the field, without the spaces around it. Empty without a search.
	private(set) var query = ""
	/// Marks the top of the menu and takes the keys while no row has them. The field goes below it.
	let anchor = NSMenuItem()
	private let catcher = MenuKeyCatcher(frame: NSRect(x: 0, y: 0, width: 300, height: 1))
	private let fieldItem = NSMenuItem()
	private let field = MenuSearchField()
	private let onChange: @MainActor () -> Void

	/// - Parameter onChange: Runs when ``query`` changes while the menu is open.
	init(onChange: @escaping @MainActor () -> Void) {
		self.onChange = onChange
		super.init()
		catcher.autoresizingMask = [.width]
		catcher.handle = { [weak self] event in self?.route(event) ?? false }
		// The window can still have the editor of the field of the last search.
		catcher.onWindow = { [weak self] window in
			if self?.isShown == false, window.firstResponder is NSText { window.makeFirstResponder(nil) }
		}
		anchor.view = catcher
		anchor.isEnabled = false

		let holder = MenuSearchFieldView(frame: NSRect(x: 0, y: 0, width: 300, height: Self.fieldHeight + 2 * Space.xs))
		holder.autoresizingMask = [.width]
		field.frame = holder.bounds.insetBy(dx: Space.s, dy: Space.xs)
		field.autoresizingMask = [.width]
		field.placeholderString = "Search"
		field.delegate = self
		holder.addSubview(field)
		// The field is in a window a moment after its item is in the menu.
		holder.onWindow = { [weak self] in self?.focus(selectsAll: true) }
		fieldItem.view = holder
		// The menu takes the highlight away when a view of an item that is not enabled gets the key focus, and then it
		// takes the key focus away too. So the item is enabled: the menu highlights it while the field has the key focus.
		fieldItem.isEnabled = true
	}

	/// Whether all words of `query` are in `texts`, each one in a text of its own or in the same. Upper case and
	/// accents make no difference. An empty query fits each row.
	nonisolated static func matches(_ query: String, in texts: [String]) -> Bool {
		query.split(whereSeparator: \.isWhitespace).allSatisfy { word in
			texts.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
		}
	}

	/// Whether the menu shows the field.
	var isShown: Bool { fieldItem.menu != nil }

	/// Puts the place of the search at the end of `menu`, without the field.
	func add(to menu: NSMenu) {
		fieldItem.menu?.removeItem(fieldItem)
		anchor.menu?.removeItem(anchor)
		menu.addItem(anchor)
	}

	/// Ends the search for a menu that closes.
	func close() {
		dropFocus()
		fieldItem.menu?.removeItem(fieldItem)
		field.stringValue = ""
		query = ""
	}

	/// Takes the key focus from the field. The menu uses its window again, and the editor of a field that is gone
	/// keeps the key focus there. It then takes ⌘F for itself.
	private func dropFocus() {
		field.abortEditing()
		guard let window = field.window ?? catcher.window else { return }
		if window.firstResponder is NSText { window.makeFirstResponder(nil) }
	}

	/// Shows the field and gives it the keys.
	func show() {
		guard let menu = anchor.menu else { return }
		if isShown {
			focus(selectsAll: true)
		} else {
			menu.insertItem(fieldItem, at: menu.index(of: anchor) + 1)
		}
	}

	/// Whether the field has the key focus of `window`. A row that the menu highlights then leaves the key focus
	/// there, so that you can write and choose a row at the same time. Return in the field goes to the row.
	func holdsKeys(in window: NSWindow) -> Bool {
		field.window === window && hasFocus
	}

	/// Whether the field has the key focus. The field can still have its editor after the menu took the key focus away.
	private var hasFocus: Bool {
		guard let editor = field.currentEditor(), let window = field.window else { return false }
		return window.firstResponder === editor
	}

	/// Gives the key focus of `window` to the place of the search, after a row gave it up.
	func takeKeys(in window: NSWindow) {
		if catcher.window === window { takeFreeFocus() }
	}

	/// The menu highlights another item now, and it takes the key focus from the search then. The search takes the
	/// key focus again a moment later, if no view has it then.
	func highlightChanged() {
		let timer = Timer(timeInterval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.takeFreeFocus() } }
		// The `common` modes include the one the run loop uses while a menu is open.
		RunLoop.main.add(timer, forMode: .common)
	}

	/// The search takes the key focus only while the menu highlights no item: the menu takes the highlight away when
	/// a view of an item that is not enabled gets the key focus. The field takes it while the menu shows the field.
	/// The field also takes it while the menu highlights the item of the field.
	private func takeFreeFocus() {
		let highlighted = anchor.menu?.highlightedItem
		if isShown, highlighted === fieldItem { return focus(selectsAll: false) }
		guard highlighted == nil, let window = catcher.window, window.firstResponder === window else { return }
		if isShown { focus(selectsAll: false) } else { catcher.takeFocus() }
	}

	/// Gives a key of the place of the search to the highlighted row, and then to ``handle(_:in:)``.
	private func route(_ event: NSEvent) -> Bool {
		if let row = anchor.menu?.highlightedItem?.view as? MenuItemKeyView, row.handleKey(event) { return true }
		return handle(event, in: catcher.window)
	}

	/// Handles a key that no row of `window` handles, and tells whether it did. ⌘F shows the field. While the menu
	/// shows the field, a key with a character and the Delete key go to the field.
	func handle(_ event: NSEvent, in window: NSWindow?) -> Bool {
		guard let window, window === catcher.window, event.type == .keyDown else { return false }
		let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
		if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "f" {
			show()
			return true
		}
		guard isShown, flags.isDisjoint(with: [.command, .control]) else { return false }
		if event.keyCode == Self.deleteKey {
			focus(selectsAll: false)
			field.currentEditor()?.deleteBackward(nil)
			return true
		}
		guard let text = event.characters, Self.isText(text) else { return false }
		focus(selectsAll: false)
		field.currentEditor()?.insertText(text)
		return true
	}

	/// Whether a key with the characters `text` writes them, unlike an arrow key or Escape.
	nonisolated static func isText(_ text: String) -> Bool {
		!text.isEmpty && text.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value) }
	}

	/// - Parameter selectsAll: Without it, the cursor goes to the end of the text.
	private func focus(selectsAll: Bool) {
		guard let window = field.window else { return }
		if !hasFocus { window.makeFirstResponder(field) }
		let length = field.stringValue.utf16.count
		field.currentEditor()?.selectedRange = selectsAll ? NSRange(location: 0, length: length) : NSRange(location: length, length: 0)
	}

	func controlTextDidChange(_ notification: Notification) {
		let new = field.stringValue.trimmingCharacters(in: .whitespaces)
		guard new != query else { return }
		query = new
		onChange()
	}

	/// Return in the field goes to the highlighted row: the field keeps the keys while the menu highlights a row.
	func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
		guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
		if let event = NSApp?.currentEvent, let row = anchor.menu?.highlightedItem?.view as? MenuItemKeyView { _ = row.handleKey(event) }
		return true
	}
}

/// A view without content that takes the keys of an open menu while no row has them, so that ``MenuSearch`` gets ⌘F.
/// It gives the other keys to the menu. It accepts the key focus only when it takes it itself: a menu that opens
/// highlights the item of the first view that accepts it.
final class MenuKeyCatcher: NSView {
	/// Handles a key, and tells whether it did.
	var handle: (NSEvent) -> Bool = { _ in false }
	/// Runs when the view is in a window.
	var onWindow: (NSWindow) -> Void = { _ in }
	private var accepts = false

	override var acceptsFirstResponder: Bool { accepts }

	/// Takes the key focus if no view has it.
	func takeFocus() {
		guard let window, window.firstResponder === window else { return }
		accepts = true
		window.makeFirstResponder(self)
		accepts = false
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		guard let window else { return }
		onWindow(window)
		let timer = Timer(timeInterval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.takeFocus() } }
		// The `common` modes include the one the run loop uses while a menu is open.
		RunLoop.main.add(timer, forMode: .common)
	}

	override func keyDown(with event: NSEvent) {
		if !handle(event) { super.keyDown(with: event) }
	}
}

/// The view of the menu item with the search field. It tells when it is in the window of the menu.
final class MenuSearchFieldView: NSView {
	var onWindow: () -> Void = {}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		guard window != nil else { return }
		let timer = Timer(timeInterval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.onWindow() } }
		// The `common` modes include the one the run loop uses while a menu is open.
		RunLoop.main.add(timer, forMode: .common)
	}
}

/// The search field of the menu, with its own editor, see ``MenuSearchEditor``.
final class MenuSearchField: NSSearchField {
	override class var cellClass: AnyClass? {
		get { MenuSearchCell.self }
		set {}
	}
}

final class MenuSearchCell: NSSearchFieldCell {
	private lazy var editor: MenuSearchEditor = {
		let editor = MenuSearchEditor()
		editor.isFieldEditor = true
		return editor
	}()

	override func fieldEditor(for controlView: NSView) -> NSTextView? { editor }
}

/// The editor of the search field. The window of a menu is not the key window, and an open menu gives the keys of an
/// Edit menu to no text field. So the editor shows its cursor itself, and it handles ⌘A, ⌘C, ⌘X, ⌘V and ⌘Z itself. ⌘F
/// selects the text.
final class MenuSearchEditor: NSTextView {
	override var shouldDrawInsertionPoint: Bool { true }

	/// Handles a key with ⌘, and tells whether it did.
	private func handleCommand(_ event: NSEvent) -> Bool {
		guard event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command else { return false }
		switch event.charactersIgnoringModifiers?.lowercased() {
		case "a", "f": selectAll(nil)
		case "c": copy(nil)
		case "x": cut(nil)
		case "v": pasteAsPlainText(nil)
		case "z": undoManager?.undo()
		default: return false
		}
		return true
	}

	override func keyDown(with event: NSEvent) {
		if !handleCommand(event) { super.keyDown(with: event) }
	}

	override func updateInsertionPointStateAndRestartTimer(_ restartFlag: Bool) {
		super.updateInsertionPointStateAndRestartTimer(restartFlag)
		showCursor(in: self)
	}

	override func becomeFirstResponder() -> Bool {
		let becomes = super.becomeFirstResponder()
		showCursor(in: self)
		return becomes
	}

	/// The cursor shows by default only in the key window.
	private func showCursor(in view: NSView) {
		guard #available(macOS 14, *) else { return }
		for subview in view.subviews {
			if let cursor = subview as? NSTextInsertionIndicator {
				if cursor.displayMode != .visible { cursor.displayMode = .visible }
			} else {
				showCursor(in: subview)
			}
		}
	}
}
