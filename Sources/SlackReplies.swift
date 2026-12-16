import AppKit
import Foundation
import os

/// A message of a Slack search, as ``SlackReplies`` needs it.
struct SlackSearchMessage: Equatable {
	var channelID: String
	/// `#name`, `DM` or `Group DM`.
	var channel: String
	/// A DM or a group DM.
	var isDM: Bool
	var userID: String
	var user: String
	var isBot: Bool
	/// The ID of the message in its channel.
	var ts: String
	var time: Date
	/// The `ts` of the first message of the thread, for an answer in a thread.
	var threadTS: String?
	var text: String
	var mentionsYou: Bool
	var permalink: String
	/// The search for the threads with you found the message.
	var isInYourThread = false
	/// A post in a channel of the user that the user did not read in Slack, see ``SlackReplies/posts(_:me:users:since:calendar:)``
	/// and ``SlackReplies/unread(in:_:me:users:since:calendar:keepsMarkAtOwnPost:known:)``.
	var isUnread = false
	/// A message in a channel of ``SlackReplies/alarmChannels``.
	var isAlarm = false
	/// A message in a channel of ``SlackReplies/mergeChannels``.
	var isMerge = false
	/// The message has a reaction of the user.
	var hasYourReaction = false
	/// The message mentions all persons of its channel: »@here«, »@channel« or »@everyone«.
	var mentionsAll = false
}

/// A conversation in Slack that waits for your reply: its messages of others after your last message. The list keeps
/// it after a restart of the app, see ``SlackReplies/listKey``.
struct SlackWaiting: Equatable, Codable {
	/// The key of the conversation, see ``SlackReplies/conversation(of:)``.
	var conversation: String
	/// The author of the newest message.
	var user: String
	/// `#name`, `DM` or `Group DM`, with »↪« before it for a thread.
	var channel: String
	/// The texts of the messages, the oldest first.
	var texts: [String]
	/// The newest message.
	var time: Date
	var ts: String
	var channelID: String
	var threadTS: String?
	var permalink: String
	/// An unread message in a channel of ``SlackReplies/alarmChannels`` waits in it.
	var isAlarm = false
	/// An unread message in a channel of ``SlackReplies/mergeChannels``: the item reminds of nothing, see
	/// ``SlackReplies/reminders``. Each merge is a conversation of its own.
	var isMerge = false
	/// An unread post in a channel of the user that is not yours, e.g. in #general: the item reminds of nothing, like a
	/// merge.
	var isPost = false
	/// The emojis of the reactions of others on a message of yours, e.g. »👍 🎉«. The item is then no conversation:
	/// `user` names the persons, `texts` has your message, and `time` and `ts` are of the newest reaction, see
	/// ``SlackReplies/reactionItems(_:seen:)``.
	var reaction: String?
	/// The `ts` of the message, for an item whose `ts` is not of a message.
	var messageTS: String?

	/// A merge, a post or a reaction: the item is only in the list, see ``SlackReplies/reminders``. It has the silence of each
	/// other item, see ``SlackReplies/silence(_:for:)``.
	var isQuiet: Bool { isMerge || isPost || reaction != nil }
}

/// The Slack conversations that wait for your reply. The app searches the messages of the last ``days`` days every
/// ``interval``, with the token of DiDi, see ``Report/slack()``. A conversation waits for you when it is yours and a
/// person wrote in it after you:
/// - Yours: a DM or a group DM, a thread with a message of you, or a conversation that mentions you.
/// - A conversation: a thread, the messages of a DM outside threads, or a message in a channel with its thread.
/// - A short message without »?«, e.g. »ok« or »merged«, needs no reply.
/// - A reaction of yours answers the message and the older messages of its conversation, also an unread one.
/// - A post in a channel of the user that the user did not read in Slack also waits, also a short one and one of a bot.
///   When the conversation is not yours, it waits only in the menu, like a merge, see ``reminders``. The filters of the user
///   hide some of these posts, see ``SlackFilters``.
/// - A message in a channel of ``alarmChannels`` waits in the same way, and it is as important as an important
///   session: its conversation comes first, and the red ring and the sound of an important session stay on, see
///   ``holdsRing``.
/// - A message in a channel of ``mergeChannels`` waits in the same way, but only in the menu: it comes last, and it
///   has no light, no sound and no place in the bubble, see ``reminders``.
/// - A reaction of another person on a message of yours is an item too, only in the menu like a merge, see
///   ``reactions(_:me:users:since:calendar:)``.
/// These rules decide which conversations come into the list. An item leaves the list only by »Done« or by a filter of
/// the user: a reply, a reaction or a read in Slack does not remove it, see ``merged(kept:found:filtered:)``.
/// The menu bar shows the waiting conversations with a light, a sound and the bubble, see ``StatusMenu``. A silenced
/// conversation plays no sound and does not count in the bubble for a time, see ``silence(_:for:)``. A merge and a
/// reaction have a silence too: it only moves them out of the short card, see ``SlackCard/short(_:max:isSilent:)``.
/// Each update also records how long the persons waited for your responses, see ``SlackResponseTime``.
@MainActor
final class SlackReplies: ObservableObject {
	static let shared = SlackReplies(client: { try await Report.didi.slack() },
		history: Report.System.live.supportFolder.appendingPathComponent(SlackResponseTime.historyName), colleagues: .shared)
	nonisolated static let days = 7
	/// The log names each update that failed: `log show --last 1h --predicate 'category == "SlackReplies"'`.
	private static let log = Logger(subsystem: "local.claude-code-notifier.app", category: "SlackReplies")
	static let interval: TimeInterval = 5 * 60
	/// The menu updates the list when it opens and the list is older than this.
	static let maxAge: TimeInterval = 60
	/// The most pages of each search, each with 100 messages.
	nonisolated static let maxPages = 5
	/// The names of the channels in which each unread message outside threads is an alarm, see ``holdsRing``.
	nonisolated static let alarmChannels: Set<String> = ["feueralarm"]
	/// The names of the channels in which each unread message outside threads is a merge, e.g. of the Bitbucket app.
	nonisolated static let mergeChannels: Set<String> = ["bitbucket-merge-watch"]
	/// The `ts` of the newest message that the user hid, by conversation, see ``hide(_:)``.
	static let hiddenKey = "hiddenSlackReplies"
	/// The read mark of each channel of ``mergeChannels``, by its name, see ``readMark(lastRead:mine:known:)``.
	static let readMarksKey = "slackReadMarks"
	/// The list as JSON, so that it stays after a restart of the app, see ``merged(kept:found:filtered:)``.
	static let listKey = "slackRepliesList"

