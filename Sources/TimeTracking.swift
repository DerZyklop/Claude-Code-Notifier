import Foundation
import SQLite3

/// The database of Timing.app. Timing records which app is in front at each moment, and gives each entry a project.
/// The user can also make a task with a start, an end and a project.
enum Timing {
	static let database = FileManager.default.homeDirectoryForCurrentUser
		.appendingPathComponent("Library/Application Support/info.eurocomp.Timing2/SQLite.db").path
	/// The title of the project whose entries count as work, with the entries of its sub-projects.
	static let workProject = "Work"

	/// The entries that overlap `interval`, cut to it and sorted by their start, or `nil` if the database cannot be read
	/// right now. A task that the user made in Timing is one entry, and it replaces the recorded entries in its time,
	/// as in Timing.
	static func entries(in interval: DateInterval, database: String = database) -> [TimeTracking.Entry]? {
		var connection: OpaquePointer?
		defer { sqlite3_close(connection) }
		guard sqlite3_open_v2(database, &connection, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
		sqlite3_busy_timeout(connection, 200)
		guard let recorded = entries(of: "AppActivity", in: interval, connection),
			let tasks = entries(of: "TaskActivity", in: interval, connection) else { return nil }
		return (tasks + recorded.flatMap { $0.without(tasks) }).sorted { $0.start < $1.start }
	}

	/// The entries of one table that overlap `interval`, cut to it.
	private static func entries(of table: String, in interval: DateInterval, _ connection: OpaquePointer?) -> [TimeTracking.Entry]? {
		let query = """
			WITH RECURSIVE Tree(id, isWork) AS (
				SELECT id, title = '\(workProject)' FROM Project WHERE parentID IS NULL
				UNION ALL
				SELECT Project.id, Tree.isWork OR Project.title = '\(workProject)' FROM Project JOIN Tree ON Project.parentID = Tree.id
			)
			SELECT startDate, endDate, projectID IS NULL, COALESCE(Tree.isWork, 0)
			FROM \(table) LEFT JOIN Tree ON Tree.id = projectID
			WHERE isDeleted = 0 AND endDate > ?1 AND startDate < ?2
			"""
		var statement: OpaquePointer?
		defer { sqlite3_finalize(statement) }
		guard sqlite3_prepare_v2(connection, query, -1, &statement, nil) == SQLITE_OK else { return nil }
		sqlite3_bind_double(statement, 1, interval.start.timeIntervalSince1970)
		sqlite3_bind_double(statement, 2, interval.end.timeIntervalSince1970)

		var entries: [TimeTracking.Entry] = []
		while true {
			switch sqlite3_step(statement) {
			case SQLITE_DONE:
				return entries
			case SQLITE_ROW:
				let start = Date(timeIntervalSince1970: sqlite3_column_double(statement, 0))
				let end = Date(timeIntervalSince1970: sqlite3_column_double(statement, 1))
				let kind: TimeTracking.Entry.Kind = sqlite3_column_int(statement, 2) != 0 ? .unassigned
					: sqlite3_column_int(statement, 3) != 0 ? .work : .other
				entries.append(.init(start: max(start, interval.start), end: min(end, interval.end), kind: kind))
			default:
				return nil
			}
		}
	}
}

/// The tasks »🕰️ Zeiterfassung für dd.MM.« in the section »Daily« of the morning overview. Each past day with work gets
/// one task, with the values for the time tracking of Dr. Plano as sub-items: date, start, end and pause. A task stays
/// until the user ticks it.
///
/// The day that runs gets no task: the user can still work after the entry, so its times can change. A day that is over
/// cannot change any more.
enum TimeTracking {
	/// One entry of Timing.
	struct Entry: Equatable {
		enum Kind {
			case work
			/// Timing gave the entry no project.
			case unassigned
			/// A project that is not work, e.g. »Private«.
			case other
		}

		var start: Date
		var end: Date
		var kind: Kind

