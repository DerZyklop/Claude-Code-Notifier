import SwiftUI

/// Ticks every second while the menu is open, for the running times in ``SessionCard``.
@MainActor
final class MenuClock: ObservableObject {
	@Published private(set) var now = Date()

	func tick() {
		now = Date()
	}
}

/// The sessions in the menu: a bordered card with a header and one row per session. The header names a problem of
/// the setup on the right. With sessions of more than one project, a subheadline names the project above its sessions. On hover, a check box at the end of the row marks the session as important, see ``Session/holdsRing``. The check box of an important session always shows. A click on a row opens the chat of the session in VS Code, and silences an important session or a session that asks you for a time, see ``SessionStore/silence(_:for:)``. A right-click on a row opens a submenu with the silence choices of the session, see ``SilenceMenu``. On hover, a bell takes the place of the state icon and opens them too, see ``SilenceIcon``. Each row has a wave between its texts, see ``RowWave``: green while the session works, purple for a report, else still.
/// The card is a stack of menu items, one for each ``Part``, so that the arrow keys reach each session, see
/// ``SessionCardItems``. This view shows the part at one place of the stack. A card with more sessions than
/// ``MenuSplit/maxSessions``, or with a silent session, shows the sessions that need you most and are not silent, and
/// a fold row, see ``short(_:order:max:isSilent:)`` and ``FoldHint``. A click on the fold row shows all
/// sessions, see ``foldedParts(of:running:isExpanded:max:now:)``.
struct SessionCard: View {
	@ObservedObject var model: SessionCardModel
	/// The place of the part in ``SessionCardModel/parts``.
	let slot: Int
	@ObservedObject var setup: HookSetup
	@ObservedObject var clock: MenuClock
	/// Opens the chat of the session, see ``VSCodeWindows/open(_:)``.
	var open: (Session) -> Void = { _ in }
	/// Marks the session as important or removes the mark, see ``SessionStore/toggleImportant(_:)``.
	var toggleImportant: (Session) -> Void = { _ in }
	/// Opens or closes the silence choices of the session, for the bell of its row.
	var silence: (Session) -> Void = { _ in }
	/// Shows or hides the hidden sessions, for the fold row.
	var toggleFold: () -> Void = {}
	/// Without it, the part has no border and no fill, see ``cardPart(isFirst:isLast:isBoxed:)``.
	var isBoxed = true
	/// Whether the pointer is on the menu item.
	@State private var isHovered = false

	/// One menu item of the card.
	struct Part: Equatable {
		enum Content: Equatable {
			case header
			/// A running report.
			case report(title: String, started: Date?)
			/// The text in place of the rows, without sessions and reports.
			case empty(hasHidden: Bool)
			case headline(project: String, isFirst: Bool)
			case session(Session)
			/// The fold row of a cut card: the count of the sessions that the card hides.
			case more(Int)
		}

		var content: Content
		/// A line above the part, between two rows.
		var hasDivider = false
		/// The last part has the bottom edge of the card.
		var isLast = false

		var session: Session? {
			if case .session(let session) = content { session } else { nil }
		}

		var isFold: Bool {
			if case .more = content { true } else { false }
		}

		/// Whether the part is a row of a session or of a report. Only below such a row, a session has a line above it.
		var isLined: Bool {
			switch content {
			case .session, .report: true
			default: false
			}
		}

		/// Whether the view of the part is as high as the one of `other`.
		func hasHeight(of other: Part) -> Bool {
			guard hasDivider == other.hasDivider, isLast == other.isLast else { return false }
			switch (content, other.content) {
			case (.header, .header), (.report, .report), (.empty, .empty), (.session, .session), (.more, .more): return true
			case (.headline(_, let isFirst), .headline(_, let otherIsFirst)): return isFirst == otherIsFirst
			default: return false
			}
		}
	}

