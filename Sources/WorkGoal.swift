import Foundation

// The work goal of the user: 30 hours of work in the last 7 days. To remove the feature, delete this file,
// `WorkGoalBar.swift`, `WorkGoalDetail.swift`, `WorkGoalView.swift`, `DrPlano.swift`, their tests, `addWorkGoal(to:)` with its call in
// `StatusMenu`, the blur in `StatusMenu.updateIcon()`, the start of the store in `NotifierApp` and the tab
// `SetupTab.workGoal`.

/// The work of the last 7 days: today and the 6 days before it. A day goes from the time of the schedule to the same
/// time on the next date, like in ``TimeTracking``.
///
/// - A day with a working time in Dr. Plano counts with the paid time of its working times.
/// - A past Monday, Tuesday, Wednesday or Thursday without a working time counts with ``assumedDay``. This is an
///   assumption: the user did not enter the day yet. It holds for each such day, also between two days with a
///   working time.
/// - Today without a working time counts with the work that Timing.app recorded so far.
/// - Each other day without a working time counts with nothing.
enum WorkGoal {
	static let goal: TimeInterval = 30 * 60 * 60
	static let assumedDay: TimeInterval = 8 * 60 * 60
	/// Monday to Thursday, as weekdays of `Calendar`.
	static let assumedWeekdays: Set<Int> = [2, 3, 4, 5]
	static let dayCount = 7

	/// The work of one day.
	struct Day: Equatable {
		enum Source: Equatable {
			/// From the working times of Dr. Plano.
			case booked
			/// No working time in Dr. Plano: ``WorkGoal/assumedDay``.
			case assumed
			/// The day that runs, from Timing.app.
			case today
		}

		/// The start of the calendar day.
		var day: Date
		var source: Source
		var seconds: TimeInterval
	}

	/// The day that runs at `now`, as the start of its calendar day. Before the time of the schedule, it is the date
	/// before.
	static func today(now: Date, schedule: Report.Schedule, calendar: Calendar) -> Date {
		TimeTracking.day(TimeTracking.lastPastDay(now: now, schedule: schedule, calendar: calendar), plus: 1, calendar)
	}

	/// From the start of the oldest of the 7 days to the end of the day that runs.
	static func interval(now: Date, schedule: Report.Schedule, calendar: Calendar) -> DateInterval {
		let today = today(now: now, schedule: schedule, calendar: calendar)
		let first = TimeTracking.day(today, plus: 1 - dayCount, calendar)
		let start = TimeTracking.start(of: first, schedule: schedule, calendar: calendar)
		return DateInterval(start: start, end: max(start, TimeTracking.interval(of: today, schedule: schedule, calendar: calendar).end))
	}

	/// The days with work of the 7 days, the oldest first. A working time counts for the day of its start.
	/// - Parameters:
	///   - workingTimes: The working times of the user in Dr. Plano.
	///   - todayEntries: The entries of Timing.app for the day that runs, or `nil` if they cannot be read right now.
	static func days(workingTimes: [DrPlano.WorkingTime], todayEntries: [TimeTracking.Entry]?, now: Date, schedule: Report.Schedule,
		calendar: Calendar) -> [Day] {
		let today = today(now: now, schedule: schedule, calendar: calendar)
		return (0..<dayCount).reversed().compactMap { back -> Day? in
			let day = TimeTracking.day(today, plus: -back, calendar)
			let interval = TimeTracking.interval(of: day, schedule: schedule, calendar: calendar)
			let booked = workingTimes.filter { interval.start <= $0.start && $0.start < interval.end }
			if !booked.isEmpty { return Day(day: day, source: .booked, seconds: booked.reduce(0) { $0 + $1.duration }) }
			if day == today {
				let seconds = worked(todayEntries ?? [])
				return seconds > 0 ? Day(day: day, source: .today, seconds: seconds) : nil
			}
			guard assumedWeekdays.contains(calendar.component(.weekday, from: day)) else { return nil }
			return Day(day: day, source: .assumed, seconds: assumedDay)
		}
	}

	/// The work time in the entries of Timing.app: the sum of the work entries, like in ``TimeTracking/day(of:)``.
	static func worked(_ entries: [TimeTracking.Entry]) -> TimeInterval {
		entries.filter { $0.kind == .work }.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
	}

