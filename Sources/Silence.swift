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

/// The bell of a silent session or Slack conversation, with the time until its silence ends. A silence without an end
/// shows no time.
struct SilenceCountdown: View {
	let end: Date
	let now: Date
	let kind: SilenceKind

	var body: some View {
		HStack(spacing: 2) {
			Image(systemName: "bell.slash")
			if end != .distantFuture { Text(SessionCard.countdown(to: end, now: now)).monospacedDigit() }
		}
		.foregroundStyle(.secondary)
		.fixedSize()
		.menuTooltip(kind.text(end: end), alignment: .trailing)
	}
}

/// The silence choices of a row in the open menu, as the submenu of the row. A right-click or a ⌃-click on the row of a
/// session or of a Slack conversation opens them, and a second one closes them. Only one row has them at a time.
@MainActor
final class SilenceMenu: NSObject, NSMenuDelegate {
	/// The rows of one group of the menu: its items now, and what an item silences now. An item without choices has no
	/// target.
	struct Rows {
		let items: () -> [NSMenuItem]
		let target: (NSMenuItem) -> SilenceTarget?
	}

	private var groups: [Rows] = []
	/// The row that has the silence choices as its submenu, see ``toggle(on:)``.
	private(set) var row: NSMenuItem?
	/// Watches the right mouse button while the menu is open, see ``watchRightButton()``.
	private var rightButtonTimer: Timer?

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

	/// Opens the silence choices of the row `item` as its submenu, or closes them. An open menu cannot open a second
	/// menu, but it opens the submenu of the highlighted item for the → key. So the row gets the submenu only for this
	/// time, and a → key opens it. The submenu goes away when it closes, so that the row opens no submenu on hover.
	func toggle(on item: NSMenuItem) {
		let isOpen = row === item
		remove()
		guard !isOpen, let target = target(of: item) else { return }
		let submenu = menu(for: target)
		submenu.delegate = self
		item.submenu = submenu
		row = item
		// Only the app that runs has a menu open.
		guard NSApp?.isRunning == true else { return }
		let arrow = String(UnicodeScalar(NSRightArrowFunctionKey)!)
		if let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
			windowNumber: 0, context: nil, characters: arrow, charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: 124) {
			NSApp.postEvent(key, atStart: false)
		}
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

	/// Takes the submenu away from its row. A submenu that is open closes first.
	func remove() {
		guard let item = row else { return }
		row = nil
		item.submenu?.cancelTracking()
		item.submenu = nil
	}

	/// The menu still shows the submenu while it tells that it closes. So it goes away a moment later.
	func menuDidClose(_ menu: NSMenu) {
		guard row?.submenu === menu else { return }
		let closed = ObjectIdentifier(menu)
		let timer = Timer(timeInterval: 0, repeats: false) { [weak self] _ in
			MainActor.assumeIsolated {
				guard let self, self.row?.submenu.map(ObjectIdentifier.init) == closed else { return }
				self.remove()
			}
		}
		RunLoop.main.add(timer, forMode: .common)
	}
}
