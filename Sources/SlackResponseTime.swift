import Foundation

// To remove the Slack response time: delete this file, `SlackResponseCard.swift` and their tests. Then remove
// the `StatsPair` in `StatsItem`, so that it shows only the usage card. In `SlackReplies`, remove `responses`, `responseTimes`,
// `places`, `history`, `historyPause`, `filling`, `fillFailed`, `doneMarks`, `record(_:me:now:since:complete:)`,
// `waitRules`, `keep(_:)`, `times(of:known:calendar:)` and `fillHistory(_:me:now:)`. Only they use the
// parameters `pages`, `pause` and `withChannels` and the result `complete` of `SlackReplies.search`, and `pause` with
// `searchRetries` in `Slack.search`.

/// How long a person waits for the user in Slack: from a message that asks the user for a reply to the response of the
/// user. ``SlackReplies`` finds the waits that ended at each update, and ``SlackResponseCard`` shows them.
/// - A wait starts with a message that the Slack card counts too: a message of a person in a conversation of yours
///   that needs a reply, see ``SlackReplies/isYours(_:me:)`` and ``SlackReplies/asksYou(_:me:)``.
/// - A wait ends with your first reply, see ``SlackReplies/answers(_:_:)``, or with your reaction, see
///   ``SlackReplies/reacted(after:in:)``. The earlier one counts.
/// - Only the core hours count, see ``coreSeconds(from:to:calendar:)``.
/// - The app keeps the waits of all days in a file, see ``historyName``, because each update reads only the last
///   days. A new file starts with the waits of the last ``historyDays`` days.
enum SlackResponseTime {
	/// A wait that ended.
	struct Response: Codable, Hashable {
		/// The conversation and the time of the response. So one response of the user is one wait.
		var key: String
		/// The time of the oldest message that the response answers.
		var start: Date
		/// The time of the response.
		var end: Date
		/// The response is a reaction, with the time at which the app saw it first.
		var isReaction: Bool
	}

	/// The waits of a week or a month.
	struct Period: Equatable {
		/// The start of the first workday of the week or the month.
		var date: Date
		/// The core seconds of each wait, the shortest first.
		var times: [TimeInterval]

		var count: Int { times.count }
		var median: TimeInterval? { SlackResponseTime.median(times) }
		var longest: TimeInterval? { times.max() }
	}

	/// What a column of the chart shows.
	enum Grain: String, Equatable {
		case week, month

		var unit: Calendar.Component { self == .week ? .weekOfYear : .month }
	}

	/// Where a wait counts in the chart: the starts of its day, its week and its month in the calendar, and its core
	/// seconds.
	struct Place: Equatable {
		var day: Date
		var week: Date
		var month: Date
		var seconds: TimeInterval

		/// The place of a wait of `seconds` that belongs to `day`.
		init(day: Date, seconds: TimeInterval, calendar: Calendar) {
			self.day = calendar.startOfDay(for: day)
			week = SlackResponseTime.start(of: .week, for: day, calendar: calendar)
			month = SlackResponseTime.start(of: .month, for: day, calendar: calendar)
			self.seconds = seconds
		}
	}

	/// The core seconds of the waits, by the start of their day, of their week and of their month.
	struct Times: Equatable {
		var days: [Date: [TimeInterval]] = [:]
		var weeks: [Date: [TimeInterval]] = [:]
		var months: [Date: [TimeInterval]] = [:]

		/// The core seconds of all waits.
		var all: [TimeInterval] { weeks.values.flatMap { $0 } }

		/// The core seconds of the waits of the last `count` days, with the day of `now`.
		func last(days count: Int, now: Date, calendar: Calendar) -> [TimeInterval] {
			guard let first = calendar.date(byAdding: .day, value: 1 - count, to: calendar.startOfDay(for: now)) else { return [] }
			return days.filter { $0.key >= first }.values.flatMap { $0 }
		}

		/// The core seconds of the waits of the last `count` months, with the day of `now`.
		func last(months count: Int, now: Date, calendar: Calendar) -> [TimeInterval] {
			let today = calendar.startOfDay(for: now)
			guard let before = calendar.date(byAdding: .month, value: -count, to: today),
				let first = calendar.date(byAdding: .day, value: 1, to: before) else { return [] }
			return days.filter { $0.key >= first }.values.flatMap { $0 }
		}

		mutating func add(_ place: Place) {
			days[place.day, default: []].append(place.seconds)
			weeks[place.week, default: []].append(place.seconds)
			months[place.month, default: []].append(place.seconds)
		}
	}