	/// The over- or underwork of the user since the start of the year: the ledger of a work rule of Dr. Plano, plus
	/// the work of the 7 days that Dr. Plano does not have yet, see ``Day/Source/assumed`` and ``Day/Source/today``.
	struct Balance: Equatable {
		var ruleName: String
		/// The ledger before the period that runs, in hours, with ``addedHours``. Negative for underwork.
		var hours: Double
		/// The ledger with the period that runs, with ``runningAddedHours``: its full target counts, but only the work so far.
		var runningHours: Double
		/// The work before the period that runs that Dr. Plano does not have yet.
		var addedHours: Double = 0
		/// ``addedHours``, and such work in the period that runs.
		var runningAddedHours: Double = 0
		/// The length of a period of the rule in days, e.g. 7 for the target hours of the week.
		var periodDays: Int = 7
	}

	/// From the first moment of the year of `now` to `now`: the time for which the store asks for the ledger.
	static func year(now: Date, calendar: Calendar) -> DateInterval {
		DateInterval(start: min(now, calendar.dateInterval(of: .year, for: now)?.start ?? now), end: now)
	}

	/// The balance from the periods of one user. Of the rules with a ledger, the rule with the shortest periods counts:
	/// the weekly hours, not the vacation of the year. Its period at `now` gives the values, else its last period.
	/// - Parameter days: The days with work of the 7 days. Those that are not from Dr. Plano are not in its ledger yet,
	///   so their work is added.
	static func balance(_ evaluations: [DrPlano.Evaluation], days: [Day] = [], now: Date) -> Balance? {
		let rules = Dictionary(grouping: evaluations, by: \.ruleID).values.map { $0.sorted { $0.start < $1.start } }
		func length(_ rule: [DrPlano.Evaluation]) -> TimeInterval { rule.map { $0.end.timeIntervalSince($0.start) }.min() ?? 0 }
		guard let rule = rules.min(by: { (length($0), $0[0].ruleID) < (length($1), $1[0].ruleID) }),
			let period = rule.last(where: { $0.start <= now }) ?? rule.first else { return nil }
		// A period that ended is complete, so its own ledger counts.
		let isRunning = now < period.end
		let missing = days.filter { $0.source != .booked }
		let runningAdded = total(missing) / 3600
		let added = isRunning ? total(missing.filter { $0.day < period.start }) / 3600 : runningAdded
		let ledger = isRunning ? period.previous ?? period.ledger - (period.actual - period.threshold) : period.ledger
		return Balance(ruleName: period.ruleName, hours: ledger + added, runningHours: period.ledger + runningAdded, addedHours: added,
			runningAddedHours: runningAdded, periodDays: Int((period.end.timeIntervalSince(period.start) / 86_400).rounded()))
	}

	/// For example »+2.5 h« or »−20.7 h«.
	static func signedHours(_ hours: Double) -> String {
		let text = Self.hours(abs(hours) * 60 * 60)
		return text == "0 h" ? text : (hours < 0 ? "−" : "+") + text
	}

	static func total(_ days: [Day]) -> TimeInterval {
		days.reduce(0) { $0 + $1.seconds }
	}

	/// The work of the 7 days is at ``goal`` or above it. Then the icon in the menu bar is blurred, so that it is
	/// unpleasant to look at.
	static func isReached(_ days: [Day]?) -> Bool {
		total(days ?? []) >= goal
	}

	/// For example »21.5 h«, or »30 h« for full hours.
	static func hours(_ seconds: TimeInterval) -> String {
		let tenths = (seconds / 360).rounded()
		return (tenths.truncatingRemainder(dividingBy: 10) == 0 ? String(Int(tenths / 10)) : String(format: "%.1f", tenths / 10)) + " h"
	}
}

/// The data for ``WorkGoalBar``. The app asks Dr. Plano at most once per ``maxAge(total:isOpen:)``, also after a restart: the
/// request loads much data from the backend of production. The entries of Timing.app are local, so the store reads
/// them at each open of the menu and at each check.
@MainActor
final class WorkGoalStore: ObservableObject {
	static let shared = WorkGoalStore()
	/// The usual time between two requests, also after a failure.
	static let maxAge: TimeInterval = 60 * 60
	/// The time between two requests when less than ``nearGoal`` is missing to the goal.
	static let nearAge: TimeInterval = 15 * 60
	static let nearGoal: TimeInterval = 8 * 60 * 60
	/// When less than this is missing to the goal, each open of the menu also asks.
	static let closeToGoal: TimeInterval = 2 * 60 * 60
	/// The store looks this often whether the data is too old. A timer of one hour would be late after a sleep.
	static let checkInterval: TimeInterval = 60
	static let workingTimesKey = "workGoalWorkingTimes"
	static let updatedKey = "workGoalUpdated"
	static let evaluationsKey = "workGoalEvaluations"
	/// The ID of the user in Dr. Plano, with the email that it belongs to.
	static let userIDKey = "drPlanoUserID"
	static let userEmailKey = "drPlanoUserEmail"

