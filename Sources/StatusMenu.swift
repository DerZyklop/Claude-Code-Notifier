import AppKit
import Combine
import ServiceManagement
import SwiftUI

/// The menu bar item and its menu. AppKit instead of a SwiftUI `MenuBarExtra`, because only an `NSMenuItem` can hold
/// a custom view like ``SessionCard``. From the top, the menu has the Slack card, the Sentry card, the session card, the card of the Slack
/// response time, the usage card, one row for each report, and the items of the app. A card with more rows than its limit, or with a silent row, is one item with a part
/// of its rows, and the full list opens next to the menu, see ``MenuSplit`` and ``FlyoutCard``. The usage card shows only the account of VS Code, with all accounts in its full list. The arrow keys stop only at
/// the enabled items: the sessions, the Slack rows, a card with a full list, the rows of the reports and the items
/// with an action.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
	private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
	private let menu = NSMenu()
	private var subscriptions = Set<AnyCancellable>()

	/// Updates the running times of the sessions every second while the menu is open.
	private var timer: Timer?
	/// The highlight of each menu goes only to its own rows, see ``MenuHighlights``.
	private let highlights = MenuHighlights()
	private let clock = MenuClock()
	/// The silence choices of the session rows and the Slack rows, for a right-click on a row and for a press on its
	/// bell.
	private let silenceMenu = SilenceMenu()
	/// The session card of a menu in which all sessions fit: one item for each part.
	private lazy var card = SessionCardItems(store: .shared, setup: .shared, clock: clock, running: { Self.running() },
		silenceMenu: silenceMenu, open: { [weak self] in self?.open($0) })
	/// The parts of the short session card.
	private let shortSessions = SessionCardModel()
	/// The session card of a menu with more sessions than ``MenuSplit/maxSessions`` or with a silent session: the
	/// sessions that need you most and are not silent, and all sessions in its flyout.
	private lazy var sessionFlyout = FlyoutCard(title: "Sessions") { [shortSessions, clock, weak self] in
		ShortSessionCard(model: shortSessions, store: .shared, setup: .shared, clock: clock, open: { self?.open($0) },
			silence: { self?.toggleSilence(of: $0) })
	}
	/// All sessions, in the flyout of the session card.
	private lazy var allSessions = SessionCardItems(store: .shared, setup: .shared, clock: clock, silenceMenu: silenceMenu,
		open: { [weak self] in self?.open($0) }, hasHeader: false, isBoxed: false)
	/// The parts of the short Slack card.
	private let shortSlack = SlackCardModel()
	/// The Slack card of a menu with more conversations than ``MenuSplit/maxSlack``: its first rows, and all
	/// conversations in its flyout.
	private lazy var slackFlyout = FlyoutCard(title: "Slack") { [shortSlack, clock, weak self] in
		ShortSlackCard(model: shortSlack, replies: .shared, clock: clock, open: { self?.openSlack($0) }, done: { self?.done($0) },
			silence: { self?.toggleSilence(of: $0, inShortCard: true) })
	}
	/// The Slack card in the menu.
	private let slackSection = MenuSection()
	/// All conversations, in the flyout of the Slack card.
	private let allSlack = MenuSection()
	/// Whether the menu highlights the usage card.
	private let usageModel = AccountUsageCardModel()
	/// The usage card: the account that VS Code uses, and all accounts in its flyout. With a Slack token, the card of
	/// the Slack response time is left of it in the same item, see ``StatsPair``.
	private lazy var usageFlyout = FlyoutCard(title: "Usage") { [usageModel, clock, weak self] in
		let usage = { (isCompact: Bool) in
			AccountUsageCard(store: .shared, clock: clock, model: usageModel, openSetup: {
				self?.menu.cancelTracking()
				SetupWindow.show(tab: .accounts)
			}, openUsage: {
				self?.menu.cancelTracking()
				NSWorkspace.shared.open(AccountUsageCard.usageURL)
			}, isCompact: isCompact)
		}
		return StatsItem(replies: .shared, clock: clock, usage: usage)
	}
	/// The count of the accounts in the flyout of the usage card.
	private var usageListCount: Int?
	private var flyoutCards: [FlyoutCard] { [sessionFlyout, slackFlyout, usageFlyout] }
	/// Whether each card is one item with a flyout, from the time the menu opens until it closes. So no item changes
	/// its kind below the pointer.
	private var sessionsAreCut = false
	private var slackIsCut = false
	/// The row of each report, see ``ReportMenu``.
	private lazy var reportMenus = Report.all.map { ReportMenu(report: $0) }
	/// The card with the issues of the Sentry filter, see ``SentryCard``.
	private let sentrySection = MenuSection()
	/// The parts of the Sentry card in the menu, see ``SentryCard/parts(of:)``.
	private var sentryParts: [SentryCard.Part]?
	/// The items of the issues of the Sentry card in the menu.
	private var sentryRows: [(item: NSMenuItem, issue: Sentry.Issue)] = []
	/// The Slack rows of the open menu and of the flyout that have silence choices, with their conversations.
	private var slackRows: [(item: NSMenuItem, waiting: SlackWaiting)] = []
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
	/// The timer of ``scheduleReturnUpdate(at:)`` and its time.
	private var returnUpdate: (date: Date, timer: Timer)?

	override init() {
		super.init()
		menu.delegate = self
		// Each flyout tells its own highlight.
		for card in flyoutCards { card.flyout.delegate = self }
		highlights.add(card, of: menu)
		highlights.add(allSessions, of: sessionFlyout.flyout)
		sessionFlyout.onHighlight = { [shortSessions] in shortSessions.isMoreHighlighted = $0 }
		slackFlyout.onHighlight = { [shortSlack] in shortSlack.isMoreHighlighted = $0 }
		usageFlyout.onHighlight = { [usageModel] in usageModel.isMoreHighlighted = $0 }
		statusItem.menu = menu
		statusItem.button?.title = ""
		statusItem.button?.imagePosition = .imageOnly
		silenceMenu.add(SilenceMenu.Rows(items: { [weak self] in self?.slackRows.map(\.item) ?? [] }, target: { [weak self] item in
			self.flatMap { menu in menu.slackRows.first { $0.item === item }.map { menu.silenceTarget(for: $0.waiting) } }
		}))
		silenceMenu.add(SilenceMenu.Rows(items: { [weak self] in self?.sentryRows.map(\.item) ?? [] }, target: { [weak self] item in
			self?.sentryRows.first { $0.item === item }.map { SentryIssues.shared.silenceTarget(for: $0.issue) }
		}))
		clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
			let isHandled = MainActor.assumeIsolated { self?.handleClick(event) ?? false }
			return isHandled ? nil : event
		}

		// `objectWillChange` fires before the change, so the update waits for the next turn of the main queue.
		// The settings hold the Slack switches of the setup window and the hidden Slack conversations.
		Publishers.MergeMany([SessionStore.shared.objectWillChange.eraseToAnyPublisher(), HookSetup.shared.objectWillChange.eraseToAnyPublisher(),
			LightSimulation.shared.objectWillChange.eraseToAnyPublisher(), SlackReplies.shared.objectWillChange.eraseToAnyPublisher(),
			SettingsStore.shared.objectWillChange.eraseToAnyPublisher(), AccountUsageStore.shared.objectWillChange.eraseToAnyPublisher(),
			SentryIssues.shared.objectWillChange.eraseToAnyPublisher()]
			+ Report.all.map { $0.objectWillChange.eraseToAnyPublisher() })
			.receive(on: DispatchQueue.main)
			.sink { [weak self] _ in self?.updateIcon() }
			.store(in: &subscriptions)
		// The sessions and the running reports change the session card. The reports change their rows.
		Publishers.MergeMany([SessionStore.shared.objectWillChange.eraseToAnyPublisher()]
			+ Report.all.map { $0.objectWillChange.eraseToAnyPublisher() })
			.receive(on: DispatchQueue.main)
			.sink { [weak self] _ in self?.syncSessions() }
			.store(in: &subscriptions)
		// The accounts change the usage card.
		AccountUsageStore.shared.objectWillChange
			.receive(on: DispatchQueue.main)
			.sink { [weak self] _ in self?.syncUsageCard() }
			.store(in: &subscriptions)
		// The issues change the parts of the Sentry card.
		SentryIssues.shared.objectWillChange
			.receive(on: DispatchQueue.main)
			.sink { [weak self] _ in self?.syncSentry() }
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
	/// without a ring, see ``SlackReplies``. A silenced conversation does not light the signal. An alarm of Slack holds the red ring like an important session, see
	/// ``SlackReplies/holdsRing``. A silenced conversation does not repeat the sound and does not count in the bubble.
	/// A merge has no light, no sound and no place in the bubble, see ``SlackReplies/reminders``.
	/// The simulation of the setup window adds its signals to the icon and the lights, see ``LightSimulation``. In silent
	/// mode, all parts are gray and nothing rings, see ``SilentMode``. Silent mode for a time puts the minutes until its
	/// end left of the wave.
	private func updateIcon() {
		guard let button = statusItem.button else { return }
		let hasProblem = HookSetup.shared.hasProblem
		let simulation = LightSimulation.shared
		// Only the rows of the short cards change the icon. A row that only a full list shows does not change it.
		let askingSessions = SessionStore.shared.asking
		var asking = hasProblem ? 0 : askingSessions.count
		attention.track(asking: Set(askingSessions.map(\.id)))
		if simulation.waiting { asking = max(asking, 1) }
		let slackInBubble = max(SlackReplies.shared.unsilenced.count, simulation.slack ? 1 : 0)
		let waiting = asking + (SettingsKey.isOn(SettingsKey.slackInBubble) ? slackInBubble : 0)
		let runningReports = Report.all.filter(\.isRunning).count
		let workingSessions = hasProblem ? 0 : SessionStore.shared.firstSessions.filter { $0.shownState == .working }.count
		let isWorking = workingSessions > 0 || simulation.work
		let isReporting = runningReports > 0 || simulation.report
		let working = max(workingSessions + runningReports, isWorking || isReporting ? 1 : 0)
		let hasUnread = Report.all.contains { $0.isUnread } || simulation.unread
		let isDark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
		let isSilent = SilentMode.isOn()
		let countdown = SilentMode.end().map { SilentMode.countdown(to: $0) }
		scheduleSilentUpdate(at: countdown?.next)
		// The bubble gets its muted look when the chime ends.
		scheduleReturnUpdate(at: [SessionStore.shared.nextReturnToShortCard, SlackReplies.shared.nextReturnToShortCard, attention.chimeEnd()].compactMap { $0 }.min()
			// A moment later, so that the row is back for sure.
			.map { $0.addingTimeInterval(1) })
		let tint = isSilent ? Self.tint(isDark: isDark) : nil
		let layout = Self.layout(working: working, waiting: waiting, hasUnread: hasUnread, sentry: SentryIssues.shared.mostUrgent,
			countdown: countdown?.text)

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
		// A silenced conversation does not light the Slack signal.
		Lights.show(waves: waves, isWaiting: asking > 0, hasUnread: hasUnread,
			hasSlack: slackInBubble > 0, usage: AccountUsageStore.shared.sessionPercent, sessions: letters,
			holdsRing: holdsRing)
		// The simulation plays no sound.
		let held: HoldSound.Kind? = holdsRing ? .important : !isSilent && SlackReplies.shared.holdsSound ? .slack : nil
		attention.hold(held)
		// Muted: the chime of each asking session is over, and no other sound repeats.
		let isMuted = held == nil && attention.isChimeOver()
		// The bubble is centered vertically, so its frame is the same with and without a flipped y axis.
		let bubbleSize = Self.bubble(count: 1).size
		let bubbleFrame = imageFrame.flatMap { frame in
			layout.bubbleX.map { NSRect(x: frame.minX + $0, y: frame.midY - bubbleSize.height / 2, width: bubbleSize.width, height: bubbleSize.height) }
		}
		// Each session of the bubble rings it, with its sound. Slack does not ring it: a Slack message has its own sound.
		attention.show(count: layout.waiting, tint: isSilent ? Self.silentBubbleColor(isDark: isDark) : nil,
			rings: asking > 0 && (store.ringsBubble || simulation.waiting), isMuted: isMuted,
			image: { Self.bubble(count: layout.waiting, color: $0, isMuted: isMuted) }, in: bubbleFrame)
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

	/// Starts a timer for `date`, the time when a silent row comes back to its short card, so that the icon shows it
	/// at once.
	private func scheduleReturnUpdate(at date: Date?) {
		guard date != returnUpdate?.date else { return }
		returnUpdate?.timer.invalidate()
		returnUpdate = date.map { date in
			let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
				Task { @MainActor in
					self?.returnUpdate = nil
					self?.updateIcon()
				}
			}
			// The `common` modes include the one the run loop uses while a menu is open.
			RunLoop.main.add(timer, forMode: .common)
			return (date, timer)
		}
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
		/// The dot of the Sentry issues, right of the dot of an unread report, in the color of ``sentry``.
		var sentryDotCenterX: Double?
		/// The most urgent level of the issues of the Sentry card.
		var sentry: Sentry.Level?
		/// The minutes until silent mode ends, e.g. »30m«, see ``SilentMode/countdown(to:at:)``.
		var countdown: String?
		var countdownCenterX: Double?
	}

	static let dotDiameter = 8.0

	/// - Parameters:
	///   - sentry: The most urgent level of the issues of the Sentry card, for its dot. `nil` gives no dot.
	///   - countdown: The minutes until silent mode ends. They go left of the wave. They take the place of the
	///     dots when the icon has no room for all.
	static func layout(working: Int, waiting: Int, hasUnread: Bool = false, sentry: Sentry.Level? = nil, countdown: String? = nil) -> IconLayout {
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
		// From the left: the dot of an unread report, then the dot of Sentry.
		let dots = (sentry != nil ? 1.0 : 0) + (hasUnread ? 1 : 0)
		let dotSpace = 1 + dots * (dotDiameter + gap)
		if dots > 0 && dotSpace + countdownSpace <= max(right, dotSpace) {
			if hasUnread { layout.dotCenterX = 1 + dotDiameter / 2 }
			if let sentry {
				layout.sentry = sentry
				layout.sentryDotCenterX = dotSpace - gap - dotDiameter / 2
			}
			left = dotSpace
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
			for (x, dotColor) in [(layout.sentryDotCenterX, layout.sentry?.iconColor), (layout.dotCenterX, Spinner.reportColor)] {
				guard let x, let dotColor else { continue }
				(tint ?? dotColor).setFill()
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
	/// tail hangs below. The muted bubble has a slash across it and no count: its sound is over, see
	/// ``AttentionBubble/chimeLimit``.
	static func bubble(count: Int, color: NSColor = .systemOrange, isMuted: Bool = false) -> NSImage {
		let configuration = NSImage.SymbolConfiguration(pointSize: NSFont.menuBarFont(ofSize: 0).pointSize + 4, weight: .regular)
			.applying(NSImage.SymbolConfiguration(paletteColors: [color]))
		guard let bubble = NSImage(systemSymbolName: "bubble.left.fill", accessibilityDescription: "\(count) asking")?.withSymbolConfiguration(configuration) else { return NSImage() }
		let bodyMiddle = bubble.size.height * 0.58
		let size = NSSize(width: bubble.size.width, height: (bodyMiddle * 2).rounded(.up))
		return NSImage(size: size, flipped: false) { rect in
			bubble.draw(in: NSRect(origin: rect.origin, size: bubble.size))
			if isMuted {
				// A gap on both sides of the slash, like the slash of an SF Symbol.
				let middle = NSPoint(x: rect.midX, y: rect.minY + bodyMiddle)
				let reach = min(rect.width / 2, bodyMiddle) - 1.5
				let slash = NSBezierPath()
				slash.move(to: NSPoint(x: middle.x - reach, y: middle.y + reach))
				slash.line(to: NSPoint(x: middle.x + reach, y: middle.y - reach))
				slash.lineCapStyle = .round
				NSGraphicsContext.current?.compositingOperation = .destinationOut
				slash.lineWidth = 4.5
				slash.stroke()
				NSGraphicsContext.current?.compositingOperation = .sourceOver
				color.setStroke()
				slash.lineWidth = 1.6
				slash.stroke()
			} else if count > 1 {
				// One waiting session needs no number: the bubble alone says it.
				Spinner.drawCount(count, at: NSPoint(x: rect.midX, y: rect.minY + bodyMiddle), color: .white)
			}
			return true
		}
	}

	// MARK: - Menu

	/// The running reports, for their rows in the session card.
	static func running() -> [(title: String, started: Date?)] {
		Report.all.filter(\.isRunning).map { ($0.kind.title, $0.runStarted) }
	}

	/// Builds the menu, from the top: the Slack card, the Sentry card, the session card with the status of the app, the card of the Slack
	/// response time, the usage card, one row for each report, and the app itself. The setup window holds the settings of the outputs. A flyout gets its
	/// items here too, so it needs no update of its own.
	func menuNeedsUpdate(_ menu: NSMenu) {
		guard menu === self.menu else { return }
		menu.removeAllItems()
		highlights.buttons = []
		slackRows = []
		sentryRows = []
		menu.autoenablesItems = false

		// A problem gets a clickable item above the card. The card header names the problem too.
		if let problem = HookSetup.shared.problem {
			menu.addItem(action("⚠︎ \(problem) – Open Setup …", #selector(showSetup)))
		}
		clock.tick()
		SlackReplies.shared.refreshIfStale()
		addSlackCard(to: menu)
		SentryIssues.shared.refreshIfStale()
		sentrySection.add(to: menu)
		sentryParts = nil
		syncSentry()
		addSessionCard(to: menu)
		addUsageCard(to: menu)

		menu.addItem(.separator())
		for row in reportMenus {
			row.refresh(now: clock.now)
			menu.addItem(row.item)
		}

		menu.addItem(.separator())
		let launchAtLogin = action("Launch at Login", #selector(toggleLaunchAtLogin))
		launchAtLogin.state = SMAppService.mainApp.status == .enabled ? .on : .off
		menu.addItem(launchAtLogin)
		menu.addItem(action("Setup …", #selector(showOutputs)))
		let quit = action("Quit Claude Code Pulse", #selector(quit))
		quit.keyEquivalent = "q"
		menu.addItem(quit)
	}

	/// Only the menu itself starts the clock and the watch of the right mouse button. A flyout only tells its card
	/// that it is open.
	func menuWillOpen(_ menu: NSMenu) {
		guard menu === self.menu else {
			flyoutCards.first { $0.flyout === menu }?.opened()
			return
		}
		// The user looks at the app, so the chime of each asking session starts again and the bubble loses its muted look.
		attention.restartChime()
		updateIcon()
		let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
			Task { @MainActor in
				self?.clock.tick()
				// The time of a running report is in the title of its row.
				self?.refreshReports()
			}
		}
		// The `common` modes include the one the run loop uses while a menu is open.
		RunLoop.main.add(timer, forMode: .common)
		self.timer = timer
		silenceMenu.watchRightButton()
	}

	func menuDidClose(_ menu: NSMenu) {
		guard menu === self.menu else {
			// The rows of a closed flyout take no keys.
			highlights.reset(menu)
			guard let card = flyoutCards.first(where: { $0.flyout === menu }) else { return }
			// The menu still shows the flyout while it tells that it closes. So a card without more rows loses its
			// flyout a moment later, if the flyout did not open again by then.
			let opens = card.opens
			DispatchQueue.main.async {
				if card.opens == opens { card.closed() }
			}
			return
		}
		timer?.invalidate()
		timer = nil
		silenceMenu.close()
		card.close()
		allSessions.close()
		highlights.resetAll()
		for card in flyoutCards {
			card.closed()
			card.highlight(nil)
		}
		sessionsAreCut = false
		slackIsCut = false
	}

	/// The pointer and the arrow keys highlight an item. The row of a session draws its highlight itself, a row of
	/// buttons its focus ring, and a card with a flyout its hint. Each menu tells its own highlight, so only its own
	/// rows get it.
	func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
		highlights.highlight(item, in: menu, byKey: NSApp.currentEvent?.type == .keyDown)
		if menu === self.menu { for card in flyoutCards { card.highlight(item) } }
	}

	/// Opens the chat of the session and closes the menu. An important session and a session that asks you get silent
	/// for a time.
	private func open(_ session: Session) {
		menu.cancelTracking()
		if session.isImportant || session.state == .asksYou { SessionStore.shared.silence(session.id) }
		VSCodeWindows.shared.open(session)
	}

	/// The parts of the full session card now.
	private var sessionParts: [SessionCard.Part] {
		SessionCard.parts(of: .shared, running: Self.running())
	}

	/// The parts of the short session card now, see ``SessionCard/shortParts(of:running:max:)``.
	private var shortSessionParts: [SessionCard.Part] {
		SessionCard.shortParts(of: .shared, running: Self.running())
	}

	/// Adds the session card. With more sessions than ``MenuSplit/maxSessions``, or with a silent session, the card is
	/// one item with the sessions that need you most and are not silent, and its flyout has all sessions. Else the card
	/// is a stack of items, so that the arrow keys reach each session.
	private func addSessionCard(to menu: NSMenu) {
		sessionsAreCut = shortSessionParts != sessionParts
		if sessionsAreCut {
			sessionFlyout.flyout.removeAllItems()
			allSessions.add(to: sessionFlyout.flyout)
			menu.addItem(sessionFlyout.item)
			syncSessionCard()
		} else {
			card.add(to: menu)
		}
	}

	/// Makes the session card match the sessions, their silences and the running reports, also while the menu is open.
	/// A session that gets silent leaves the cut card and the next one moves up, and a session whose silence ends comes
	/// back. A cut card that shows all its sessions now stays one item and loses its hint. The rows of a stack show
	/// their silence themselves: the stack stays a stack until the menu closes.
	private func syncSessionCard() {
		guard sessionsAreCut else { return card.sync() }
		let short = shortSessionParts
		if shortSessions.parts != short { shortSessions.parts = short }
		let silenceEnds = SessionStore.shared.silences.mapValues(\.end)
		if shortSessions.silenceEnds != silenceEnds { shortSessions.silenceEnds = silenceEnds }
		// The session with the silence choices can leave the short card, e.g. when it gets silent.
		if silenceMenu.row === sessionFlyout.item, !short.contains(where: { $0.session?.id == silenceMenu.rowID }) { silenceMenu.remove() }
		sessionFlyout.show(hasMore: short != sessionParts)
		allSessions.sync()
	}

	/// Opens or closes the silence choices of a row of the short session card, for its bell. The row has no item of its
	/// own. So the item of the card has the choices in place of its flyout, see ``FlyoutCard/replaceFlyout(with:)``.
	private func toggleSilence(of session: Session) {
		silenceMenu.toggle(on: sessionFlyout.item, rowID: session.id, target: allSessions.silenceTarget(for: session)) { [sessionFlyout] in
			sessionFlyout.replaceFlyout(with: $0)
		}
	}

	/// Makes the session card and the rows of the reports match the sessions and the reports.
	private func syncSessions() {
		syncSessionCard()
		refreshReports()
	}

	/// The title of each report row names the state of its report, and the items of its submenu follow it, see
	/// ``ReportMenu/refresh(now:)``.
	private func refreshReports() {
		for row in reportMenus { row.refresh(now: clock.now) }
	}

	/// Makes the Sentry card match its issues, also while the menu is open. The card gets new items only for other
	/// parts: the rows show their silence themselves.
	private func syncSentry() {
		guard sentrySection.anchor.menu != nil else { return }
		let parts = SentryCard.parts(of: SentryIssues.shared.state)
		guard parts != sentryParts else { return }
		sentryParts = parts
		if let row = silenceMenu.row, sentryRows.contains(where: { $0.item === row }) { silenceMenu.remove() }
		sentryRows = []
		sentrySection.replace(with: sentryItems(for: parts))
		// The old rows are in no menu now.
		highlights.prune()
	}

	/// One item for each part of the Sentry card, see ``SentryCardPart``. The arrow keys stop only at the rows. A
	/// click on a row or Return opens its issue. A right-click on a row and a press on its bell open its silence
	/// choices, see ``SilenceMenu``.
	private func sentryItems(for parts: [SentryCard.Part]) -> [NSMenuItem] {
		parts.enumerated().map { index, part in
			let focus = MenuButtonFocus()
			let view = partView(SentryCardPart(part: part, isFirst: index == 0, issues: .shared, clock: clock, focus: focus,
				open: { [weak self] in self?.openSentry($0) }, silence: { [weak self] in self?.toggleSilence(of: $0) }))
			guard case .row(let issue) = part.content else {
				// Each part has a tap. So its window lives for a press too, see ``MenuItemKeyView/pressHold``.
				let held = MenuItemKeyView(content: view)
				held.autoresizingMask = [.width]
				return viewItem(held)
			}
			let buttons = MenuButtonsItem(title: issue.title, content: view, focus: focus, main: SentryRow.openID) { [weak self] in
				[MenuKeyButton(id: SentryRow.openID, isEnabled: true) { self?.openSentry(issue.url) }]
			}
			// A ⌃-click reaches the view. The menu keeps a right-click for itself, see ``SilenceMenu/watchRightButton()``.
			buttons.rightClick = { [weak self, weak buttons] _ in
				if let buttons { self?.silenceMenu.toggle(on: buttons.item) }
			}
			sentryRows.append((buttons.item, issue))
			highlights.buttons.append(buttons)
			return buttons.item
		}
	}

	/// The view of one part of a card that is a stack of menu items, with its size.
	private func partView<Part: View>(_ part: Part) -> NSHostingView<Part> {
		let view = NSHostingView(rootView: part)
		// Measured before `sizingOptions` is empty: then the view leaves its size to the menu and measures 0. The
		// height has whole points, so that the parts touch without a gap.
		let size = view.fittingSize
		view.frame.size = NSSize(width: size.width, height: size.height.rounded(.up))
		view.sizingOptions = []
		return view
	}

	/// Opens or closes the silence choices of a row of the Sentry card, for its bell, like for a ⌃-click on the row.
	private func toggleSilence(of issue: Sentry.Issue) {
		if let row = sentryRows.first(where: { $0.issue.id == issue.id }) { silenceMenu.toggle(on: row.item) }
	}

	/// Opens the issue list of the Sentry filter or one of its issues in the browser, and closes the menu.
	private func openSentry(_ url: URL) {
		menu.cancelTracking()
		NSWorkspace.shared.open(url)
	}

	/// The usage limits of the accounts, see ``AccountUsageStore``. The card is one item with the account that VS Code
	/// uses, and its flyout has all accounts, see ``AccountUsageCard``. With a Slack token, the item also has the card
	/// of the Slack response time, left of the usage card.
	private func addUsageCard(to menu: NSMenu) {
		AccountUsageStore.shared.refreshIfStale()
		menu.addItem(usageFlyout.item)
		usageListCount = nil
		syncUsageCard()
	}

	/// Makes the usage card and its flyout match the accounts, also while the menu is open. The flyout gets a new item
	/// only for another count of accounts: a row keeps its height while its data loads.
	private func syncUsageCard() {
		guard usageFlyout.item.menu != nil else { return }
		let entries = AccountUsageStore.shared.entries
		usageFlyout.show(hasMore: AccountUsageCard.rest(entries) > 0)
		guard usageListCount != entries.count else { return }
		usageListCount = entries.count
		usageFlyout.flyout.removeAllItems()
		usageFlyout.flyout.addItem(cardItem(AccountUsageList(store: .shared, clock: clock)))
	}

	/// An item with a card that is one view. The menu sets the width, and the card keeps its height.
	private func cardItem<Card: View>(_ card: Card) -> NSMenuItem {
		// Measured before `sizingOptions` is empty: then the view leaves its size to the menu and measures 0.
		let view = NSHostingView(rootView: card)
		view.frame.size = view.fittingSize
		view.sizingOptions = []
		view.autoresizingMask = [.width]
		return viewItem(view)
	}

	/// The parts of the full Slack card now.
	private var slackParts: [SlackCard.Part] {
		SlackCard.parts(shown: SlackReplies.shared.shown, failure: SlackReplies.shared.failure)
	}

	/// The parts of the short Slack card now, see ``SlackCard/short(_:max:isSilent:)``.
	private func shortSlackParts(of parts: [SlackCard.Part]) -> [SlackCard.Part] {
		SlackCard.short(parts) { SlackReplies.shared.leavesShortCard($0) }
	}

	/// Adds the Slack card, see ``SlackCard``. With more conversations than ``MenuSplit/maxSlack``, or with a silent
	/// conversation, the card is one item with the first conversations that are not silent, and its flyout has all of them. Else the card is a stack of items, so that
	/// the arrow keys reach each conversation. Without a Slack token, the menu has no Slack card.
	private func addSlackCard(to menu: NSMenu) {
		slackSection.add(to: menu)
		guard SlackReplies.shared.hasToken else { return }
		let parts = slackParts
		slackIsCut = shortSlackParts(of: parts) != parts
		if slackIsCut {
			slackFlyout.flyout.removeAllItems()
			allSlack.add(to: slackFlyout.flyout)
			slackSection.replace(with: [slackFlyout.item])
		}
		rebuildSlack()
	}

	/// Makes the Slack card and its flyout match the conversations that show now, so that the next conversation moves
	/// up after »Done«. The menu and the flyout can be open. A cut card that shows all its conversations now stays one
	/// item and loses its hint.
	private func rebuildSlack() {
		slackRows = []
		guard SlackReplies.shared.hasToken else { return }
		let parts = slackParts
		if slackIsCut {
			let short = shortSlackParts(of: parts)
			if shortSlack.parts != short { shortSlack.parts = short }
			slackFlyout.show(hasMore: short != parts)
			allSlack.replace(with: slackItems(for: SlackCard.parts(shown: SlackReplies.shared.shown, failure: nil, rowsOnly: true), inFlyout: true))
		} else {
			slackSection.replace(with: slackItems(for: parts, inFlyout: false))
		}
		// The old rows are in no menu now.
		highlights.prune()
	}

	/// One item for each part of a Slack card, see ``SlackCardPart``. The arrow keys stop only at the rows. A click
	/// on a row opens the newest message, silences the conversation for a time and closes the menu, like a click on the
	/// row of a session. A right-click on a row and a press on its bell open its silence choices, see ``SilenceMenu``.
	/// »Done« hides the conversation until a new message comes, and the menu stays open.
	/// - Parameter inFlyout: The ← key on a row then closes the flyout, see ``MenuButtonsItem/leavesLeft``. The parts
	///   then have no border and no fill.
	private func slackItems(for parts: [SlackCard.Part], inFlyout: Bool) -> [NSMenuItem] {
		parts.enumerated().map { index, part in
			let focus = MenuButtonFocus()
			let view = partView(SlackCardPart(part: part, isFirst: index == 0, replies: .shared, clock: clock, focus: focus,
				open: { [weak self] in self?.openSlack($0) }, done: { [weak self] in self?.done($0) },
				silence: { [weak self] in self?.toggleSilence(of: $0, inShortCard: false) }, isBoxed: !inFlyout))
			guard case .row(let waiting) = part.content else {
				// Each part has the tap of a row. So its window lives for a press too, see ``MenuItemKeyView/pressHold``.
				let held = MenuItemKeyView(content: view)
				held.autoresizingMask = [.width]
				return viewItem(held)
			}
			let buttons = MenuButtonsItem(title: waiting.user, content: view, focus: focus, main: SlackReplyRow.openID) { [weak self] in
				SlackReplyRow.keyButtons(open: { self?.openSlack(waiting) }, done: { self?.done(waiting) })
			}
			buttons.leavesLeft = inFlyout
			// A ⌃-click reaches the view. The menu keeps a right-click for itself, see ``SilenceMenu/watchRightButton()``.
			buttons.rightClick = { [weak self, weak buttons] _ in
				if let buttons { self?.silenceMenu.toggle(on: buttons.item) }
			}
			slackRows.append((buttons.item, waiting))
			highlights.buttons.append(buttons)
			return buttons.item
		}
	}

	/// Opens the newest message of the conversation in Slack and closes the menu. A conversation that reminds you
	/// gets silent for a time, see ``SlackReplies/silenceForOpen(_:)``.
	private func openSlack(_ waiting: SlackWaiting) {
		menu.cancelTracking()
		SlackReplies.shared.silenceForOpen(waiting)
		SlackReplies.shared.open(waiting)
	}

	/// Hides the conversation and builds the Slack card again, so that the next conversation moves up. The menu and
	/// an open flyout stay open.
	private func done(_ waiting: SlackWaiting) {
		SlackReplies.shared.hide(waiting)
		silenceMenu.remove()
		rebuildSlack()
	}

	/// Opens or closes the silence choices of a Slack row, for its bell. A row of the stack and of the flyout has them
	/// as the submenu of its own item, like for a ⌃-click. A row of the short card has no item of its own. So the item
	/// of the card has the choices in place of its flyout, see ``FlyoutCard/replaceFlyout(with:)``.
	private func toggleSilence(of waiting: SlackWaiting, inShortCard: Bool) {
		if inShortCard {
			silenceMenu.toggle(on: slackFlyout.item, rowID: waiting.conversation, target: silenceTarget(for: waiting)) { [slackFlyout] in
				slackFlyout.replaceFlyout(with: $0)
			}
		} else if let row = slackRows.first(where: { $0.waiting.conversation == waiting.conversation }) {
			silenceMenu.toggle(on: row.item)
		}
	}

	/// What a Slack row silences: its conversation, see ``SlackReplies/silenceTarget(for:)``. After a choice, the
	/// short card follows the silence, see ``followSlackSilence()``.
	private func silenceTarget(for waiting: SlackWaiting) -> SilenceTarget {
		let target = SlackReplies.shared.silenceTarget(for: waiting)
		return SilenceTarget(kind: target.kind, end: target.end, silence: { [weak self] in
			target.silence($0)
			self?.followSlackSilence()
		}, unsilence: { [weak self] in
			target.unsilence()
			self?.followSlackSilence()
		})
	}

	/// Builds the cut Slack card again after a silence choice: a silent conversation is only in the full list, so it
	/// leaves the short card, and a conversation that is not silent now comes back. The rows of a stack show their
	/// silence themselves, and a closed menu has no cut card.
	private func followSlackSilence() {
		guard slackIsCut else { return }
		silenceMenu.remove()
		rebuildSlack()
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
