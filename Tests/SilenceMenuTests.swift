import AppKit
import SwiftUI
import Testing
@testable import ClaudeCodeNotifier

/// What the silence choices of the tests silence.
@MainActor
private final class SilenceLog {
	var silenced: [String] = []
	var unsilenced: [String] = []

	/// The target of the row `id`.
	func target(_ id: String, end: Date? = nil) -> SilenceTarget {
		SilenceTarget(kind: .slack, end: end, silence: { _ in self.silenced.append(id) }, unsilence: { self.unsilenced.append(id) })
	}
}

extension SilenceMenu {
	/// The menu opens the choices of ``row``, like for the → key in an open menu.
	func openChoices() {
		if let choices = row?.submenu { menuWillOpen(choices) }
	}
}

/// A card with a flyout and the silence choices of its rows, like a short card of the menu.
@MainActor
private struct CardFixture {
	let card = FlyoutCard(title: "Slack") { Text("Rows") }
	let silenceMenu = SilenceMenu()
	let log = SilenceLog()

	init(hasMore: Bool = true) {
		card.show(hasMore: hasMore)
	}

	/// What the bell of the row `id` of the card does.
	func toggle(_ id: String, end: Date? = nil) {
		silenceMenu.toggle(on: card.item, rowID: id, target: log.target(id, end: end)) { [card] in card.replaceFlyout(with: $0) }
	}

	/// The silence choices that the item of the card has as its submenu now.
	func choices() throws -> NSMenu {
		let submenu = try #require(card.item.submenu)
		#expect(submenu !== card.flyout)
		#expect(submenu.delegate === silenceMenu)
		return submenu
	}
}

