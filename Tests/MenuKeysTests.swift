import AppKit
import SwiftUI
import Testing
@testable import ClaudeCodeNotifier

/// A ``MenuButtonsItem`` with the buttons a, b and c, in a menu with one more item.
@MainActor
private final class ButtonsFixture {
	let focus = MenuButtonFocus()
	let other = NSMenuItem(title: "Other", action: nil, keyEquivalent: "")
	var enabled: Set<String> = ["a", "b", "c"]
	var pressed: [String] = []
	private(set) var buttons: MenuButtonsItem!

	init(main: String = "b") {
		buttons = MenuButtonsItem(title: "Buttons", content: NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 20)), focus: focus,
			main: main) { [unowned self] in
			["a", "b", "c"].map { id in MenuKeyButton(id: id, isEnabled: self.enabled.contains(id)) { self.pressed.append(id) } }
		}
	}

	var item: NSMenuItem { buttons.item }
	var view: MenuItemKeyView { item.view as! MenuItemKeyView }

	/// What the menu does for a key: it gives the key to the view. Not `keyDown(with:)`: a view outside a window beeps
	/// for a key that it passes on.
	@discardableResult
	func press(_ keyCode: UInt16) throws -> Bool {
		try view.handleKey(#require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
			context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: keyCode)))
	}
}

@MainActor @Suite struct MenuKeysTests {
	@Test func theArrowKeysStopAtARowOfButtons() {
		let fixture = ButtonsFixture()
		#expect(fixture.item.isEnabled)
		#expect(fixture.item.title == "Buttons")
		#expect(!fixture.buttons.takesKeys)
	}

	@Test func aKeyPutsTheRingOnTheMainButton() {
		let fixture = ButtonsFixture()
		fixture.buttons.highlight(fixture.item, byKey: true)
		#expect(fixture.buttons.takesKeys)
		#expect(fixture.view.acceptsFirstResponder)
		#expect(fixture.focus.buttonID == "b")
		fixture.buttons.highlight(fixture.other, byKey: true)
		#expect(!fixture.buttons.takesKeys)
		#expect(fixture.focus.buttonID == nil)
	}

	@Test func theMenuGetsTheArrowKeysOfAnItemWithASubmenu() throws {
		let fixture = ButtonsFixture()
		fixture.buttons.highlight(fixture.item, byKey: true)
		fixture.item.submenu = NSMenu()
		// The → key opens the submenu, so the ring stays.
		#expect(try !fixture.press(MenuButtonsItem.rightKey))
		#expect(fixture.focus.buttonID == "b")
		fixture.item.submenu = nil
		#expect(try fixture.press(MenuButtonsItem.rightKey))
		#expect(fixture.focus.buttonID == "c")
	}

	@Test func thePointerPutsNoRingOnAButton() throws {
		let fixture = ButtonsFixture()
		fixture.buttons.highlight(fixture.item, byKey: false)
		#expect(fixture.buttons.takesKeys)
		#expect(fixture.focus.buttonID == nil)
		// Then a key only shows the ring. It presses nothing.
		#expect(try fixture.press(36))
		#expect(fixture.focus.buttonID == "b")
		#expect(fixture.pressed == [])
	}

	@Test func theSameHighlightAgainKeepsTheRing() throws {
		let fixture = ButtonsFixture()
		fixture.buttons.highlight(fixture.item, byKey: true)
		try fixture.press(124)
		fixture.buttons.highlight(fixture.item, byKey: true)
		#expect(fixture.focus.buttonID == "c")
	}

	@Test func leftAndRightMoveTheRingAndStopAtTheEnds() throws {
		let fixture = ButtonsFixture()
		fixture.buttons.highlight(fixture.item, byKey: true)
		#expect(try fixture.press(124))
		#expect(fixture.focus.buttonID == "c")
		try fixture.press(124)
		#expect(fixture.focus.buttonID == "c")
		try fixture.press(123)
		try fixture.press(123)
		try fixture.press(123)
		#expect(fixture.focus.buttonID == "a")
		#expect(fixture.pressed == [])
	}