	/// The parts of the card from the top: the header, the running reports, then the sessions by ``groups(_:)``.
	/// `running` has the title and the start of each running report.
	/// - Parameter hasHeader: Without it, the first row is the top of the card.
	static func parts(sessions: [Session], running: [(title: String, started: Date?)] = [],
		hasHidden: Bool = false, hasHeader: Bool = true) -> [Part] {
		var parts = hasHeader ? [Part(content: .header)] : []
		for (index, report) in running.enumerated() {
			parts.append(Part(content: .report(title: report.title, started: report.started), hasDivider: index > 0))
		}
		if sessions.isEmpty && running.isEmpty { parts.append(Part(content: .empty(hasHidden: hasHidden))) }
		let groups = groups(sessions)
		// The line between the reports and the sessions.
		var needsDivider = !running.isEmpty
		for group in groups {
			if groups.count > 1 {
				let isFirst = group.project == groups.first?.project && running.isEmpty
				parts.append(Part(content: .headline(project: group.project, isFirst: isFirst), hasDivider: needsDivider))
				needsDivider = false
			}
			for (index, session) in group.sessions.enumerated() {
				parts.append(Part(content: .session(session), hasDivider: index > 0 || needsDivider))
				needsDivider = false
			}
		}
		if !parts.isEmpty { parts[parts.count - 1].isLast = true }
		return parts
	}

	/// The parts of the card for the sessions of `store`, see ``parts(sessions:running:hasHidden:hasHeader:)``.
	@MainActor
	static func parts(of store: SessionStore, running: [(title: String, started: Date?)] = [], hasHeader: Bool = true) -> [Part] {
		parts(sessions: store.sortedSessions, running: running, hasHidden: !store.hiddenStates.isEmpty,
			hasHeader: hasHeader)
	}

	/// `parts` as the short card: the first `max` sessions of `order` that are not silent and do not work, and the fold
	/// row with the count of the others, see ``MenuSplit/short(_:max:keeps:)``. The sessions keep their place in the
	/// card, whatever their project is. A silent session shows only in the expanded card, see
	/// ``Silence/leavesShortCard(at:)``, and a working session too. An important session that does not work always stays,
	/// also a silent one and also above `max`, see ``Session/staysInShortCard``. An important session that works is like
	/// each other working session. A card without a session and without a report has the text of a card whose sessions
	/// do not show. Parts without a session that goes and with `max` sessions or fewer stay as they are.
	/// - Parameter order: The sessions of `parts`, the ones that need the user most first.
	static func short(_ parts: [Part], order: [Session], max: Int = MenuSplit.maxSessions, isSilent: (Session) -> Bool) -> [Part] {
		let hasFolded = parts.contains { part in part.session.map { isFolded($0, isSilent: isSilent) } == true }
		guard hasFolded || MenuSplit.rest(of: parts, max: max) > 0 else { return parts }
		let first = Set(self.first(of: order, max: max, isSilent: isSilent).map(\.id))
		// A limit of 0 lets the rule decide for each row.
		var short = MenuSplit.short(parts, max: 0) { part in
			part.session.map { first.contains($0.id) } == true
		}
		// A session has a line above it only below another row.
		for index in short.indices where short[index].session != nil {
			short[index].hasDivider = index > 0 && short[index - 1].isLined
		}
		if !short.contains(where: \.isLined) { short.insert(Part(content: .empty(hasHidden: true)), at: short.count - 1) }
		return short
	}

	/// Whether the short card always leaves the session out: it works, or it is silent and not an important session
	/// that does not work.
	static func isFolded(_ session: Session, isSilent: (Session) -> Bool) -> Bool {
		!session.staysInShortCard && (session.shownState == .working || isSilent(session))
	}

	/// The sessions of the short card: each important session of `order` that does not work, then the first ones that
	/// are not silent and do not work, up to `max` sessions. Only they change the icon of the menu bar, see
	/// ``SessionStore/firstSessions``.
	static func first(of order: [Session], max: Int = MenuSplit.maxSessions, isSilent: (Session) -> Bool) -> [Session] {
		// The important sessions that do not work take their places first.
		let important = order.filter(\.staysInShortCard)
		return important + order.filter { !$0.staysInShortCard && !isFolded($0, isSilent: isSilent) }
			.prefix(Swift.max(0, max - important.count))
	}