		/// The parts of the entry outside the time of `others`.
		func without(_ others: [Entry]) -> [Entry] {
			var parts = [self]
			for other in others {
				parts = parts.flatMap { part -> [Entry] in
					guard other.start < part.end, other.end > part.start else { return [part] }
					var rest: [Entry] = []
					if part.start < other.start { rest.append(.init(start: part.start, end: other.start, kind: part.kind)) }
					if other.end < part.end { rest.append(.init(start: other.end, end: part.end, kind: part.kind)) }
					return rest
				}
			}
			return parts
		}
	}

	/// What the task of one day shows.
	enum Day: Equatable {
		/// Too much time has no project. The user assigns it in Timing first, and a later run gives the times.
		case assignFirst(percent: Int)
		/// `end` − `start` − pause is the work time of Timing in whole minutes. So `end` is not the real end, if the real
		/// pause is above ``maximumPause`` or the times have seconds.
		case times(start: Date, end: Date, pauseMinutes: Int)
	}

	/// The days that need no task any more. A day is the start of its calendar day.
	struct State: Equatable {
		/// Each day up to this one is done.
		var doneThrough: Date
		/// The done days after ``doneThrough``: the user ticked them while an older day is still open.
		var doneLater: Set<Date> = []
	}

	static let title = "🕰️ Zeiterfassung für "
	/// The sub-item of a ticked task after a run of the same day.
	static let staysNote = "    - Note: the first overview of the next day removes this entry"
	/// A day with less work than this gets no task.
	static let minimumWork: TimeInterval = 30 * 60
	/// The longest pause that the time tracking of Dr. Plano takes. A day with more pause shows this pause and an earlier end.
	static let maximumPause: TimeInterval = 180 * 60
	/// Above this share of time without a project in all recorded time, the task asks the user to assign it first.
	static let unassignedLimit = 0.1
	/// The first run gives a task to this many past days.
	static let firstDays = 7

	/// The start of `day` for the time tracking: the time of the schedule, so that work after midnight counts for the
	/// day before.
	static func start(of day: Date, schedule: Report.Schedule, calendar: Calendar) -> Date {
		calendar.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: day) ?? day
	}

	/// `day` from the time of the schedule to the same time on the next date.
	static func interval(of day: Date, schedule: Report.Schedule, calendar: Calendar) -> DateInterval {
		let start = start(of: day, schedule: schedule, calendar: calendar)
		return DateInterval(start: start, end: max(start, self.start(of: self.day(day, plus: 1, calendar), schedule: schedule, calendar: calendar)))
	}

	/// The newest day that is over at `now`. Each weekday counts, also one that the schedule does not have.
	static func lastPastDay(now: Date, schedule: Report.Schedule, calendar: Calendar) -> Date {
		let today = calendar.startOfDay(for: now)
		return day(today, plus: start(of: today, schedule: schedule, calendar: calendar) <= now ? -1 : -2, calendar)
	}

	static func day(_ day: Date, plus days: Int, _ calendar: Calendar) -> Date {
		calendar.startOfDay(for: calendar.date(byAdding: .day, value: days, to: day) ?? day)
	}

	/// What the task of a day with these entries shows, or `nil` for a day with too little work for a task.
	static func day(of entries: [Entry]) -> Day? {
		func seconds(_ kind: Entry.Kind) -> TimeInterval {
			entries.filter { $0.kind == kind }.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
		}
		let work = seconds(.work), unassigned = seconds(.unassigned)
		// The unassigned time can be work, so it counts for the minimum until the user assigned it.
		guard work + unassigned >= minimumWork else { return nil }
		let share = unassigned / (work + unassigned + seconds(.other))
		if share > unassignedLimit { return .assignFirst(percent: Int((share * 100).rounded())) }
		let spans = entries.filter { $0.kind == .work }
		guard work >= minimumWork, let first = spans.map(\.start).min(), let last = spans.map(\.end).max() else { return nil }
		// Each time between the work entries is pause, so the worked time is the work time that Timing shows.
		let pause = min(maximumPause, max(0, last.timeIntervalSince(first) - work))
		// Dr. Plano takes whole minutes. The end comes from the rounded values, so that they give the work time.
		let start = Date(timeIntervalSince1970: (first.timeIntervalSince1970 / 60).rounded(.down) * 60)
		let workMinutes = Int((work / 60).rounded()), pauseMinutes = Int((pause / 60).rounded())
		return .times(start: start, end: start.addingTimeInterval(Double(workMinutes + pauseMinutes) * 60), pauseMinutes: pauseMinutes)
	}