	@Test func theRingSkipsDisabledButtons() throws {
		let fixture = ButtonsFixture(main: "a")
		fixture.enabled = ["a", "c"]
		fixture.buttons.highlight(fixture.item, byKey: true)
		try fixture.press(124)
		#expect(fixture.focus.buttonID == "c")
	}

	@Test func aDisabledMainButtonGivesTheRingToTheFirstEnabledButton() {
		let fixture = ButtonsFixture()
		fixture.enabled = ["c"]
		fixture.buttons.highlight(fixture.item, byKey: true)
		#expect(fixture.focus.buttonID == "c")
	}

	@Test(arguments: [36, 76, 49] as [UInt16])
	func returnEnterAndSpacePressTheButtonWithTheRing(keyCode: UInt16) throws {
		let fixture = ButtonsFixture()
		fixture.buttons.highlight(fixture.item, byKey: true)
		try fixture.press(123)
		#expect(try fixture.press(keyCode))
		#expect(fixture.pressed == ["a"])
	}

	@Test func aButtonThatIsDisabledNowGetsNoPress() throws {
		let fixture = ButtonsFixture()
		fixture.buttons.highlight(fixture.item, byKey: true)
		fixture.enabled = ["a", "c"]
		try fixture.press(36)
		#expect(fixture.pressed == [])
		#expect(fixture.focus.buttonID == "a")
	}

