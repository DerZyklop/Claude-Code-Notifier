import Foundation
import Testing
@testable import ClaudeCodeNotifier

/// A moment in December 2026 in UTC. The 14th is a Monday.
private func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
	utcCalendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

private let schedule = Report.Schedule(weekdays: [2, 3, 4, 5, 6], hour: 6)
private let hour: TimeInterval = 60 * 60

/// A working time of user 11 in Dr. Plano.
private func booked(_ day: Int, _ from: Int, _ to: Int, pauseMinutes: Double = 0, user: Int = 11) -> DrPlano.WorkingTime {
	.init(start: at(day, from), end: at(day, to), pause: pauseMinutes * 60, userID: user)
}

private func days(_ workingTimes: [DrPlano.WorkingTime], today: [TimeTracking.Entry]? = nil, now: Date = at(14, 10)) -> [WorkGoal.Day] {
	WorkGoal.days(workingTimes: workingTimes, todayEntries: today, now: now, schedule: schedule, calendar: utcCalendar)
}

@Suite struct WorkGoalTests {
	@Test func eachDayHasItsSource() {
		let timing = [TimeTracking.Entry(start: at(14, 8), end: at(14, 9, 30), kind: .work)]
		// Monday the 7th is not in the 7 days. Friday to Sunday have no working time and no assumption.
		let result = days([booked(7, 9, 17), booked(8, 9, 17, pauseMinutes: 30), booked(10, 9, 13), booked(10, 14, 18)], today: timing)
		#expect(result == [
			.init(day: at(8), source: .booked, seconds: 7.5 * hour),
			.init(day: at(9), source: .assumed, seconds: 8 * hour),
			.init(day: at(10), source: .booked, seconds: 8 * hour),
			.init(day: at(14), source: .today, seconds: 1.5 * hour),
		])
		#expect(WorkGoal.total(result) == 25 * hour)
	}

	@Test func eachMissingDayBetweenTwoBookedDaysIsAnAssumption() {
		#expect(days([booked(8, 9, 17), booked(11, 9, 17)]).map(\.source) == [.booked, .assumed, .assumed, .booked])
		#expect(days([booked(8, 9, 17), booked(10, 9, 17)]).map(\.source) == [.booked, .assumed, .booked])
	}

	@Test func withoutWorkingTimesMondayToThursdayAreAssumptions() {
		// Today is a Monday too, but the day that runs is never an assumption.
		#expect(days([]) == [8, 9, 10].map { .init(day: at($0), source: .assumed, seconds: 8 * hour) })
	}

	@Test func aBookedWeekendDayCounts() {
		#expect(days([booked(12, 10, 12)]).map(\.day) == [at(8), at(9), at(10), at(12)])
	}

	@Test func drPlanoWinsForToday() {
		let timing = [TimeTracking.Entry(start: at(14, 7), end: at(14, 10), kind: .work)]
		#expect(days([booked(14, 7, 9)], today: timing).last == .init(day: at(14), source: .booked, seconds: 2 * hour))
	}

	@Test func aWorkingTimeAfterMidnightCountsForTheDayBefore() {
		// 01:00 on Thursday is before the time of the schedule, so it is work of Wednesday.
		let result = days([booked(10, 1, 3)])
		#expect(result.first { $0.day == at(9) } == .init(day: at(9), source: .booked, seconds: 2 * hour))
		#expect(result.first { $0.day == at(10) }?.source == .assumed)
	}

	@Test func beforeTheTimeOfTheScheduleTheDayBeforeStillRuns() {
		#expect(WorkGoal.today(now: at(14, 5, 59), schedule: schedule, calendar: utcCalendar) == at(13))
		#expect(WorkGoal.today(now: at(14, 6), schedule: schedule, calendar: utcCalendar) == at(14))
		// Sunday runs, so the 7 days start on Monday the 7th.
		#expect(days([], now: at(14, 5)).map(\.day) == [at(7), at(8), at(9), at(10)])
		#expect(WorkGoal.interval(now: at(14, 10), schedule: schedule, calendar: utcCalendar) == DateInterval(start: at(8, 6), end: at(15, 6)))
	}

	@Test func onlyTheWorkEntriesOfTimingAreWork() {
		func entry(_ from: (Int, Int), _ to: (Int, Int), _ kind: TimeTracking.Entry.Kind = .work) -> TimeTracking.Entry {
			.init(start: at(14, from.0, from.1), end: at(14, to.0, to.1), kind: kind)
		}
		// The gaps of 9 and 10 minutes are no work. Time of another project is no work.
		#expect(WorkGoal.worked([entry((9, 0), (10, 0)), entry((10, 9), (12, 0)), entry((12, 10), (13, 0)), entry((13, 0), (14, 0), .other)])
			== 4 * hour - 19 * 60)
		#expect(WorkGoal.worked([]) == 0)
		#expect(WorkGoal.worked([entry((9, 0), (10, 0), .unassigned)]) == 0)
	}

	@Test func theHoursHaveOneDecimalOnlyWhenNeeded() {
		#expect(WorkGoal.hours(30 * hour) == "30 h")
		#expect(WorkGoal.hours(21.5 * hour) == "21.5 h")
		#expect(WorkGoal.hours(0) == "0 h")
		#expect(WorkGoal.hours(7.96 * hour) == "8 h")
	}

	@Test func theDetailHasOneRowForEachDayWithItsSource() {
		let timing = [TimeTracking.Entry(start: at(14, 8), end: at(14, 9, 30), kind: .work)]
		let week = days([booked(8, 9, 17), booked(10, 9, 17)], today: timing)
		let rows = WorkGoalDetail.rows(week, dates: (8...14).map { at($0) }, calendar: utcCalendar)
		#expect(rows.map(\.name) == ["Tue", "Wed", "Thu", "Fri", "Sat", "Sun", "Mon"])
		#expect(rows.map { $0.day?.source } == [.booked, .assumed, .booked, nil, nil, nil, .today])
		#expect(rows.map { $0.day.map { WorkGoal.hours($0.seconds) } } == ["8 h", "8 h", "8 h", nil, nil, nil, "1.5 h"])
		#expect(WorkGoalDetail.totalText(week) == "25.5 h of 30 h")
		#expect(WorkGoalDetail.sourceName(.booked) == "Dr. Plano")
		#expect(WorkGoalDetail.sourceName(.assumed) == "Assumption")
		#expect(WorkGoalDetail.sourceName(.today) == "Today, from Timing")
		#expect(WorkGoalDetail.updatedText(at(14, 9, 5), calendar: utcCalendar) == "Dr. Plano data from Mon 09:05")
		#expect(WorkGoalBar.remaining(days([booked(8, 9, 17), booked(10, 9, 17)], today: timing)) == "4.5 h left")
		#expect(WorkGoalBar.remaining(days([booked(8, 0, 23), booked(9, 0, 23)])) == nil)
		#expect(WorkGoalBar.over(days([booked(8, 9, 17), booked(10, 9, 17)], today: timing)) == nil)
		#expect(WorkGoalBar.over([WorkGoal.Day(day: at(14), source: .booked, seconds: 32.5 * 3600)]) == "2.5 h over")
		#expect(WorkGoalBar.over([WorkGoal.Day(day: at(14), source: .booked, seconds: 30 * 3600 + 60)]) == nil)
		#expect(WorkGoalBar.overShare(30 * 3600) == 0)
		#expect(WorkGoalBar.overShare(60 * 3600) == 0.5)
	}
}

