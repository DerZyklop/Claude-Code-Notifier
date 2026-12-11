import AppKit
import Foundation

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
	/// A message in a channel of ``SlackReplies/unreadChannels`` that the user did not read in Slack.
	var isUnread = false
	/// A message in a channel of ``SlackReplies/alarmChannels``.
	var isAlarm = false
	/// A message in a channel of ``SlackReplies/mergeChannels``.
	var isMerge = false
	/// The message has a reaction of the user.
	var hasYourReaction = false
}

/// A conversation in Slack that waits for your reply: its messages of others after your last message.
struct SlackWaiting: Equatable {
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
	/// The emojis of the reactions of others on a message of yours, e.g. »👍 🎉«. The item is then no conversation:
	/// `user` names the persons, `texts` has your message, and `time` and `ts` are of the newest reaction, see
	/// ``SlackReplies/reactionItems(_:seen:)``.
	var reaction: String?
	/// The `ts` of the message, for an item whose `ts` is not of a message.
	var messageTS: String?

	/// A merge or a reaction: the item is only in the list, see ``SlackReplies/reminders``. It has the silence of each
	/// other item, see ``SlackReplies/silence(_:for:)``.
	var isQuiet: Bool { isMerge || reaction != nil }
}

/// The Slack conversations that wait for your reply. The app searches the messages of the last ``days`` days every
/// ``interval``, with the token of DiDi, see ``Report/slack()``. A conversation waits for you when it is yours and a
/// person wrote in it after you:
/// - Yours: a DM or a group DM, a thread with a message of you, or a conversation that mentions you.
/// - A conversation: a thread, the messages of a DM outside threads, or a message in a channel with its thread.
/// - A short message without »?«, e.g. »ok« or »merged«, needs no reply.
/// - A reaction of yours answers the message and the older messages of its conversation, also an unread one.
/// - A message in a channel of ``unreadChannels`` also waits until the user reads it in Slack, also a short one and
///   one of a bot.
/// - A message in a channel of ``alarmChannels`` waits in the same way, and it is as important as an important
///   session: its conversation comes first, and the red ring and the sound of an important session stay on, see
///   ``holdsRing``.
/// - A message in a channel of ``mergeChannels`` waits in the same way, but only in the menu: it comes last, and it
///   has no light, no sound and no place in the bubble, see ``reminders``.
/// - A reaction of another person on a message of yours is an item too, only in the menu like a merge, see
///   ``reactions(_:me:users:since:calendar:)``.
/// The menu bar shows the waiting conversations with a light, a sound and the bubble, see ``StatusMenu``. A silenced
/// conversation plays no sound and does not count in the bubble for a time, see ``silence(_:for:)``. A merge and a
/// reaction have a silence too: it only moves them out of the short card, see ``SlackCard/short(_:max:isSilent:)``.
@MainActor
final class SlackReplies: ObservableObject {
	static let shared = SlackReplies(client: { try await Report.didi.slack() })
	static let days = 7
	static let interval: TimeInterval = 5 * 60
	/// The menu updates the list when it opens and the list is older than this.
	static let maxAge: TimeInterval = 60
	/// The most pages of each search, each with 100 messages.
	static let maxPages = 5
	/// The names of the channels in which each message outside threads waits until the user reads it in Slack.
	nonisolated static let unreadChannels: Set<String> = ["general"]
	/// The names of the channels in which each unread message outside threads is an alarm, see ``holdsRing``.
	nonisolated static let alarmChannels: Set<String> = ["feueralarm"]
	/// The names of the channels in which each unread message outside threads is a merge, e.g. of the Bitbucket app.
	nonisolated static let mergeChannels: Set<String> = ["bitbucket-merge-watch"]
	/// The `ts` of the newest message that the user hid, by conversation, see ``hide(_:)``.
	static let hiddenKey = "hiddenSlackReplies"

