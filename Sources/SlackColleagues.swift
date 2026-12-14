import Foundation
import os

/// How long persons wait in Slack for some colleagues of the user, see ``SlackResponseTime``. The flyout of
/// ``SlackResponseCard`` shows one card for each colleague, see ``SlackColleagueCard``. The rules are the rules of the
/// waits for the user, with two limits:
/// - The token of the user reads only the conversations that the user can read. So a DM of a colleague with another
///   person gives no wait.
/// - Slack names the reactions only for the user of the token. So only a reply of a colleague ends a wait.
///
/// ``SlackReplies`` starts each read after an update without a failure. The store reads seldom, see ``interval``, one
/// colleague after the other and with a pause before each request, see ``pause``, because Slack allows only some
/// searches in a minute. A read gets the last ``SlackReplies/days`` days. For a colleague without a full history, it
/// then reads the last ``SlackResponseTime/historyDays`` days in parts, the newest first. The store keeps the time
/// down to which the history is complete, so a later read goes on from there, also after a start of the app. Each
/// colleague has a file of its own. The card of a colleague names what the read does, see ``note(for:slackFailure:)``,
/// and the log of the app has each step: `log show --last 1h --predicate 'category == "SlackColleagues"'`.
@MainActor
final class SlackColleagues: ObservableObject {
	static let shared = SlackColleagues(folder: Report.System.live.supportFolder)
	/// The first names of the colleagues, in the order of their cards.
	nonisolated static let names = ["Masoud", "Milad", "Mui"]
	/// The seconds from the end of a read to the start of the next one.
	static let interval: TimeInterval = 3600
	/// The seconds before each request. Slack allows about 20 searches in a minute, and an update of ``SlackReplies``
	/// needs most of them.
	nonisolated static let pause: TimeInterval = 12
	/// The most pages of each search for the last days.
	static let updatePages = 10
	/// The time down to which the history of each colleague is complete, by the name.
	static let completeKey = "slackColleagueHistoryComplete"
	/// The time at which the history of each colleague starts, by the name: ``SlackResponseTime/historyDays`` days
	/// before the first read.
	static let goalKey = "slackColleagueHistoryGoal"
	/// The time of the end of the last read.
	static let readKey = "slackColleagueLastRead"

	/// What the read of a colleague does, or why it gave no waits.
	enum State: Equatable {
		/// The read of the history has `days` of `count` days.
		case reading(days: Int, count: Int)
		/// No person in Slack has the name.
		case noPerson
		/// The last read failed, with the reason.
		case failed(String)
	}

	private static let log = Logger(subsystem: "local.claude-code-notifier.app", category: "SlackColleagues")

	/// The state of each colleague, by the name. A colleague without a state has the waits of the last read.
	@Published private(set) var states: [String: State] = [:]
	/// The core seconds of the waits for each colleague, by the name, for the chart.
	@Published private(set) var times: [String: SlackResponseTime.Times] = [:]
	/// The waits for each colleague that ended, by the name.
	private(set) var responses: [String: [SlackResponseTime.Response]] = [:]
	/// The read that runs.
	private(set) var running: Task<Void, Never>?
	/// The folder of the files, or `nil` to keep the waits only until the app quits.
	private let folder: URL?
	private let pause: TimeInterval
	private let defaults: UserDefaults
	private let now: () -> Date
	let calendar: Calendar

	init(folder: URL?, pause: TimeInterval = SlackColleagues.pause, defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init,
		calendar: Calendar = .current) {
		self.folder = folder
		self.pause = pause
		self.defaults = defaults
		self.now = now
		self.calendar = calendar
		for name in Self.names {
			guard let file = file(of: name) else { continue }
			let stored = SlackResponseTime.read(file)
			// Without its file, the history starts again. The read moves a file away that it cannot read.
			if !FileManager.default.fileExists(atPath: file.path) {
				set(nil, Self.completeKey, of: name)
				set(nil, Self.goalKey, of: name)
			}
			responses[name] = stored
			times[name] = SlackResponseTime.times(of: stored, calendar: calendar)
		}
	}

	/// The file with the waits for the colleague `name`, e.g. `slack-response-times-mui.json`.
	func file(of name: String) -> URL? {
		folder?.appendingPathComponent("slack-response-times-\(name.lowercased()).json")
	}

