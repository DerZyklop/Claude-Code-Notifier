import AppKit
import SwiftUI

/// The silence of a session or of a Slack conversation: until `end`, or until its owner has another `mark`, e.g.
/// another state or a newer message.
struct Silence<Mark: Equatable>: Equatable {
	let end: Date
	let mark: Mark

	/// - Parameter duration: In seconds from `now`. An infinite time gives a silence that only another mark ends.
	init(mark: Mark, for duration: TimeInterval, from now: Date = Date()) {
		end = duration.isFinite ? now.addingTimeInterval(duration) : .distantFuture
		self.mark = mark
	}

	/// Whether the silence moves its owner out of the short card at `now`: it lasts ``MenuSplit/shortSilence`` or longer.
	func leavesShortCard(at now: Date) -> Bool {
		end.timeIntervalSince(now) >= MenuSplit.shortSilence
	}

	/// Calls `expire` at ``end``, also while a menu is open. A silence without an end never calls it.
	@MainActor func atEnd(from now: Date = Date(), _ expire: @escaping @MainActor @Sendable () -> Void) {
		guard end != .distantFuture else { return }
		let timer = Timer(timeInterval: end.timeIntervalSince(now), repeats: false) { _ in
			Task { @MainActor in expire() }
		}
		// The `common` modes include the one the run loop uses while a menu is open.
		RunLoop.main.add(timer, forMode: .common)
	}
}

extension Silence: Codable where Mark: Codable {}

/// The silences in the defaults, so that they stay after a restart of the app.
enum SilenceStorage {
	/// The stored silences that end after `now`.
	static func load<Mark: Codable>(_ key: String, from defaults: UserDefaults, at now: Date = Date()) -> [String: Silence<Mark>] {
		guard let data = defaults.data(forKey: key),
			let silences = try? PropertyListDecoder().decode([String: Silence<Mark>].self, from: data) else { return [:] }
		return silences.filter { $0.value.end > now }
	}

	/// Without a silence, the defaults have no value.
	static func store<Mark: Codable>(_ silences: [String: Silence<Mark>], as key: String, in defaults: UserDefaults) {
		if silences.isEmpty {
			defaults.removeObject(forKey: key)
		} else if let data = try? PropertyListEncoder().encode(silences) {
			defaults.set(data, forKey: key)
		}
	}
}

/// The texts of the silence of a session or of a Slack conversation.
struct SilenceKind: Equatable {
	/// The headline of the choices.
	let headline: String
	/// The choice without a time.
	let endlessChoice: String
	/// The text of a silence without a time.
	let endlessText: String

	static let session = SilenceKind(headline: "Silence This Session", endlessChoice: "Until Its State Changes",
		endlessText: "Silent until its state changes")
	static let slack = SilenceKind(headline: "Silence This Conversation", endlessChoice: "Until a New Message Comes",
		endlessText: "Silent until a new message comes")

	/// The silence choices with a time, in seconds from `now`, with their titles. The menu of silent mode has the same
	/// ones, see ``StatusMenu``.
	static func timedChoices(now: Date = Date(), calendar: Calendar = .current) -> [(title: String, seconds: TimeInterval)] {
		[("For 3 Minutes", SessionStore.silenceDuration), ("For 15 Minutes", 900), ("For 30 Minutes", 1800), ("For 1 Hour", 3600),
			("Tomorrow at 09:00", tomorrowMorning(after: now, calendar: calendar).timeIntervalSince(now))]
	}

	/// 09:00 on the day after `now`.
	static func tomorrowMorning(after now: Date, calendar: Calendar = .current) -> Date {
		let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
		return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow.addingTimeInterval(9 * 3600)
	}

	/// The silence choices, with their times in seconds from `now`. The last one has an infinite time.
	func choices(now: Date = Date(), calendar: Calendar = .current) -> [(title: String, seconds: TimeInterval)] {
		Self.timedChoices(now: now, calendar: calendar) + [(endlessChoice, .infinity)]
	}

	/// The time of `end`, e.g. »09:30«. An end on the next day has »tomorrow at« before its time.
	static func time(of end: Date, calendar: Calendar = .current) -> String {
		let time = end.formatted(date: .omitted, time: .shortened)
		return calendar.isDateInTomorrow(end) ? "tomorrow at \(time)" : time
	}