	/// Whether the login shell has a Slack token. Without one, the menu has no Slack card.
	@Published private(set) var hasToken = false
	/// The list: the waiting conversations and the reactions on your messages, also the hidden ones, see
	/// ``comesBefore(_:_:)`` and ``merged(kept:found:filtered:)``.
	@Published private(set) var waiting: [SlackWaiting] = []
	/// The reason why the last update failed.
	@Published private(set) var failure: String?
	/// The names of the channels of the user, without »#«, for the filters, see ``loadChannels()``.
	@Published private(set) var channels: [String] = []
	/// What the last update read, so that a new filter applies without a search, see ``filtersChanged()``.
	private var source: (messages: [SlackSearchMessage], reactions: [SlackWaiting], me: String)?
	/// The waits of persons for you that ended, of all days that the app recorded, see ``SlackResponseTime``.
	@Published private(set) var responses: [SlackResponseTime.Response] = []
	/// The core seconds of the waits of ``responses`` by their weeks and their months in ``calendar``, for the chart.
	/// The store computes them only when the waits change.
	private(set) var responseTimes = SlackResponseTime.Times()
	/// The place of each wait in the chart, so that the store computes it one time.
	private var places: [SlackResponseTime.Response: SlackResponseTime.Place] = [:]
	/// The task that gives the history its start, while it runs, see ``fillHistory(_:me:now:)``.
	private(set) var filling: Task<Void, Never>?
	/// The time of the last start of the history that failed.
	private var fillFailed: Date?
	private(set) var updated: Date?

	private let client: () async throws -> Slack
	/// The file that keeps ``responses``, or `nil` to keep them only until the app quits.
	private let history: URL?
	private let historyPause: TimeInterval
	private let defaults: UserDefaults
	private let now: () -> Date
	/// The calendar of the core hours, and of the weeks and the months in ``responseTimes``.
	let calendar: Calendar
	private let openURL: (URL) -> Void
	private let hasApp: () -> Bool
	/// The waits for the colleagues, or `nil` to read none.
	private let colleagues: SlackColleagues?
	private var slack: Slack?
	private var me: String?
	/// The ID of the workspace, for the link into the Slack app.
	private var team: String?
	private var users: (list: [String: Slack.User], date: Date)?
	/// An update runs, for the update button of the card.
	@Published private(set) var isRefreshing = false
	private var timer: Timer?

	init(client: @escaping () async throws -> Slack, history: URL? = nil, historyPause: TimeInterval = SlackResponseTime.historyPause,
		defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init, calendar: Calendar = .current,
		openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
		hasApp: @escaping () -> Bool = { NSWorkspace.shared.urlForApplication(toOpen: URL(string: "slack://open")!) != nil },
		colleagues: SlackColleagues? = nil) {
		self.client = client
		self.colleagues = colleagues
		self.history = history
		self.historyPause = historyPause
		self.defaults = defaults
		self.now = now
		self.calendar = calendar
		let stored = history.map(SlackResponseTime.read) ?? []
		// Without its file, the history starts again.
		if let history, !FileManager.default.fileExists(atPath: history.path) { defaults.removeObject(forKey: SlackResponseTime.filledKey) }
		responses = stored
		(places, responseTimes) = Self.times(of: stored, known: [:], calendar: calendar)
		self.openURL = openURL
		self.hasApp = hasApp
		waiting = Self.storedList(in: defaults)
		silences = SilenceStorage.load(SettingsKey.slackSilences, from: defaults, at: now())
		for key in silences.keys { endSilenceInTime(key) }
	}