	/// The parts of the short card for the sessions of `store`, see ``short(_:order:max:isSilent:)``. The sessions that
	/// need you most stay: the first ones of ``shortOrder(of:)`` without a silence and without work, see ``SessionStore/silences``, and
	/// each important session that does not work. A session whose silence ends in less than ``MenuSplit/shortSilence`` counts as not
	/// silent.
	@MainActor
	static func shortParts(of store: SessionStore, running: [(title: String, started: Date?)] = [], max: Int = MenuSplit.maxSessions,
		now: Date = Date()) -> [Part] {
		short(parts(of: store, running: running), order: shortOrder(of: store.sortedSessions), max: max) {
			store.silences[$0.id]?.leavesShortCard(at: now) == true
		}
	}

	/// The parts of the card with its fold row for the sessions of `store`, see ``shortParts(of:running:max:now:)``.
	/// The card that is not expanded is the short card. The expanded card is the full card, with each session at its
	/// place below the subheadline of its project, and the fold row as its last part.
	@MainActor
	static func foldedParts(of store: SessionStore, running: [(title: String, started: Date?)] = [], isExpanded: Bool,
		max: Int = MenuSplit.maxSessions, now: Date = Date()) -> [Part] {
		let short = shortParts(of: store, running: running, max: max, now: now)
		guard isExpanded, let fold = short.last, fold.isFold else { return short }
		var all = parts(of: store, running: running)
		for index in all.indices { all[index].isLast = false }
		return all + [fold]
	}

	/// The parts of the card for a search: each session of `store` whose name or project fits `query`, also a silent
	/// or a working one, and each running report whose title fits. A session that the user removed from the card stays
	/// out. The card has no fold row then.
	@MainActor
	static func foundParts(of store: SessionStore, running: [(title: String, started: Date?)] = [], query: String) -> [Part] {
		let found = store.sortedSessions.filter { MenuSearch.matches(query, in: [$0.name, $0.project]) }
		return parts(sessions: found, running: running.filter { MenuSearch.matches(query, in: [$0.title]) }, hasHidden: true)
	}

	/// The order in which the sessions get a place in the short card: the important ones that do not work, then the ones that wait
	/// for you. The working ones come last and get no place. Each group keeps the order of `sessions`.
	static func shortOrder(of sessions: [Session]) -> [Session] {
		let rank = { (session: Session) in session.staysInShortCard ? 0 : session.shownState == .working ? 2 : 1 }
		return sessions.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
	}

	var body: some View {
		// An item that the menu removes next has no part.
		if model.parts.indices.contains(slot) {
			let part = model.parts[slot]
			VStack(spacing: 0) {
				if part.hasDivider { Divider().padding(.horizontal, Space.s) }
				content(part.content)
			}
			.cardPart(isFirst: slot == 0, isLast: part.isLast, isBoxed: isBoxed)
			// The menu highlights the full item, so the full item takes the click.
			.contentShape(Rectangle())
			.onTapGesture {
				if let session = part.session { open(session) } else if part.isFold { toggleFold() }
			}
			.onHover { isHovered = $0 }
		}
	}

	@ViewBuilder
	private func content(_ content: Part.Content) -> some View {
		switch content {
		case .header:
			header
		case .report(let title, let started):
			reportRow(title: title, started: started)
		case .empty(let hasHidden):
			Text(hasHidden ? "No sessions to show" : "No Claude Code sessions yet").cardText()
		case .headline(let project, let isFirst):
			projectHeadline(project, isFirst: isFirst)
		case .session(let session):
			row(session)
		case .more(let count):
			FoldHint(count: count, isExpanded: model.isExpanded, isHighlighted: isHighlighted)
		}
	}

	private var header: some View {
		HStack(spacing: Space.xs) {
			Text("Claude Sessions").cardTitle()
			if SilentMode.isOn(at: clock.now) { silentMode }
			Spacer(minLength: 16)
			// The setup window names the port. The header only names a problem.
			if let problem = setup.problem { FailureLabel(text: problem) }
		}
		.cardHeader()
	}