	/// The working times of the user from the last good answer, or `nil` before the first one.
	@Published private(set) var workingTimes: [DrPlano.WorkingTime]?
	/// The periods of the work rules with a ledger for the user, from the last good answer.
	@Published private(set) var evaluations: [DrPlano.Evaluation] = []
	/// The time of the last good answer.
	@Published private(set) var updated: Date?
	/// The reason of the last failed update. The bar keeps the older ``workingTimes``.
	@Published private(set) var failure: String?
	@Published private(set) var isRefreshing = false
	/// The entries of Timing.app for the day that runs.
	@Published private(set) var todayEntries: [TimeTracking.Entry]?
	/// The setup window has an email. Without one, the menu shows an item that opens the setup, not the bar.
	@Published private(set) var hasLogin: Bool

	private let client: () async -> DrPlano?
	private let timingEntries: (DateInterval) -> [TimeTracking.Entry]?
	private let schedule: () -> Report.Schedule
	private let defaults: UserDefaults
	private let now: () -> Date
	private let calendar: Calendar
	private var timer: Timer?

	init(client: (() async -> DrPlano?)? = nil, timingEntries: @escaping (DateInterval) -> [TimeTracking.Entry]? = { Timing.entries(in: $0) },
		schedule: (() -> Report.Schedule)? = nil, keychain: Keychain = .live, defaults: UserDefaults = .standard,
		now: @escaping () -> Date = Date.init, calendar: Calendar = .current) {
		self.client = client ?? { await DrPlano.live(defaults: defaults, keychain: keychain) }
		self.timingEntries = timingEntries
		self.schedule = schedule ?? { Report.Kind.morningOverview.schedule(in: defaults) }
		self.defaults = defaults
		self.now = now
		self.calendar = calendar
		hasLogin = !(defaults.string(forKey: DrPlano.emailKey) ?? "").isEmpty
		if let data = defaults.data(forKey: Self.workingTimesKey), let updated = defaults.object(forKey: Self.updatedKey) as? Date {
			workingTimes = try? JSONDecoder().decode([DrPlano.WorkingTime].self, from: data)
			self.updated = workingTimes == nil ? nil : updated
			if workingTimes != nil, let data = defaults.data(forKey: Self.evaluationsKey) {
				evaluations = (try? JSONDecoder().decode([DrPlano.Evaluation].self, from: data)) ?? []
			} else {
				// Data without a ledger is old: the store asks again.
				self.updated = nil
			}
		}
	}

	/// The email of the login, for the setup window.
	var email: String { defaults.string(forKey: DrPlano.emailKey) ?? "" }

	/// The days with work of the 7 days at `now`, or `nil` before the first answer of Dr. Plano: without it, each
	/// past day would look like an assumption.
	func days(at now: Date) -> [WorkGoal.Day]? {
		workingTimes.map {
			WorkGoal.days(workingTimes: $0, todayEntries: todayEntries, now: now, schedule: schedule(), calendar: calendar)
		}
	}

	/// The 7 days at `now`, the oldest first, each as the start of its calendar day.
	func dates(at now: Date) -> [Date] {
		let today = WorkGoal.today(now: now, schedule: schedule(), calendar: calendar)
		return (0..<WorkGoal.dayCount).reversed().map { TimeTracking.day(today, plus: -$0, calendar) }
	}

	/// The over- or underwork of the year at `now`, or `nil` when Dr. Plano has no work rule with a ledger for the user.
	func balance(at now: Date) -> WorkGoal.Balance? {
		WorkGoal.balance(evaluations, days: days(at: now) ?? [], now: now)
	}

	/// The time between two requests for `total` seconds of work in the 7 days: ``nearAge`` when less than
	/// ``nearGoal`` is missing to ``WorkGoal/goal``, else ``maxAge``. At the goal, nothing is missing, so ``maxAge`` holds.
	/// - Parameter isOpen: The user opens the menu. Then the time is zero when less than ``closeToGoal`` is missing.
	static func maxAge(total: TimeInterval, isOpen: Bool = false) -> TimeInterval {
		let missing = WorkGoal.goal - total
		guard missing > 0 else { return maxAge }
		if isOpen, missing < closeToGoal { return 0 }
		return missing < nearGoal ? nearAge : maxAge
	}