@Suite struct WorkGoalBalanceTests {
	private func week(_ day: Int, actual: Double, ledger: Double, previous: Double?, rule: Int = 1) -> DrPlano.Evaluation {
		.init(ruleID: rule, ruleName: "Weekly hours", start: at(day), end: at(day + 7), threshold: 30, actual: actual, ledger: ledger,
			previous: previous, userID: 11)
	}

	@Test func theBalanceIsTheLedgerBeforeThePeriodThatRuns() {
		let weeks = [week(14, actual: 4, ledger: -46.7, previous: -20.7), week(7, actual: 20, ledger: -20.7, previous: -10.7)]
		// The vacation of the year has a ledger too. Its period is longer, so it does not count.
		let vacation = DrPlano.Evaluation(ruleID: 2, ruleName: "Vacation", start: at(1), end: at(31), threshold: 25, actual: 12, ledger: 13,
			previous: nil, userID: 11)
		#expect(WorkGoal.balance(weeks + [vacation], now: at(14, 10)) == .init(ruleName: "Weekly hours", hours: -20.7, runningHours: -46.7))
		// A first period has no ledger before it: the ledger without the period itself.
		#expect(WorkGoal.balance([week(14, actual: 4, ledger: -6, previous: nil)], now: at(14, 10))?.hours == 20)
		// After the last period, its ledger is complete.
		#expect(WorkGoal.balance(weeks, now: at(21)) == .init(ruleName: "Weekly hours", hours: -46.7, runningHours: -46.7))
		#expect(WorkGoal.balance([], now: at(14)) == nil)
	}