	/// Updates the list now, every ``interval``, and after the Mac wakes.
	func start() {
		timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
			Task { @MainActor in await self?.refresh() }
		}
		NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
			Task { @MainActor in await self?.refresh() }
		}
		Task { await refresh() }
	}

	func refreshIfStale() {
		guard updated.map({ now().timeIntervalSince($0) > Self.maxAge }) ?? true else { return }
		Task { await refresh() }
	}

	func refresh() async {
		guard !isRefreshing else { return }
		isRefreshing = true
		defer { isRefreshing = false }
		do {
			let slack: Slack
			if let cached = self.slack { slack = cached } else { slack = try await client() }
			self.slack = slack
			hasToken = true
			let me: String
			if let cached = self.me {
				me = cached
			} else {
				let identity = try await slack.identity()
				me = identity.user
				team = identity.team
			}
			self.me = me
			let now = now()
			// The names change seldom, so a day is fine.
			if users.map({ now.timeIntervalSince($0.date) > 86_400 }) ?? true { users = (try await slack.users(), now) }
			let start = now.addingTimeInterval(-Double(Self.days) * 86_400)
			let (messages, complete, readMarks) = try await Self.search(slack, me: me, users: users?.list ?? [:], since: start, calendar: calendar,
				readMarks: defaults.dictionary(forKey: Self.readMarksKey) as? [String: Double] ?? [:])
			defaults.set(readMarks, forKey: Self.readMarksKey)
			source = (messages, [], me)
			var reactionItems: [SlackWaiting] = []
			if let reactions = try await Self.reactions(slack, me: me, users: users?.list ?? [:], since: start, calendar: calendar) {
				let known = defaults.dictionary(forKey: Self.seenReactionsKey) as? [String: Double]
				let seen = Self.seenTimes(of: reactions, known: known, now: now, since: start)
				defaults.set(seen, forKey: Self.seenReactionsKey)
				let found = Self.reactionItems(reactions, seen: seen)
				// The reactions of the first read are old, so the list starts without them.
				if known == nil { for item in found { hidden[item.conversation] = item.ts } }
				reactionItems = found
				source?.reactions = found
			}
			record(messages, me: me, now: now, since: start, complete: complete)
			update(messages: messages, reactions: reactionItems, me: me)
			// A silence ends with a new message in its conversation, and when its item leaves the list.
			let ongoing = silences.filter { key, silence in waiting.contains { $0.conversation == key && Self.holds(silence, for: $0) } }
			if ongoing.count != silences.count { silences = ongoing }
			failure = nil
			updated = now
			hidden = hidden.filter { (Double($0.value) ?? 0) >= start.timeIntervalSince1970 }
			if history != nil, filling == nil, defaults.object(forKey: SlackResponseTime.filledKey) as? Int ?? 0 < SlackResponseTime.historyDays,
				fillFailed.map({ now.timeIntervalSince($0) >= SlackResponseTime.historyRetry }) ?? true {
				filling = Task { [weak self] in
					await self?.fillHistory(slack, me: me, now: now)
					self?.filling = nil
				}
			}
			// The colleagues come after the start of the own history: Slack allows only some searches in a minute.
			if filling == nil, defaults.object(forKey: SlackResponseTime.filledKey) as? Int ?? 0 >= SlackResponseTime.historyDays {
				colleagues?.update(slack, users: users?.list ?? [:])
			}
		} catch Slack.Failure.noToken {
			Self.log.notice("Update without a token")
			slack = nil
			hasToken = false
			source = nil
			waiting = []
			failure = nil
			updated = now()
		} catch {
			// The next update reads the token again, for a new token.
			slack = nil
			failure = (error as? Slack.Failure)?.description ?? error.localizedDescription
			Self.log.error("Update failed: \(self.failure ?? "", privacy: .public)")
			updated = now()
		}
	}

	private var hidden: [String: String] {
		get { defaults.dictionary(forKey: Self.hiddenKey) as? [String: String] ?? [:] }
		set { defaults.set(newValue, forKey: Self.hiddenKey) }
	}

	/// The `ts` of each message that the user hid, by conversation, for ``SlackResponseTime``. ``hidden`` has only the
	/// newest one of a conversation.
	private var doneMarks: [String: [String]] {
		get { defaults.dictionary(forKey: SlackResponseTime.doneKey) as? [String: [String]] ?? [:] }
		set { defaults.set(newValue, forKey: SlackResponseTime.doneKey) }
	}

	/// Adds the waits that ended in `messages`, the messages from `start` on, to ``responses`` and to the file of the
	/// history. It also keeps the time at which the app saw each reaction of yours first. Before `complete`, a search had
	/// more messages than it read, so the waits from before that time stay as they are.
	private func record(_ messages: [SlackSearchMessage], me: String, now: Date, since start: Date, complete: Date) {
		let lastRead = (defaults.object(forKey: SlackResponseTime.readKey) as? Double).map(Date.init(timeIntervalSince1970:))
		let known = defaults.dictionary(forKey: SlackResponseTime.seenKey) as? [String: Double] ?? [:]
		let seen = SlackResponseTime.reactionTimes(of: messages, known: known, lastRead: lastRead, now: now, since: start, calendar: calendar)
		let after = SlackResponseTime.reactionLimits(of: messages, known: defaults.dictionary(forKey: SlackResponseTime.afterKey) as? [String: Double] ?? [:],
			seen: known, lastRead: lastRead, now: now, since: start)
		defaults.set(seen, forKey: SlackResponseTime.seenKey)
		defaults.set(after, forKey: SlackResponseTime.afterKey)
		defaults.set(now.timeIntervalSince1970, forKey: SlackResponseTime.readKey)
		// The marks stay as long as the start of the history reads back.
		let oldest = now.timeIntervalSince1970 - Double(SlackResponseTime.historyDays) * 86_400
		doneMarks = doneMarks.mapValues { $0.filter { (Double($0) ?? 0) >= oldest } }.filter { !$0.value.isEmpty }
		let rules = waitRules
		let found = SlackResponseTime.responses(messages.filter { $0.time >= complete }, me: me, reactionTimes: seen, reactedAfter: rules.reactedAfter,
			done: rules.done, yours: rules.yours, calendar: calendar)
		keep(SlackResponseTime.merged(stored: responses, found: found, since: complete))
	}

	/// What the rules of the waits need from the store: the limits of the reactions of the user, the marks of »Done«,
	/// and the conversations of the recorded waits.
	private var waitRules: (reactedAfter: [String: Double], done: [String: [String]], yours: Set<String>) {
		(defaults.dictionary(forKey: SlackResponseTime.afterKey) as? [String: Double] ?? [:], doneMarks.merging(hidden.mapValues { [$0] }) { $0 + $1 },
			Set(responses.map { SlackResponseTime.conversation(ofKey: $0.key) }))
	}

	/// Makes `waits` the waits of ``responses`` and of the file of the history.
	private func keep(_ waits: [SlackResponseTime.Response]) {
		guard waits != responses else { return }
		(places, responseTimes) = Self.times(of: waits, known: places, calendar: calendar)
		responses = waits
		if let history { SlackResponseTime.write(waits, to: history) }
	}

	/// The places of `waits` in the chart and their times. A wait of `known` keeps its place.
	private nonisolated static func times(of waits: [SlackResponseTime.Response], known: [SlackResponseTime.Response: SlackResponseTime.Place],
		calendar: Calendar) -> (places: [SlackResponseTime.Response: SlackResponseTime.Place], times: SlackResponseTime.Times) {
		var places: [SlackResponseTime.Response: SlackResponseTime.Place] = [:]
		var times = SlackResponseTime.Times()
		for wait in waits {
			guard let place = known[wait] ?? SlackResponseTime.place(of: wait, calendar: calendar) else { continue }
			places[wait] = place
			times.add(place)
		}
		return (places, times)
	}

	/// Gives the history its start, one time: the waits of the last ``SlackResponseTime/historyDays`` days. The store
	/// reads them in parts, the newest first, see ``SlackResponseTime/slices(before:days:length:)``, and keeps the waits
	/// after each part. The searches have many pages, so they take some minutes, see
	/// ``SlackResponseTime/historyPause``. The updates go on in this time. A reaction from before the first update has
	/// no time, so in these days only your replies end a wait. A message that the user hid with »Done« still starts a
	/// wait when the store does not have its mark. A failure keeps the parts that the store read, and an update tries
	/// again after ``SlackResponseTime/historyRetry``. A store without a file has no such start. When the user deletes
	/// the file, the next start of the app gives the history its start again.
	private func fillHistory(_ slack: Slack, me: String, now: Date) async {
		let start = now.addingTimeInterval(-Double(SlackResponseTime.historyDays) * 86_400)
		var messages: [SlackSearchMessage] = []
		var complete = start
		for (index, slice) in SlackResponseTime.slices(before: now).enumerated() {
			guard let found = try? await Self.search(slack, me: me, users: users?.list ?? [:], since: slice.start, until: index == 0 ? nil : slice.end,
				calendar: calendar, pages: SlackResponseTime.historyPages, pause: historyPause, withChannels: false) else {
				fillFailed = self.now()
				return
			}
			messages += found.messages
			// Each part is complete down to its start, so the newest parts are complete from the last part on.
			complete = found.complete
			let (read, limit, rules, calendar) = (messages, complete, waitRules, calendar)
			let known = defaults.dictionary(forKey: SlackResponseTime.seenKey) as? [String: Double] ?? [:]
			// Many messages take time, so the rules run off the main thread.
			let waits = await Task.detached {
				let seen = SlackResponseTime.reactionTimes(of: read, known: known, lastRead: nil, now: now, since: start, calendar: calendar)
				return SlackResponseTime.responses(read.filter { $0.time >= limit }, me: me, reactionTimes: seen, reactedAfter: rules.reactedAfter,
					done: rules.done, yours: rules.yours, calendar: calendar)
			}.value
			keep(SlackResponseTime.filled(stored: responses, found: waits))
			// After a search with more pages than the store read, the older parts have a gap before them.
			if found.complete > slice.start { break }
		}
		// The file marks the start, also without a wait: without the file, the next start of the app reads the days again.
		if let history, !FileManager.default.fileExists(atPath: history.path) { SlackResponseTime.write(responses, to: history) }
		defaults.set(SlackResponseTime.historyDays, forKey: SlackResponseTime.filledKey)
	}

	/// Applies the filters of the user to the messages of the last update, without a new search.
	func filtersChanged() {
		guard let source else { return }
		update(messages: source.messages, reactions: source.reactions, me: source.me)
	}

	/// Makes the list from the messages and the reactions of an update and from the stored list, see
	/// ``merged(kept:found:filtered:)``, and stores it.
	private func update(messages: [SlackSearchMessage], reactions: [SlackWaiting], me: String) {
		let found = Self.waiting(SlackFilters.load(from: defaults).applied(to: messages), me: me) + reactions
		let filtered = Set(Self.waiting(messages, me: me).map(\.conversation)).subtracting(found.map(\.conversation))
		waiting = Self.merged(kept: Self.unhidden(Self.storedList(in: defaults), hidden: hidden), found: found, filtered: filtered)
		defaults.set(try? JSONEncoder().encode(waiting), forKey: Self.listKey)
	}

	/// The stored list, see ``listKey``.
	private static func storedList(in defaults: UserDefaults) -> [SlackWaiting] {
		defaults.data(forKey: listKey).flatMap { try? JSONDecoder().decode([SlackWaiting].self, from: $0) } ?? []
	}

	/// The list after an update: each item of `found`, and each item of `kept` whose conversation `found` does not have.
	/// So an item leaves the list only by »Done«, see ``hide(_:)``: a reply, a reaction or a read in Slack does not
	/// remove it, and its age does not either. A filter of the user removes the conversations of `filtered`.
	nonisolated static func merged(kept: [SlackWaiting], found: [SlackWaiting], filtered: Set<String>) -> [SlackWaiting] {
		var items = Dictionary(kept.filter { !filtered.contains($0.conversation) }.map { ($0.conversation, $0) }) { first, _ in first }
		for item in found { items[item.conversation] = item }
		return items.values.sorted(by: comesBefore)
	}

	/// Reads the names of the channels of the user from Slack. After a failure, the old names stay.
	func loadChannels() async {
		var slack = self.slack
		if slack == nil { slack = try? await client() }
		guard let slack, let found = try? await slack.memberChannels(types: "public_channel,private_channel") else { return }
		channels = found.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
	}

	/// The waiting conversations without the hidden ones.
	var shown: [SlackWaiting] {
		Self.unhidden(waiting, hidden: hidden)
	}

	/// The items without the ones that the user hid, see ``hide(_:)``.
	private nonisolated static func unhidden(_ items: [SlackWaiting], hidden: [String: String]) -> [SlackWaiting] {
		items.filter { item in hidden[item.conversation].flatMap(Double.init).map { (Double(item.ts) ?? 0) > $0 } ?? true }
	}

	/// Hides the conversation until a newer message of another person waits in it.
	func hide(_ item: SlackWaiting) {
		objectWillChange.send()
		hidden[item.conversation] = item.ts
		doneMarks[item.conversation, default: []].append(item.ts)
	}

	/// The silenced conversations, by their key, see ``silence(_:for:)``. The mark of a silence is the `ts` of the newest
	/// message of its conversation. A merge has the key and the `ts` of its own message, so each merge has its own
	/// silence. A reaction item has the key of your message, and the time of its newest reaction as the mark, so a new
	/// reaction on the message ends its silence, and a removed reaction does not. They stay when the app restarts.
	@Published private(set) var silences: [String: Silence<String>] = [:] {
		didSet { SilenceStorage.store(silences, as: SettingsKey.slackSilences, in: defaults) }
	}

	/// Silences the conversation for `duration` seconds, e.g. when the user opens it from the menu: it plays no sound,
	/// see ``holdsSound``. The silence ends early when another person writes a new message in the conversation. A new
	/// silence replaces the old one. With an infinite `duration`, only a new message ends the silence.
	func silence(_ item: SlackWaiting, for duration: TimeInterval = SessionStore.silenceDuration) {
		silences[item.conversation] = Silence(mark: item.ts, for: duration, from: now())
		endSilenceInTime(item.conversation)
	}

	/// Silences the conversation for a short time when the user opens it from the menu, so that it does not ring again.
	/// A merge and a reaction never ring, so a click does not silence them: they keep their place in the short card.
	func silenceForOpen(_ item: SlackWaiting) {
		if !item.isQuiet { silence(item) }
	}

	/// Ends the silence of the conversation at its end, while no new silence replaces it.
	private func endSilenceInTime(_ key: String) {
		guard let silence = silences[key] else { return }
		let end = silence.end
		silence.atEnd(from: now()) { [weak self] in
			guard let self, self.silences[key]?.end == end else { return }
			self.silences[key] = nil
		}
	}

	/// Ends the silence of the conversation, see ``silence(_:for:)``.
	func unsilence(_ item: SlackWaiting) {
		silences[item.conversation] = nil
	}

	/// The end of the silence of the conversation, or `nil` when it is not silent.
	func silenceEnd(of item: SlackWaiting) -> Date? {
		guard let silence = silences[item.conversation], Self.holds(silence, for: item), silence.end > now() else { return nil }
		return silence.end
	}

	/// Whether the silence still holds for the item: the item has nothing newer than the mark. An older `ts` holds it
	/// too, e.g. when a person removes the newest reaction or deletes the newest message.
	private nonisolated static func holds(_ silence: Silence<String>, for item: SlackWaiting) -> Bool {
		guard let ts = Double(item.ts), let mark = Double(silence.mark) else { return item.ts == silence.mark }
		return ts <= mark
	}

	/// Whether the silence of the conversation moves it out of the short card: it lasts ``MenuSplit/shortSilence`` or
	/// longer, see ``SlackCard/short(_:max:isSilent:)``.
	func leavesShortCard(_ item: SlackWaiting) -> Bool {
		silenceEnd(of: item).map { $0.timeIntervalSince(now()) >= MenuSplit.shortSilence } ?? false
	}

	/// What the row of the conversation silences: this conversation only.
	func silenceTarget(for item: SlackWaiting) -> SilenceTarget {
		SilenceTarget(kind: .slack, end: silenceEnd(of: item), silence: { [weak self] in self?.silence(item, for: $0) },
			unsilence: { [weak self] in self?.unsilence(item) })
	}

	/// The shown conversations without the merges and the reactions: the light, the sound and the bubble are only for
	/// them. A merge or a reaction is never one of them, with or without a silence.
	var reminders: [SlackWaiting] {
		shown.filter { !$0.isQuiet }
	}

	/// Whether a shown conversation is not silenced: its sound then repeats, see ``AttentionBubble/hold(_:)``.
	var holdsSound: Bool {
		!unsilenced.isEmpty
	}

	/// Whether an alarm waits and is not silenced: the red ring, the red wave and the sound of an important session
	/// then stay on, like for ``SessionStore/holdsRing``.
	var holdsRing: Bool {
		unsilenced.contains(where: \.isAlarm)
	}

	/// The conversations of the short card that are not silenced, without the merges and the reactions: the bubble of
	/// the menu bar counts them, see ``StatusMenu``.
	var unsilenced: [SlackWaiting] {
		first.filter { !$0.isQuiet && silenceEnd(of: $0) == nil }
	}

	/// The conversations of the short card, see ``SlackCard/short(_:max:isSilent:)``. Only they change the icon of the
	/// menu bar. A conversation that only the expanded card shows does not change it.
	var first: [SlackWaiting] {
		Array(shown.filter { !leavesShortCard($0) }.prefix(MenuSplit.maxSlack))
	}

	/// The next time when a silent conversation comes back to the short card, see ``leavesShortCard(_:)``.
	var nextReturnToShortCard: Date? {
		let now = now()
		return shown.compactMap { silenceEnd(of: $0) }.filter { $0 != .distantFuture }
			.map { $0.addingTimeInterval(-MenuSplit.shortSilence) }.filter { $0 > now }.min()
	}

	/// Opens the newest message of the conversation in the Slack app, else in the browser.
	func open(_ item: SlackWaiting) {
		let appURL = team.flatMap { hasApp() ? Self.appURL(of: item, team: $0) : nil }
		if let url = appURL ?? URL(string: item.permalink) { openURL(url) }
	}

	/// The link that opens the message in the Slack app, with its thread. The docs of Slack name only `team` and `id`.
	/// The app also reads `message` and `thread_ts`, and without them it opens the channel.
	nonisolated static func appURL(of item: SlackWaiting, team: String) -> URL? {
		var components = URLComponents(string: "slack://channel")!
		components.queryItems = [URLQueryItem(name: "team", value: team), URLQueryItem(name: "id", value: item.channelID),
			URLQueryItem(name: "message", value: item.messageTS ?? item.ts)] + (item.threadTS.map { [URLQueryItem(name: "thread_ts", value: $0)] } ?? [])
		return components.url
	}

	// MARK: - Rules

	/// The messages of five searches: the threads with you, the mentions of you, your DMs, your own messages, and the
	/// messages with a reaction of yours. The
	/// searches overlap, so a message can come more than once. One more search for each channel of ``alarmChannels``
	/// and ``mergeChannels`` adds its unread messages, see ``unread(in:_:me:users:since:calendar:keepsMarkAtOwnPost:known:)``.
	/// One more search adds the unread posts of the other channels of the user, see ``posts(_:me:users:since:calendar:)``.
	/// - Parameter end: Only the messages before this time, or `nil` for all.
	/// - Parameter pages: The most pages of each of the five searches.
	/// - Parameter pause: The seconds before each search and between two pages of a search.
	/// - Parameter withChannels: `false` leaves out the searches for the channels.
	/// - Parameter isSelf: `false` reads the messages of another person `me`, see ``queries(for:isSelf:)``.
	/// - Parameter readMarks: The read marks of the last search, by the name of the channel, see
	///   ``readMark(lastRead:mine:known:)``.
	/// - Returns: The messages, and the time from which on they are complete: `start`, or the time of the oldest match
	///   of a search that had more pages than `pages`. Also the read marks of the channels of ``mergeChannels`` now.
	nonisolated static func search(_ slack: Slack, me: String, users: [String: Slack.User], since start: Date, until end: Date? = nil, calendar: Calendar,
		pages: Int = maxPages, pause: TimeInterval = 0, withChannels: Bool = true, isSelf: Bool = true, readMarks: [String: Double] = [:]) async throws
		-> (messages: [SlackSearchMessage], complete: Date, readMarks: [String: Double]) {
		var messages: [SlackSearchMessage] = []
		var complete = start
		var marks: [String: Double] = [:]
		for query in queries(for: me, isSelf: isSelf) {
			let isInYourThread = query.hasPrefix("with:")
			let hasYourReaction = query.hasPrefix("hasmy:")
			if pause > 0 { try await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000)) }
			let found = try await slack.search(query, since: start, until: end, calendar: calendar, maxPages: pages, pause: pause)
			if found.isCut, let oldest = found.matches.map(\.time).min() { complete = max(complete, oldest) }
			for found in found.matches {
				if var message = message(found.match, time: found.time, me: me, users: users, isInYourThread: isInYourThread) {
					message.hasYourReaction = hasYourReaction
					messages.append(message)
				}
			}
		}
		guard withChannels else { return (messages, complete, marks) }
		for name in alarmChannels.union(mergeChannels).sorted() {
			let (isAlarm, isMerge) = (alarmChannels.contains(name), mergeChannels.contains(name))
			// Only in a merge channel, a post of yours does not read the posts before it.
			let unread = try await unread(in: name, slack, me: me, users: users, since: start, calendar: calendar,
				keepsMarkAtOwnPost: isMerge, known: readMarks[name])
			if isMerge, let mark = unread.mark { marks[name] = mark }
			messages += unread.messages.map { message in
				var message = message
				message.isAlarm = isAlarm
				message.isMerge = isMerge
				return message
			}
		}
		messages += try await posts(slack, me: me, users: users, since: start, calendar: calendar)
		return (messages, complete, marks)
	}

	/// The searches for the conversations of `user`: the threads with the user, the mentions, the DMs to the user, the
	/// messages of the user and the messages with a reaction of the user. For another person, `in:` reads the DM of the
	/// user of the token with the person. Slack names the reactions only for the user of the token, so another person
	/// has no such search.
	nonisolated static func queries(for user: String, isSelf: Bool) -> [String] {
		["with:<@\(user)> is:thread", "<@\(user)>", isSelf ? "to:me" : "in:<@\(user)>", "from:<@\(user)>"] + (isSelf ? ["hasmy:reaction"] : [])
	}

	/// The posts of others in the channels of the user that the user did not read in Slack: the ones after the read mark
	/// of their channel. One search reads the newest ``maxPages`` pages of all channels, so an older post is missing
	/// when the channels have more messages. The read mark covers no answers in threads, so they do not count. The
	/// channels of ``alarmChannels`` and ``mergeChannels`` have searches of their own.
	nonisolated static func posts(_ slack: Slack, me: String, users: [String: Slack.User], since start: Date, calendar: Calendar) async throws
		-> [SlackSearchMessage] {
		let channels = try await slack.memberChannels(types: "public_channel,private_channel")
		let skipped = alarmChannels.union(mergeChannels)
		let found = try await slack.search("", since: start, calendar: calendar, maxPages: maxPages).matches
			.compactMap { message($0.match, time: $0.time, me: me, users: users) }
			.filter { channels[$0.channelID] != nil && !skipped.contains(String($0.channel.dropFirst())) && $0.threadTS == nil && $0.userID != me }
		var posts: [SlackSearchMessage] = []
		// Only the channels with a post need their read mark.
		for (channelID, messages) in Dictionary(grouping: found, by: \.channelID).sorted(by: { $0.key < $1.key }) {
			guard let lastRead = try await slack.lastRead(channel: channelID).flatMap(Double.init) else { continue }
			posts += messages.filter { (Double($0.ts) ?? 0) > lastRead }.map { message in
				var message = message
				message.isUnread = true
				return message
			}
		}
		return posts
	}

	/// The read mark of a channel that counts. Slack moves its mark `lastRead` to each post of yours, also when you
	/// did not read the posts before it, e.g. for a post that an app writes in your name. So a mark at one of the
	/// posts `mine` does not count, and `known`, the mark before it, stays.
	nonisolated static func readMark(lastRead: Double, mine: [Double], known: Double?) -> Double {
		guard mine.contains(lastRead), let known, known < lastRead else { return lastRead }
		return known
	}

	/// The messages of others in the channel `name` that the user did not read in Slack: the ones after the read mark of
	/// the channel. The read mark covers no answers in threads, so they do not count.
	/// - Parameters:
	///   - keepsMarkAtOwnPost: A read mark at a post of yours does not count, see ``readMark(lastRead:mine:known:)``.
	///   - known: The read mark of the last search.
	/// - Returns: The messages, and the read mark that counts now, or `nil` when Slack names none.
	nonisolated static func unread(in name: String, _ slack: Slack, me: String, users: [String: Slack.User], since start: Date,
		calendar: Calendar, keepsMarkAtOwnPost: Bool = false, known: Double? = nil) async throws -> (messages: [SlackSearchMessage], mark: Double?) {
		let all = try await slack.search("in:#\(name)", since: start, calendar: calendar, maxPages: maxPages).matches
			.compactMap { message($0.match, time: $0.time, me: me, users: users) }
			.filter { $0.channel == "#" + name && $0.threadTS == nil }
		let found = all.filter { $0.userID != me }
		guard let channelID = all.first?.channelID, let lastRead = try await slack.lastRead(channel: channelID).flatMap(Double.init)
		else { return ([], nil) }
		let mine = all.filter { $0.userID == me }.compactMap { Double($0.ts) }
		let mark = keepsMarkAtOwnPost ? readMark(lastRead: lastRead, mine: mine, known: known) : lastRead
		return (found.filter { (Double($0.ts) ?? 0) > mark }.map { message in
			var message = message
			message.isUnread = true
			return message
		}, mark)
	}

	/// A match of a search as a message, or `nil` for a match without a user, e.g. of an app.
	nonisolated static func message(_ match: [String: Any], time: Date, me: String, users: [String: Slack.User], isInYourThread: Bool = false)
		-> SlackSearchMessage? {
		guard let userID = match["user"] as? String, let channel = match["channel"] as? [String: Any],
			let channelID = channel["id"] as? String, let ts = match["ts"] as? String, let permalink = match["permalink"] as? String
		else { return nil }
		let name = channel["name"] as? String ?? ""
		let isIM = channel["is_im"] as? Bool == true || channelID.hasPrefix("D")
		let isGroupDM = channel["is_mpim"] as? Bool == true || name.hasPrefix("mpdm-")
		let ownText = match["text"] as? String ?? ""
		let text = ownText.isEmpty ? attachmentText(of: match) : ownText
		// Only an answer has the thread in its link.
		let threadTS = URLComponents(string: permalink)?.queryItems?.first { $0.name == "thread_ts" }?.value.flatMap { $0 == ts ? nil : $0 }
		return SlackSearchMessage(channelID: channelID, channel: isIM ? "DM" : isGroupDM ? "Group DM" : "#" + name, isDM: isIM || isGroupDM,
			userID: userID, user: users[userID]?.name ?? match["username"] as? String ?? userID,
			isBot: match["bot_id"] is String || users[userID]?.isBot == true, ts: ts, time: time, threadTS: threadTS,
			text: Slack.readable(text, users: users).trimmingCharacters(in: .whitespacesAndNewlines),
			mentionsYou: ownText.contains("<@\(me)>") || ownText.contains("<@\(me)|"), permalink: permalink, isInYourThread: isInYourThread,
			mentionsAll: ["<!here", "<!channel", "<!everyone"].contains { ownText.contains($0) })
	}

	/// The text of the attachments of a match, for a message of an app without a text of its own: for each attachment
	/// its summary, e.g. »@Mui merged pull request #12«, and below it its text without the marks of bold text.
	nonisolated static func attachmentText(of match: [String: Any]) -> String {
		(match["attachments"] as? [[String: Any]] ?? []).flatMap { attachment in
			[attachment["fallback"] as? String, (attachment["text"] as? String)?.replacingOccurrences(of: "*", with: "")]
		}.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
	}

	/// The key of the conversation of `message`: its thread, else its DM, else the message with its thread.
	nonisolated static func conversation(of message: SlackSearchMessage) -> String {
		if let thread = message.threadTS { return "\(message.channelID)/\(thread)" }
		return message.isDM ? message.channelID : "\(message.channelID)/\(message.ts)"
	}

	/// Whether `message` asks for a reply: a text with »?«, or one of at least ``Slack/minimumLength`` characters.
	nonisolated static func needsReply(_ text: String) -> Bool {
		text.contains("?") || text.count >= Slack.minimumLength
	}

	/// Whether your message `reply` answers `message`: it comes later in the same conversation. Outside a thread, a later
	/// message of yours anywhere in the DM answers too, and in a channel, a later message of yours outside threads.
	nonisolated static func answers(_ reply: SlackSearchMessage, _ message: SlackSearchMessage) -> Bool {
		guard reply.channelID == message.channelID, reply.time > message.time else { return false }
		if conversation(of: reply) == conversation(of: message) { return true }
		return message.threadTS == nil && (message.isDM || reply.threadTS == nil)
	}

	/// The key of `message` in its channel, e.g. for the time of a reaction on it.
	nonisolated static func key(of message: SlackSearchMessage) -> String {
		message.channelID + "/" + message.ts
	}

	/// Each message one time: the searches overlap. A message keeps each mark that one of its duplicates has.
	nonisolated static func deduped(_ messages: [SlackSearchMessage]) -> [SlackSearchMessage] {
		var unique: [String: SlackSearchMessage] = [:]
		for message in messages {
			let key = key(of: message)
			if let old = unique[key] {
				unique[key]?.isInYourThread = old.isInYourThread || message.isInYourThread
				unique[key]?.isUnread = old.isUnread || message.isUnread
				unique[key]?.isAlarm = old.isAlarm || message.isAlarm
				unique[key]?.isMerge = old.isMerge || message.isMerge
				unique[key]?.hasYourReaction = old.hasYourReaction || message.hasYourReaction
			} else {
				unique[key] = message
			}
		}
		return Array(unique.values)
	}

	/// Whether the conversation with `messages` is yours: a DM or a group DM, a thread with a message of you, or a
	/// conversation that mentions you.
	nonisolated static func isYours(_ messages: [SlackSearchMessage], me: String) -> Bool {
		messages.contains { $0.isDM || $0.userID == me || $0.isInYourThread || $0.mentionsYou }
	}

	/// The messages of the conversation `messages` with a reaction of yours that answers `message`: the message itself
	/// and the newer ones.
	nonisolated static func reacted(after message: SlackSearchMessage, in messages: [SlackSearchMessage]) -> [SlackSearchMessage] {
		messages.filter { $0.hasYourReaction && $0.time >= message.time }
	}

	/// Whether `message` is a message of a person that asks you for a reply, see ``needsReply(_:)``.
	nonisolated static func asksYou(_ message: SlackSearchMessage, me: String) -> Bool {
		message.userID != me && !message.isBot && needsReply(message.text)
	}

	/// The conversations of `messages` that wait for the user `me`: the alarms first, the merges last, and in each group
	/// the newest first.
	nonisolated static func waiting(_ messages: [SlackSearchMessage], me: String) -> [SlackWaiting] {
		let unique = deduped(messages)
		let mine = unique.filter { $0.userID == me }
		return Dictionary(grouping: unique, by: conversation(of:)).compactMap { conversation, messages -> SlackWaiting? in
			guard Self.isYours(messages, me: me) || messages.contains(where: \.isUnread) else { return nil }
			let isYours = Self.isYours(messages, me: me)
			let open = messages.filter { message in
				guard message.userID != me else { return false }
				// A reaction of yours answers the message and the older ones of the conversation.
				if !reacted(after: message, in: messages).isEmpty { return false }
				return message.isUnread || asksYou(message, me: me) && !mine.contains { answers($0, message) }
			}.sorted { $0.time < $1.time }
			guard let newest = open.last else { return nil }
			return SlackWaiting(conversation: conversation, user: newest.user,
				channel: newest.threadTS == nil ? newest.channel : "↪ \(newest.channel)", texts: open.map(\.text),
				time: newest.time, ts: newest.ts, channelID: newest.channelID, threadTS: newest.threadTS, permalink: newest.permalink,
				isAlarm: open.contains(where: \.isAlarm), isMerge: open.contains(where: \.isMerge),
				isPost: !isYours && !open.contains { $0.isAlarm || $0.isMerge })
		}.sorted(by: comesBefore)
	}

	/// The order of the list: the alarms first, the merges, the posts and the reactions last, and in each group the newest first.
	nonisolated static func comesBefore(_ first: SlackWaiting, _ second: SlackWaiting) -> Bool {
		if first.isAlarm != second.isAlarm { return first.isAlarm }
		return first.isQuiet != second.isQuiet ? second.isQuiet : first.time > second.time
	}

	/// The lines of the newest message of the conversation.
	private static func lines(of item: SlackWaiting) -> [Substring] {
		(item.texts.last ?? "").split(whereSeparator: \.isNewline)
	}

	/// The title of the menu item: who, where and how long ago, e.g. »Mui · DM · 2h«. A merge has the first line of its
	/// message in place of who and where, e.g. »@Mui merged pull request #12 · 2h«. A reaction has its emojis after
	/// the persons, e.g. »Mui 👍 · #dev · 2h«, but without the one that is the icon of the row, see
	/// ``SlackWaiting/reactionIcon``.
	static func title(of item: SlackWaiting, now: Date) -> String {
		let age = SessionCard.elapsed(from: item.time, to: now, largestUnitOnly: true)
		if item.isMerge, let first = lines(of: item).first { return "\(first) · \(age)" }
		return "\(item.user)\(item.titleReactions.map { " " + $0 } ?? "") · \(item.channel) · \(age)"
	}

	/// The line below the title: the newest message in one line. A merge has its first line in the title.
	static func summary(of item: SlackWaiting) -> String {
		lines(of: item).dropFirst(item.isMerge ? 1 : 0).joined(separator: " ")
	}
}