	/// What ends the wait of a message.
	enum Answer: Equatable {
		case at(Date, isReaction: Bool)
		/// A reaction without a time can be the first response, so the wait has no length.
		case unmeasured
	}

	/// The core hours of Monday to Friday, as minutes of the day: 10:30 to 17:00.
	static let coreStartMinute = 10 * 60 + 30
	static let coreEndMinute = 17 * 60
	/// The core seconds of one workday.
	static let coreDay = TimeInterval((coreEndMinute - coreStartMinute) * 60)
	/// The file of the history in the support folder of the app.
	static let historyName = "slack-response-times.json"
	/// The time at which the app saw each reaction of the user first, by ``SlackReplies/key(of:)`` of its message.
	static let seenKey = "seenOwnSlackReactions"
	/// The time of the last read of the reactions of the user.
	static let readKey = "ownSlackReactionsRead"
	/// For each reaction of the user without a time: the read before the app saw it. The reaction came after that read.
	static let afterKey = "ownSlackReactionsAfter"
	/// The `ts` of each message that the user hid with »Done« in the last ``historyDays`` days, by conversation, see
	/// ``SlackReplies/hide(_:)``.
	static let doneKey = "slackResponseDoneMarks"
	/// A new reaction has a time only when the read before it is at most this many core seconds old: two updates of
	/// ``SlackReplies``.
	static let maxError: TimeInterval = 10 * 60
	/// The name that a file of the history gets when the app cannot read it.
	static let brokenName = "slack-response-times.broken.json"
	/// The history of a new file starts with the waits of this many days, see ``SlackReplies/fillHistory(_:me:now:)``.
	static let historyDays = 730
	/// The days of one part of this read, see ``slices(before:days:length:)``.
	static let historySlice = 61
	/// The most pages of each search for the start of the history: Slack names no more pages.
	static let historyPages = 100
	/// The seconds between two pages of these searches. Slack allows about 20 searches in a minute, and an update of
	/// ``SlackReplies`` needs about 10 of them at the same time.
	static let historyPause: TimeInterval = 6
	/// The longest time from a message to its response that is a wait: the days that an update of ``SlackReplies``
	/// reads. So the start of the history has the same waits as the updates.
	static let maxWait = TimeInterval(SlackReplies.days) * 86_400
	/// The seconds from a failed start of the history to the next try.
	static let historyRetry: TimeInterval = 3600
	/// The number of days that the start of the history read. The value goes away with the file of the history. A
	/// history with fewer days than ``historyDays`` gets its start again.
	static let filledKey = "slackResponseHistoryFilled"

	// MARK: - Core hours

	/// Whether `day` is one of Monday to Friday.
	static func isWorkday(_ day: Date, calendar: Calendar) -> Bool {
		// 1 is Sunday and 7 is Saturday, as in ``Report/Schedule/weekdays``.
		![1, 7].contains(calendar.component(.weekday, from: day))
	}

	/// The core hours of `day`, or `nil` for a Saturday or a Sunday.
	static func coreHours(of day: Date, calendar: Calendar) -> DateInterval? {
		guard isWorkday(day, calendar: calendar),
			let start = calendar.date(bySettingHour: coreStartMinute / 60, minute: coreStartMinute % 60, second: 0, of: day),
			let end = calendar.date(bySettingHour: coreEndMinute / 60, minute: coreEndMinute % 60, second: 0, of: day), start < end
		else { return nil }
		return DateInterval(start: start, end: end)
	}

	/// The seconds from `start` to `end` that are in the core hours of `calendar`.
	static func coreSeconds(from start: Date, to end: Date, calendar: Calendar) -> TimeInterval {
		var seconds: TimeInterval = 0
		var day = calendar.startOfDay(for: start)
		while day < end, let next = calendar.date(byAdding: .day, value: 1, to: day) {
			if let core = coreHours(of: day, calendar: calendar) {
				seconds += max(0, min(core.end, end).timeIntervalSince(max(core.start, start)))
			}
			day = next
		}
		return seconds
	}

	/// The first moment in the core hours at or after `time`: `time` itself, or the start of the next core hours.
	static func firstCoreMoment(atOrAfter time: Date, calendar: Calendar) -> Date? {
		var day = calendar.startOfDay(for: time)
		// A week always has a workday.
		for _ in 0..<8 {
			if let core = coreHours(of: day, calendar: calendar), time < core.end { return max(core.start, time) }
			guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
			day = next
		}
		return nil
	}

	// MARK: - Waits

