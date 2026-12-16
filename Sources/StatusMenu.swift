import AppKit
import Combine
import ServiceManagement
import SwiftUI

/// The menu bar item and its menu. AppKit instead of a SwiftUI `MenuBarExtra`, because only an `NSMenuItem` can hold
/// a custom view like ``SessionCard``. From the top, the menu has the Slack card, the Sentry card, the session card, the card of the Slack
/// response time, the usage card, one row for each report, and the items of the app. A card with more rows than its limit, or with a silent row, shows a part
/// of its rows and a fold row, and a click on the fold row shows the other rows at their places, see ``MenuSplit`` and ``FoldHint``. The cards fold again when the menu closes. The usage card shows only the account of VS Code, with all accounts in its full list next to the menu, see ``FlyoutCard``. The arrow keys stop only at
/// the enabled items: the sessions, the Slack rows, the Sentry rows, the fold rows, a card with a full list, the rows of the reports and the items
/// with an action. ⌘F shows a search field at the top, and its text filters the rows of the session card, the Slack
/// card and the Sentry card, see ``MenuSearch``.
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
	/// The search field of ⌘F. Its text filters the rows of the cards.
	private lazy var search = MenuSearch { [weak self] in self?.applySearch() }
	/// The session card: one item for each part. It hides the silent sessions and the sessions above its limit, and
	/// its fold row shows them.
	private lazy var card = SessionCardItems(store: .shared, setup: .shared, clock: clock, running: { Self.running() },
		silenceMenu: silenceMenu, open: { [weak self] in self?.open($0) }, folds: true)
	/// Whether the Slack card shows its hidden conversations.
	private let slackFold = FoldState()
	/// The fold row of the Slack card in the menu, with its part.
	private var slackFoldItem: (item: NSMenuItem, part: SlackCard.Part)?
	/// The Slack card in the menu.
	private let slackSection = MenuSection()
	/// Whether the menu highlights the usage card.
	private let usageModel = AccountUsageCardModel()
	/// The card of the Slack response time: the waits for the user, and in its flyout the waits for each colleague, see
	/// ``SlackColleagues``.
	private lazy var responseFlyout = FlyoutCard(title: SlackResponseCard.title) { [clock, responseModel] in
		SlackResponseItem(replies: .shared, clock: clock, model: responseModel)
	}
	/// Whether the menu highlights the card of the Slack response time.
	private let responseModel = SlackResponseItemModel()
	/// The usage card: the account that VS Code uses, and all accounts in its flyout.
	private lazy var usageFlyout = FlyoutCard(title: "Usage") { [usageModel, clock, weak self] in
		AccountUsageCard(store: .shared, clock: clock, model: usageModel, openSetup: {
			self?.menu.cancelTracking()
			SetupWindow.show(tab: .accounts)
		}, openUsage: {
			self?.menu.cancelTracking()
			NSWorkspace.shared.open(AccountUsageCard.usageURL)
		})
	}
	/// The accounts in the flyout of the usage card: for each one, whether it has a limit of 5 hours. Such a row is
	/// higher.
	private var usageListRows: [Bool]?
	/// The bar of the work goal, and in its flyout the view that explains it, see ``WorkGoalDetail``.
	private lazy var workGoalFlyout = FlyoutCard(title: WorkGoalDetail.title) { [clock] in
		WorkGoalBar(store: .shared, clock: clock)
	}
	private var flyoutCards: [FlyoutCard] { [workGoalFlyout, responseFlyout, usageFlyout] }
	/// The row of each report, see ``ReportMenu``.
	private lazy var reportMenus = Report.all.map { ReportMenu(report: $0) }
	/// The card with the issues of the Sentry filter, see ``SentryCard``.
	private let sentrySection = MenuSection()
	/// The parts of the Sentry card in the menu, see ``SentryCard/parts(of:)``.
	private var sentryParts: [SentryCard.Part]?
	/// Whether the Sentry card shows its silent issues.
	private let sentryFold = FoldState()
	/// The fold row of the Sentry card in the menu, with its part.
	private var sentryFoldItem: (item: NSMenuItem, part: SentryCard.Part)?
	/// The items of the issues of the Sentry card in the menu.
	private var sentryRows: [(item: NSMenuItem, issue: Sentry.Issue)] = []
	/// The Slack rows of the open menu that have silence choices, with their conversations.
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
		usageFlyout.onHighlight = { [usageModel] in usageModel.isMoreHighlighted = $0 }
		responseFlyout.onHighlight = { [responseModel] in responseModel.isHighlighted = $0 }
		MenuSearch.active = search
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
			SentryIssues.shared.objectWillChange.eraseToAnyPublisher(),
			WorkGoalStore.shared.objectWillChange.eraseToAnyPublisher()]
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

	/// The blur of the icon at the work goal, see ``WorkGoal/isReached(_:)``. The numbers are not readable with it.
	private static let goalBlur: CIFilter = {
		let filter = CIFilter(name: "CIGaussianBlur")!
		filter.setValue(2, forKey: kCIInputRadiusKey)
		return filter
	}()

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
		// At the work goal, the full icon is blurred: the image, the wave and the bubble.
		let isBlurred = WorkGoal.isReached(WorkGoalStore.shared.days(at: Date()))
		if isBlurred != !button.contentFilters.isEmpty { button.contentFilters = isBlurred ? [Self.goalBlur] : [] }
		let hasProblem = HookSetup.shared.hasProblem
		let simulation = LightSimulation.shared
		// Only the rows of the short cards change the icon. A row that only an expanded card shows does not change it,
		// but a working session, which is always behind the fold row, moves the wave and counts in its number.
		let askingSessions = SessionStore.shared.asking
		var asking = hasProblem ? 0 : askingSessions.count
		attention.track(asking: Set(askingSessions.map(\.id)))
		// The user works with a session, so the chime of each asking session starts again.
		attention.restartChime(afterInteraction: SessionStore.shared.lastInteraction)
		if simulation.waiting { asking = max(asking, 1) }
		let slackInBubble = max(SlackReplies.shared.unsilenced.count, simulation.slack ? 1 : 0)
		let waiting = asking + (SettingsKey.isOn(SettingsKey.slackInBubble) ? slackInBubble : 0)
		let runningReports = Report.all.filter(\.isRunning).count
		let workingSessions = hasProblem ? 0 : SessionStore.shared.workingCount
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
		// Muted: the chime of each asking session is over, and no other sound repeats. The bubble is then gray, like in
		// silent mode.
		let isMuted = held == nil && attention.isChimeOver()
		// A sound tells the start of the muted look. The sound of what waits for you has priority.
		if attention.endsChime(), isMuted { AttentionBubble.playSound(AttentionBubble.muteSound) }
		// The bubble is centered vertically, so its frame is the same with and without a flipped y axis.
		let bubbleSize = Self.bubble(count: 1).size
		let bubbleFrame = imageFrame.flatMap { frame in
			layout.bubbleX.map { NSRect(x: frame.minX + $0, y: frame.midY - bubbleSize.height / 2, width: bubbleSize.width, height: bubbleSize.height) }
		}
		// Each session of the bubble rings it, with its sound. Slack does not ring it: a Slack message has its own sound.
		attention.show(count: layout.waiting, tint: isSilent || isMuted ? Self.silentBubbleColor(isDark: isDark) : nil,
			rings: asking > 0 && (store.ringsBubble || simulation.waiting),
			image: { Self.bubble(count: layout.waiting, color: $0) }, in: bubbleFrame)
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

	/// The color of the bubble in silent mode, and of the muted bubble, whose sound is over, see
	/// ``AttentionBubble/chimeLimit``: dark gray, so that the white number stays readable. A dark menu bar gets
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
	/// tail hangs below.
	static func bubble(count: Int, color: NSColor = .systemOrange) -> NSImage {
		let configuration = NSImage.SymbolConfiguration(pointSize: NSFont.menuBarFont(ofSize: 0).pointSize + 4, weight: .regular)
			.applying(NSImage.SymbolConfiguration(paletteColors: [color]))
		guard let bubble = NSImage(systemSymbolName: "bubble.left.fill", accessibilityDescription: "\(count) asking")?.withSymbolConfiguration(configuration) else { return NSImage() }
		let bodyMiddle = bubble.size.height * 0.58
		let size = NSSize(width: bubble.size.width, height: (bodyMiddle * 2).rounded(.up))
		return NSImage(size: size, flipped: false) { rect in
			bubble.draw(in: NSRect(origin: rect.origin, size: bubble.size))
			if count > 1 {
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

	/// Builds the menu, from the top: the work goal, the Slack card, the row of the morning overview, the Sentry card, the session card with the status of the app, the card of the Slack
	/// response time, the usage card, one row for each other report, and the app itself. The setup window holds the settings of the outputs. A flyout gets its
	/// items here too, so it needs no update of its own.
	func menuNeedsUpdate(_ menu: NSMenu) {
		guard menu === self.menu else { return }
		menu.removeAllItems()
		highlights.buttons = []
		slackRows = []
		sentryRows = []
		menu.autoenablesItems = false
		search.add(to: menu)

		// A problem gets a clickable item above the card. The card header names the problem too.
		if let problem = HookSetup.shared.problem {
			let item = action("\(problem) – Open Setup …", #selector(showSetup))
			item.image = Self.symbol("exclamationmark.triangle.fill")
			menu.addItem(item)
		}
		clock.tick()
		addWorkGoal(to: menu)
		SlackReplies.shared.refreshIfStale()
		addSlackCard(to: menu)
		for row in reportMenus where row.report === Report.morningOverview {
			row.refresh(now: clock.now)
			menu.addItem(row.item)
		}
		SentryIssues.shared.refreshIfStale()
		sentrySection.add(to: menu)
		sentryParts = nil
		syncSentry()
		addSessionCard(to: menu)
		addResponseCard(to: menu)
		addUsageCard(to: menu)

		menu.addItem(.separator())
		for row in reportMenus where row.report !== Report.morningOverview {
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
		search.close()
		card.close()
		highlights.resetAll()
		for card in flyoutCards {
			card.closed()
			card.highlight(nil)
		}
		slackFold.isExpanded = false
		sentryFold.isExpanded = false
	}

	/// The pointer and the arrow keys highlight an item. The row of a session draws its highlight itself, a row of
	/// buttons its focus ring, and a card with a flyout its hint. Each menu tells its own highlight, so only its own
	/// rows get it.
	func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
		highlights.highlight(item, in: menu, byKey: NSApp.currentEvent?.type == .keyDown)
		guard menu === self.menu else { return }
		for card in flyoutCards { card.highlight(item) }
		search.highlightChanged()
	}

	/// Makes the cards match the text of the search. With a text, each card shows the rows that fit it, also the
	/// silent ones and the ones behind a fold row. A Slack conversation that is done and a session that the user
	/// removed from the card stay out.
	private func applySearch() {
		silenceMenu.remove()
		card.query = search.query
		card.sync()
		rebuildSlack()
		syncSentry()
	}

	/// Opens the chat of the session and closes the menu. An important session and a session that asks you get silent
	/// for a time.
	private func open(_ session: Session) {
		menu.cancelTracking()
		if session.isImportant || session.state == .asksYou { SessionStore.shared.silence(session.id) }
		VSCodeWindows.shared.open(session)
	}

	/// Adds the session card: a stack of items, so that the arrow keys reach each session. With more sessions than
	/// ``MenuSplit/maxSessions``, or with a silent session, the card shows the sessions that need you most and are not
	/// silent, and its fold row shows the others, see ``SessionCardItems``.
	private func addSessionCard(to menu: NSMenu) {
		card.add(to: menu)
	}

	/// Makes the session card match the sessions, their silences and the running reports, also while the menu is open.
	/// A session that gets silent leaves the card that is not expanded and the next one moves up, and a session whose
	/// silence ends comes back.
	private func syncSessionCard() {
		card.sync()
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

	/// The parts of the Sentry card now. Only the expanded card shows a silent issue.
	private var sentryPartsNow: [SentryCard.Part] {
		if !search.query.isEmpty, case .list(let list) = SentryIssues.shared.state { return SentryCard.found(list, query: search.query) }
		return SentryCard.parts(of: SentryIssues.shared.state, isExpanded: sentryFold.isExpanded) { SentryIssues.shared.silenceEnd(of: $0) != nil }
	}

	/// Makes the Sentry card match its issues and their silences, also while the menu is open. The card gets new items
	/// only for other parts. An issue that gets silent leaves the card that is not expanded.
	/// - Parameter keepsFold: The fold row then keeps its item, so the menu keeps its highlight on it.
	private func syncSentry(keepsFold: Bool = false) {
		guard sentrySection.anchor.menu != nil else { return }
		let parts = sentryPartsNow
		guard parts != sentryParts else { return }
		sentryParts = parts
		if let row = silenceMenu.row, sentryRows.contains(where: { $0.item === row }) { silenceMenu.remove() }
		sentryRows = []
		let fold = keepsFold ? sentryFoldItem : nil
		sentryFoldItem = nil
		sentrySection.replace(with: sentryItems(for: parts, fold: fold))
		// The old rows are in no menu now.
		highlights.prune()
	}

	/// Shows or hides the silent issues of the Sentry card.
	private func toggleSentryFold() {
		sentryFold.isExpanded.toggle()
		syncSentry(keepsFold: true)
	}

	/// One item for each part of the Sentry card, see ``SentryCardPart``. The arrow keys stop only at the rows and at
	/// the fold row. A click on a row or Return opens its issue. A right-click on a row and a press on its bell open
	/// its silence choices, see ``SilenceMenu``. A click on the fold row or Return shows or hides the silent issues.
	/// - Parameter fold: The item of the fold row of the card until now. The same fold row keeps it.
	private func sentryItems(for parts: [SentryCard.Part], fold: (item: NSMenuItem, part: SentryCard.Part)?) -> [NSMenuItem] {
		parts.enumerated().map { index, part in
			let focus = MenuButtonFocus()
			let view = { [weak self, clock, sentryFold] in
				self?.partView(SentryCardPart(part: part, isFirst: index == 0, issues: .shared, clock: clock, focus: focus, fold: sentryFold,
					open: { self?.openSentry($0) }, silence: { self?.toggleSilence(of: $0) }, toggleFold: { self?.toggleSentryFold() }))
			}
			if part.isFold {
				let item = fold.flatMap { $0.part == part ? $0.item : nil }
					?? foldItem(view() ?? NSView(), focus: focus) { [weak self] in self?.toggleSentryFold() }
				sentryFoldItem = (item, part)
				return item
			}
			guard let view = view() else { return NSMenuItem() }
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

	/// The item of the fold row of a card that is a stack of menu items, see ``FoldRow``. The arrow keys stop at it,
	/// and Return calls `toggle`.
	/// - Parameter content: The view of the row. It follows the ``FoldState`` of its card.
	private func foldItem(_ content: NSView, focus: MenuButtonFocus, toggle: @escaping @MainActor () -> Void) -> NSMenuItem {
		let buttons = MenuButtonsItem(title: "", content: content, focus: focus, main: FoldHint.buttonID) {
			[MenuKeyButton(id: FoldHint.buttonID, isEnabled: true, press: toggle)]
		}
		highlights.buttons.append(buttons)
		return buttons.item
	}

	/// The width of the views of the open menu, or `nil` for a closed menu. The menu gives each view its own width.
	private var shownWidth: CGFloat? {
		menu.items.lazy.compactMap(\.view).first { $0.window != nil }?.frame.width
	}

	/// The view of one part of a card that is a stack of menu items, with its size.
	private func partView<Part: View>(_ part: Part) -> NSHostingView<Part> {
		let view = NSHostingView(rootView: part)
		// Measured before `sizingOptions` is empty: then the view leaves its size to the menu and measures 0. The
		// height has whole points, so that the parts touch without a gap.
		let size = view.fittingSize
		// A part that comes later gets the width of the open menu, so that it does not reach beyond the menu. A
		// closed menu did not set the width of its views, so the part gets the width that it needs.
		view.frame.size = NSSize(width: shownWidth ?? size.width, height: size.height.rounded(.up))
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

	/// The card of the Slack response time, only with a Slack token, see ``SlackResponseCard``. Its flyout has one card
	/// for each colleague, see ``SlackColleagueCard``.
	private func addResponseCard(to menu: NSMenu) {
		guard SlackReplies.shared.hasToken else { return }
		menu.addItem(responseFlyout.item)
		responseFlyout.show(hasMore: true)
		responseFlyout.flyout.removeAllItems()
		for name in SlackColleagues.names {
			// Each card has a button. So its window lives for a press too, see ``MenuItemKeyView/pressHold``.
			let held = MenuItemKeyView(content: partView(SlackColleagueCard(store: .shared, replies: .shared, clock: clock, name: name)))
			held.autoresizingMask = [.width]
			responseFlyout.flyout.addItem(viewItem(held))
		}
	}

	/// The work of the last 7 days, see ``WorkGoalBar``. Without a login for Dr. Plano, an item that opens the setup.
	private func addWorkGoal(to menu: NSMenu) {
		let store = WorkGoalStore.shared
		guard store.hasLogin else {
			menu.addItem(action("Work Goal – Set Up Dr. Plano …", #selector(showWorkGoalSetup)))
			return
		}
		store.refreshToday()
		store.refreshIfStale(isOpen: true)
		menu.addItem(workGoalFlyout.item)
		workGoalFlyout.show(hasMore: true)
		workGoalFlyout.flyout.removeAllItems()
		workGoalFlyout.flyout.addItem(cardItem(WorkGoalDetail(store: store, clock: clock)))
	}

	/// The usage limits of the accounts, see ``AccountUsageStore``. The card is one item with the account that VS Code
	/// uses, and its flyout has all accounts, see ``AccountUsageCard``.
	private func addUsageCard(to menu: NSMenu) {
		AccountUsageStore.shared.refreshIfStale()
		menu.addItem(usageFlyout.item)
		usageListRows = nil
		syncUsageCard()
	}

	/// Makes the usage card and its flyout match the accounts, also while the menu is open. The flyout gets a new item
	/// only for another count of accounts or another height of a row: a row keeps its height while its data loads.
	private func syncUsageCard() {
		guard usageFlyout.item.menu != nil else { return }
		let entries = AccountUsageStore.shared.entries
		usageFlyout.show(hasMore: AccountUsageCard.rest(entries) > 0)
		let rows = entries.map { $0.usage?.fiveHour != nil }
		guard usageListRows != rows else { return }
		usageListRows = rows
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

	/// The parts of the Slack card now, see ``SlackCard/folded(_:isExpanded:max:isSilent:)``.
	private var slackParts: [SlackCard.Part] {
		if !search.query.isEmpty { return SlackCard.found(SlackReplies.shared.shown, query: search.query) }
		return SlackCard.folded(SlackCard.parts(shown: SlackReplies.shared.shown, failure: SlackReplies.shared.failure), isExpanded: slackFold.isExpanded) {
			SlackReplies.shared.leavesShortCard($0)
		}
	}

	/// Adds the Slack card, see ``SlackCard``: a stack of items, so that the arrow keys reach each conversation. With
	/// more conversations than ``MenuSplit/maxSlack``, or with a silent conversation, the card shows the first
	/// conversations that are not silent, and its fold row shows all of them. Without a Slack token, the menu has no
	/// Slack card.
	private func addSlackCard(to menu: NSMenu) {
		slackSection.add(to: menu)
		rebuildSlack()
	}

	/// Makes the Slack card match the conversations that show now, so that the next conversation moves up after
	/// »Done«. The menu can be open.
	/// - Parameter keepsFold: The fold row then keeps its item, so the menu keeps its highlight on it.
	private func rebuildSlack(keepsFold: Bool = false) {
		slackRows = []
		let fold = keepsFold ? slackFoldItem : nil
		slackFoldItem = nil
		guard SlackReplies.shared.hasToken else { return }
		slackSection.replace(with: slackItems(for: slackParts, fold: fold))
		// The old rows are in no menu now.
		highlights.prune()
	}

	/// Shows or hides the hidden conversations of the Slack card.
	private func toggleSlackFold() {
		slackFold.isExpanded.toggle()
		if let row = silenceMenu.row, slackRows.contains(where: { $0.item === row }) { silenceMenu.remove() }
		rebuildSlack(keepsFold: true)
	}

	/// One item for each part of a Slack card, see ``SlackCardPart``. The arrow keys stop only at the rows. A click
	/// on a row opens the newest message and silences the conversation for a time, and the menu stays open. A right-click on a row and a press on its bell open its silence choices, see ``SilenceMenu``.
	/// »Done« hides the conversation until a new message comes, and the menu stays open. A click on the fold row or
	/// Return shows or hides the hidden conversations.
	/// - Parameter fold: The item of the fold row of the card until now. The same fold row keeps it.
	private func slackItems(for parts: [SlackCard.Part], fold: (item: NSMenuItem, part: SlackCard.Part)? = nil) -> [NSMenuItem] {
		parts.enumerated().map { index, part in
			let focus = MenuButtonFocus()
			let view = { [weak self, clock, slackFold] in
				self?.partView(SlackCardPart(part: part, isFirst: index == 0, replies: .shared, clock: clock, focus: focus, fold: slackFold,
					open: { self?.openSlack($0) }, done: { self?.done($0) }, silence: { self?.toggleSilence(of: $0) },
					toggleFold: { self?.toggleSlackFold() }))
			}
			if part.isFold {
				let item = fold.flatMap { $0.part == part ? $0.item : nil }
					?? foldItem(view() ?? NSView(), focus: focus) { [weak self] in self?.toggleSlackFold() }
				slackFoldItem = (item, part)
				return item
			}
			guard let view = view() else { return NSMenuItem() }
			guard case .row(let waiting) = part.content else {
				// Each part has the tap of a row. So its window lives for a press too, see ``MenuItemKeyView/pressHold``.
				let held = MenuItemKeyView(content: view)
				held.autoresizingMask = [.width]
				return viewItem(held)
			}
			let buttons = MenuButtonsItem(title: waiting.user, content: view, focus: focus, main: SlackReplyRow.openID) { [weak self] in
				SlackReplyRow.keyButtons(open: { self?.openSlack(waiting) }, done: { self?.done(waiting) })
			}
			// A ⌃-click reaches the view. The menu keeps a right-click for itself, see ``SilenceMenu/watchRightButton()``.
			buttons.rightClick = { [weak self, weak buttons] _ in
				if let buttons { self?.silenceMenu.toggle(on: buttons.item) }
			}
			slackRows.append((buttons.item, waiting))
			highlights.buttons.append(buttons)
			return buttons.item
		}
	}

	/// Opens the newest message of the conversation in Slack. The menu stays open, so that you can open the next
	/// message. A conversation that reminds you gets silent for a time, see ``SlackReplies/silenceForOpen(_:)``, and
	/// the card follows the silence.
	private func openSlack(_ waiting: SlackWaiting) {
		SlackReplies.shared.silenceForOpen(waiting)
		SlackReplies.shared.open(waiting)
		followSlackSilence()
	}

	/// Hides the conversation and builds the Slack card again, so that the next conversation moves up. The menu
	/// stays open.
	private func done(_ waiting: SlackWaiting) {
		SlackReplies.shared.hide(waiting)
		silenceMenu.remove()
		rebuildSlack()
	}

	/// Opens or closes the silence choices of a Slack row, for its bell, like for a ⌃-click on the row.
	private func toggleSilence(of waiting: SlackWaiting) {
		if let row = slackRows.first(where: { $0.waiting.conversation == waiting.conversation }) { silenceMenu.toggle(on: row.item) }
	}

	/// What a Slack row silences: its conversation, see ``SlackReplies/silenceTarget(for:)``. After a choice, the
	/// card follows the silence, see ``followSlackSilence()``.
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

	/// Builds the Slack card again after a silence choice: a silent conversation leaves the card that is not expanded, and
	/// a conversation that is not silent now comes back.
	private func followSlackSilence() {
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

	@objc private func showWorkGoalSetup() {
		SetupWindow.show(tab: .workGoal)
	}

	@objc private func showOutputs() {
		SetupWindow.show(tab: .outputs)
	}

	@objc private func quit() {
		NSApp.terminate(nil)
	}
}