	/// Whether the login shell has a Slack token. Without one, the menu has no Slack card.
	@Published private(set) var hasToken = false
	/// The waiting conversations and the reactions on your messages, also the hidden ones, see ``comesBefore(_:_:)``.
	@Published private(set) var waiting: [SlackWaiting] = []
	/// The reason why the last update failed.
	@Published private(set) var failure: String?
	private(set) var updated: Date?

	private let client: () async throws -> Slack
	private let defaults: UserDefaults
	private let now: () -> Date
	private let calendar: Calendar
	private let openURL: (URL) -> Void
	private let hasApp: () -> Bool
	private var slack: Slack?
	private var me: String?
	/// The ID of the workspace, for the link into the Slack app.
	private var team: String?
	private var users: (list: [String: Slack.User], date: Date)?
	private var isRefreshing = false
	private var timer: Timer?

	init(client: @escaping () async throws -> Slack, defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init,
		calendar: Calendar = .current, openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
		hasApp: @escaping () -> Bool = { NSWorkspace.shared.urlForApplication(toOpen: URL(string: "slack://open")!) != nil }) {
		self.client = client
		self.defaults = defaults
		self.now = now
		self.calendar = calendar
		self.openURL = openURL
		self.hasApp = hasApp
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
			let messages = try await Self.search(slack, me: me, users: users?.list ?? [:], since: start, calendar: calendar)
			var items = Self.waiting(messages, me: me)
			if let reactions = try await Self.reactions(slack, me: me, users: users?.list ?? [:], since: start, calendar: calendar) {
				let known = defaults.dictionary(forKey: Self.seenReactionsKey) as? [String: Double]
				let seen = Self.seenTimes(of: reactions, known: known, now: now, since: start)
				defaults.set(seen, forKey: Self.seenReactionsKey)
				let found = Self.reactionItems(reactions, seen: seen)
				// The reactions of the first read are old, so the list starts without them.
				if known == nil { for item in found { hidden[item.conversation] = item.ts } }
				items += found
			}
			waiting = items.sorted(by: Self.comesBefore)
			// A silence ends with a new message in its conversation, and with your reply.
			let ongoing = silences.filter { key, silence in waiting.contains { $0.conversation == key && Self.holds(silence, for: $0) } }
			if ongoing.count != silences.count { silences = ongoing }
			failure = nil
			updated = now
			hidden = hidden.filter { (Double($0.value) ?? 0) >= start.timeIntervalSince1970 }
		} catch Slack.Failure.noToken {
			slack = nil
			hasToken = false
			waiting = []
			failure = nil
			updated = now()
		} catch {
			// The next update reads the token again, for a new token.
			slack = nil
			failure = (error as? Slack.Failure)?.description ?? error.localizedDescription
			updated = now()
		}
	}

	private var hidden: [String: String] {
		get { defaults.dictionary(forKey: Self.hiddenKey) as? [String: String] ?? [:] }
		set { defaults.set(newValue, forKey: Self.hiddenKey) }
	}

	/// The waiting conversations without the hidden ones.
	var shown: [SlackWaiting] {
		let hidden = hidden
		return waiting.filter { item in hidden[item.conversation].flatMap(Double.init).map { (Double(item.ts) ?? 0) > $0 } ?? true }
	}

	/// Hides the conversation until a newer message of another person waits in it.
	func hide(_ item: SlackWaiting) {
		objectWillChange.send()
		hidden[item.conversation] = item.ts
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

	/// The shown conversations that are not silenced, without the merges and the reactions: the bubble of the menu bar counts them, see
	/// ``StatusMenu``.
	var unsilenced: [SlackWaiting] {
		reminders.filter { silenceEnd(of: $0) == nil }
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
	/// searches overlap, so a message can come more than once. One more search for each channel of ``unreadChannels``,
	/// ``alarmChannels`` and ``mergeChannels`` adds its unread messages, see ``unread(in:_:me:users:since:calendar:)``.
	nonisolated static func search(_ slack: Slack, me: String, users: [String: Slack.User], since start: Date, calendar: Calendar)
		async throws -> [SlackSearchMessage] {
		var messages: [SlackSearchMessage] = []
		for query in ["with:<@\(me)> is:thread", "<@\(me)>", "to:me", "from:<@\(me)>", "hasmy:reaction"] {
			let isInYourThread = query.hasPrefix("with:")
			let hasYourReaction = query.hasPrefix("hasmy:")
			for found in try await slack.search(query, since: start, calendar: calendar, maxPages: maxPages).matches {
				if var message = message(found.match, time: found.time, me: me, users: users, isInYourThread: isInYourThread) {
					message.hasYourReaction = hasYourReaction
					messages.append(message)
				}
			}
		}
		for name in unreadChannels.union(alarmChannels).union(mergeChannels).sorted() {
			let (isAlarm, isMerge) = (alarmChannels.contains(name), mergeChannels.contains(name))
			messages += try await unread(in: name, slack, me: me, users: users, since: start, calendar: calendar).map { message in
				var message = message
				message.isAlarm = isAlarm
				message.isMerge = isMerge
				return message
			}
		}
		return messages
	}

	/// The messages of others in the channel `name` that the user did not read in Slack: the ones after the read mark of
	/// the channel. The read mark covers no answers in threads, so they do not count.
	nonisolated static func unread(in name: String, _ slack: Slack, me: String, users: [String: Slack.User], since start: Date,
		calendar: Calendar) async throws -> [SlackSearchMessage] {
		let found = try await slack.search("in:#\(name)", since: start, calendar: calendar, maxPages: maxPages).matches
			.compactMap { message($0.match, time: $0.time, me: me, users: users) }
			.filter { $0.channel == "#" + name && $0.threadTS == nil && $0.userID != me }
		guard let channelID = found.first?.channelID, let lastRead = try await slack.lastRead(channel: channelID).flatMap(Double.init)
		else { return [] }
		return found.filter { (Double($0.ts) ?? 0) > lastRead }.map { message in
			var message = message
			message.isUnread = true
			return message
		}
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
			mentionsYou: ownText.contains("<@\(me)>") || ownText.contains("<@\(me)|"), permalink: permalink, isInYourThread: isInYourThread)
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

	/// The conversations of `messages` that wait for the user `me`: the alarms first, the merges last, and in each group
	/// the newest first.
	nonisolated static func waiting(_ messages: [SlackSearchMessage], me: String) -> [SlackWaiting] {
		var unique: [String: SlackSearchMessage] = [:]
		for message in messages {
			let key = message.channelID + "/" + message.ts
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
		let mine = unique.values.filter { $0.userID == me }
		return Dictionary(grouping: unique.values, by: conversation(of:)).compactMap { conversation, messages -> SlackWaiting? in
			guard messages.contains(where: { $0.isDM || $0.userID == me || $0.isInYourThread || $0.mentionsYou || $0.isUnread })
			else { return nil }
			let open = messages.filter { message in
				guard message.userID != me else { return false }
				// A reaction of yours answers the message and the older ones of the conversation.
				if messages.contains(where: { $0.hasYourReaction && $0.time >= message.time }) { return false }
				return message.isUnread || !message.isBot && needsReply(message.text) && !mine.contains { answers($0, message) }
			}.sorted { $0.time < $1.time }
			guard let newest = open.last else { return nil }
			return SlackWaiting(conversation: conversation, user: newest.user,
				channel: newest.threadTS == nil ? newest.channel : "↪ \(newest.channel)", texts: open.map(\.text),
				time: newest.time, ts: newest.ts, channelID: newest.channelID, threadTS: newest.threadTS, permalink: newest.permalink,
				isAlarm: open.contains(where: \.isAlarm), isMerge: open.contains(where: \.isMerge))
		}.sorted(by: comesBefore)
	}

	/// The order of the list: the alarms first, the merges and the reactions last, and in each group the newest first.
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