	/// The time at which the app saw each reaction of the user first: the times of `known` from `start` on, and `now`
	/// for a new reaction. Slack names no time for a reaction. So `now` is only right when the read before it is not
	/// long ago, see ``maxError``. Else, and at the first read, the reaction has the time of its message: that means
	/// no time, see ``answer(to:in:mine:reactionTimes:reactedAfter:)``.
	static func reactionTimes(of messages: [SlackSearchMessage], known: [String: Double], lastRead: Date?, now: Date, since start: Date,
		calendar: Calendar) -> [String: Double] {
		var seen = known.filter { $0.value >= start.timeIntervalSince1970 }
		let isExact = lastRead.map { $0 <= now && coreSeconds(from: $0, to: now, calendar: calendar) <= maxError } ?? false
		for message in messages where message.hasYourReaction && seen[SlackReplies.key(of: message)] == nil {
			seen[SlackReplies.key(of: message)] = (isExact ? max(now, message.time) : message.time).timeIntervalSince1970
		}
		return seen
	}

	/// For each reaction without a time, the time after which it came: the read before the one that saw it first, or
	/// the time of its message when that is later. `known` has the limits and `seen` the reactions of the reads before.
	/// The first read gives no limit.
	static func reactionLimits(of messages: [SlackSearchMessage], known: [String: Double], seen: [String: Double], lastRead: Date?, now: Date,
		since start: Date) -> [String: Double] {
		var limits = known.filter { $0.value >= start.timeIntervalSince1970 }
		guard let lastRead, lastRead <= now else { return limits }
		for message in messages where message.hasYourReaction && seen[SlackReplies.key(of: message)] == nil {
			limits[SlackReplies.key(of: message)] = max(lastRead, message.time).timeIntervalSince1970
		}
		return limits
	}

	/// Whether `message` starts a wait: it asks the user for a reply, and it is in no channel of alarms or merges. The
	/// rule reads the name of the channel, because a message loses its marks when the user reads the channel.
	static func counts(_ message: SlackSearchMessage, me: String) -> Bool {
		let quiet = SlackReplies.alarmChannels.union(SlackReplies.mergeChannels).map { "#" + $0 }
		return SlackReplies.asksYou(message, me: me) && !quiet.contains(message.channel)
	}

	/// What ends the wait of `message`, or `nil` when the message still waits: the first reply in `mine`, the messages
	/// of the user in the channel of `message` with the oldest first, or the first reaction of the user in `conversation`, the messages of the conversation of `message`.
	/// The earlier one counts. A reaction without a time ends the wait too, but then only a reply from before the
	/// reaction gives the wait a length: a reply that is not later than the limit of the reaction in `reactedAfter`, see
	/// ``reactionLimits(of:known:seen:lastRead:now:since:)``, or than the message of the reaction.
	static func answer(to message: SlackSearchMessage, in conversation: [SlackSearchMessage], mine: [SlackSearchMessage],
		reactionTimes: [String: Double], reactedAfter: [String: Double] = [:]) -> Answer? {
		// A search for the first later message keeps a long conversation fast.
		var (low, high) = (0, mine.count)
		while low < high {
			let middle = (low + high) / 2
			if mine[middle].time > message.time { high = middle } else { low = middle + 1 }
		}
		var end = mine[low...].first { SlackReplies.answers($0, message) }.map { (time: $0.time, isReaction: false) }
		var unknown: Date?
		for reacted in SlackReplies.reacted(after: message, in: conversation) {
			if let seen = reactionTimes[SlackReplies.key(of: reacted)].map(Date.init(timeIntervalSince1970:)), seen > reacted.time {
				if end.map({ seen < $0.time }) ?? true { end = (seen, true) }
			} else {
				let limit = max(reacted.time, reactedAfter[SlackReplies.key(of: reacted)].map(Date.init(timeIntervalSince1970:)) ?? reacted.time)
				unknown = min(unknown ?? limit, limit)
			}
		}
		if let unknown, end.map({ $0.time > unknown }) ?? true { return .unmeasured }
		return end.map { .at($0.time, isReaction: $0.isReaction) }
	}