	@Test func workThatDrPlanoDoesNotHaveYetIsAdded() throws {
		let weeks = [week(14, actual: 0, ledger: -50.7, previous: -20.7), week(7, actual: 20, ledger: -20.7, previous: -10.7)]
		// Now is Tuesday the 15th. Thursday the 10th and Monday the 14th are assumptions, and today has 2 h in Timing.
		let days: [WorkGoal.Day] = [.init(day: at(9), source: .booked, seconds: 8 * hour), .init(day: at(10), source: .assumed, seconds: 8 * hour),
			.init(day: at(14), source: .assumed, seconds: 8 * hour), .init(day: at(15), source: .today, seconds: 2 * hour)]
		let balance = WorkGoal.balance(weeks, days: days, now: at(15, 10))
		// Thursday is before the period that runs. The other two days are in it.
		#expect(balance == .init(ruleName: "Weekly hours", hours: -12.7, runningHours: -32.7, addedHours: 8, runningAddedHours: 18))
		let added = try #require(balance)
		// Only the work before the period that runs is in the number of the year.
		#expect(WorkGoalDetail.addedText(added) == "Counts 8 h that Dr. Plano does not have yet.")
	}

	@Test func theYearStartsOnItsFirstDay() {
		#expect(WorkGoal.year(now: at(14, 10), calendar: utcCalendar)
			== DateInterval(start: utcCalendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!, end: at(14, 10)))
	}

	@Test func theTextHasASign() {
		#expect(WorkGoal.signedHours(-20.66) == "−20.7 h")
		#expect(WorkGoal.signedHours(2.5) == "+2.5 h")
		#expect(WorkGoal.signedHours(0.01) == "0 h")
		// A half of the second pipe is the target of one week. More fills the half.
		#expect(WorkGoalBar.balanceShare(-15) == 0.5)
		#expect(WorkGoalBar.balanceShare(45) == 1)
		let balance = WorkGoal.Balance(ruleName: "Weekly hours", hours: -20.7, runningHours: -46.7)
		#expect(WorkGoalDetail.addedText(balance) == nil)
		#expect(WorkGoalDetail.balanceTooltip(balance) == "Your work of this year minus your target, up to the end of the last week.")
		#expect(WorkGoalDetail.periodName(.init(ruleName: "Monthly hours", hours: -5, runningHours: -90, periodDays: 30)) == "month")
	}
}

@MainActor
@Suite struct WorkGoalStoreTests {
	/// A store with a fake Dr. Plano. The backend has working times of the users 11 and 12, and user 11 has the login.
	private static func store(defaults: MemoryDefaults = MemoryDefaults(), status: Locked<Int> = Locked(200), now: Locked<Date> = Locked(at(14, 10)))
		-> (WorkGoalStore, Locked<[String]>) {
		defaults.set("me@example.com", forKey: DrPlano.emailKey)
		let paths = Locked<[String]>([])
		let file = "class Consts {\n\tWORKING_TIMES = 1;\n\tWORKING_TIME_TIME = 1;\n\tWORKING_TIME_REGULAR_PAUSE_DURATION = 2;\n"
			+ "\tWORKING_TIME_USER_ID = 3;\n\tWORKING_TIME_TIME_START = 1;\n\tWORKING_TIME_TIME_END = 2;\n}\n"
			+ "protected version() : string {\n\treturn 'v1';\n}"
		func milliseconds(_ date: Date) -> Int { Int(date.timeIntervalSince1970 * 1000) }
		let scheduling = "[[], [[], [1, [[], \(milliseconds(at(8, 9))), \(milliseconds(at(8, 17)))], 0, 11], "
			+ "[2, [[], \(milliseconds(at(9, 9))), \(milliseconds(at(9, 17)))], 0, 12]]]"
		let client = DrPlano(email: "me@example.com", password: "secret",
			get: { request in
				let path = request.url?.path ?? ""
				paths.update { $0.append(path) }
				return (Data((path == "/authenticated" ? "[11]" : scheduling).utf8), status.update { $0 })
			},
			file: { _ in file }, fetch: {})
		let store = WorkGoalStore(client: { client }, timingEntries: { _ in [] }, schedule: { schedule },
			defaults: defaults, now: { now.update { $0 } }, calendar: utcCalendar)
		return (store, paths)
	}