@MainActor @Suite struct SilenceMenuTests {
	@Test func theChoicesOfARowTakeThePlaceOfTheFlyout() throws {
		let fixture = CardFixture()
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		fixture.toggle("a")
		let choices = try fixture.choices()
		#expect(choices.items.first?.title == "Silence This Conversation")
		#expect(fixture.card.item.isEnabled)
		#expect(fixture.silenceMenu.row === fixture.card.item)
		#expect(fixture.silenceMenu.rowID == "a")
		fixture.silenceMenu.choose(try #require(choices.items.first { $0.title == "For 15 Minutes" }))
		#expect(fixture.log.silenced == ["a"])
		// The second press on the same bell gives the card its flyout back.
		fixture.silenceMenu.openChoices()
		fixture.toggle("a")
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		#expect(fixture.silenceMenu.row == nil)
		#expect(fixture.silenceMenu.rowID == nil)
	}

	@Test func anotherRowOfTheSameItemTakesTheChoicesOver() throws {
		let fixture = CardFixture()
		fixture.toggle("a")
		let first = try fixture.choices()
		fixture.toggle("b", end: Date().addingTimeInterval(600))
		let second = try fixture.choices()
		#expect(second !== first)
		#expect(fixture.silenceMenu.rowID == "b")
		// The choices of a silent row can end its silence.
		fixture.silenceMenu.choose(try #require(second.items.first { $0.title == "End Silence" }))
		#expect(fixture.log.unsilenced == ["b"])
		#expect(fixture.log.silenced == [])
		fixture.silenceMenu.openChoices()
		fixture.toggle("b")
		#expect(fixture.card.item.submenu === fixture.card.flyout)
	}

	@Test func anotherRowOfTheSameItemGetsTheChoicesWithNoOtherSubmenuBetween() throws {
		let silenceMenu = SilenceMenu()
		let log = SilenceLog()
		let item = NSMenuItem()
		// What the item gets as its submenu, in order. `nil` is the submenu that it has without the choices.
		var attached: [NSMenu?] = []
		let attach: @MainActor (NSMenu?) -> Void = {
			attached.append($0)
			item.submenu = $0
		}
		silenceMenu.toggle(on: item, rowID: "a", target: log.target("a"), attach: attach)
		silenceMenu.openChoices()
		// The open menu shows the other submenu of its item at once. So the item never gets it between the choices.
		silenceMenu.toggle(on: item, rowID: "b", target: log.target("b"), attach: attach)
		#expect(attached.count == 2)
		let old = try #require(attached[0])
		let new = try #require(attached[1])
		#expect(new !== old)
		#expect(item.submenu === new)
		#expect(silenceMenu.rowID == "b")
		// The old choices tell a moment later that they are closed. The new ones stay.
		silenceMenu.menuDidClose(old)
		silenceMenu.removeUnopened(old)
		#expect(item.submenu === new)
		// The second press on the same bell gives the item its own submenu back.
		silenceMenu.openChoices()
		silenceMenu.toggle(on: item, rowID: "b", target: log.target("b"), attach: attach)
		#expect(attached.count == 3)
		#expect(attached[2] == nil)
		#expect(silenceMenu.row == nil)
		// Another item takes the choices away from this one first.
		silenceMenu.toggle(on: item, rowID: "a", target: log.target("a"), attach: attach)
		let other = NSMenuItem()
		silenceMenu.toggle(on: other, target: log.target("other"))
		#expect(attached.count == 5)
		#expect(attached[3] != nil)
		#expect(attached[4] == nil)
		#expect(other.submenu != nil)
		#expect(silenceMenu.row === other)
	}

	@Test func onlyOneRowOfTheMenuHasTheChoices() throws {
		let fixture = CardFixture()
		let row = NSMenuItem()
		fixture.silenceMenu.add(SilenceMenu.Rows(items: { [row] }, target: { _ in fixture.log.target("row") }))
		fixture.toggle("a")
		// A row with its own item takes the choices away from the card.
		fixture.silenceMenu.toggle(on: row)
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		#expect(row.submenu != nil)
		#expect(fixture.silenceMenu.row === row)
		#expect(fixture.silenceMenu.rowID == nil)
		// And the card takes them away from the row.
		fixture.toggle("a")
		#expect(row.submenu == nil)
		_ = try fixture.choices()
		// An item that is no row only takes them away.
		fixture.silenceMenu.toggle(on: NSMenuItem())
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		fixture.toggle("a")
		fixture.silenceMenu.close()
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		#expect(fixture.silenceMenu.row == nil)
	}

	@Test func aCardWithoutMoreRowsIsEnabledOnlyWhileItHasTheChoices() throws {
		let fixture = CardFixture(hasMore: false)
		#expect(fixture.card.item.submenu == nil)
		#expect(!fixture.card.item.isEnabled)
		fixture.toggle("a")
		_ = try fixture.choices()
		// Only an enabled item opens its submenu.
		#expect(fixture.card.item.isEnabled)
		fixture.silenceMenu.remove()
		#expect(fixture.card.item.submenu == nil)
		#expect(!fixture.card.item.isEnabled)
	}

	@Test func theCardKeepsTheChoicesWhileItsFlyoutCloses() throws {
		let fixture = CardFixture()
		fixture.card.opened()
		fixture.toggle("a")
		let choices = try fixture.choices()
		// The menu tells a moment later that the flyout is closed, and the rows of the card change.
		fixture.card.closed()
		fixture.card.show(hasMore: false)
		#expect(fixture.card.item.submenu === choices)
		#expect(fixture.card.item.isEnabled)
		#expect(!fixture.card.isOpen)
		// The card decides by its own rule which submenu it gets back.
		fixture.silenceMenu.remove()
		#expect(fixture.card.item.submenu == nil)
		fixture.card.show(hasMore: true)
		#expect(fixture.card.item.submenu === fixture.card.flyout)
	}

	@Test func choicesThatCloseGiveTheCardItsFlyoutBackAMomentLater() async throws {
		let fixture = CardFixture()
		fixture.toggle("a")
		let old = try fixture.choices()
		fixture.toggle("b")
		let choices = try fixture.choices()
		// Choices that are not in their place now change nothing when they close.
		fixture.silenceMenu.menuDidClose(old)
		fixture.silenceMenu.menuDidClose(fixture.card.flyout)
		fixture.silenceMenu.menuDidClose(choices)
		// The menu still shows the submenu while it tells that it closes.
		#expect(fixture.card.item.submenu === choices)
		for _ in 0..<100 where fixture.card.item.submenu === choices { try await Task.sleep(nanoseconds: 10_000_000) }
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		#expect(fixture.silenceMenu.row == nil)
	}

	@Test func choicesThatTheMenuOpensAtOnceStay() throws {
		let fixture = CardFixture()
		// The menu opens the choices at once when they take the place of an open flyout.
		fixture.silenceMenu.toggle(on: fixture.card.item, rowID: "a", target: fixture.log.target("a")) { [fixture] menu in
			fixture.card.replaceFlyout(with: menu)
			if let menu { fixture.silenceMenu.menuWillOpen(menu) }
		}
		let choices = try fixture.choices()
		fixture.silenceMenu.removeUnopened(choices)
		#expect(fixture.card.item.submenu === choices)
		#expect(fixture.silenceMenu.rowID == "a")
		// So the second press on the bell closes them.
		fixture.toggle("a")
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		#expect(fixture.silenceMenu.row == nil)
	}

	@Test func aRowWithItsOwnItemLosesItsSubmenuWithTheChoices() throws {
		let silenceMenu = SilenceMenu()
		let log = SilenceLog()
		let row = NSMenuItem()
		// Without a way to attach them, the choices are the only submenu of the item.
		silenceMenu.toggle(on: row, target: log.target("row"))
		#expect(row.submenu?.items.first?.title == "Silence This Conversation")
		#expect(silenceMenu.row === row)
		silenceMenu.openChoices()
		silenceMenu.toggle(on: row, target: log.target("row"))
		#expect(row.submenu == nil)
	}

	@Test func choicesThatTheMenuDoesNotOpenGiveTheCardItsFlyoutBack() throws {
		let fixture = CardFixture()
		fixture.toggle("a")
		let old = try fixture.choices()
		fixture.toggle("b")
		let choices = try fixture.choices()
		// Choices that are not in their place now change nothing.
		fixture.silenceMenu.removeUnopened(old)
		fixture.silenceMenu.removeUnopened(fixture.card.flyout)
		#expect(fixture.card.item.submenu === choices)
		// The → key opens nothing while the menu highlights another item. So no hover opens the choices later.
		fixture.silenceMenu.removeUnopened(choices)
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		#expect(fixture.silenceMenu.row == nil)
		#expect(fixture.silenceMenu.rowID == nil)
	}

	@Test func aCardWithoutMoreRowsLosesChoicesThatTheMenuDoesNotOpen() throws {
		let fixture = CardFixture(hasMore: false)
		fixture.toggle("a")
		fixture.silenceMenu.removeUnopened(try fixture.choices())
		#expect(fixture.card.item.submenu == nil)
		#expect(!fixture.card.item.isEnabled)
	}

	@Test func openChoicesStayAfterTheTimeToOpenThem() throws {
		let fixture = CardFixture()
		fixture.toggle("a")
		let choices = try fixture.choices()
		// The flyout is not the choices.
		fixture.silenceMenu.menuWillOpen(fixture.card.flyout)
		fixture.silenceMenu.removeUnopened(choices)
		#expect(fixture.silenceMenu.row == nil)
		fixture.toggle("a")
		let open = try fixture.choices()
		fixture.silenceMenu.menuWillOpen(open)
		fixture.silenceMenu.removeUnopened(open)
		#expect(fixture.card.item.submenu === open)
		#expect(fixture.silenceMenu.rowID == "a")
	}

	@Test func aPressOnARowWithChoicesThatDidNotOpenOpensThemAgain() throws {
		let fixture = CardFixture()
		fixture.toggle("a")
		let first = try fixture.choices()
		// The menu did not open the first choices, so the second press does not only take them away.
		fixture.toggle("a")
		let second = try fixture.choices()
		#expect(second !== first)
		#expect(fixture.silenceMenu.rowID == "a")
		// The time of the first choices is over. It does not take the second ones away.
		fixture.silenceMenu.removeUnopened(first)
		#expect(fixture.card.item.submenu === second)
		// The press on open choices closes them.
		fixture.silenceMenu.menuWillOpen(second)
		fixture.toggle("a")
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		#expect(fixture.silenceMenu.row == nil)
	}
}

/// All views of the kind `View` below `view`.
@MainActor
private func descendants<View: NSView>(of view: NSView, as kind: View.Type = View.self) -> [View] {
	view.subviews.flatMap { ($0 as? View).map { [$0] } ?? descendants(of: $0) }
}

/// Puts `content` into a window that is not on the screen, so that it builds its views.
@MainActor
private func host<Content: View>(_ content: Content) -> NSWindow {
	let view = NSHostingView(rootView: content)
	let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [], backing: .buffered, defer: false)
	window.isReleasedWhenClosed = false
	window.contentView = view
	view.layoutSubtreeIfNeeded()
	return window
}

/// The mouse in a window that is not on the screen. A window on the screen gives a press first to the gestures around
/// the view below the pointer, e.g. to the tap of a SwiftUI row, and then to the view. A window that is not on the
/// screen gives its views no mouse event. So the mouse gives each event to the gesture state of the window itself, with
/// private methods of AppKit, and then to the view. Without these methods, only the view gets the events.
@MainActor
private final class WindowMouse {
	private typealias Route = @convention(c) (AnyObject, Selector, NSEvent, Bool) -> Bool
	private typealias HasActive = @convention(c) (AnyObject, Selector) -> Bool
	private static let state = NSSelectorFromString("gestureEnvironment")
	private static let route = NSSelectorFromString("sendEventToGestureRecognizers:requireAcceptsFirstMouse:")
	private static let hasActive = NSSelectorFromString("hasActiveGestureRecognizers")
	/// The view that the window hit with the last press. The gesture state reads it.
	private static let lastHit = "_lastLeftHit"