	@Test func otherKeysGoToTheMenu() throws {
		let fixture = ButtonsFixture()
		fixture.buttons.highlight(fixture.item, byKey: true)
		// Arrow down and up, Escape and the letter a.
		for keyCode in [125, 126, 53, 0] as [UInt16] { #expect(try !fixture.press(keyCode)) }
		#expect(fixture.focus.buttonID == "b")
	}

	@Test func aRowWithoutTheHighlightTakesNoKeys() throws {
		let fixture = ButtonsFixture()
		#expect(try !fixture.press(36))
		fixture.buttons.highlight(fixture.item, byKey: true)
		fixture.buttons.highlight(nil, byKey: false)
		#expect(try !fixture.press(36))
		#expect(fixture.pressed == [])
	}

	@Test func inASubmenuTheLeftKeyWithoutARingGoesToTheMenu() throws {
		let fixture = ButtonsFixture()
		fixture.buttons.leavesLeft = true
		fixture.buttons.highlight(fixture.item, byKey: false)
		#expect(try !fixture.press(MenuButtonsItem.leftKey))
		#expect(fixture.focus.buttonID == nil)
		// The other keys put the ring on the main button, as in the menu.
		#expect(try fixture.press(MenuButtonsItem.rightKey))
		#expect(fixture.focus.buttonID == "b")
		#expect(fixture.pressed == [])
	}

	@Test func inASubmenuTheLeftKeyOnTheFirstButtonGoesToTheMenu() throws {
		let fixture = ButtonsFixture(main: "a")
		fixture.buttons.leavesLeft = true
		fixture.buttons.highlight(fixture.item, byKey: true)
		#expect(try !fixture.press(MenuButtonsItem.leftKey))
		#expect(fixture.focus.buttonID == "a")
		// The first enabled button counts.
		fixture.enabled = ["b", "c"]
		fixture.focus.buttonID = "b"
		#expect(try !fixture.press(MenuButtonsItem.leftKey))
		#expect(fixture.focus.buttonID == "b")
	}

	@Test func inASubmenuTheLeftKeyFirstMovesTheRing() throws {
		let fixture = ButtonsFixture()
		fixture.buttons.leavesLeft = true
		fixture.buttons.highlight(fixture.item, byKey: true)
		#expect(try fixture.press(MenuButtonsItem.leftKey))
		#expect(fixture.focus.buttonID == "a")
		#expect(try !fixture.press(MenuButtonsItem.leftKey))
		#expect(fixture.focus.buttonID == "a")
	}

	@Test func inASubmenuTheOtherKeysWorkAsInTheMenu() throws {
		let fixture = ButtonsFixture()
		fixture.buttons.leavesLeft = true
		fixture.buttons.highlight(fixture.item, byKey: true)
		#expect(try fixture.press(MenuButtonsItem.rightKey))
		#expect(fixture.focus.buttonID == "c")
		#expect(try fixture.press(MenuButtonsItem.rightKey))
		#expect(fixture.focus.buttonID == "c")
		#expect(try fixture.press(36))
		#expect(fixture.pressed == ["c"])
		for keyCode in [125, 126, 53, 0] as [UInt16] { #expect(try !fixture.press(keyCode)) }
	}

	@Test func inTheMenuTheLeftKeyStaysInTheRow() throws {
		let fixture = ButtonsFixture(main: "a")
		#expect(!fixture.buttons.leavesLeft)
		fixture.buttons.highlight(fixture.item, byKey: true)
		#expect(try fixture.press(MenuButtonsItem.leftKey))
		#expect(fixture.focus.buttonID == "a")
	}

	@Test func theRingDrawsAroundTheButton() {
		let plain = pixels(of: Button("Open") {}.padding(8).keyFocusRing(false).padding(8))
		let ring = pixels(of: Button("Open") {}.padding(8).keyFocusRing(true).padding(8))
		#expect(plain != nil && ring != nil && plain != ring)
	}

	private func pixels(of view: some View) -> Data? {
		ImageRenderer(content: view).nsImage?.tiffRepresentation
	}
}

/// A menu with a row of buttons and a session card, and a submenu with the same. The card of the submenu has no
/// header, like the card of a flyout.
@MainActor
private struct HighlightsFixture {
	let highlights = MenuHighlights()
	let menu = NSMenu()
	let submenu = NSMenu()
	/// The row of the menu that opens the submenu.
	let parent = NSMenuItem(title: "More", action: nil, keyEquivalent: "")
	let rootButtons = ButtonsFixture()
	let subButtons = ButtonsFixture()
	let sessions: SessionCardFixture
	let rootCard: SessionCardItems
	let subCard: SessionCardItems

	/// Both cards show the same two sessions.
	init() throws {
		sessions = try SessionCardFixture(states: [.yourTurn, .working], cwds: ["/tmp/one", "/tmp/one"])
		rootCard = SessionCardItems(store: sessions.store, setup: sessions.setup, clock: MenuClock(), open: { _ in })
		subCard = SessionCardItems(store: sessions.store, setup: sessions.setup, clock: MenuClock(), open: { _ in }, hasHeader: false)
		rootCard.add(to: menu)
		menu.addItem(rootButtons.item)
		parent.submenu = submenu
		menu.addItem(parent)
		subCard.add(to: submenu)
		submenu.addItem(subButtons.item)
		highlights.add(rootCard, of: menu)
		highlights.add(subCard, of: submenu)
		highlights.buttons = [rootButtons.buttons, subButtons.buttons]
	}

	/// The first session row of each card. The card of the menu has its header above it.
	var rootRow: NSMenuItem { rootCard.items[1] }
	var subRow: NSMenuItem { subCard.items[0] }
}

@MainActor @Suite struct MenuHighlightsTests {
	@Test func theHighlightOfTheMenuKeepsTheKeysOfARowInTheSubmenu() throws {
		let fixture = try HighlightsFixture()
		fixture.highlights.highlight(fixture.subButtons.item, in: fixture.submenu, byKey: true)
		#expect(fixture.subButtons.buttons.takesKeys)
		#expect(fixture.subButtons.focus.buttonID == "b")
		// The menu highlights the row that opens the submenu.
		fixture.highlights.highlight(fixture.parent, in: fixture.menu, byKey: false)
		#expect(fixture.subButtons.buttons.takesKeys)
		#expect(fixture.subButtons.focus.buttonID == "b")
		#expect(!fixture.rootButtons.buttons.takesKeys)
		fixture.highlights.highlight(fixture.rootButtons.item, in: fixture.menu, byKey: true)
		#expect(fixture.rootButtons.buttons.takesKeys)
		#expect(fixture.subButtons.buttons.takesKeys)
		// An item of the menu is no item of the submenu.
		fixture.highlights.highlight(fixture.rootButtons.item, in: fixture.submenu, byKey: true)
		#expect(!fixture.subButtons.buttons.takesKeys)
		#expect(fixture.rootButtons.buttons.takesKeys)
	}

	@Test func eachCardGetsOnlyTheHighlightOfItsMenu() throws {
		let fixture = try HighlightsFixture()
		fixture.highlights.highlight(fixture.subRow, in: fixture.submenu, byKey: true)
		#expect(fixture.subCard.model.highlightedSlot == 0)
		#expect(!fixture.rootCard.model.hasHighlight)
		fixture.highlights.highlight(fixture.parent, in: fixture.menu, byKey: false)
		#expect(fixture.subCard.model.highlightedSlot == 0)
		#expect(fixture.rootCard.model.hasHighlight)
		#expect(fixture.rootCard.model.highlightedSlot == nil)
		fixture.highlights.highlight(fixture.rootRow, in: fixture.menu, byKey: true)
		#expect(fixture.rootCard.model.highlightedSlot == 1)
		#expect(fixture.subCard.model.highlightedSlot == 0)
	}

	@Test func aMenuThatClosesLosesOnlyItsOwnHighlight() throws {
		let fixture = try HighlightsFixture()
		fixture.highlights.highlight(fixture.rootRow, in: fixture.menu, byKey: true)
		fixture.highlights.highlight(fixture.subRow, in: fixture.submenu, byKey: true)
		fixture.highlights.reset(fixture.submenu)
		#expect(fixture.subCard.model.highlightedSlot == nil)
		#expect(!fixture.subCard.model.hasHighlight)
		#expect(fixture.rootCard.model.highlightedSlot == 1)

		fixture.highlights.highlight(fixture.rootButtons.item, in: fixture.menu, byKey: true)
		fixture.highlights.highlight(fixture.subButtons.item, in: fixture.submenu, byKey: true)
		fixture.highlights.reset(fixture.submenu)
		#expect(!fixture.subButtons.buttons.takesKeys)
		#expect(fixture.subButtons.focus.buttonID == nil)
		#expect(fixture.rootButtons.buttons.takesKeys)
		#expect(fixture.rootButtons.focus.buttonID == "b")

		fixture.highlights.highlight(fixture.subButtons.item, in: fixture.submenu, byKey: true)
		fixture.highlights.reset(fixture.menu)
		#expect(!fixture.rootButtons.buttons.takesKeys)
		#expect(fixture.subButtons.buttons.takesKeys)
	}

	@Test func theClosedMenuHasNoHighlight() throws {
		let fixture = try HighlightsFixture()
		fixture.highlights.highlight(fixture.rootRow, in: fixture.menu, byKey: true)
		fixture.highlights.highlight(fixture.subButtons.item, in: fixture.submenu, byKey: true)
		fixture.highlights.resetAll()
		#expect(fixture.rootCard.model.highlightedSlot == nil)
		#expect(!fixture.subCard.model.hasHighlight)
		#expect(!fixture.subButtons.buttons.takesKeys)
		#expect(fixture.subButtons.focus.buttonID == nil)
	}

	@Test func aRowWithoutAMenuIsForgotten() throws {
		let fixture = try HighlightsFixture()
		fixture.highlights.prune()
		#expect(fixture.highlights.buttons.count == 2)
		fixture.submenu.removeItem(fixture.subButtons.item)
		fixture.highlights.prune()
		#expect(fixture.highlights.buttons.count == 1)
		#expect(fixture.highlights.buttons.first === fixture.rootButtons.buttons)
	}
}