	/// The sessions by ``Session/project``, the groups in the order of the alphabet. Each group keeps the order of
	/// `sessions`.
	static func groups(_ sessions: [Session]) -> [(project: String, sessions: [Session])] {
		var groups: [(project: String, sessions: [Session])] = []
		for session in sessions {
			if let index = groups.firstIndex(where: { $0.project == session.project }) {
				groups[index].sessions.append(session)
			} else {
				groups.append((session.project, [session]))
			}
		}
		return groups.sorted { $0.project.localizedStandardCompare($1.project) == .orderedAscending }
	}

	/// Small like the header. Below the header or a row, it gets more space above.
	private func projectHeadline(_ project: String, isFirst: Bool) -> some View {
		Text(project)
			.font(Typo.smallStrong)
			.foregroundStyle(.secondary)
			.lineLimit(1)
			.truncationMode(.tail)
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(.horizontal, Space.s)
			.padding(.top, isFirst ? Space.xxs : Space.s)
			.padding(.bottom, Space.xxs)
	}

	/// Whether the row of a session shows the highlight. The menu highlights the item for the pointer and for the arrow
	/// keys. A press of the mouse removes that highlight, so the pointer alone counts while the menu highlights no item.
	private var isHighlighted: Bool {
		model.highlightedSlot == slot || isHovered && !model.hasHighlight
	}

	private func row(_ session: Session) -> some View {
		let isSilent = model.silenceEnds[session.id] != nil
		return HStack(alignment: .center, spacing: Space.s) {
			// Not while the arrow keys highlight another item.
			SilenceIcon(kind: .session, end: model.silenceEnds[session.id], isButton: isHovered && isHighlighted, toggle: { silence(session) }) {
				stateIcon(session).silentLook(isSilent)
			}
			// The name gets its room before the wave, and is the only part of the row that gets shorter.
			Text(session.name)
				.help(session.project)
				.cardRowTitle()
				.silentLook(isSilent)
			wave(color: session.shownState == .working ? Spinner.color : nil)
			if !session.agents.isEmpty { agentCount(session.agents.count) }
			// Only a silent session shows the bell and the time until its silence ends here.
			if let end = model.silenceEnds[session.id] {
				SilenceBell(kind: .session, end: end, now: clock.now, isButton: isHovered && isHighlighted) { silence(session) }
			}
			Text("\(Image(systemName: Self.timeSymbol(session))) \(Self.elapsed(from: session.interacted ?? session.started, to: clock.now))")
				.cardRowValue()
				.fixedSize()
				.menuTooltip(Self.timeTooltip(session, now: clock.now), alignment: .trailing)
			// The check box keeps its place in each row, so the bell and the time do not move on hover.
			let showsImportant = session.isImportant || isHovered && isHighlighted
			importantButton(session)
				.opacity(showsImportant ? 1 : 0)
				.allowsHitTesting(showsImportant)
				.accessibilityHidden(!showsImportant)
		}
		.cardRow(isHighlighted: isHighlighted)
	}

	/// Silent mode in the header, with the time until it ends. Silent mode without a time shows no time.
	private var silentMode: some View {
		HStack(spacing: Space.xs) {
			Image(systemName: "bell.slash")
			Text(SilentMode.end(at: clock.now).map { "Silent \(Self.countdown(to: $0, now: clock.now))" } ?? "Silent")
				.monospacedDigit()
		}
		.foregroundStyle(.secondary)
		.padding(.leading, Space.s)
	}

	/// The time from `now` until `end`, e.g. »29:41« or »1:05:00«.
	static func countdown(to end: Date, now: Date) -> String {
		let seconds = max(0, Int(end.timeIntervalSince(now).rounded(.up)))
		let (hours, minutes, rest) = (seconds / 3600, seconds / 60 % 60, seconds % 60)
		return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
	}