	private let window: NSWindow
	/// The view that has the press, and the place of the press. The view also gets the release.
	private var pressed: (view: NSView, point: NSPoint)?

	init(_ window: NSWindow) {
		self.window = window
	}

	/// The gesture state of the window, or `nil` without the private methods.
	private var gestures: NSObject? {
		guard window.responds(to: Self.state), class_getInstanceVariable(NSWindow.self, Self.lastHit) != nil,
			let gestures = window.perform(Self.state)?.takeUnretainedValue() as? NSObject, gestures.responds(to: Self.route),
			gestures.responds(to: Self.hasActive) else { return nil }
		return gestures
	}

	/// Whether the gestures get the events. The window has its gesture state after the first press.
	var reachesGestures: Bool { gestures != nil }

	/// Whether a gesture has the press now, or `nil` without the gesture state of the window.
	var hasGesture: Bool? {
		gestures.map { unsafeBitCast($0.method(for: Self.hasActive), to: HasActive.self)($0, Self.hasActive) }
	}

	func event(_ type: NSEvent.EventType, at point: NSPoint, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
		try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
			windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
	}

	private func route(_ event: NSEvent) {
		guard let gestures else { return }
		_ = unsafeBitCast(gestures.method(for: Self.route), to: Route.self)(gestures, Self.route, event, false)
	}

