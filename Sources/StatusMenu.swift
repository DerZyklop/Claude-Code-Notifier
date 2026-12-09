import AppKit
import Combine
import ServiceManagement
import SwiftUI

/// The menu bar item and its menu. AppKit instead of a SwiftUI `MenuBarExtra`, because only an `NSMenuItem` can hold
/// a custom view like ``SessionCard``. The arrow keys stop only at the enabled items: the sessions, the buttons of
/// the reports and the items with an action.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
	private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
	private let menu = NSMenu()
	private var subscriptions = Set<AnyCancellable>()

	/// Updates the running times of the sessions every second while the menu is open.
	private var timer: Timer?
	/// The items with buttons of the open menu, for the keys.
	private var buttonItems: [MenuButtonsItem] = []
	private let clock = MenuClock()
	/// The silence choices of the session rows and the Slack rows, for a right-click on a row.
	private let silenceMenu = SilenceMenu()
	private lazy var card = SessionCardItems(store: .shared, setup: .shared, clock: clock,
		running: { Report.all.filter(\.isRunning).map { ($0.kind.title, $0.runStarted) } }, silenceMenu: silenceMenu,
		open: { [weak self] session in
			self?.menu.cancelTracking()
			if session.isImportant || session.state == .asksYou { SessionStore.shared.silence(session.id) }
			VSCodeWindows.shared.open(session)
		})
	private lazy var spinner = Spinner(button: statusItem.button!)
	/// Above the waves, because ``updateIcon()`` creates it after ``spinner``.
	private lazy var attention = AttentionBubble(button: statusItem.button!)
	/// The icons, by their layout and the menu bar appearance.
	private var iconCache: [String: NSImage] = [:]
	private var appearanceObservation: NSKeyValueObservation?
	/// Catches the ⌥-click and the right-click on the icon before the menu opens, see ``handleClick(_:)``.
	private var clickMonitor: Any?
	/// Updates the icon when the countdown of silent mode changes or ends, see ``scheduleSilentUpdate(at:)``.
	private var silentUpdate: (date: Date, timer: Timer)?

	override init() {
		super.init()
		menu.delegate = self
		statusItem.menu = menu
		statusItem.button?.title = ""
		statusItem.button?.imagePosition = .imageOnly
		silenceMenu.add(SilenceMenu.Rows(items: { [weak self] in self?.slackRows.map(\.item) ?? [] }, target: { [weak self] item in
			self?.slackRows.first { $0.item === item }.map { SlackReplies.shared.silenceTarget(for: $0.waiting) }
		}))
		clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
			let isHandled = MainActor.assumeIsolated { self?.handleClick(event) ?? false }
			return isHandled ? nil : event
		}

		// `objectWillChange` fires before the change, so the update waits for the next turn of the main queue.
		// The settings hold the Slack switches of the setup window and the hidden Slack conversations.
		Publishers.MergeMany([SessionStore.shared.objectWillChange.eraseToAnyPublisher(), HookSetup.shared.objectWillChange.eraseToAnyPublisher(),
			LightSimulation.shared.objectWillChange.eraseToAnyPublisher(), SlackReplies.shared.objectWillChange.eraseToAnyPublisher(),
			SettingsStore.shared.objectWillChange.eraseToAnyPublisher()]
			+ Report.all.map { $0.objectWillChange.eraseToAnyPublisher() })
			.receive(on: DispatchQueue.main)
			.sink { [weak self] _ in self?.updateIcon() }
			.store(in: &subscriptions)
		// Only the sessions and the running reports change the parts of the card.
		Publishers.MergeMany([SessionStore.shared.objectWillChange.eraseToAnyPublisher()]
			+ Report.all.map { $0.objectWillChange.eraseToAnyPublisher() })
			.receive(on: DispatchQueue.main)
			.sink { [weak self] _ in self?.card.sync() }
			.store(in: &subscriptions)
		// The app colors the number and the still wave itself, see ``textColor(isDark:)`` and ``stillWaveColor(isDark:)``.
		appearanceObservation = statusItem.button?.observe(\.effectiveAppearance) { [weak self] _, _ in
			Task { @MainActor in self?.updateIcon() }
		}
		updateIcon()
	}

	/// The icon always has the same width, so that the menu bar never shifts. From the right: the bubble of the waiting
	/// sessions, the number of working sessions, and the wave in the space that is left. A report file that you did not
	/// open yet puts a purple dot left of the wave. Without work, the wave stands
	/// still in a muted menu bar color, and a setup problem breaks it in the middle. A running report moves the wave in purple. Sessions that ask you get the bubble, so that a forgotten prompt does not hide the work in other sessions.
	/// Slack messages that wait for your reply light the Slack signal, repeat their sound, and count in the bubble
	/// without a ring, see ``SlackReplies``. An alarm of Slack holds the red ring like an important session, see
	/// ``SlackReplies/holdsRing``. A silenced conversation does not repeat the sound and does not count in the bubble.
	/// A merge has no light, no sound and no place in the bubble, see ``SlackReplies/reminders``.
	/// The simulation of the setup window adds its signals to the icon and the lights, see ``LightSimulation``. In silent
	/// mode, all parts are gray and nothing rings, see ``SilentMode``. Silent mode for a time puts the minutes until its
	/// end left of the wave.
	private func updateIcon() {
		guard let button = statusItem.button else { return }
		let sessions = SessionStore.shared.sessions.values
		let hasProblem = HookSetup.shared.hasProblem
		let simulation = LightSimulation.shared
		var asking = hasProblem ? 0 : sessions.filter { $0.state == .asksYou }.count
		if simulation.waiting { asking = max(asking, 1) }
		let slackWaiting = SlackReplies.shared.reminders.count
		let slackCount = max(slackWaiting, simulation.slack ? 1 : 0)
		let slackInBubble = max(SlackReplies.shared.unsilenced.count, simulation.slack ? 1 : 0)
		let waiting = asking + (SettingsKey.isOn(SettingsKey.slackInBubble) ? slackInBubble : 0)
		let runningReports = Report.all.filter(\.isRunning).count
		let workingSessions = hasProblem ? 0 : sessions.filter { $0.shownState == .working }.count
		let isWorking = workingSessions > 0 || simulation.work
		let isReporting = runningReports > 0 || simulation.report
		let working = max(workingSessions + runningReports, isWorking || isReporting ? 1 : 0)
		let hasUnread = Report.all.contains { $0.isUnread } || simulation.unread
		attention.track(asking: Set(sessions.filter { $0.state == .asksYou }.map(\.id)))
		let isDark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
		let isSilent = SilentMode.isOn()
		let countdown = SilentMode.end().map { SilentMode.countdown(to: $0) }
		scheduleSilentUpdate(at: countdown?.next)
		let tint = isSilent ? Self.tint(isDark: isDark) : nil
		let layout = Self.layout(working: working, waiting: waiting, hasUnread: hasUnread, countdown: countdown?.text)

		let image = icon(layout: layout, isDark: isDark, tint: tint)
		if button.image !== image { button.image = image }
		button.layoutSubtreeIfNeeded()
		let imageFrame = button.cell?.imageRect(forBounds: button.bounds)
		let store = SessionStore.shared
		// A session that the user removed from the card or silenced does not hold the ring, and a silenced or hidden
		// alarm of Slack does not hold it. Silent mode has no red ring and no sound.
		let holdsRing = !isSilent && (!hasProblem && store.holdsRing || SlackReplies.shared.holdsRing)
		spinner.show(waveStart: layout.waveStart, waveEnd: layout.waveEnd, over: imageFrame, isWorking: working > 0,
			hasGap: hasProblem, stillColor: Self.stillWaveColor(isDark: isDark), isReport: isReporting, isHeld: holdsRing, tint: tint)
		let waves = Set([isWorking ? LightWave.work : nil, isReporting ? LightWave.report : nil].compactMap { $0 })
		let letters = hasProblem ? [:] : Dictionary(uniqueKeysWithValues: store.letters.compactMap { id, letter in
			store.sessions[id].map { (letter, $0) }
		})
		Lights.show(waves: waves, isWaiting: asking > 0, hasUnread: hasUnread, hasSlack: slackCount > 0, sessions: letters,
			holdsRing: holdsRing)
		// The simulation plays no sound.
		attention.hold(holdsRing ? .important : !isSilent && SlackReplies.shared.holdsSound ? .slack : nil)
		// The bubble is centered vertically, so its frame is the same with and without a flipped y axis.
		let bubbleSize = Self.bubble(count: 1).size
		let bubbleFrame = imageFrame.flatMap { frame in
			layout.bubbleX.map { NSRect(x: frame.minX + $0, y: frame.midY - bubbleSize.height / 2, width: bubbleSize.width, height: bubbleSize.height) }
		}
		// A session that the user silenced on the card does not ring the bubble, and Slack does not ring it.
		attention.show(count: layout.waiting, tint: isSilent ? Self.silentBubbleColor(isDark: isDark) : nil,
			rings: asking > 0 && (store.ringsBubble || simulation.waiting), image: { Self.bubble(count: layout.waiting, color: $0) }, in: bubbleFrame)
		spinner.glow(with: attention)
	}

	/// An ⌥-click on the icon turns silent mode on for ``SilentMode/clickDuration``, or off, see ``SilentMode``. A right-click or a ⌃-click opens the
	/// menu of silent mode, see ``silentMenu()``.
	/// - Returns: Whether the click was one of these, so that it does not open the main menu.
	private func handleClick(_ event: NSEvent) -> Bool {
		guard event.window === statusItem.button?.window else { return false }
		if event.type == .rightMouseDown || event.modifierFlags.intersection([.command, .option, .control, .shift]) == .control {
			// The status item opens the menu that it has at the time of the click, so it gets the main menu back after.
			statusItem.menu = silentMenu()
			statusItem.button?.performClick(nil)
			statusItem.menu = menu
			return true
		}
		guard SilentMode.toggles(with: event.modifierFlags) else { return false }
		SilentMode.toggle(for: SilentMode.clickDuration)
		updateIcon()
		return true
	}

	/// The menu of a right-click on the icon: silent mode for ``SilentMode/menuDuration`` and off, and silent mode for
	/// the times of ``SilenceKind/timedChoices(now:calendar:)``. While silent mode is on for a time, the first item
	/// names its end.
	private func silentMenu() -> NSMenu {
		let silentMenu = NSMenu()
		let toggle = action(SilentMode.end().map { "Silent Mode until \(SilenceKind.time(of: $0))" } ?? "Silent Mode",
			#selector(toggleSilentMode))
		toggle.state = SilentMode.isOn() ? .on : .off
		silentMenu.addItem(toggle)
		for choice in SilenceKind.timedChoices() {
			let item = action(choice.title, #selector(turnOnSilentMode(_:)))
			item.representedObject = choice.seconds
			silentMenu.addItem(item)
		}
		return silentMenu
	}

	@objc private func toggleSilentMode() {
		SilentMode.toggle(for: SilentMode.menuDuration)
		updateIcon()
	}

	@objc private func turnOnSilentMode(_ item: NSMenuItem) {
		guard let seconds = item.representedObject as? TimeInterval else { return }
		SilentMode.turnOn(for: seconds)
		updateIcon()
	}

	/// Starts a timer for `date`, the time when the countdown of silent mode changes or ends, so that the icon shows
	/// the new minutes and loses the gray at once.
	private func scheduleSilentUpdate(at date: Date?) {
		guard date != silentUpdate?.date else { return }
		silentUpdate?.timer.invalidate()
		silentUpdate = date.map { date in
			let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
				Task { @MainActor in
					self?.silentUpdate = nil
					self?.updateIcon()
				}
			}
			// The `common` modes include the one the run loop uses while a menu is open.
			RunLoop.main.add(timer, forMode: .common)
			return (date, timer)
		}
	}

	static let iconWidth = 70.0
	static let gap = 2.0
	/// The number of working sessions reads as »×2«: two times the wave.
	static let workingPrefix = "×"

	/// Where the parts of the icon go.
	struct IconLayout: Hashable {
		var working = 0
		var waiting = 0
		/// The wave runs from the left end to here.
		var waveEnd = 0.0
		var numberCenterX: Double?
		var bubbleX: Double?
		/// The wave runs from here to ``waveEnd``.
		var waveStart = 0.0
		/// The dot of an unread report.
		var dotCenterX: Double?
		/// The minutes until silent mode ends, e.g. »30m«, see ``SilentMode/countdown(to:at:)``.
		var countdown: String?
		var countdownCenterX: Double?
	}

	static let dotDiameter = 8.0

	/// - Parameter countdown: The minutes until silent mode ends. They go left of the wave. They take the place of the
	///   dot when the icon has no room for both.
	static func layout(working: Int, waiting: Int, hasUnread: Bool = false, countdown: String? = nil) -> IconLayout {
		var layout = IconLayout(working: min(working, 10), waiting: min(waiting, 10))
		var right = iconWidth
		if waiting > 0 {
			right -= bubbleWidth
			layout.bubbleX = right
			right -= gap
		}
		if working > 1 {
			let width = Spinner.countWidth(working, prefix: workingPrefix)
			layout.numberCenterX = right - width / 2
			right -= width + 2 * gap
		}
		layout.waveEnd = right
		var left = 0.0
		let countdownSpace = countdown.map { countdownWidth($0) + gap } ?? 0
		if hasUnread && 1 + dotDiameter + gap + countdownSpace <= max(right, 1 + dotDiameter + gap) {
			layout.dotCenterX = 1 + dotDiameter / 2
			left = 1 + dotDiameter + gap
		}
		if let countdown {
			layout.countdown = countdown
			layout.countdownCenterX = left + (countdownSpace - gap) / 2
			left += countdownSpace
		}
		layout.waveStart = min(left, max(right, 0))
		return layout
	}

	static let bubbleWidth = bubble(count: 1).size.width

	private static func countdownLine(_ text: String, color: NSColor) -> CTLine {
		let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
		return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]))
	}

	/// The width of the countdown. Each digit counts as a »0«, so that the wave keeps its length from minute to minute.
	static func countdownWidth(_ text: String) -> Double {
		let zeros = String(text.map { $0.isNumber ? "0" : $0 })
		return CTLineGetBoundsWithOptions(countdownLine(zeros, color: .black), .useGlyphPathBounds).width.rounded(.up)
	}

	/// The menu bar color, for the number.
	static func textColor(isDark: Bool) -> NSColor {
		isDark ? NSColor.white : NSColor.black.withAlphaComponent(0.85)
	}

	/// The menu bar color, but muted, for the still wave in the menu bar and in the card. The full color stands out
	/// too much.
	static func stillWaveColor(isDark: Bool) -> NSColor {
		(isDark ? NSColor.white : NSColor.black).withAlphaComponent(0.4)
	}

	/// The color of the moving wave and of the dot in silent mode, see ``SilentMode``: black, or white in a dark menu bar.
	static func tint(isDark: Bool) -> NSColor {
		textColor(isDark: isDark)
	}

	/// The color of the bubble in silent mode: dark gray, so that the white number stays readable. A dark menu bar gets
	/// a lighter gray.
	static func silentBubbleColor(isDark: Bool) -> NSColor {
		NSColor(white: isDark ? 0.5 : 0.3, alpha: 1)
	}

	/// The number, the dot and the countdown of silent mode in one image, above which ``Spinner`` draws the wave and ``AttentionBubble`` the bubble. The image
	/// keeps the height of the bubble, so the parts stay centered. It cannot be a template image, because the number
	/// must match the colors of the layers, so it colors the number itself.
	/// - Parameter tint: The color of the dot in silent mode, see ``SilentMode``.
	private func icon(layout: IconLayout, isDark: Bool, tint: NSColor?) -> NSImage {
		let cacheKey = "\(layout)-\(isDark)-\(tint != nil)"
		if let image = iconCache[cacheKey] { return image }
		// Each minute of the countdown adds an icon.
		if iconCache.count > 200 { iconCache.removeAll() }
		let height = max(18, Self.bubble(count: 1).size.height)
		let color = Self.textColor(isDark: isDark)
		let image = NSImage(size: NSSize(width: Self.iconWidth, height: height), flipped: false) { rect in
			if let x = layout.numberCenterX {
				Spinner.drawCount(layout.working, at: NSPoint(x: x, y: rect.midY), color: color, prefix: Self.workingPrefix)
			}
			if let text = layout.countdown, let x = layout.countdownCenterX, let context = NSGraphicsContext.current?.cgContext {
				let line = Self.countdownLine(text, color: color)
				let outline = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
				context.textPosition = CGPoint(x: x - outline.midX, y: rect.midY - outline.midY)
				CTLineDraw(line, context)
			}
			if let x = layout.dotCenterX {
				(tint ?? Spinner.reportColor).setFill()
				NSBezierPath(ovalIn: NSRect(x: x - Self.dotDiameter / 2, y: rect.midY - Self.dotDiameter / 2,
					width: Self.dotDiameter, height: Self.dotDiameter)).fill()
			}
			return true
		}
		iconCache[cacheKey] = image
		return image
	}

	/// An orange speech bubble with the count in white inside it from two sessions on, in the color of »asks you« in the card. Space above
	/// the bubble makes the middle of its body the middle of the image, so the body lines up with the spinner and the
	/// tail hangs below.
	static func bubble(count: Int, color: NSColor = .systemOrange) -> NSImage {
		let configuration = NSImage.SymbolConfiguration(pointSize: NSFont.menuBarFont(ofSize: 0).pointSize + 4, weight: .regular)
			.applying(NSImage.SymbolConfiguration(paletteColors: [color]))
		guard let bubble = NSImage(systemSymbolName: "bubble.left.fill", accessibilityDescription: "\(count) asking")?.withSymbolConfiguration(configuration) else { return NSImage() }
		let bodyMiddle = bubble.size.height * 0.58
		let size = NSSize(width: bubble.size.width, height: (bodyMiddle * 2).rounded(.up))
		return NSImage(size: size, flipped: false) { rect in
			bubble.draw(in: NSRect(origin: rect.origin, size: bubble.size))
			// One waiting session needs no number: the bubble alone says it.
			if count > 1 { Spinner.drawCount(count, at: NSPoint(x: rect.midX, y: rect.minY + bodyMiddle), color: .white) }
			return true
		}
	}

	// MARK: - Menu

	/// The groups: the sessions with the status of the app, one for each report, and the app itself. The setup window
	/// holds the settings of the outputs.
	func menuNeedsUpdate(_ menu: NSMenu) {
		menu.removeAllItems()
		buttonItems = []

		// A problem gets a clickable item above the card. The card header names the problem too.
		if let problem = HookSetup.shared.problem {
			menu.addItem(action("⚠︎ \(problem) – Open Setup …", #selector(showSetup)))
		}
		clock.tick()
		card.add(to: menu)
		addUsageCard(to: menu)
		addSlackGroup(to: menu)

		for report in Report.all { addGroup(for: report, to: menu) }

		menu.addItem(.separator())
		let launchAtLogin = action("Launch at Login", #selector(toggleLaunchAtLogin))
		launchAtLogin.state = SMAppService.mainApp.status == .enabled ? .on : .off
		menu.addItem(launchAtLogin)
		menu.addItem(action("Setup …", #selector(showOutputs)))
		let quit = action("Quit Claude Code Pulse", #selector(quit))
		quit.keyEquivalent = "q"
		menu.addItem(quit)
	}

	func menuWillOpen(_ menu: NSMenu) {
		let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
			Task { @MainActor in self?.clock.tick() }
		}
		// The `common` modes include the one the run loop uses while a menu is open.
		RunLoop.main.add(timer, forMode: .common)
		self.timer = timer
		silenceMenu.watchRightButton()
	}

	func menuDidClose(_ menu: NSMenu) {
		timer?.invalidate()
		timer = nil
		silenceMenu.close()
		card.close()
		for item in buttonItems { item.highlight(nil, byKey: false) }
	}

	/// The pointer and the arrow keys highlight an item. The row of a session draws its highlight itself, and a row of
	/// buttons its focus ring.
	func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
		card.highlight(item)
		let byKey = NSApp.currentEvent?.type == .keyDown
		for buttons in buttonItems { buttons.highlight(item, byKey: byKey) }
	}

	/// The usage limits of the accounts, see ``AccountUsageStore``. The menu sets the width, and the card keeps its height.
	private func addUsageCard(to menu: NSMenu) {
		AccountUsageStore.shared.refreshIfStale()
		let card = AccountUsageCard(store: AccountUsageStore.shared, clock: clock) { [weak menu] in
			menu?.cancelTracking()
			SetupWindow.show(tab: .accounts)
		}
		// Measured before `sizingOptions` is empty: then the view leaves its size to the menu and measures 0.
		let view = NSHostingView(rootView: card)
		view.frame.size = view.fittingSize
		view.sizingOptions = []
		view.autoresizingMask = [.width]
		menu.addItem(viewItem(view))
	}

	/// The most Slack conversations in the menu.
	static let maxSlackItems = 8

	/// The items of the Slack group in the open menu, see ``slackGroup()``.
	private var slackItems: [NSMenuItem] = []
	/// The rows of the Slack group in the open menu, with their conversations.
	private var slackRows: [(item: NSMenuItem, waiting: SlackWaiting)] = []

	private func addSlackGroup(to menu: NSMenu) {
		SlackReplies.shared.refreshIfStale()
		slackItems = slackGroup()
		for item in slackItems { menu.addItem(item) }
	}

	/// The Slack conversations that wait for your reply, see ``SlackReplies``: one ``SlackReplyRow`` for each. A click
	/// on a row opens the newest message, silences the conversation for a time and closes the menu, like a click on the
	/// row of a session. A right-click on a row opens its silence choices, see ``SilenceMenu``. A merge reminds of
	/// nothing, so it has no silence. »Done« hides the
	/// conversation until a new message comes, and the menu stays open. Without a Slack token, the menu has no such group.
	private func slackGroup() -> [NSMenuItem] {
		let replies = SlackReplies.shared
		guard replies.hasToken else { return [] }
		let shown = replies.shown
		slackRows = []
		let hasReminders = shown.contains { !$0.isMerge }
		var items: [NSMenuItem] = [.separator(), sectionHeader(hasReminders ? "Slack: Waiting for Your Reply" : "Slack")]
		if !hasReminders && replies.failure == nil { items.append(disabled("Nobody waits for your reply")) }
		for waiting in shown.prefix(Self.maxSlackItems) {
			let focus = MenuButtonFocus()
			let row = SlackReplyRow(item: waiting, title: SlackReplies.title(of: waiting, now: clock.now), focus: focus,
				replies: replies, clock: clock,
				open: { [weak self] in
					self?.menu.cancelTracking()
					if !waiting.isMerge { SlackReplies.shared.silence(waiting) }
					SlackReplies.shared.open(waiting)
				},
				done: { [weak self] in self?.done(waiting) })
			let view = NSHostingView(rootView: row)
			// Measured before `sizingOptions` is empty: then the view leaves its size to the menu and measures 0.
			view.frame.size = view.fittingSize
			view.sizingOptions = []
			let buttons = MenuButtonsItem(title: waiting.user, content: view, focus: focus, main: SlackReplyRow.openID) { row.keyButtons }
			// A ⌃-click reaches the view. The menu keeps a right-click for itself, see ``SilenceMenu/watchRightButton()``.
			if !waiting.isMerge {
				buttons.rightClick = { [weak self, weak buttons] _ in
					if let buttons { self?.silenceMenu.toggle(on: buttons.item) }
				}
				slackRows.append((buttons.item, waiting))
			}
			buttonItems.append(buttons)
			items.append(buttons.item)
		}
		if shown.count > Self.maxSlackItems { items.append(disabled("\(shown.count - Self.maxSlackItems) more")) }
		if let failure = replies.failure {
			let reason = disabled(failure.cut(to: 80))
			reason.toolTip = failure
			items.append(reason)
		}
		return items
	}

	/// Hides the conversation and builds the Slack group again in its place, so that the next conversation moves up.
	private func done(_ waiting: SlackWaiting) {
		SlackReplies.shared.hide(waiting)
		silenceMenu.remove()
		guard let first = slackItems.first else { return }
		let index = menu.index(of: first)
		guard index >= 0 else { return }
		let old = Set(slackItems.map(ObjectIdentifier.init))
		for item in slackItems { menu.removeItem(item) }
		buttonItems.removeAll { old.contains(ObjectIdentifier($0.item)) }
		slackItems = slackGroup()
		for (offset, item) in slackItems.enumerated() { menu.insertItem(item, at: index + offset) }
	}

	/// A gray item that does nothing on a click.
	private func disabled(_ title: String) -> NSMenuItem {
		let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
		item.isEnabled = false
		item.indentationLevel = 1
		return item
	}

	/// The group of a report: the buttons to update and to open, and the reason of a failure. The setup window holds the setting of the
	/// automatic run.
	private func addGroup(for report: Report, to menu: NSMenu) {
		let kind = report.kind
		menu.addItem(.separator())
		menu.addItem(sectionHeader(kind.title))
		let focus = MenuButtonFocus()
		let view = ReportButtons(report: report, focus: focus) { [weak menu] in menu?.cancelTracking() }
		let buttons = NSHostingView(rootView: view)
		buttons.frame.size = buttons.fittingSize
		addButtons(MenuButtonsItem(title: kind.title, content: buttons, focus: focus, main: ReportButtons.openID) { view.keyButtons }, to: menu)
		if let failure = report.failure {
			// A disabled item shows the reason in gray and does nothing on a click.
			let reason = NSMenuItem(title: failure.count > 80 ? failure.prefix(80) + "…" : failure, action: nil, keyEquivalent: "")
			reason.isEnabled = false
			reason.toolTip = failure
			reason.indentationLevel = 1
			menu.addItem(reason)
		}
	}

	// MARK: - Items

	private func action(_ title: String, _ selector: Selector) -> NSMenuItem {
		let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
		item.target = self
		return item
	}

	/// An item that shows a view with its own controls. The arrow keys skip it. The menu does not disable an item
	/// without an action itself, see ``SessionCardItems/add(to:)``.
	private func viewItem(_ view: NSView) -> NSMenuItem {
		let item = NSMenuItem()
		item.view = view
		item.isEnabled = false
		return item
	}

	private func addButtons(_ item: MenuButtonsItem, to menu: NSMenu) {
		buttonItems.append(item)
		menu.addItem(item.item)
	}

	private func sectionHeader(_ title: String) -> NSMenuItem {
		let item: NSMenuItem
		if #available(macOS 14, *) { item = .sectionHeader(title: title) } else { item = NSMenuItem(title: title, action: nil, keyEquivalent: "") }
		item.isEnabled = false
		return item
	}

	static func symbol(_ name: String) -> NSImage? {
		let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
		image?.isTemplate = true
		return image
	}

	// MARK: - Actions

	@objc private func toggleLaunchAtLogin() {
		if SMAppService.mainApp.status == .enabled {
			try? SMAppService.mainApp.unregister()
		} else {
			try? SMAppService.mainApp.register()
		}
	}

	@objc private func showSetup() {
		SetupWindow.show(tab: .hooks)
	}

	@objc private func showOutputs() {
		SetupWindow.show(tab: .outputs)
	}

	@objc private func quit() {
		NSApp.terminate(nil)
	}
}
