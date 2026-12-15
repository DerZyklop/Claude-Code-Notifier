import Foundation
import SQLite3
import Testing
@testable import ClaudeCodeNotifier

/// A moment in December 2026 in UTC. A day number above 31 is not used.
private func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
	utcCalendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

private func entry(_ day: Int, _ from: (Int, Int), _ to: (Int, Int), _ kind: TimeTracking.Entry.Kind = .work) -> TimeTracking.Entry {
	.init(start: at(day, from.0, from.1), end: at(day, to.0, to.1), kind: kind)
}

private let schedule = Report.Schedule(weekdays: [2, 3, 4, 5, 6], hour: 6)

/// The section »Daily« after a run at `now`, with these entries of Timing.
private func daily(_ text: String = "## Daily", isNewDay: Bool = true, state: TimeTracking.State? = nil, now: Date = at(9, 7),
	entries: [TimeTracking.Entry]? = []) -> (text: String, state: TimeTracking.State) {
	TimeTracking.withTasks(inDaily: text, isNewDay: isNewDay, state: state, now: now, schedule: schedule, calendar: utcCalendar) { interval in
		entries?.filter { $0.end > interval.start && $0.start < interval.end }
	}
}

@Suite struct TimeTrackingTests {
	@Test func aDayGivesStartEndAndPause() {
		let entries = [entry(8, (9, 0), (10, 0)), entry(8, (10, 9), (12, 0)), entry(8, (12, 10), (13, 0)), entry(8, (12, 0), (12, 5), .other)]
		// Each gap between the work entries is pause, also a short one.
		#expect(TimeTracking.day(of: entries) == .times(start: at(8, 9), end: at(8, 13), pauseMinutes: 19))
	}

	@Test func theValuesGiveTheWorkTimeInWholeMinutes() {
		// 39:40 minutes of work with seconds: start and end have no seconds, and end − start is 40 minutes.
		let work = TimeTracking.Entry(start: at(8, 9).addingTimeInterval(40), end: at(8, 9, 40).addingTimeInterval(20), kind: .work)
		#expect(TimeTracking.day(of: [work]) == .times(start: at(8, 9), end: at(8, 9, 40), pauseMinutes: 0))
	}

	@Test func aPauseAboveTheLimitMovesTheEndToAnEarlierTime() {
		#expect(TimeTracking.day(of: [entry(8, (9, 0), (10, 0)), entry(8, (13, 0), (14, 0))]) == .times(start: at(8, 9), end: at(8, 14), pauseMinutes: 180))
		// 512 minutes of pause: the end is 332 minutes earlier, and the worked time stays 4:53 hours.
		#expect(TimeTracking.day(of: [entry(8, (9, 0), (10, 0)), entry(8, (18, 32), (22, 25))]) == .times(start: at(8, 9), end: at(8, 16, 53), pauseMinutes: 180))
	}