	/// The view at `point`, in the coordinates of the window.
	func hit(at point: NSPoint) -> NSView? {
		guard let content = window.contentView else { return nil }
		return content.hitTest(content.superview?.convert(point, from: nil) ?? point)
	}

	/// Presses the left mouse button at `point`, in the coordinates of the window.
	func press(at point: NSPoint, flags: NSEvent.ModifierFlags = []) throws {
		let event = try event(.leftMouseDown, at: point, flags: flags)
		let view = try #require(hit(at: point))
		// The window makes its gesture state for its first mouse event.
		if window.responds(to: Self.state), window.perform(Self.state) == nil { window.sendEvent(event) }
		if gestures != nil { window.setValue(view, forKey: Self.lastHit) }
		route(event)
		view.mouseDown(with: event)
		pressed = (view, point)
	}

	/// Releases the left mouse button at the place of the press.
	func release() throws {
		let pressed = try #require(pressed)
		self.pressed = nil
		let event = try event(.leftMouseUp, at: pressed.point)
		route(event)
		pressed.view.mouseUp(with: event)
	}

	func click(at point: NSPoint) throws {
		try press(at: point)
		try release()
	}
}

/// What the clicks on a ``BellRow`` do.
@MainActor
private final class ClickLog {
	var toggles = 0
	var opens = 0
}

/// A row with the bell that opens for a click, like the rows of the cards. It is the content of the view of a menu
/// item, in a window that is not on the screen.
@MainActor
private struct BellRow {
	/// The space around the bell.
	static let padding: CGFloat = 30