	@Test func theGoalIsReachedAtThirtyHours() {
		func day(_ hours: Double) -> WorkGoal.Day { WorkGoal.Day(day: at(14, 0), source: .booked, seconds: hours * 3600) }
		#expect(!WorkGoal.isReached(nil))
		#expect(!WorkGoal.isReached([day(8), day(8), day(8), day(5.9)]))
		#expect(WorkGoal.isReached([day(8), day(8), day(8), day(6)]))
	}

	@Test func onlyTheWorkingTimesOfTheUserCount() async {
		let (store, paths) = Self.store()
		#expect(store.days(at: at(14, 10)) == nil)
		await store.refresh()
		#expect(store.failure == nil)
		#expect(store.workingTimes == [booked(8, 9, 17)])
		// The 9th has only a working time of another user, so it is an assumption.
		#expect(store.days(at: at(14, 10))?.map(\.source) == [.booked, .assumed, .assumed])
		#expect(paths.update { $0 } == ["/authenticated", "/scheduling"])
		// The ID of the user is asked only once.
		await store.refresh()
		#expect(paths.update { $0 } == ["/authenticated", "/scheduling", "/scheduling"])
	}

	@Test func aFailureKeepsTheOlderData() async {
		let status = Locked(200)
		let (store, _) = Self.store(status: status)
		await store.refresh()
		status.update { $0 = 500 }
		await store.refresh()
		#expect(store.failure == "Dr. Plano answered with HTTP 500.")
		#expect(store.workingTimes == [booked(8, 9, 17)])
	}

	@Test func theDatesAreTheSevenDaysWithTheOldestFirst() {
		let (store, _) = Self.store()
		#expect(store.dates(at: at(14, 10)) == (8...14).map { at($0) })
		// Before the time of the schedule, the day before still runs.
		#expect(store.dates(at: at(14, 5)) == (7...13).map { at($0) })
	}

	@Test func aRestartBeforeTheDataIsOldAsksNothing() async {
		let defaults = MemoryDefaults(), now = Locked(at(14, 10))
		let (first, _) = Self.store(defaults: defaults, now: now)
		await first.refresh()

		// Less than 8 hours are missing to the goal, so the data is old after 15 minutes.
		now.update { $0 = at(14, 10, 14) }
		let (second, paths) = Self.store(defaults: defaults, now: now)
		#expect(second.workingTimes == [booked(8, 9, 17)])
		second.refreshIfStale()
		await Task.yield()
		#expect(paths.update { $0.isEmpty })
	}

	@Test func nearTheGoalTheStoreAsksMoreOften() {
		func minutes(_ hours: Double) -> Double { WorkGoalStore.maxAge(total: hours * 3600) / 60 }
		#expect(minutes(0) == 60)
		#expect(minutes(22) == 60)
		#expect(minutes(22.1) == 15)
		#expect(minutes(29.9) == 15)
		// At the goal, nothing is missing.
		#expect(minutes(30) == 60)
		#expect(minutes(40) == 60)
	}

	@Test func closeToTheGoalEachOpenOfTheMenuAsks() {
		func minutes(_ hours: Double) -> Double { WorkGoalStore.maxAge(total: hours * 3600, isOpen: true) / 60 }
		#expect(minutes(20) == 60)
		#expect(minutes(28) == 15)
		#expect(minutes(28.1) == 0)
		#expect(minutes(30) == 60)
	}

	@Test func dataNearTheGoalIsOldSooner() async {
		// 8 booked hours and two assumptions are 24 hours: 6 hours to the goal, so the data is good for 15 minutes.
		let now = Locked(at(14, 10))
		let (store, paths) = Self.store(now: now)
		await store.refresh()
		paths.update { $0 = [] }

		now.update { $0 = at(14, 10, 14) }
		store.refreshIfStale(isOpen: true)
		await Task.yield()
		#expect(paths.update { $0.isEmpty })

		now.update { $0 = at(14, 10, 15) }
		store.refreshIfStale()
		for _ in 0..<100 where paths.update({ $0.isEmpty }) { try? await Task.sleep(nanoseconds: 10_000_000) }
		#expect(paths.update { $0 } == ["/scheduling"])
	}

	@Test func aNewLoginDropsTheOldData() async {
		let (store, paths) = Self.store()
		await store.refresh()
		await store.saveLogin(email: " new@example.com ")
		#expect(store.email == "new@example.com")
		// The fake client keeps its email, so the ID is asked again for it.
		#expect(paths.update { $0 } == ["/authenticated", "/scheduling", "/authenticated", "/scheduling"])
		store.removeLogin()
		#expect(!store.hasLogin)
		#expect(store.workingTimes == nil)
	}
}