	/// The end of a silence.
	func text(end: Date, calendar: Calendar = .current) -> String {
		end == .distantFuture ? endlessText : "Silent until \(Self.time(of: end, calendar: calendar))"
	}

	/// The tooltip of the bell of a row, see ``SilenceBell``. The bell of a silent row names the end of the silence.
	/// The bell of a row that is not silent has a tooltip only while it is a button.
	/// - Parameter isButton: Whether a press on the bell opens the silence choices.
	func bellTooltip(end: Date?, isButton: Bool, calendar: Calendar = .current) -> String {
		guard let end else { return isButton ? "\(headline) …" : "" }
		let text = text(end: end, calendar: calendar)
		return isButton ? "\(text). Click to change or to end the silence." : text
	}
}

/// What the user silences on a row of the menu: a session or a Slack conversation.
struct SilenceTarget {
	let kind: SilenceKind
	/// The end of its silence now, or `nil` when it is not silent.
	let end: Date?
	/// Silences it for this many seconds. An infinite time lasts until its state changes or a new message comes.
	let silence: (TimeInterval) -> Void
	let unsilence: () -> Void
}

/// The bell of the row of a session or of a Slack conversation. It always has its place in the row, so the row does
/// not change when the bell shows. A silent row shows the bell and the time until its silence ends. A silence without
/// an end shows no time. While the pointer is on a row, its bell shows and is a button: a press opens the silence
/// choices of the row, and a second press closes them, see ``SilenceMenu``.
struct SilenceBell: View {
	let kind: SilenceKind
	/// The end of the silence of the row, or `nil` for a row that is not silent.
	let end: Date?
	let now: Date
	/// Whether the bell is a button now.
	let isButton: Bool
	/// Opens or closes the silence choices of the row.
	let toggle: () -> Void

	var body: some View {
		HStack(spacing: 2) {
			Image(systemName: "bell.slash")
				.opacity(end != nil || isButton ? 1 : 0)
			if let end, end != .distantFuture { Text(SessionCard.countdown(to: end, now: now)).monospacedDigit() }
		}
		.foregroundStyle(isButton ? .primary : .secondary)
		.fixedSize()
		.accessibilityLabel(kind.headline)
		.accessibilityHidden(end == nil && !isButton)
		.menuTooltip(kind.bellTooltip(end: end, isButton: isButton), alignment: .trailing)
		// The button covers the bell and its time, and it reaches a little beyond them. So the pointer hits it with ease.
		.overlay { if isButton { MenuPress(action: toggle).padding(-4) } }
	}
}

/// A control in the view of a menu item that acts at the press of the mouse, at the same time as a ⌃-click. It works
/// only in the content of a ``MenuItemKeyView``: that view takes the press at the place of the control and runs
/// `action`. So the press and the release reach no gesture of the row, and they do not open the row.
struct MenuPress: NSViewRepresentable {
	let action: () -> Void

	func makeNSView(context: Context) -> MenuPressView { MenuPressView() }

	func updateNSView(_ view: MenuPressView, context: Context) {
		view.action = action
	}
}

/// The place of a ``MenuPress`` and its action. The view takes no mouse event itself, see
/// ``MenuItemKeyView/hitTest(_:)``.
final class MenuPressView: NSView {
	var action: () -> Void = {}
}

/// The silence choices of a row in the open menu, as the submenu of the row. A right-click or a ⌃-click on the row of a
/// session or of a Slack conversation opens them, and a second one closes them. A press on the bell of the row does the
/// same, see ``SilenceBell``. Only one row has them at a time. Choices that the menu does not open go away after
/// ``openTimeout``.
/// A card that is one item has more than one row, see ``FlyoutCard``. There, only the bell opens the choices, and the
/// item of the card has them in place of its own submenu, see ``toggle(on:rowID:target:attach:)``.
@MainActor
final class SilenceMenu: NSObject, NSMenuDelegate {
	/// The rows of one group of the menu: its items now, and what an item silences now. An item without choices has no
	/// target.
	struct Rows {
		let items: () -> [NSMenuItem]
		let target: (NSMenuItem) -> SilenceTarget?
	}