	/// A running report, with a purple wave like the menu bar during a report. The hourglass keeps the text color, like
	/// the one of a working session.
	private func reportRow(title: String, started: Date?) -> some View {
		HStack(alignment: .center, spacing: Space.s) {
			Image(systemName: SessionState.working.symbol)
				.rowIcon()
				.foregroundStyle(SessionState.working.color)
				.help("updating the report")
			Text(title)
				.lineLimit(1)
			wave(color: Spinner.reportColor)
			if let started {
				Text(Self.elapsed(from: started, to: clock.now))
					.cardRowValue()
					.fixedSize()
			}
		}
		.padding(.horizontal, Space.s)
		.padding(.vertical, Space.xs)
	}

	/// The wave between the texts on the left and on the right of a row: moving in `color`, or still for `nil`.
	private func wave(color: NSColor?) -> some View {
		RowWave(color: color)
			.frame(minWidth: 16, maxWidth: .infinity)
			.frame(height: RowWaveView.height)
	}

	/// The subagents that run for the session. The menu bar counts the session only once.
	private func agentCount(_ count: Int) -> some View {
		HStack(spacing: Space.xxs) {
			Image(systemName: "person.2.fill")
			Text("\(count)").monospacedDigit()
		}
		.font(Typo.smallStrong)
		.foregroundStyle(.secondary)
		.fixedSize()
		.help(count == 1 ? "1 subagent runs" : "\(count) subagents run")
	}

	/// The check box of an important session, at the end of the row. Each row keeps its place, so the bell and the time
	/// do not move on hover.
	private func importantButton(_ session: Session) -> some View {
		Toggle("Important", isOn: Binding(get: { session.isImportant }, set: { _ in toggleImportant(session) }))
			.toggleStyle(RedCheckbox())
			.labelsHidden()
			.fixedSize()
			.help(session.isImportant ? "Important: the red lights stay on and a sound plays every 15 s while it waits for you. A click on the row turns them off for 3 minutes, or until its state changes. Click to remove the mark."
			: "Mark as important: the red lights stay on and a sound plays every 15 s while it waits for you")
	}

	/// The icon shows the state, its name is in the tooltip. A background task shows a gray hourglass with a badge
	/// in the text color.
	private func stateIcon(_ session: Session) -> some View {
		let state = session.shownState
		// Filled and a little heavier: a thin outline in color has too little contrast on the card.
		return Image(systemName: state.symbol)
			.rowIcon()
			.foregroundStyle(session.hasBackgroundTask ? Color.secondary : state.color)
			.overlay(alignment: .bottomTrailing) {
				if session.hasBackgroundTask {
					Circle()
						.fill(state.color)
						.frame(width: 8, height: 8)
						.offset(x: 1, y: 0)
				}
			}
			.help(session.stateTitle)
	}

	/// The SF Symbol of what the time of the row counts from: a return key for your last input, an arrow down to a
	/// line for the start of the session.
	static func timeSymbol(_ session: Session) -> String {
		session.interacted == nil ? "arrow.down.to.line" : "return"
	}

	/// The tooltip of the time: the time, what it counts from, and how long ago the session started.
	static func timeTooltip(_ session: Session, now: Date) -> String {
		let started = "Started \(elapsed(from: session.started, to: now)) ago"
		guard let interacted = session.interacted else { return started }
		return "\(elapsed(from: interacted, to: now)) since your last input. \(started)."
	}

	/// Two units at most, fewer for a longer time: »01s«, »03m 22s«, »2h 20m«, »2d 2h«, then from 3 days only days
	/// (»3d«), and from 7 days only weeks (»1w«).
	/// With `largestUnitOnly`, only the largest unit, rounded down, for a time far away: »8d«, »23h«, »59m«. Below 2 of
	/// the unit, it has one decimal: »1.4d«, »1.9h«. A time below 1 minute is »1m«.
	static func elapsed(from start: Date, to now: Date, largestUnitOnly: Bool = false) -> String {
		let interval = max(0, now.timeIntervalSince(start))
		if largestUnitOnly {
			for (unit, size) in [("d", 86_400.0), ("h", 3600.0)] where interval >= size {
				let value = interval / size
				let number = value >= 2 ? String(Int(value)) : String(format: "%.1f", (value * 10).rounded(.down) / 10)
				return (number.hasSuffix(".0") ? String(number.dropLast(2)) : number) + unit
			}
			return "\(max(1, Int(interval / 60)))m"
		}
		let seconds = Int(interval)
		let (days, hours, minutes) = (seconds / 86_400, seconds / 3600 % 24, seconds / 60 % 60)
		if days >= 7 { return "\(days / 7)w" }
		if days >= 3 { return "\(days)d" }
		if days > 0 { return "\(days)d \(hours)h" }
		if hours > 0 { return String(format: "%dh %02dm", hours, minutes) }
		if minutes > 0 { return String(format: "%02dm %02ds", minutes, seconds % 60) }
		return String(format: "%02ds", seconds)
	}
}