	/// The waits in `messages` that ended, the oldest first. All messages of a conversation with the same response are
	/// one wait from the oldest of them. A wait without core time is no wait, e.g. a chat in the evening. A message with
	/// a response more than ``maxWait`` later starts no wait: such a response mostly has a new topic.
	/// - Parameter done: The `ts` of each message that the user hid with »Done«, by conversation. A hidden message and
	///   the older ones of its wait start no wait.
	/// - Parameter yours: The conversations that count without a look at their messages, see ``conversation(ofKey:)``.
	///   So a recorded wait stays when the message that made its conversation yours is too old for the search.
	static func responses(_ messages: [SlackSearchMessage], me: String, reactionTimes: [String: Double], reactedAfter: [String: Double] = [:],
		done: [String: [String]] = [:], yours: Set<String> = [], calendar: Calendar) -> [Response] {
		let unique = SlackReplies.deduped(messages)
		let mine = Dictionary(grouping: unique.filter { $0.userID == me }.sorted { $0.time < $1.time }, by: \.channelID)
		var found: [Response] = []
		for (conversation, group) in Dictionary(grouping: unique, by: SlackReplies.conversation(of:))
		where yours.contains(conversation) || SlackReplies.isYours(group, me: me) {
			var ended: [(message: SlackSearchMessage, end: Date, isReaction: Bool)] = []
			for message in group where counts(message, me: me) {
				if case let .at(end, isReaction)? = answer(to: message, in: group, mine: mine[message.channelID] ?? [], reactionTimes: reactionTimes,
					reactedAfter: reactedAfter), end.timeIntervalSince(message.time) <= maxWait {
					ended.append((message, end, isReaction))
				}
			}
			for mark in (done[conversation] ?? []).compactMap(Double.init) {
				guard let marked = ended.first(where: { Double($0.message.ts) == mark }) else { continue }
				ended.removeAll { $0.end == marked.end && (Double($0.message.ts) ?? 0) <= mark }
			}
			for (end, wait) in Dictionary(grouping: ended, by: { $0.end }) {
				guard let oldest = wait.min(by: { $0.message.time < $1.message.time }),
					let first = firstCoreMoment(atOrAfter: oldest.message.time, calendar: calendar), end > first
				else { continue }
				found.append(Response(key: conversation + "/" + String(format: "%.6f", end.timeIntervalSince1970),
					start: oldest.message.time, end: end, isReaction: oldest.isReaction))
			}
		}
		return found.sorted(by: comesBefore)
	}

	/// The conversation of a wait, see ``SlackReplies/conversation(of:)``: its key without the time of the response.
	static func conversation(ofKey key: String) -> String {
		key.lastIndex(of: "/").map { String(key[..<$0]) } ?? key
	}

	/// The order of the history: the oldest wait first.
	private static func comesBefore(_ first: Response, _ second: Response) -> Bool {
		first.start != second.start ? first.start < second.start : first.key < second.key
	}

	// MARK: - History

	/// The history after an update: `found` has the waits of the messages from `start` on, the time from which on the
	/// search is complete. A stored wait that starts
	/// before `start` stays as it is, because Slack does not name its messages any more. The found waits replace the
	/// other stored waits, so a reply that Slack names late corrects the history. For two waits with the same response,
	/// the one with the older start stays.
	static func merged(stored: [Response], found: [Response], since start: Date) -> [Response] {
		var byKey: [String: Response] = [:]
		for response in stored where response.start < start { byKey[response.key] = response }
		for response in found {
			if let old = byKey[response.key], old.start <= response.start { continue }
			byKey[response.key] = response
		}
		return byKey.values.sorted(by: comesBefore)
	}

	/// The parts of the time that the start of the history reads, the newest first: each one is at most `length` days
	/// long, and all of them are the last `days` days before `now`. So one search never has too many pages.
	static func slices(before now: Date, days: Int = historyDays, length: Int = historySlice) -> [DateInterval] {
		stride(from: 0, to: days, by: max(length, 1)).map { from in
			DateInterval(start: now.addingTimeInterval(-Double(min(from + length, days)) * 86_400), end: now.addingTimeInterval(-Double(from) * 86_400))
		}
	}