	/// The open silence choices and their place.
	private struct Place {
		let item: NSMenuItem
		/// Names the row in an item with more than one row.
		let rowID: String?
		let menu: NSMenu
		/// Gives the item the choices as its submenu. `nil` gives it the submenu that it has without them.
		let attach: @MainActor (NSMenu?) -> Void
		/// Whether the menu opened the choices, see ``SilenceMenu/menuWillOpen(_:)``.
		var isOpen = false
	}

	/// How long the choices wait for the menu to open them, in seconds, see ``removeUnopened(_:)``.
	static let openTimeout: TimeInterval = 0.3

	private var groups: [Rows] = []
	/// The one place of the silence choices, see ``toggle(on:rowID:target:attach:)``.
	private var place: Place?
	/// Watches the right mouse button while the menu is open, see ``watchRightButton()``.
	private var rightButtonTimer: Timer?

	/// The item that has the silence choices as its submenu.
	var row: NSMenuItem? { place?.item }
	/// The row of ``row`` that has the choices, for an item with more than one row.
	var rowID: String? { place?.rowID }

	/// Adds a group of rows that open the silence choices.
	func add(_ rows: Rows) {
		groups.append(rows)
	}

	/// An open menu gives no right-click to the views of its items or to an event monitor. So a timer reads the right
	/// mouse button, and a press on a row opens or closes its silence choices.
	func watchRightButton() {
		rightButtonTimer?.invalidate()
		var wasPressed = NSEvent.pressedMouseButtons & 2 != 0
		let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
			let isPressed = NSEvent.pressedMouseButtons & 2 != 0
			defer { wasPressed = isPressed }
			guard isPressed, !wasPressed else { return }
			MainActor.assumeIsolated {
				guard let self, let item = self.item(at: NSEvent.mouseLocation) else { return }
				self.toggle(on: item)
			}
		}
		// The `common` modes include the one the run loop uses while a menu is open.
		RunLoop.main.add(timer, forMode: .common)
		rightButtonTimer = timer
	}

	/// Takes the choices away and stops the watch of the right mouse button, for a menu that closes.
	func close() {
		remove()
		rightButtonTimer?.invalidate()
		rightButtonTimer = nil
	}

	/// The row at `point`, in screen coordinates.
	private func item(at point: NSPoint) -> NSMenuItem? {
		groups.lazy.flatMap { $0.items() }.first { item in
			guard let view = item.view, let window = view.window, window.isVisible else { return false }
			let local = view.convert(window.convertPoint(fromScreen: point), from: nil)
			return view.bounds.contains(local)
		}
	}

	/// What the row `item` silences now.
	private func target(of item: NSMenuItem) -> SilenceTarget? {
		for rows in groups where rows.items().contains(where: { $0 === item }) { return rows.target(item) }
		return nil
	}

	/// Opens the silence choices of the row `item` as its submenu, or closes them. An item that is no row of a group
	/// only takes the choices away from their row.
	func toggle(on item: NSMenuItem) {
		guard let target = target(of: item) else { return remove() }
		toggle(on: item, target: target)
	}

	/// Opens the silence choices of `target` as the submenu of `item`, or closes them when this row of `item` has them
	/// open now. An open menu cannot open a second menu, but it opens the submenu of the highlighted item for the → key.
	/// So the item gets the submenu only for this time, and a → key opens it. The submenu goes away when it closes, so
	/// that a row opens no submenu on hover. It also goes away when the menu does not open it, see
	/// ``removeUnopened(_:)``. Then the next call for this row opens the choices again.
	/// - Parameters:
	///   - rowID: Names the row in an item with more than one row. Another row of the same item takes the choices over:
	///     the item gets the new choices in place of the old ones, with no other submenu between them.
	///   - attach: Gives the item the choices as its submenu. `nil` gives it the submenu that it has without them.
	///     Without `attach`, the item has no other submenu.
	func toggle(on item: NSMenuItem, rowID: String? = nil, target: SilenceTarget, attach: (@MainActor (NSMenu?) -> Void)? = nil) {
		let isOpen = place.map { $0.item === item && $0.rowID == rowID && $0.isOpen } == true
		// The item that has the choices keeps them until it gets the new ones. Else the menu opens its other submenu,
		// e.g. the flyout of a card, for a moment.
		if isOpen || place?.item !== item { remove() }
		guard !isOpen else { return }
		let submenu = menu(for: target)
		submenu.delegate = self
		let attach = attach ?? { item.submenu = $0 }
		// The menu opens the new submenu of an item at once while it shows another submenu of the item, e.g. the flyout
		// of a card. So the choices have their place before the item gets them, see ``menuWillOpen(_:)``.
		place = Place(item: item, rowID: rowID, menu: submenu, attach: attach)
		attach(submenu)
		// Only the app that runs has a menu open.
		guard NSApp?.isRunning == true else { return }
		let arrow = String(UnicodeScalar(NSRightArrowFunctionKey)!)
		if let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
			windowNumber: 0, context: nil, characters: arrow, charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: 124) {
			NSApp.postEvent(key, atStart: false)
		}
		let unopened = ObjectIdentifier(submenu)
		let timer = Timer(timeInterval: Self.openTimeout, repeats: false) { [weak self] _ in
			MainActor.assumeIsolated {
				guard let self, let menu = self.place?.menu, ObjectIdentifier(menu) == unopened else { return }
				self.removeUnopened(menu)
			}
		}
		// The `common` modes include the one the run loop uses while a menu is open.
		RunLoop.main.add(timer, forMode: .common)
	}

	/// Takes the choices `menu` away when the menu did not open them. The → key opens nothing while the menu highlights
	/// another item or no item. Choices that stay the submenu of their item open later on hover, and the item of a card
	/// then shows them in place of its flyout.
	func removeUnopened(_ menu: NSMenu) {
		guard let place, place.menu === menu, !place.isOpen else { return }
		remove()
	}

	/// The silence choices of `target`: no sound, and for a session also no red lights and no ring of the bubble. A
	/// silent target also gets the end of its silence and a choice that ends it.
	func menu(for target: SilenceTarget) -> NSMenu {
		let menu = NSMenu(title: "Silence")
		menu.autoenablesItems = false
		func add(_ title: String, tag: Int?) {
			let item = menu.addItem(withTitle: title, action: tag == nil ? nil : #selector(choose(_:)), keyEquivalent: "")
			item.target = self
			item.representedObject = target
			item.tag = tag ?? 0
			item.isEnabled = tag != nil
		}
		if let end = target.end {
			add(target.kind.text(end: end), tag: nil)
			add("End Silence", tag: -1)
			menu.addItem(.separator())
		}
		add(target.kind.headline, tag: nil)
		for (index, choice) in target.kind.choices().enumerated() { add(choice.title, tag: index) }
		return menu
	}

	/// The item has its ``SilenceTarget``. Its tag is the place of its choice in ``SilenceKind/choices(now:calendar:)``, or -1 for the
	/// end of the silence.
	@objc func choose(_ sender: NSMenuItem) {
		guard let target = sender.representedObject as? SilenceTarget else { return }
		let choices = target.kind.choices()
		if choices.indices.contains(sender.tag) {
			target.silence(choices[sender.tag].seconds)
		} else {
			target.unsilence()
		}
	}

	/// Takes the choices away from their item, which gets the submenu back that it has without them. The open menu
	/// closes the open submenu of the highlighted item itself when the item loses it, and it opens the submenu that the
	/// item has then. So open choices close, and the menu stays open. `cancelTracking()` on the choices closes the full
	/// menu, not only the choices.
	func remove() {
		guard let place else { return }
		self.place = nil
		place.attach(nil)
	}

	/// The menu opens the choices now.
	func menuWillOpen(_ menu: NSMenu) {
		if place?.menu === menu { place?.isOpen = true }
	}

	/// The menu still shows the submenu while it tells that it closes. So it goes away a moment later.
	func menuDidClose(_ menu: NSMenu) {
		guard place?.menu === menu else { return }
		let closed = ObjectIdentifier(menu)
		let timer = Timer(timeInterval: 0, repeats: false) { [weak self] _ in
			MainActor.assumeIsolated {
				guard let self, (self.place?.menu).map(ObjectIdentifier.init) == closed else { return }
				self.remove()
			}
		}
		RunLoop.main.add(timer, forMode: .common)
	}
}