	@Test func tooMuchTimeWithoutAProjectAsksToAssignFirst() {
		let work = entry(8, (9, 0), (9, 54))
		#expect(TimeTracking.day(of: [work, entry(8, (10, 0), (10, 6), .unassigned)]) == .times(start: at(8, 9), end: at(8, 9, 54), pauseMinutes: 0))
		#expect(TimeTracking.day(of: [work, entry(8, (10, 0), (10, 7), .unassigned)]) == .assignFirst(percent: 11))
		// Time of another project counts for the base of the share.
		#expect(TimeTracking.day(of: [work, entry(8, (10, 0), (10, 7), .unassigned), entry(8, (11, 0), (12, 0), .other)])
			== .times(start: at(8, 9), end: at(8, 9, 54), pauseMinutes: 0))
	}

	@Test func aDayWithLessThan30MinutesOfWorkGivesNothing() {
		#expect(TimeTracking.day(of: []) == nil)
		#expect(TimeTracking.day(of: [entry(8, (9, 0), (9, 29))]) == nil)
		#expect(TimeTracking.day(of: [entry(8, (9, 0), (9, 30))]) != nil)
		#expect(TimeTracking.day(of: [entry(8, (9, 0), (9, 29)), entry(8, (10, 0), (18, 0), .other)]) == nil)
		// The time without a project can be work.
		#expect(TimeTracking.day(of: [entry(8, (9, 0), (9, 40), .unassigned)]) == .assignFirst(percent: 100))
	}

	@Test func aDayStartsAtTheTimeOfTheSchedule() {
		#expect(TimeTracking.interval(of: at(8), schedule: schedule, calendar: utcCalendar) == DateInterval(start: at(8, 6), end: at(9, 6)))
		#expect(TimeTracking.lastPastDay(now: at(9, 6), schedule: schedule, calendar: utcCalendar) == at(8))
		#expect(TimeTracking.lastPastDay(now: at(9, 5, 59), schedule: schedule, calendar: utcCalendar) == at(7))
	}

	@Test func theTaskShowsTheValuesAsSubItems() {
		let value = TimeTracking.Day.times(start: at(8, 9, 14), end: at(8, 18, 55), pauseMinutes: 165)
		#expect(TimeTracking.task(for: at(8), value, fire: false, calendar: utcCalendar)
			== ["- [ ] 🕰️ Zeiterfassung für 08.12.", "    - Date: 08.12.2026", "    - Start: 09:14", "    - End: 18:55", "    - Pause: 165 min"])
		let late = TimeTracking.Day.times(start: at(8, 9), end: at(9, 0, 24), pauseMinutes: 0)
		#expect(TimeTracking.task(for: at(8), late, fire: true, calendar: utcCalendar)[3] == "    - End: 00:24 (09.12.)")
		#expect(TimeTracking.task(for: at(8), .assignFirst(percent: 19), fire: true, calendar: utcCalendar)
			== ["- [ ] 🔥 🕰️ Zeiterfassung für 08.12.", "    - Assign in Timing first: 19 % of the time has no project"])
	}

	@Test func aTaskLineGivesItsDayAndItsTick() throws {
		let open = try #require(TimeTracking.parsed("- [ ] 🔥 🕰️ Zeiterfassung für 08.12.", lastDay: at(8), calendar: utcCalendar))
		#expect(open.day == at(8) && !open.isTicked)
		#expect(TimeTracking.parsed("- [x] 🕰️ Zeiterfassung für 07.12.", lastDay: at(8), calendar: utcCalendar)?.isTicked == true)
		// A date after the last past day is of the year before.
		let old = try #require(TimeTracking.parsed("- [ ] 🕰️ Zeiterfassung für 30.12.", lastDay: at(8), calendar: utcCalendar))
		#expect(utcCalendar.component(.year, from: old.day) == 2025)
		#expect(TimeTracking.parsed("- [ ] Mail", lastDay: at(8), calendar: utcCalendar) == nil)
		#expect(TimeTracking.parsed("    - Date: 08.12.2026", lastDay: at(8), calendar: utcCalendar) == nil)
	}

	@Test func eachPastDayWithWorkGetsATask() {
		// The 5th is a Saturday. Today, the 9th, is not over.
		let entries = [entry(5, (10, 0), (11, 0)), entry(7, (9, 0), (17, 0)), entry(8, (9, 0), (12, 0)), entry(9, (0, 10), (0, 24)),
			entry(9, (6, 30), (7, 0))]
		let result = daily("## Daily\n\n- [ ] Mail", entries: entries)
		#expect(result.text == """
			## Daily

			- [ ] Mail
			- [ ] 🔥 🕰️ Zeiterfassung für 05.12.
			    - Date: 05.12.2026
			    - Start: 10:00
			    - End: 11:00
			    - Pause: 0 min
			- [ ] 🔥 🕰️ Zeiterfassung für 07.12.
			    - Date: 07.12.2026
			    - Start: 09:00
			    - End: 17:00
			    - Pause: 0 min
			- [ ] 🕰️ Zeiterfassung für 08.12.
			    - Date: 08.12.2026
			    - Start: 09:00
			    - End: 15:14
			    - Pause: 180 min
			""")
		// The days without work before the first open day are done.
		#expect(result.state == TimeTracking.State(doneThrough: at(4)))
	}

	@Test func theFirstRunLooksAtTheLast7Days() {
		let result = daily(entries: [entry(1, (9, 0), (17, 0)), entry(2, (9, 0), (17, 0))])
		#expect(result.text.contains("für 02.12.") && !result.text.contains("für 01.12."))
	}

	@Test func anEmptySectionGetsAnEmptyLineBelowItsHeading() {
		#expect(daily(entries: [entry(8, (9, 0), (10, 0))]).text.hasPrefix("## Daily\n\n- [ ] 🕰️ Zeiterfassung für 08.12.\n"))
		#expect(daily(entries: []).text == "## Daily")
	}

	@Test func aTickedTaskGoesAwayOnANewDayAndDoesNotComeBack() {
		let entries = [entry(7, (9, 0), (17, 0)), entry(8, (9, 0), (12, 0))]
		let old = "## Daily\n\n- [ ] 🕰️ Zeiterfassung für 07.12.\n    - Date: 07.12.2026\n- [x] 🕰️ Zeiterfassung für 08.12.\n    - Date: 08.12.2026\n- [ ] Mail"
		let state = TimeTracking.State(doneThrough: at(6))
		let sameDay = daily(old, isNewDay: false, state: state, entries: entries)
		#expect(sameDay.text.contains("- [x] 🕰️ Zeiterfassung für 08.12.\n    - Date: 08.12.2026\n\(TimeTracking.staysNote)\n- [ ] Mail\n- [ ] 🔥 🕰️ Zeiterfassung für 07.12."))
		#expect(sameDay.state == state)
		// One more run of the same day adds no second note.
		let again = daily(sameDay.text, isNewDay: false, state: sameDay.state, entries: entries)
		#expect(again.text.components(separatedBy: TimeTracking.staysNote).count == 2)

		let newDay = daily(old, state: state, now: at(10, 7), entries: entries)
		#expect(!newDay.text.contains("08.12."))
		#expect(newDay.text.hasPrefix("## Daily\n\n- [ ] Mail\n- [ ] 🔥 🕰️ Zeiterfassung für 07.12.\n    - Date: 07.12.2026\n    - Start: 09:00"))
		#expect(newDay.state == TimeTracking.State(doneThrough: at(6), doneLater: [at(8)]))

		// The older day gets its tick: the state is one date again.
		let ticked = newDay.text.replacingOccurrences(of: "- [ ] 🔥 🕰️", with: "- [x] 🔥 🕰️")
		let later = daily(ticked, state: newDay.state, now: at(11, 7), entries: entries)
		#expect(later.text == "## Daily\n\n- [ ] Mail")
		#expect(later.state == TimeTracking.State(doneThrough: at(10)))
		#expect(daily(later.text, state: later.state, now: at(12, 7), entries: entries).text == "## Daily\n\n- [ ] Mail")
	}

	@Test func theTaskGetsItsTimesAfterTheUserAssignedInTiming() {
		let first = daily(entries: [entry(8, (9, 0), (10, 0)), entry(8, (10, 0), (11, 0), .unassigned)])
		#expect(first.text == "## Daily\n\n- [ ] 🕰️ Zeiterfassung für 08.12.\n    - Assign in Timing first: 50 % of the time has no project")
		let second = daily(first.text, isNewDay: false, state: first.state, entries: [entry(8, (9, 0), (11, 0))])
		#expect(second.text == "## Daily\n\n- [ ] 🕰️ Zeiterfassung für 08.12.\n    - Date: 08.12.2026\n    - Start: 09:00\n    - End: 11:00\n    - Pause: 0 min")
		// The user assigned the time to another project: the day has no work.
		let third = daily(first.text, isNewDay: false, state: first.state, entries: [entry(8, (9, 0), (11, 0), .other)])
		#expect(third.text == "## Daily")
		#expect(third.state == TimeTracking.State(doneThrough: at(8)))
	}

	@Test func aDatabaseThatCannotBeReadKeepsTheOpenTasks() {
		let old = "## Daily\n\n- [ ] 🕰️ Zeiterfassung für 07.12.\n    - Date: 07.12.2026\n- [x] 🕰️ Zeiterfassung für 08.12.\n- [ ] Mail"
		let state = TimeTracking.State(doneThrough: at(6))
		let result = daily(old, state: state, now: at(10, 7), entries: nil)
		#expect(result.text == "## Daily\n\n- [ ] 🕰️ Zeiterfassung für 07.12.\n    - Date: 07.12.2026\n- [ ] Mail")
		#expect(result.state == TimeTracking.State(doneThrough: at(6), doneLater: [at(8)]))
	}

	@Test func theStateComesBackFromTheDefaults() {
		let defaults = MemoryDefaults()
		#expect(TimeTracking.State(in: defaults, calendar: utcCalendar) == nil)
		let state = TimeTracking.State(doneThrough: at(6), doneLater: [at(8)])
		state.store(in: defaults, calendar: utcCalendar)
		#expect(TimeTracking.State(in: defaults, calendar: utcCalendar) == state)
	}
}

private struct SQLiteError: Error {
	let message: String
}

/// Makes a database like the one of Timing in a new folder, runs the SQL in it, and returns its folder and path.
private func makeDatabase(sql: String) throws -> (folder: URL, path: String) {
	let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TimingTests-\(UUID().uuidString)")
	try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
	let path = folder.appendingPathComponent("SQLite.db").path
	let tables = """
		CREATE TABLE Project (id INTEGER PRIMARY KEY, title TEXT NOT NULL, parentID INTEGER);
		CREATE TABLE AppActivity (id INTEGER PRIMARY KEY, startDate REAL NOT NULL, endDate REAL NOT NULL, projectID INTEGER,
			isDeleted BOOLEAN NOT NULL DEFAULT 0);
		CREATE TABLE TaskActivity (id INTEGER PRIMARY KEY, startDate REAL NOT NULL, endDate REAL NOT NULL, projectID INTEGER,
			isDeleted BOOLEAN NOT NULL DEFAULT 0);
		INSERT INTO Project VALUES (1, 'Work', NULL), (2, 'Private', NULL), (3, 'Client', 1);
		"""
	var connection: OpaquePointer?
	defer { sqlite3_close(connection) }
	guard sqlite3_open(path, &connection) == SQLITE_OK, sqlite3_exec(connection, tables + sql, nil, nil, nil) == SQLITE_OK else {
		throw SQLiteError(message: String(cString: sqlite3_errmsg(connection)))
	}
	return (folder, path)
}

@Suite struct TimingTests {
	@Test func entriesGetTheirKindFromTheProject() throws {
		let (folder, path) = try makeDatabase(sql: """
			INSERT INTO AppActivity (startDate, endDate, projectID, isDeleted) VALUES
				(400, 500, 2, 0), (100, 200, 1, 0), (200, 300, 3, 0), (300, 400, NULL, 0), (500, 600, 1, 1);
			""")
		defer { try? FileManager.default.removeItem(at: folder) }
		let interval = DateInterval(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 1000))
		#expect(Timing.entries(in: interval, database: path)?.map(\.kind) == [.work, .work, .unassigned, .other])
	}

	@Test func aTaskOfTheUserReplacesTheRecordedEntriesInItsTime() throws {
		let (folder, path) = try makeDatabase(sql: """
			INSERT INTO AppActivity (startDate, endDate, projectID) VALUES (100, 300, NULL), (300, 350, 2), (450, 600, NULL);
			INSERT INTO TaskActivity (startDate, endDate, projectID, isDeleted) VALUES (200, 500, 1, 0), (0, 1000, 2, 1);
			""")
		defer { try? FileManager.default.removeItem(at: folder) }
		func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }
		#expect(Timing.entries(in: DateInterval(start: date(0), end: date(1000)), database: path) == [
			.init(start: date(100), end: date(200), kind: .unassigned),
			.init(start: date(200), end: date(500), kind: .work),
			.init(start: date(500), end: date(600), kind: .unassigned),
		])
	}

	@Test func entriesAreCutToTheInterval() throws {
		let (folder, path) = try makeDatabase(sql: "INSERT INTO AppActivity (startDate, endDate, projectID) VALUES (100, 200, 1), (250, 400, 1), (400, 500, 1);")
		defer { try? FileManager.default.removeItem(at: folder) }
		let interval = DateInterval(start: Date(timeIntervalSince1970: 150), end: Date(timeIntervalSince1970: 300))
		#expect(Timing.entries(in: interval, database: path) == [
			.init(start: Date(timeIntervalSince1970: 150), end: Date(timeIntervalSince1970: 200), kind: .work),
			.init(start: Date(timeIntervalSince1970: 250), end: Date(timeIntervalSince1970: 300), kind: .work),
		])
	}

	@Test func aMissingDatabaseGivesNil() {
		let path = FileManager.default.temporaryDirectory.appendingPathComponent("TimingTests-\(UUID().uuidString).db").path
		#expect(Timing.entries(in: DateInterval(start: .distantPast, end: .distantFuture), database: path) == nil)
		#expect(!FileManager.default.fileExists(atPath: path))
	}
}