	static func formatter(_ format: String, _ calendar: Calendar) -> DateFormatter {
		let formatter = DateFormatter()
		formatter.calendar = calendar
		formatter.timeZone = calendar.timeZone
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = format
		return formatter
	}

	/// The lines of the task of `day`, e.g. `- [ ] 🕰️ Zeiterfassung für 08.12.` with its sub-items.
	/// - Parameter fire: The task gets a 🔥, because the user worked on a later day.
	static func task(for day: Date, _ value: Day, fire: Bool, calendar: Calendar) -> [String] {
		let line = "- [ ] " + (fire ? "🔥 " : "") + title + formatter("dd.MM.", calendar).string(from: day)
		switch value {
		case .assignFirst(let percent):
			return [line, "    - Assign in Timing first: \(percent) % of the time has no project"]
		case .times(let start, let end, let pauseMinutes):
			let time = formatter("HH:mm", calendar)
			// An end after midnight names its date.
			let endDate = calendar.isDate(end, inSameDayAs: day) ? "" : " (\(formatter("dd.MM.", calendar).string(from: end)))"
			return [line, "    - Date: \(formatter("dd.MM.yyyy", calendar).string(from: day))", "    - Start: \(time.string(from: start))",
				"    - End: \(time.string(from: end))\(endDate)", "    - Pause: \(pauseMinutes) min"]
		}
	}

	/// The day and the tick of a task line of the time tracking, or `nil` for another line. The title has no year, so
	/// the day is the newest one with this date up to `lastDay`.
	static func parsed(_ line: String, lastDay: Date, calendar: Calendar) -> (day: Date, isTicked: Bool)? {
		guard line.hasPrefix("- ["), let box = line.dropFirst(3).first, line.dropFirst(4).hasPrefix("] ") else { return nil }
		let rest = line.dropFirst(6).drop { $0 == "🔥" || $0 == " " }
		guard rest.hasPrefix(title) else { return nil }
		let numbers = rest.dropFirst(title.count).split(separator: ".").map { Int($0.trimmingCharacters(in: .whitespaces)) }
		guard numbers.count == 2, let dayNumber = numbers[0], let month = numbers[1] else { return nil }
		let year = calendar.component(.year, from: lastDay)
		let days = [year, year - 1].compactMap { calendar.date(from: DateComponents(year: $0, month: month, day: dayNumber)) }
		guard let day = days.first(where: { $0 <= lastDay }) else { return nil }
		return (day, box == "x" || box == "X")
	}