	/// The history with its start: `found` has the waits of the last ``historyDays`` days. Each stored wait stays, and
	/// the found waits with another response join them. For two waits with the same response, the one with the older
	/// start stays. A stored wait that is longer than ``maxWait`` goes away, because no rule gives such a wait.
	static func filled(stored: [Response], found: [Response]) -> [Response] {
		let kept = stored.filter { $0.end.timeIntervalSince($0.start) <= maxWait }
		var byKey = Dictionary(kept.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
		for response in found {
			if let old = byKey[response.key], old.start <= response.start { continue }
			byKey[response.key] = response
		}
		return byKey.values.sorted(by: comesBefore)
	}

	/// The waits in the file of the history, or none without a file. A file that the app cannot read gets the name
	/// ``brokenName``, so that the next write does not replace it.
	static func read(_ file: URL) -> [Response] {
		guard let data = try? Data(contentsOf: file) else { return [] }
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .secondsSince1970
		if let responses = try? decoder.decode([Response].self, from: data) { return responses }
		let broken = file.deletingLastPathComponent().appendingPathComponent(brokenName)
		try? FileManager.default.removeItem(at: broken)
		try? FileManager.default.moveItem(at: file, to: broken)
		return []
	}

	/// Writes the waits into the file of the history.
	static func write(_ responses: [Response], to file: URL) {
		let encoder = JSONEncoder()
		encoder.outputFormatting = .sortedKeys
		encoder.dateEncodingStrategy = .secondsSince1970
		guard let data = try? encoder.encode(responses) else { return }
		try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
		try? data.write(to: file, options: .atomic)
	}

	// MARK: - Weeks and months

	/// The middle value, or the mean of the two middle values.
	static func median(_ values: [TimeInterval]) -> TimeInterval? {
		let sorted = values.sorted()
		guard !sorted.isEmpty else { return nil }
		let middle = sorted.count / 2
		return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
	}

	/// Where `response` counts in the chart, or `nil` for a wait without core time. A wait belongs to the day of its
	/// first core moment: a message of Friday evening belongs to Monday.
	static func place(of response: Response, calendar: Calendar) -> Place? {
		guard let first = firstCoreMoment(atOrAfter: response.start, calendar: calendar), response.end > first else { return nil }
		return Place(day: first, seconds: coreSeconds(from: response.start, to: response.end, calendar: calendar), calendar: calendar)
	}

	/// The core seconds of the waits, by their weeks and their months in `calendar`.
	static func times(of responses: [Response], calendar: Calendar) -> Times {
		var times = Times()
		for response in responses {
			if let place = place(of: response, calendar: calendar) { times.add(place) }
		}
		return times
	}

	/// The start of the week or the month of `date`.
	static func start(of grain: Grain, for date: Date, calendar: Calendar) -> Date {
		calendar.dateInterval(of: grain.unit, for: date)?.start ?? date
	}

	/// The number of weeks or months from the first wait to `now`.
	static func count(_ times: Times, by grain: Grain, now: Date, calendar: Calendar) -> Int {
		let starts = grain == .week ? times.weeks.keys : times.months.keys
		guard let first = starts.min(), let newest = starts.max() else { return 0 }
		let last = max(newest, start(of: grain, for: now, calendar: calendar))
		// A change of the clock moves a start by an hour, so the weeks are rounded.
		if grain == .week { return Int((last.timeIntervalSince(first) / (7 * 86_400)).rounded()) + 1 }
		let (from, to) = (calendar.dateComponents([.year, .month], from: first), calendar.dateComponents([.year, .month], from: last))
		return ((to.year ?? 0) - (from.year ?? 0)) * 12 + (to.month ?? 0) - (from.month ?? 0) + 1
	}

	/// Each week or each month of `calendar` from the first wait to `now`, the oldest first, with the times of its
	/// waits. One without waits has no times.
	/// - Parameter limit: The most weeks or months. Of more, only the newest come.
	static func periods(_ times: Times, by grain: Grain, now: Date, calendar: Calendar, limit: Int = .max) -> [Period] {
		let byStart = grain == .week ? times.weeks : times.months
		guard var start = byStart.keys.min(), let newest = byStart.keys.max(), limit > 0 else { return [] }
		let last = max(newest, self.start(of: grain, for: now, calendar: calendar))
		let step = { (date: Date, steps: Int) in
			calendar.date(byAdding: grain.unit, value: steps, to: date).map { self.start(of: grain, for: $0, calendar: calendar) }
		}
		if limit < .max, let limited = step(last, 1 - limit), limited > start { start = limited }
		var periods: [Period] = []
		while start <= last {
			periods.append(Period(date: firstWorkday(from: start, calendar: calendar), times: (byStart[start] ?? []).sorted()))
			// A change of the clock can move the start of a day, so the next start is not always one step later.
			guard let next = step(start, 1), next > start else { break }
			start = next
		}
		return periods
	}

	/// The start of the first workday at or after the start of the day `day`.
	static func firstWorkday(from day: Date, calendar: Calendar) -> Date {
		var date = day
		// A week always has a workday.
		for _ in 0..<7 where !isWorkday(date, calendar: calendar) {
			guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { break }
			date = next
		}
		return date
	}
}