	let log: ClickLog
	let view: MenuItemKeyView
	let window: NSWindow
	let mouse: WindowMouse

	/// The row as the content of `view`, which gets its place in the window. The clicks go to `log`.
	static func content(log: ClickLog) -> some View {
		SilenceBell(kind: .session, end: .distantFuture, now: Date(timeIntervalSince1970: 1_000_000), isButton: true) { log.toggles += 1 }
			.padding(padding)
			.contentShape(Rectangle())
			.onTapGesture { log.opens += 1 }
	}

	/// - Parameter view: The view of the item with ``content(log:)``. Without it, the row is a row of a stack.
	init(log: ClickLog? = nil, view: MenuItemKeyView? = nil) {
		let log = log ?? ClickLog()
		self.log = log
		if let view {
			self.view = view
		} else {
			let content = NSHostingView(rootView: Self.content(log: log))
			content.frame.size = content.fittingSize
			content.sizingOptions = []
			self.view = MenuItemKeyView(content: content)
		}
		window = NSWindow(contentRect: self.view.frame, styleMask: [], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = self.view
		self.view.layoutSubtreeIfNeeded()
		mouse = WindowMouse(window)
	}

	/// The middle of the bell, in the coordinates of the window.
	var bell: NSPoint {
		get throws {
			let presses: [MenuPressView] = descendants(of: view)
			let press = try #require(presses.first)
			#expect(presses.count == 1)
			return press.convert(NSPoint(x: press.bounds.midX, y: press.bounds.midY), to: nil)
		}
	}

	/// A place in the row next to the bell.
	var besideBell: NSPoint { NSPoint(x: 8, y: 8) }
}

@MainActor @Suite struct SilenceBellTests {
	private static let now = Date(timeIntervalSince1970: 1_000_000)

	private func size(end: Date?, isButton: Bool) -> NSSize {
		NSHostingView(rootView: SilenceBell(kind: .session, end: end, now: Self.now, isButton: isButton) {}).fittingSize
	}

	@Test func theBellKeepsItsPlaceWhenItShows() {
		let hidden = size(end: nil, isButton: false)
		#expect(hidden.width > 0 && hidden.height > 0)
		#expect(size(end: nil, isButton: true) == hidden)
		// A silence without an end shows only the bell.
		#expect(size(end: .distantFuture, isButton: false) == hidden)
		// The time of a silence is right of the bell, with and without the pointer.
		let timed = size(end: Self.now.addingTimeInterval(600), isButton: false)
		#expect(timed.width > hidden.width)
		#expect(size(end: Self.now.addingTimeInterval(600), isButton: true) == timed)
	}