	/// The time of the colleague `name` in the dictionary `key` of the defaults.
	private func time(_ key: String, of name: String) -> Date? {
		(defaults.dictionary(forKey: key)?[name] as? Double).map(Date.init(timeIntervalSince1970:))
	}

	private func set(_ time: Date?, _ key: String, of name: String) {
		var times = defaults.dictionary(forKey: key) ?? [:]
		times[name] = time?.timeIntervalSince1970
		defaults.set(times, forKey: key)
	}

	private var lastRead: Date? {
		get { (defaults.object(forKey: Self.readKey) as? Double).map(Date.init(timeIntervalSince1970:)) }
		set { defaults.set(newValue?.timeIntervalSince1970, forKey: Self.readKey) }
	}

	/// Whether the history of the colleague `name` is complete down to its start.
	func isFilled(_ name: String) -> Bool {
		guard let complete = time(Self.completeKey, of: name), let goal = time(Self.goalKey, of: name) else { return false }
		return complete <= goal
	}

	/// The days of the history of `name` that are complete, or `nil` before the first read.
	func daysRead(_ name: String) -> Int? {
		guard let complete = time(Self.completeKey, of: name), let goal = time(Self.goalKey, of: name) else { return nil }
		return min(SlackResponseTime.historyDays, max(0, SlackResponseTime.historyDays - Int((complete.timeIntervalSince(goal) / 86_400).rounded(.up))))
	}

	/// A short text for the header of the card of `name` in place of the average, with its tooltip, or `nil` when the
	/// card has the full history.
	/// - Parameter slackFailure: The failure of the last update of ``SlackReplies``. No read starts after such an update.
	func note(for name: String, slackFailure: String? = nil) -> (text: String, tooltip: String)? {
		let total = SlackResponseTime.historyDays
		switch states[name] {
			case let .reading(days, count):
				return ("Reads history \(days)/\(count) d …", "The app reads the last \(count) days of Slack in parts, the newest first. "
					+ "This takes a long time, because the app waits \(Int(pause)) seconds before each request.")
			case .noPerson:
				return ("Not found in Slack", "No active person in Slack has the name »\(name)« as a word of the display name or the full name.")
			case let .failed(reason):
				return ("Read failed", "\(reason) The app tries again after one hour.")
			case nil:
				if isFilled(name) { return nil }
				if let slackFailure {
					return ("No Slack update", "The read starts after an update of the Slack card without a failure. The last update failed: \(slackFailure)")
				}
				if let days = daysRead(name), days > 0 {
					return ("History \(days)/\(total) d", "The read of the history goes on after an update of the Slack card, at the earliest one hour after the last read.")
				}
				return ("Not read yet", "The first read starts after an update of the Slack card, when the history of your own waits is complete.")
		}
	}

	/// The ID of the active person with the first name `name` in `users`, or `nil` without such a person: one word of
	/// the display name or of the full name is `name`. With more than one such person, the one with the lowest ID counts.
	nonisolated static func userID(of name: String, in users: [String: Slack.User]) -> String? {
		let word = Substring(name.lowercased())
		return users.filter { _, user in
			!user.isBot && !user.isDeleted && [user.name, user.realName].contains { $0.lowercased().split { !$0.isLetter }.contains(word) }
		}.keys.min()
	}

	/// Reads the waits for all colleagues, if no read runs and the last one ended at least ``interval`` ago. A failure
	/// ends the read, and the next read goes on.
	func update(_ slack: Slack, users: [String: Slack.User]) {
		let start = now()
		guard running == nil, lastRead.map({ start.timeIntervalSince($0) >= Self.interval }) ?? true else { return }
		Self.log.notice("Read starts, \(users.count, privacy: .public) users in Slack")
		running = Task { [weak self] in
			for name in Self.names {
				guard let id = Self.userID(of: name, in: users) else {
					Self.log.notice("\(name, privacy: .public): no person in Slack")
					self?.states[name] = .noPerson
					continue
				}
				guard await self?.read(name, id: id, slack, users: users, now: start) == true else { break }
			}
			Self.log.notice("Read ends")
			guard let self else { return }
			self.lastRead = self.now()
			self.running = nil
		}
	}

