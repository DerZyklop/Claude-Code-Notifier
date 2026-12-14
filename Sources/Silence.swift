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

/// The texts of the silence of a session, of a Slack conversation or of a Sentry issue.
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
	static let sentry = SilenceKind(headline: "Silence This Issue", endlessChoice: "Until It Has New Events",
		endlessText: "Silent until it has new events")

	/// The silence choices with a time, in seconds from `now`, with their titles. The menu of silent mode has the same
	/// ones, see ``StatusMenu``.
	static func timedChoices(now: Date = Date(), calendar: Calendar = .current) -> [(title: String, seconds: TimeInterval)] {
		[("For 3 Minutes", SessionStore.silenceDuration), ("For 15 Minutes", 900), ("For 30 Minutes", 1800), ("For 1 Hour", 3600),
			("Tomorrow at 09:00", tomorrowMorning(after: now, calendar: calendar).timeIntervalSince(now)),
			("Next Monday at 09:00", nextMondayMorning(after: now, calendar: calendar).timeIntervalSince(now))]
	}

	/// 09:00 on the day after `now`.
	static func tomorrowMorning(after now: Date, calendar: Calendar = .current) -> Date {
		let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
		return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow.addingTimeInterval(9 * 3600)
	}

	/// 09:00 on the first Monday after the day of `now`. On a Monday, this is 7 days later.
	static func nextMondayMorning(after now: Date, calendar: Calendar = .current) -> Date {
		let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
		return calendar.nextDate(after: tomorrow, matching: DateComponents(hour: 9, minute: 0, second: 0, weekday: 2),
			matchingPolicy: .nextTime) ?? tomorrowMorning(after: now, calendar: calendar)
	}

	/// The silence choices, with their times in seconds from `now`. The last one has an infinite time.
	func choices(now: Date = Date(), calendar: Calendar = .current) -> [(title: String, seconds: TimeInterval)] {
		Self.timedChoices(now: now, calendar: calendar) + [(endlessChoice, .infinity)]
	}

	/// The time of `end`, e.g. »09:30«. An end on the next day has »tomorrow at« before its time. A later end has its
	/// weekday, e.g. »Monday at 09:00«.
	static func time(of end: Date, calendar: Calendar = .current) -> String {
		let time = end.formatted(date: .omitted, time: .shortened)
		if calendar.isDateInToday(end) { return time }
		if calendar.isDateInTomorrow(end) { return "tomorrow at \(time)" }
		var english = Calendar(identifier: .gregorian)
		english.locale = Locale(identifier: "en_US")
		return "\(english.weekdaySymbols[calendar.component(.weekday, from: end) - 1]) at \(time)"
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

/// What the user silences on a row of the menu: a session, a Slack conversation or a Sentry issue.
struct SilenceTarget {
	let kind: SilenceKind
	/// The end of its silence now, or `nil` when it is not silent.
	let end: Date?
	/// Silences it for this many seconds. An infinite time lasts until its state changes or a new message comes.
	let silence: (TimeInterval) -> Void
	let unsilence: () -> Void
}

/// The icon at the start of a row of a session, of a Slack conversation or of a Sentry issue. All rows give it the
/// same width, so that their titles line up. While the pointer is on the row, a bell takes the place of the icon, and
/// the row keeps its size. A press opens the silence choices of the row, and a second press closes them, see
/// ``SilenceMenu``.
struct SilenceIcon<Icon: View>: View {
	let kind: SilenceKind
	/// The end of the silence of the row, or `nil` for a row that is not silent.
	let end: Date?
	/// Whether the bell shows now.
	let isButton: Bool
	/// The size of the bell, like the size of the icon.
	var size: CGFloat = 17
	/// The tooltip of the icon while the bell does not show.
	var tooltip = ""
	/// Opens or closes the silence choices of the row.
	let toggle: () -> Void
	@ViewBuilder let icon: Icon

	var body: some View {
		icon
			.opacity(isButton ? 0 : 1)
			.accessibilityHidden(isButton)
			.frame(width: 22)
			.overlay {
				if isButton {
					Image(systemName: "bell.slash")
						.font(.system(size: size, weight: .semibold))
						.fixedSize()
						.accessibilityLabel(kind.headline)
				}
			}
			.menuTooltip(isButton ? kind.bellTooltip(end: end, isButton: true) : tooltip)
			// The button is always there: the row loses the pointer when its choices open, until the pointer moves again.
			// A press at that time must not reach the row, which opens for a click.
			.overlay { MenuPress(action: toggle) }
	}
}

/// The bell of a silent row, with the time until its silence ends. A silence without an end shows no time. It always
/// has its place in the row, so the row does not change when the bell shows. While the pointer is on the row, the
/// bell is a button like the icon of the row, see ``SilenceIcon``.
struct SilenceBell: View {
	let kind: SilenceKind
	/// The end of the silence of the row, or `nil` for a row that is not silent.
	let end: Date?
	let now: Date
	/// Whether the pointer is on the row.
	let isButton: Bool
	/// Opens or closes the silence choices of the row.
	let toggle: () -> Void

	var body: some View {
		let isButton = isButton && end != nil
		HStack(spacing: Space.xxs) {
			Image(systemName: "bell.slash")
				.opacity(end != nil ? 1 : 0)
			if let end, end != .distantFuture { Text(SessionCard.countdown(to: end, now: now)).monospacedDigit() }
		}
		.foregroundStyle(isButton ? .primary : .secondary)
		.fixedSize()
		.accessibilityLabel(kind.headline)
		.accessibilityHidden(end == nil)
		.menuTooltip(kind.bellTooltip(end: end, isButton: isButton), alignment: .trailing)
		// The button covers the bell and its time, and it reaches a little beyond them. So the pointer hits it with ease.
		// It is there for each silent row: the row loses the pointer when its choices open, until the pointer moves again.
		// A press at that time must not reach the row, which opens for a click.
		.overlay { if end != nil { MenuPress(action: toggle).padding(-Space.xs) } }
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

/// A temporary log for the press on a bell, in `/tmp/claude-code-pulse-bell.log`.
enum BellLog {
	static func write(_ text: String) {
		// A test has no app that runs.
		guard NSApp?.isRunning == true else { return }
		let line = String(format: "%.3f ", ProcessInfo.processInfo.systemUptime) + text + "\n"
		let url = URL(fileURLWithPath: "/tmp/claude-code-pulse-bell.log")
		if let handle = try? FileHandle(forWritingTo: url) {
			handle.seekToEndOfFile()
			handle.write(Data(line.utf8))
			try? handle.close()
		} else {
			try? Data(line.utf8).write(to: url)
		}
	}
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
	static let openTimeout: TimeInterval = 1
	/// The time between two → keys for choices that the menu did not open yet, in seconds.
	static let openRetry: TimeInterval = 0.1

	private var groups: [Rows] = []
	/// The one place of the silence choices, see ``toggle(on:rowID:target:attach:)``.
	private var place: Place?
	/// The row whose open choices the menu closed last, and when. The menu closes them itself at a press on their row,
	/// before the row gets the press, see ``closeTime``.
	private var closed: (item: NSMenuItem, rowID: String?, time: TimeInterval)?
	/// A press on a bell this many seconds or less after the menu closed the choices of its row only closes them.
	static let closeTime: TimeInterval = 0.3
	/// The time between two reads of the left mouse button, in seconds, see ``afterRelease(_:)``.
	static let releasePoll: TimeInterval = 0.02
	/// Waits for the release of the press on a bell, see ``afterRelease(_:)``.
	private var pendingOpen: Timer?
	/// Waits for the release of the press that closed the choices, see ``menuDidClose(_:)``.
	private var pendingRemove: Timer?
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
		// The menu closed the open choices of this row for this press. So the press opens no new ones.
		let now = ProcessInfo.processInfo.systemUptime
		if let closed, closed.item === item, closed.rowID == rowID, now - closed.time <= Self.closeTime, !isOpen {
			BellLog.write("press closes the choices")
			self.closed = nil
			return remove()
		}
		closed = nil
		pendingOpen?.invalidate()
		pendingOpen = nil
		BellLog.write("toggle row=\(rowID ?? "-") wasOpen=\(isOpen) hadPlace=\(place != nil) enabled=\(item.isEnabled) highlighted=\(item.menu?.highlightedItem === item) submenu=\(item.submenu?.title ?? "none")")
		// The item that has the choices keeps them until it gets the new ones. Else the menu opens its other submenu,
		// e.g. the flyout of a card, for a moment.
		if isOpen || place?.item !== item { remove() }
		guard !isOpen else { return }
		let submenu = menu(for: target)
		submenu.delegate = self
		let attach = attach ?? { item.submenu = $0 }
		// The menu opens the new submenu of an item at once while it shows another submenu of the item, e.g. the flyout
		// of a card. So the choices have their place before the item gets them, see ``menuWillOpen(_:)``.
		// The menu opens the new submenu of an item itself while it shows another submenu of the item. A → key at that
		// time can close the choices again. So such an item gets the key only when the menu did not open the choices.
		let hadSubmenu = item.submenu != nil
		let open: @MainActor () -> Void = { [weak self] in self?.open(submenu, on: item, rowID: rowID, attach: attach, sendsKey: !hadSubmenu) }
		// The menu closes choices again at the release of the press that opened them, when it opened them itself. So
		// the item of a pressed bell gets them after the release.
		guard NSApp?.isRunning == true, hadSubmenu, NSEvent.pressedMouseButtons & 1 != 0 else { return open() }
		BellLog.write("waits for the release")
		pendingOpen = afterRelease(open)
	}

	/// Runs `action` when the left mouse button is up and the menu has the release. An open menu gives the release to
	/// no event monitor. So a timer reads the button, and the action comes one ``releasePoll`` after the button is up.
	/// - Returns: The timer. The action does not come when the timer is invalid.
	private func afterRelease(_ action: @escaping @MainActor () -> Void) -> Timer {
		var isUp = false
		let timer = Timer(timeInterval: Self.releasePoll, repeats: true) { timer in
			MainActor.assumeIsolated {
				guard NSEvent.pressedMouseButtons & 1 == 0 else { return isUp = false }
				guard isUp else { return isUp = true }
				timer.invalidate()
				action()
			}
		}
		// The `common` modes include the one the run loop uses while a menu is open.
		RunLoop.main.add(timer, forMode: .common)
		return timer
	}

	/// Gives `item` the choices `submenu` and makes the menu open them.
	/// - Parameter sendsKey: Whether a → key opens the choices at once. The menu opens them itself for an item that
	///   shows another submenu.
	private func open(_ submenu: NSMenu, on item: NSMenuItem, rowID: String?, attach: @escaping @MainActor (NSMenu?) -> Void, sendsKey: Bool) {
		place = Place(item: item, rowID: rowID, menu: submenu, attach: attach)
		attach(submenu)
		// Only the app that runs has a menu open.
		guard NSApp?.isRunning == true else { return }
		if sendsKey { Self.postRightArrow() }
		// The menu does not always open the choices for the first → key: an item that gets a submenu can lose the
		// highlight until the pointer moves. So a pointer move and the key come again, until ``openTimeout``.
		let unopened = ObjectIdentifier(submenu)
		let start = ProcessInfo.processInfo.systemUptime
		let timer = Timer(timeInterval: Self.openRetry, repeats: true) { [weak self] timer in
			MainActor.assumeIsolated {
				guard let self, let place = self.place, ObjectIdentifier(place.menu) == unopened, !place.isOpen else { return timer.invalidate() }
				if ProcessInfo.processInfo.systemUptime - start >= Self.openTimeout {
					timer.invalidate()
					BellLog.write("timeout, choices did not open")
					self.removeUnopened(place.menu)
				} else {
					let isHighlighted = place.item.menu?.highlightedItem === place.item
					BellLog.write("retry → key, highlighted=\(isHighlighted)")
					// A pointer move on the item gives it the highlight back.
					if !isHighlighted { Self.postPointerMove(on: place.item) }
					Self.postRightArrow()
				}
			}
		}
		// The `common` modes include the one the run loop uses while a menu is open.
		RunLoop.main.add(timer, forMode: .common)
	}

	/// Sends a pointer move at the place of the pointer to the open menu, while the pointer is on `item`. The menu
	/// then highlights the item again.
	private static func postPointerMove(on item: NSMenuItem) {
		guard let view = item.view, let window = view.window else { return }
		let point = window.mouseLocationOutsideOfEventStream
		guard view.bounds.contains(view.convert(point, from: nil)),
			let move = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
				windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { return }
		NSApp.postEvent(move, atStart: false)
	}

	/// Sends a → key to the open menu: it opens the submenu of the highlighted item.
	private static func postRightArrow() {
		let arrow = String(UnicodeScalar(NSRightArrowFunctionKey)!)
		if let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
			windowNumber: 0, context: nil, characters: arrow, charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: 124) {
			NSApp.postEvent(key, atStart: false)
		}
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
		pendingOpen?.invalidate()
		pendingOpen = nil
		pendingRemove?.invalidate()
		pendingRemove = nil
		guard let place else { return }
		self.place = nil
		place.attach(nil)
	}

	/// The menu opens the choices now.
	func menuWillOpen(_ menu: NSMenu) {
		if place?.menu === menu {
			place?.isOpen = true
			BellLog.write("choices opened")
		}
	}

	/// The menu still shows the submenu while it tells that it closes. So it goes away a moment later.
	func menuDidClose(_ menu: NSMenu) {
		guard let place, place.menu === menu else { return }
		let event = NSApp?.currentEvent
		BellLog.write("choices closed, event=\(event.map { "\($0.type.rawValue)" } ?? "none") key=\(event?.type == .keyDown ? Int(event?.keyCode ?? 0) : -1)")
		if place.isOpen { closed = (place.item, place.rowID, ProcessInfo.processInfo.systemUptime) }
		let closed = ObjectIdentifier(menu)
		let removeClosed: @MainActor () -> Void = { [weak self] in
			guard let self, (self.place?.menu).map(ObjectIdentifier.init) == closed else { return }
			self.remove()
		}
		// A press on the row closes the choices, and the row does not get the press. The release on an item without
		// a submenu chooses the item, and the full menu closes. So the item keeps the choices until the release.
		if event?.type == .leftMouseDown, NSApp?.isRunning == true {
			pendingRemove?.invalidate()
			pendingRemove = afterRelease(removeClosed)
			return
		}
		let timer = Timer(timeInterval: 0, repeats: false) { _ in MainActor.assumeIsolated { removeClosed() } }
		RunLoop.main.add(timer, forMode: .common)
	}
}