	@Test func aPressOnTheBellTogglesTheChoices() throws {
		let row = BellRow()
		try row.mouse.press(at: try row.bell)
		#expect(row.log.toggles == 1)
		// The release does nothing.
		try row.mouse.release()
		#expect(row.log.toggles == 1)
		#expect(row.log.opens == 0)
	}

	@Test func theViewOfTheItemTakesThePressOnTheBell() throws {
		let row = BellRow()
		let size = row.view.frame.size
		// The content gets no press on the bell, see ``MenuItemKeyView/hitTest(_:)``.
		#expect(row.mouse.hit(at: try row.bell) === row.view)
		// The button reaches a little beyond the bell.
		#expect(row.mouse.hit(at: NSPoint(x: BellRow.padding - 2, y: size.height / 2)) === row.view)
		// A click next to the bell goes to the content.
		let other = try #require(row.mouse.hit(at: row.besideBell))
		#expect(other !== row.view)
		#expect(other.isDescendant(of: row.view))
		#expect(!(other is MenuPressView))
	}

	/// A gesture of the row that has the press waits for the release. The bell acts at the press and can close the
	/// menu. Then the release never comes, and the app aborts a moment later: the gesture reads the gesture state of
	/// the window of the menu, which is gone.
	@Test func aPressOnTheBellReachesNoGestureOfTheRow() throws {
		let row = BellRow()
		try row.mouse.press(at: try row.bell)
		#expect(row.log.toggles == 1)
		#expect(row.mouse.hasGesture != true)
		// The release does not open the row.
		try row.mouse.release()
		#expect(row.log.opens == 0)
		// The mouse of the test reaches the gestures: a press next to the bell is a press on the row.
		try row.mouse.press(at: row.besideBell)
		if let hasGesture = row.mouse.hasGesture { #expect(hasGesture) }
		try row.mouse.release()
		if row.mouse.reachesGestures { #expect(row.log.opens == 1) }
		#expect(row.log.toggles == 1)
	}

	/// A press on the row reaches its tap, which waits for the release. A menu that closes before the release gives the
	/// row none, and the window of the menu goes away. The tap gives up a moment later and reads the gesture state of
	/// its window, and the app aborts without it. So the view of the item keeps the window of the press for that time.
	@Test func theWindowOfAPressOnARowLivesUntilItsTapGivesUp() async throws {
		// Without a press, a window goes away with its owner.
		weak var plain: NSWindow?
		autoreleasepool {
			let row = BellRow()
			plain = row.window
			#expect(row.mouse.hit(at: row.besideBell) != nil)
		}
		#expect(plain == nil)
		weak var window: NSWindow?
		var view: MenuItemKeyView?
		let log = ClickLog()
		try autoreleasepool {
			let row = BellRow(log: log)
			window = row.window
			view = row.view
			let press = try row.mouse.event(.leftMouseDown, at: row.besideBell)
			row.view.currentEvent = { press }
			try row.mouse.press(at: row.besideBell)
			if let hasGesture = row.mouse.hasGesture { #expect(hasGesture) }
		}
		// The menu closes with no release: only its item keeps the view.
		#expect(window != nil)
		// The window goes away after the tap gave up.
		let start = Date()
		for _ in 0..<1000 where window != nil { try await Task.sleep(nanoseconds: 10_000_000) }
		#expect(window == nil)
		#expect(Date().timeIntervalSince(start) > 0.75)
		#expect(view?.window == nil)
		// The tap failed, so the press opened no row.
		#expect(log.opens == 0)
	}

	@Test func aCardWithMoreThanOneRowTakesThePressOnTheBell() throws {
		let log = ClickLog()
		let card = FlyoutCard(title: "Sessions") { BellRow.content(log: log) }
		card.show(hasMore: true)
		let row = BellRow(log: log, view: try #require(card.item.view as? MenuItemKeyView))
		try row.mouse.click(at: try row.bell)
		#expect(log.toggles == 1)
		#expect(log.opens == 0)
		// A ⌃-click on the card does nothing, also on the bell.
		try row.mouse.press(at: try row.bell, flags: .control)
		try row.mouse.release()
		#expect(log.toggles == 1)
		#expect(log.opens == 0)
		// A click next to the bell opens the row of the card.
		try row.mouse.click(at: row.besideBell)
		if row.mouse.reachesGestures { #expect(log.opens == 1) }
	}

	@Test func theControlClickOnARowComesBeforeItsBell() throws {
		let row = BellRow()
		var rightClicks = 0
		row.view.rightClick = { _ in rightClicks += 1 }
		try row.mouse.press(at: try row.bell, flags: .control)
		try row.mouse.release()
		#expect(rightClicks == 1)
		#expect(row.log.toggles == 0)
		// The plain press is still the press on the bell.
		try row.mouse.click(at: try row.bell)
		#expect(rightClicks == 1)
		#expect(row.log.toggles == 1)
		#expect(row.log.opens == 0)
	}

	@Test func theBellTakesThePressAlsoWithoutThePointer() throws {
		// A row loses the pointer when its choices open. A press then must not reach the row.
		let window = host(SilenceBell(kind: .session, end: Self.now.addingTimeInterval(600), now: Self.now, isButton: false) {})
		let presses: [MenuPressView] = descendants(of: try #require(window.contentView))
		#expect(presses.count == 1)
	}

	@Test func theTooltipNamesTheChoicesAndTheEnd() {
		#expect(SilenceKind.session.bellTooltip(end: nil, isButton: false) == "")
		#expect(SilenceKind.session.bellTooltip(end: nil, isButton: true) == "Silence This Session …")
		#expect(SilenceKind.slack.bellTooltip(end: nil, isButton: true) == "Silence This Conversation …")
		let end = Self.now.addingTimeInterval(600)
		let text = SilenceKind.slack.text(end: end, calendar: utcCalendar)
		#expect(SilenceKind.slack.bellTooltip(end: end, isButton: false, calendar: utcCalendar) == text)
		#expect(SilenceKind.slack.bellTooltip(end: end, isButton: true, calendar: utcCalendar) == "\(text). Click to change or to end the silence.")
		#expect(SilenceKind.session.bellTooltip(end: .distantFuture, isButton: false) == "Silent until its state changes")
	}
}

@MainActor @Suite struct RowBellTests {
	private func waiting(isMerge: Bool = false, reaction: String? = nil) -> SlackWaiting {
		SlackWaiting(conversation: "a", user: "Mui", channel: "DM", texts: [String(repeating: "Can you look at the PR? ", count: 8)],
			time: Date(timeIntervalSince1970: 1_000_000), ts: "1.0", channelID: "C1", threadTS: nil, permalink: "p", isMerge: isMerge,
			reaction: reaction)
	}

	/// Slack without a token. The tests ask it for no messages.
	private func replies() -> SlackReplies {
		SlackReplies(client: { throw CancellationError() }, defaults: MemoryDefaults(), openURL: { _ in }, hasApp: { false })
	}

	/// The width of the row of `waiting` in the Slack card.
	private func width(of waiting: SlackWaiting, in replies: SlackReplies) -> CGFloat {
		NSHostingView(rootView: SlackCardPart(part: .init(content: .row(waiting)), isFirst: false, replies: replies, clock: MenuClock(),
			focus: MenuButtonFocus(), fold: FoldState())).fittingSize.width
	}

	@Test func eachSlackRowHasThePlaceOfTheBell() {
		let replies = replies()
		// The texts fill the row, so each row is as wide as the row of a conversation.
		let plain = width(of: waiting(), in: replies)
		#expect(abs(width(of: waiting(isMerge: true), in: replies) - plain) < 0.5)
		#expect(abs(width(of: waiting(reaction: "👍"), in: replies) - plain) < 0.5)
	}

	@Test func aSilentMergeAndASilentReactionShowTheTimeAtTheBell() {
		for item in [waiting(isMerge: true), waiting(reaction: "👍")] {
			let replies = replies()
			let plain = width(of: item, in: replies)
			replies.silence(item, for: 600)
			// The time until the end of the silence is next to the bell.
			#expect(width(of: item, in: replies) > plain + 10)
		}
	}

	@Test func aMergeAndAReactionHaveTheSilenceChoices() throws {
		for item in [waiting(isMerge: true), waiting(reaction: "👍")] {
			let replies = replies()
			let row = NSMenuItem()
			let silenceMenu = SilenceMenu()
			silenceMenu.add(SilenceMenu.Rows(items: { [row] }, target: { _ in replies.silenceTarget(for: item) }))
			silenceMenu.toggle(on: row)
			let choices = try #require(row.submenu)
			#expect(choices.items.map(\.title) == ["Silence This Conversation", "For 3 Minutes", "For 15 Minutes", "For 30 Minutes",
				"For 1 Hour", "Tomorrow at 09:00", "Next Monday at 09:00", "Until a New Message Comes"])
			silenceMenu.choose(try #require(choices.items.first { $0.title == "For 15 Minutes" }))
			#expect(replies.silenceEnd(of: item) != nil)
			silenceMenu.openChoices()
			silenceMenu.toggle(on: row)
			silenceMenu.toggle(on: row)
			silenceMenu.choose(try #require(row.submenu?.items.first { $0.title == "End Silence" }))
			#expect(replies.silenceEnd(of: item) == nil)
		}
	}

	@Test func aSessionRowKeepsItsSizeWithTheBell() throws {
		let fixture = try SessionCardFixture(states: [.yourTurn])
		let model = SessionCardModel()
		model.parts = fixture.parts
		let slot = try #require(model.parts.firstIndex { $0.session != nil })
		let size = { NSHostingView(rootView: SessionCard(model: model, slot: slot, setup: fixture.setup, clock: MenuClock())).fittingSize }
		let plain = size()
		// The bell of a silence without an end takes the place that each row keeps for it.
		model.silenceEnds = ["session-0": .distantFuture]
		#expect(size() == plain)
		// The time of a silence is as high as the row.
		model.silenceEnds = ["session-0": Date().addingTimeInterval(600)]
		#expect(size().height == plain.height)
		// Each row keeps the place of the check box. So the check box on hover moves no bell away from the pointer.
		model.silenceEnds = [:]
		var important = try #require(model.parts[slot].session)
		#expect(!important.isImportant)
		important.isImportant = true
		model.parts[slot].content = .session(important)
		#expect(size() == plain)
	}

	@Test func theBellOfAStackRowGivesItsItemTheChoices() throws {
		let fixture = try SessionCardFixture(states: [.yourTurn, .yourTurn], cwds: ["/tmp/one", "/tmp/one"])
		let card = SessionCardItems(store: fixture.store, setup: fixture.setup, clock: MenuClock(), open: { _ in })
		card.add(to: NSMenu())
		card.toggleSilence(slot: 2)
		#expect(card.items.map { $0.submenu != nil } == [false, false, true])
		#expect(card.items[2].submenu?.items.first?.title == "Silence This Session")
		#expect(card.silenceMenu.row === card.items[2])
		// The second press closes them, like a second ⌃-click.
		card.silenceMenu.openChoices()
		card.toggleSilence(slot: 2)
		#expect(card.items.allSatisfy { $0.submenu == nil })
		// The header has no bell, and no item is at a place after the last row.
		card.toggleSilence(slot: 0)
		card.toggleSilence(slot: 9)
		#expect(card.items.allSatisfy { $0.submenu == nil })
	}
}