extension SessionCard.Part: CardPart {
	var isRow: Bool { session != nil }

	var isHeadline: Bool {
		if case .headline = content { true } else { false }
	}

	func inPlace(of headline: SessionCard.Part) -> SessionCard.Part {
		guard case .headline(let project, _) = content, case .headline(_, let isFirst) = headline.content else { return self }
		return SessionCard.Part(content: .headline(project: project, isFirst: isFirst), hasDivider: headline.hasDivider, isLast: isLast)
	}

	static func more(_ count: Int) -> SessionCard.Part {
		SessionCard.Part(content: .more(count))
	}
}

extension SessionState {
	var color: Color {
		switch self {
		case .asksYou: Tint.warn
		case .yourTurn: .white
		// The green wave of the row shows the work, so the icon keeps the text color.
		case .working: .primary
		}
	}
}

/// The most width of the title of a row of a card, see ``SwiftUICore/View/cardRowTitle()``.
let cardRowTitleWidth: CGFloat = 300

/// Gives its view the width that the view asks for, but at most `maxWidth` and at most the width that the row offers.
private struct OwnWidth: Layout {
	let maxWidth: CGFloat

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		guard let view = subviews.first else { return .zero }
		let ideal = view.sizeThatFits(.unspecified)
		return CGSize(width: min(ideal.width, maxWidth, proposal.width ?? .infinity), height: ideal.height)
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
	}
}

extension View {
	/// Takes only its own width, up to `maxWidth`, and gets narrower when the row has less room.
	func ownWidth(upTo maxWidth: CGFloat) -> some View {
		OwnWidth(maxWidth: maxWidth) { self }
	}