	/// Reads the waits for the colleague `name` with the ID `id`: the last ``SlackReplies/days`` days for a colleague
	/// with a history, then the parts of the history that are not complete, the newest first. Each part also reads the
	/// days after it again, because a reply can come up to ``SlackResponseTime/maxWait`` after its message.
	/// - Returns: `false` after a failure.
	private func read(_ name: String, id: String, _ slack: Slack, users: [String: Slack.User], now: Date) async -> Bool {
		let total = SlackResponseTime.historyDays
		if time(Self.completeKey, of: name) != nil {
			guard await readPart(of: name, id: id, slack, users: users, since: now.addingTimeInterval(-SlackResponseTime.maxWait), until: nil,
				pages: Self.updatePages, isUpdate: true) != nil else { return false }
		}
		if time(Self.goalKey, of: name) == nil { set(now.addingTimeInterval(-Double(total) * 86_400), Self.goalKey, of: name) }
		guard let goal = time(Self.goalKey, of: name) else { return true }
		var complete = time(Self.completeKey, of: name) ?? now
		while complete > goal {
			states[name] = .reading(days: daysRead(name) ?? 0, count: total)
			let since = max(goal, complete.addingTimeInterval(-Double(SlackResponseTime.historySlice) * 86_400))
			guard let reached = await readPart(of: name, id: id, slack, users: users, since: since,
				until: complete >= now ? nil : complete.addingTimeInterval(SlackResponseTime.maxWait), pages: SlackResponseTime.historyPages,
				isUpdate: false) else { return false }
			// A search with more pages than the store read is complete only down to its oldest match.
			guard reached < complete else {
				states[name] = .failed("A part of the history has more messages than Slack names.")
				return false
			}
			complete = reached
			set(reached, Self.completeKey, of: name)
		}
		states[name] = nil
		// The file marks the history, also without a wait.
		if let file = file(of: name), !FileManager.default.fileExists(atPath: file.path) { SlackResponseTime.write(responses[name] ?? [], to: file) }
		return true
	}

	/// Reads the messages of the colleague from `since` to `until` and keeps their waits.
	/// - Parameter isUpdate: The found waits replace the stored waits of this time, see
	///   ``SlackResponseTime/merged(stored:found:since:)``. Else they join them, see ``SlackResponseTime/filled(stored:found:)``.
	/// - Returns: The time down to which the messages are complete, or `nil` after a failure.
	private func readPart(of name: String, id: String, _ slack: Slack, users: [String: Slack.User], since: Date, until: Date?, pages: Int,
		isUpdate: Bool) async -> Date? {
		let found: (messages: [SlackSearchMessage], complete: Date, readMarks: [String: Double])
		do {
			found = try await SlackReplies.search(slack, me: id, users: users, since: since, until: until, calendar: calendar, pages: pages, pause: pause,
				withChannels: false, isSelf: false)
		} catch {
			let reason = (error as? Slack.Failure)?.description ?? error.localizedDescription
			Self.log.error("\(name, privacy: .public): the read failed: \(reason, privacy: .public)")
			states[name] = .failed(reason)
			return nil
		}
		let stored = responses[name] ?? []
		let yours = Set(stored.map { SlackResponseTime.conversation(ofKey: $0.key) })
		let (messages, limit, calendar) = (found.messages, found.complete, calendar)
		// Many messages take time, so the rules run off the main thread.
		let waits = await Task.detached {
			SlackResponseTime.responses(messages.filter { $0.time >= limit }, me: id, reactionTimes: [:], yours: yours, calendar: calendar)
		}.value
		keep(isUpdate ? SlackResponseTime.merged(stored: stored, found: waits, since: limit) : SlackResponseTime.filled(stored: stored, found: waits),
			for: name)
		Self.log.notice("\(name, privacy: .public): \(messages.count, privacy: .public) messages from \(limit, privacy: .public) on, \(waits.count, privacy: .public) waits, \(self.responses[name]?.count ?? 0, privacy: .public) stored")
		return found.complete
	}

	/// Makes `waits` the waits for the colleague `name`, also in the file.
	private func keep(_ waits: [SlackResponseTime.Response], for name: String) {
		guard waits != responses[name] ?? [] else { return }
		responses[name] = waits
		times[name] = SlackResponseTime.times(of: waits, calendar: calendar)
		if let file = file(of: name) { SlackResponseTime.write(waits, to: file) }
	}
}