	/// The section »Daily« with one open task for each past day with work that is not done, below its other tasks, and
	/// the new state. The sub-items of each open task are new, so a day that the user assigned in Timing shows its
	/// times. On a new day, a ticked task goes away and its day is done. On the same day, it stays and gets ``staysNote``. A task older than the last day with work gets
	/// a 🔥. If `entries` gives `nil`, the open tasks stay as they are.
	/// - Parameter state: `nil` on the first run. Then the last ``firstDays`` days get a task.
	static func withTasks(inDaily text: String, isNewDay: Bool, state: State?, now: Date, schedule: Report.Schedule,
		calendar: Calendar, entries: (DateInterval) -> [Entry]?) -> (text: String, state: State) {
		let lastDay = lastPastDay(now: now, schedule: schedule, calendar: calendar)
		var state = state ?? State(doneThrough: day(lastDay, plus: -firstDays, calendar))

		// Each part is one task of the time tracking with its sub-items, or one other line.
		var parts: [(lines: [String], task: (day: Date, isTicked: Bool)?)] = []
		for line in text.components(separatedBy: "\n") {
			let isSubItem = line.first?.isWhitespace == true && !line.trimmingCharacters(in: .whitespaces).isEmpty
			if isSubItem, parts.last?.task != nil {
				parts[parts.count - 1].lines.append(line)
			} else {
				parts.append(([line], parsed(line, lastDay: lastDay, calendar: calendar)))
			}
		}
		var done = state.doneLater
		if isNewDay {
			done.formUnion(parts.compactMap { $0.task?.isTicked == true ? $0.task?.day : nil })
			parts.removeAll { $0.task?.isTicked == true }
		}
		// A task that the user ticked today stays until the next day, with a note that tells so.
		for index in parts.indices where parts[index].task?.isTicked == true && !parts[index].lines.contains(staysNote) {
			parts[index].lines.append(staysNote)
		}
		let tickedToday = Set(parts.compactMap { $0.task?.isTicked == true ? $0.task?.day : nil })
		state.doneLater = done.filter { $0 > state.doneThrough }

		var values: [Date: Day] = [:]
		var day = self.day(state.doneThrough, plus: 1, calendar)
		while day <= lastDay {
			if !done.contains(day), !tickedToday.contains(day) {
				guard let entries = entries(interval(of: day, schedule: schedule, calendar: calendar)) else {
					return (parts.flatMap(\.lines).joined(separator: "\n"), state)
				}
				values[day] = self.day(of: entries)
			}
			day = self.day(day, plus: 1, calendar)
		}

		var next = self.day(state.doneThrough, plus: 1, calendar)
		while next <= lastDay, done.contains(next) || (values[next] == nil && !tickedToday.contains(next)) {
			state.doneThrough = next
			next = self.day(next, plus: 1, calendar)
		}
		state.doneLater = done.filter { $0 > state.doneThrough }

		parts.removeAll { $0.task?.isTicked == false }
		var lines = parts.flatMap(\.lines)
		while lines.count > 1, lines.last?.isEmpty == true { lines.removeLast() }
		let open = values.keys.filter { $0 > state.doneThrough }.sorted()
		let lastWorked = (open + state.doneLater + tickedToday).max()
		// The first task comes after an empty line below the heading.
		if !open.isEmpty, !lines.contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("- [") }) { lines.append("") }
		for day in open {
			guard let value = values[day] else { continue }
			lines += task(for: day, value, fire: lastWorked.map { day < $0 } ?? false, calendar: calendar)
		}
		return (lines.joined(separator: "\n"), state)
	}
}

extension TimeTracking.State {
	private static let doneThroughKey = "timeTrackingDoneThrough"
	private static let doneLaterKey = "timeTrackingDoneLater"

	/// The stored state, or `nil` before the first run.
	init?(in defaults: UserDefaults, calendar: Calendar) {
		let formatter = TimeTracking.formatter("yyyy-MM-dd", calendar)
		guard let doneThrough = defaults.string(forKey: Self.doneThroughKey).flatMap(formatter.date) else { return nil }
		self.init(doneThrough: doneThrough, doneLater: Set((defaults.stringArray(forKey: Self.doneLaterKey) ?? []).compactMap(formatter.date)))
	}

	func store(in defaults: UserDefaults, calendar: Calendar) {
		let formatter = TimeTracking.formatter("yyyy-MM-dd", calendar)
		defaults.set(formatter.string(from: doneThrough), forKey: Self.doneThroughKey)
		defaults.set(doneLater.sorted().map(formatter.string), forKey: Self.doneLaterKey)
	}
}