	/// One part of a bordered card that is a stack of menu items, like ``SessionCard``. The parts touch, and together
	/// they look like one ``menuCard()``. The part fills its menu item.
	/// - Parameter isBoxed: Without it, the parts have no border and no fill, see ``menuPlain()``. A flyout holds only
	///   one card, so its menu is the box.
	@ViewBuilder
	func cardPart(isFirst: Bool, isLast: Bool, isBoxed: Bool = true) -> some View {
		if isBoxed {
			boxedCardPart(isFirst: isFirst, isLast: isLast)
		} else {
			frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).menuPlain()
		}
	}

	private func boxedCardPart(isFirst: Bool, isLast: Bool) -> some View {
		let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
		// The shape reaches beyond each side of the part that is no edge of the card. So only the other sides show.
		let overhang: CGFloat = 24
		let beyond = EdgeInsets(top: isFirst ? 0 : -overhang, leading: 0, bottom: isLast ? 0 : -overhang, trailing: 0)
		return padding(.horizontal, Space.xs)
			.padding(.top, isFirst ? Space.xs : 0)
			.padding(.bottom, isLast ? Space.xs : 0)
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
			.background(shape.fill(Shade.fill).padding(beyond).clipped())
			.overlay(shape.strokeBorder(Shade.line).padding(beyond).clipped().allowsHitTesting(false))
			.padding(.horizontal, Space.s)
			.padding(.top, isFirst ? Space.xs : 0)
			.padding(.bottom, isLast ? Space.xs : 0)
			.font(Typo.body)
			.frame(minWidth: 300)
	}

	/// The title of a row of a card, e.g. the name of a session or the title of a Sentry issue: one line, cut at the
	/// end. It is ``cardRowTitleWidth`` wide at most, so that the menu gets no wider for a long title. It gets its
	/// room before the other parts of the row. Only this code decides how a card cuts a title.
	func cardRowTitle() -> some View {
		lineLimit(1)
			.truncationMode(.tail)
			.ownWidth(upTo: cardRowTitleWidth)
			.layoutPriority(1)
	}

	/// A value on the right of a row of a card, e.g. the time of a session or the counts of a Sentry issue: gray, with
	/// digits of equal width. Only this code decides the look of a value.
	func cardRowValue() -> some View {
		monospacedDigit().foregroundStyle(.secondary)
	}

	/// The look of a part of a row whose owner is silent, e.g. the title of a silent session, Slack conversation or
	/// Sentry issue: pale. Only this code decides the look of a silent row.
	func silentLook(_ isSilent: Bool) -> some View {
		opacity(isSilent ? 0.5 : 1)
	}

	/// A row of a card that takes a click, e.g. a session, a Slack conversation or a Sentry issue: its space, and its
	/// highlight for the pointer or the arrow keys. Only this code decides the look of the highlight.
	func cardRow(isHighlighted: Bool) -> some View {
		padding(.horizontal, Space.s)
			.padding(.vertical, Space.xs)
			.background(
				RoundedRectangle(cornerRadius: Radius.inner, style: .continuous)
					.fill(isHighlighted ? Shade.track : Color.clear)
			)
	}

	/// The header line of a card: small, with the title of the card on the left.
	func cardHeader() -> some View {
		font(Typo.small)
			.padding(.horizontal, Space.s)
			.padding(.top, Space.xs)
			.padding(.bottom, Space.xs)
	}

	/// The title of a card in its header.
	func cardTitle() -> some View {
		fontWeight(.semibold).foregroundStyle(.secondary)
	}

	/// A small gray text in a card, in place of its rows or below them.
	func cardText() -> some View {
		font(Typo.small)
			.foregroundStyle(.secondary)
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(.horizontal, Space.s)
			.padding(.vertical, Space.xs)
	}

	/// A ``FailureLabel`` in place of the rows of a card, with the size and the place of ``cardText()``.
	func cardFailure() -> some View {
		font(Typo.small)
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(.horizontal, Space.s)
			.padding(.vertical, Space.xs)
	}

	/// The bordered card of a menu item, like ``AccountUsageCard``.
	func menuCard() -> some View {
		menuBox()
			.padding(.horizontal, Space.s)
			.padding(.vertical, Space.xs)
			.frame(minWidth: 300)
	}

	/// The content of a card without its border and its fill, for a menu that holds only this card, see ``FlyoutCard``.
	func menuPlain() -> some View {
		padding(.horizontal, Space.xs)
			.font(Typo.body)
			.frame(minWidth: 300)
	}

	/// The border and the fill of a card, without the space around it.
	func menuBox() -> some View {
		let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
		return padding(Space.xs)
			.background(shape.fill(Shade.fill))
			.overlay(shape.strokeBorder(Shade.line))
			.font(Typo.body)
	}
}

private extension Image {
	/// The icon at the start of a row. All rows use this size, so that their texts line up.
	func rowIcon() -> some View {
		font(.system(size: 17, weight: .semibold)).frame(width: 22, height: 22)
	}
}

/// A check box that is red when ticked, like the lights of an important session. The checkbox of macOS ignores the tint
/// in the card.
struct RedCheckbox: ToggleStyle {
	static let size = 14.0

	func makeBody(configuration: Configuration) -> some View {
		Button { configuration.isOn.toggle() } label: {
			RoundedRectangle(cornerRadius: 3.5)
				.fill(configuration.isOn ? Tint.bad : Color.clear)
				.overlay {
					RoundedRectangle(cornerRadius: 3.5)
						.strokeBorder(configuration.isOn ? Color.clear : Color.secondary, lineWidth: 1)
				}
				.overlay {
					if configuration.isOn {
						Image(systemName: "checkmark")
							.font(.system(size: 9, weight: .bold))
							.foregroundStyle(.white)
					}
				}
				.frame(width: Self.size, height: Self.size)
				.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityAddTraits(configuration.isOn ? .isSelected : [])
	}
}