	/// Updates the data now if it is old, and then looks every ``checkInterval``.
	func start() {
		refreshToday()
		refreshIfStale()
		timer = Timer.scheduledTimer(withTimeInterval: Self.checkInterval, repeats: true) { [weak self] _ in
			Task { @MainActor in
				// The work of today moves the total, and so the time between two requests.
				self?.refreshToday()
				self?.refreshIfStale()
			}
		}
	}

	/// Reads the entries of Timing.app for the day that runs.
	func refreshToday() {
		let moment = now(), schedule = schedule()
		let today = WorkGoal.today(now: moment, schedule: schedule, calendar: calendar)
		todayEntries = timingEntries(TimeTracking.interval(of: today, schedule: schedule, calendar: calendar))
	}

	/// Asks Dr. Plano when the data is older than ``maxAge(total:isOpen:)``. After a failed try, the store waits the
	/// full ``maxAge``, so that a wrong password does not send a request every few minutes.
	/// - Parameter isOpen: The user opens the menu.
	func refreshIfStale(isOpen: Bool = false) {
		guard hasLogin, !isRefreshing else { return }
		let moment = now()
		if failure != nil, let lastTry, moment.timeIntervalSince(lastTry) < Self.maxAge { return }
		let age = Self.maxAge(total: WorkGoal.total(days(at: moment) ?? []), isOpen: isOpen)
		if let updated, moment.timeIntervalSince(updated) < age { return }
		Task { await refresh() }
	}

	private var lastTry: Date?

	/// Asks Dr. Plano for the working times of the 7 days, and for the ledger from the start of the year to now.
	func refresh() async {
		guard hasLogin, !isRefreshing else { return }
		isRefreshing = true
		defer { isRefreshing = false }
		lastTry = now()
		guard let client = await client() else {
			failure = "The keychain has no password for Dr. Plano. Add it with the command in »Setup …« › »Work Goal«."
			return
		}
		do {
			let userID = try await userID(of: client)
			let interval = WorkGoal.interval(now: now(), schedule: schedule(), calendar: calendar)
			let report = try await client.report(in: interval, evaluation: WorkGoal.year(now: now(), calendar: calendar))
			let own = report.workingTimes.filter { $0.userID == userID }
			workingTimes = own
			evaluations = report.evaluations.filter { $0.userID == userID }
			updated = now()
			failure = nil
			defaults.set(try? JSONEncoder().encode(own), forKey: Self.workingTimesKey)
			defaults.set(updated, forKey: Self.updatedKey)
			defaults.set(try? JSONEncoder().encode(evaluations), forKey: Self.evaluationsKey)
		} catch {
			failure = "\(error)"
		}
	}

	/// The ID of the user of the login. The store asks Dr. Plano only once for each email.
	private func userID(of client: DrPlano) async throws -> Int {
		if defaults.string(forKey: Self.userEmailKey) == client.email, let id = defaults.object(forKey: Self.userIDKey) as? Int { return id }
		let id = try await client.userID()
		defaults.set(id, forKey: Self.userIDKey)
		defaults.set(client.email, forKey: Self.userEmailKey)
		return id
	}

	/// Stores the email of the setup window and asks Dr. Plano with it. The password is the item of the keychain
	/// for this email, which the user adds, see ``Keychain/addCommand(service:account:)``.
	func saveLogin(email: String) async {
		defaults.set(email.trimmingCharacters(in: .whitespacesAndNewlines), forKey: DrPlano.emailKey)
		hasLogin = !self.email.isEmpty
		forget()
		await refresh()
	}

	/// Removes the email and the data. The item of the keychain stays: the user added it.
	func removeLogin() {
		defaults.removeObject(forKey: DrPlano.emailKey)
		hasLogin = false
		forget()
	}

	/// Drops the data of the old login.
	private func forget() {
		workingTimes = nil
		evaluations = []
		updated = nil
		failure = nil
		lastTry = nil
		for key in [Self.workingTimesKey, Self.updatedKey, Self.evaluationsKey, Self.userIDKey, Self.userEmailKey] { defaults.removeObject(forKey: key) }
	}
}
