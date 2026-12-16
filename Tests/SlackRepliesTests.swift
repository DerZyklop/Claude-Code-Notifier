import AppKit
import Foundation
import Testing
@testable import ClaudeCodeNotifier

private let me = "U1"
private let base = Date(timeIntervalSince1970: 1_800_000_000)

/// The `ts` of a message `minute` minutes after ``base``.
private func ts(_ minute: Double) -> String {
	String(format: "%.6f", base.timeIntervalSince1970 + minute * 60)
}

/// A message in the DM `D1`, from Mui, that asks for a reply.
private func message(_ minute: Double, user: String = "U2", channel: String = "D1", thread: String? = nil,
	text: String = "Can you look at my PR, please?", mentionsYou: Bool = false, isInYourThread: Bool = false) -> SlackSearchMessage {
	let isDM = channel.hasPrefix("D")
	return SlackSearchMessage(channelID: channel, channel: isDM ? "DM" : "#dev", isDM: isDM, userID: user, user: user == me ? "Nils" : "Mui",
		isBot: user.hasPrefix("B"), ts: ts(minute), time: base.addingTimeInterval(minute * 60), threadTS: thread, text: text,
		mentionsYou: mentionsYou, permalink: "https://x.slack.com/archives/\(channel)/p\(minute)", isInYourThread: isInYourThread)
}

/// A message of the user.
private func mine(_ minute: Double, channel: String = "D1", thread: String? = nil) -> SlackSearchMessage {
	message(minute, user: me, channel: channel, thread: thread, text: "Yes, I look at it now.")
}

private func waiting(_ messages: [SlackSearchMessage]) -> [SlackWaiting] {
	SlackReplies.waiting(messages, me: me)
}

@Suite struct SlackRepliesTests {
	@Test func dmWaitsUntilYouAnswer() {
		#expect(waiting([message(0)]).map(\.user) == ["Mui"])
		#expect(waiting([message(0), mine(1)]).isEmpty)
		#expect(waiting([mine(0), message(1)]).count == 1)
	}

	@Test func answerInAThreadOfTheDMAnswersTheDM() {
		#expect(waiting([message(0), mine(1, thread: ts(0))]).isEmpty)
	}

	@Test func answerInTheDMAnswersNoThreadOfIt() {
		let reply = message(1, thread: ts(0))
		#expect(waiting([mine(0), reply, mine(2)]).map(\.channel) == ["↪ DM"])
	}

	@Test(arguments: [("merged", false), ("ok?", true), ("Please look at it.", true)])
	func shortMessageWithoutQuestionNeedsNoReply(text: String, waits: Bool) {
		#expect(waiting([message(0, text: text)]).isEmpty == !waits)
	}

	@Test func botsNeverWait() {
		#expect(waiting([message(0, user: "B1")]).isEmpty)
	}

	@Test func channelMessageWaitsOnlyWhenItMentionsYou() {
		#expect(waiting([message(0, channel: "C1")]).isEmpty)
		#expect(waiting([message(0, channel: "C1", mentionsYou: true)]).map(\.channel) == ["#dev"])
	}

	@Test func unreadMessageWaitsAlsoWhenItIsShortOrOfABot() {
		var short = message(0, channel: "C1", text: "ok")
		var bot = message(1, user: "B1", channel: "C1")
		#expect(waiting([short, bot]).isEmpty)
		short.isUnread = true
		bot.isUnread = true
		#expect(waiting([short, bot]).map(\.ts) == [ts(1), ts(0)])
		// A later message of yours in the channel does not answer it.
		#expect(waiting([short, mine(2, channel: "C1")]).count == 1)
	}

	@MainActor @Test func mergeComesLastAndHasItsFirstLineAsTitle() {
		var merge = message(5, user: "B1", channel: "C1", text: "@Mui merged pull request #12\nPLANO-1 Fix the list\n`feature/x` → `dev`")
		merge.isMerge = true
		merge.isUnread = true
		let items = waiting([message(0), merge])
		#expect(items.map(\.isMerge) == [false, true])
		#expect(SlackReplies.title(of: items[1], now: base.addingTimeInterval(2 * 3600 + 300)) == "@Mui merged pull request #12 · 2h")
		#expect(SlackReplies.summary(of: items[1]) == "PLANO-1 Fix the list `feature/x` → `dev`")
		#expect(SlackReplies.summary(of: items[0]) == "Can you look at my PR, please?")
	}

	@Test func messageWithoutTextHasTheTextOfItsAttachments() {
		let match: [String: Any] = ["ts": "1.0", "user": "U9", "channel": ["id": "C1", "name": "merges"], "text": "", "permalink": "p",
			"attachments": [["fallback": "@Mui merged pull request #12", "pretext": "<https://x.slack.com/messages/@U1|@Nils>",
				"text": "<https://bitbucket.org/pr/12|*PLANO-1 Fix the list*>\n`feature/x` → `dev`"]]]
		let message = SlackReplies.message(match, time: base, me: me, users: [:])
		#expect(message?.text == "@Mui merged pull request #12\nPLANO-1 Fix the list\n`feature/x` → `dev`")
		#expect(message?.mentionsYou == false)
	}

	@Test func yourReactionAnswersTheMessageAndTheOlderOnes() {
		var reacted = message(1)
		reacted.hasYourReaction = true
		#expect(waiting([message(0), reacted]).isEmpty)
		// The mark stays for a duplicate of another search.
		#expect(waiting([message(1), reacted]).isEmpty)
		#expect(waiting([reacted, message(1)]).isEmpty)
		#expect(waiting([reacted, message(2)]).map(\.ts) == [ts(2)])
		// A reaction in a thread answers nothing outside of it.
		var inThread = message(1, thread: ts(0))
		inThread.hasYourReaction = true
		#expect(waiting([message(0), inThread]).map(\.ts) == [ts(0)])
		var unread = message(0, channel: "C1", text: "ok")
		unread.isUnread = true
		unread.hasYourReaction = true
		#expect(waiting([unread]).isEmpty)
	}

	@Test func unreadPostIsAPostOnlyWhenTheConversationIsNotYours() {
		var post = message(0, channel: "C1", text: "ok")
		post.isUnread = true
		#expect(waiting([post]).map(\.isPost) == [true])
		post.mentionsYou = true
		#expect(waiting([post]).map(\.isPost) == [false])
	}

	@Test func unreadMarkStaysForADuplicate() {
		var unread = message(0, channel: "C1", text: "ok")
		unread.isUnread = true
		#expect(waiting([message(0, channel: "C1", text: "ok"), unread]).count == 1)
		#expect(waiting([unread, message(0, channel: "C1", text: "ok")]).count == 1)
	}

	@Test func threadOfYourMessageWaitsForYou() {
		let reply = message(1, channel: "C1", thread: ts(0))
		#expect(waiting([mine(0, channel: "C1"), reply]).map(\.channel) == ["↪ #dev"])
		#expect(waiting([mine(0, channel: "C1"), reply, mine(2, channel: "C1", thread: ts(0))]).isEmpty)
	}

	@Test func threadOfOthersWaitsNot() {
		#expect(waiting([message(0, channel: "C1"), message(1, channel: "C1", thread: ts(0))]).isEmpty)
	}

	@Test func mentionInAChannelIsAnsweredOutsideThreadsButNotInAnotherThread() {
		let mention = message(0, channel: "C1", mentionsYou: true)
		#expect(waiting([mention, mine(1, channel: "C1")]).isEmpty)
		#expect(waiting([mention, mine(1, channel: "C1", thread: ts(-5))]).count == 1)
		#expect(waiting([mention, mine(-1, channel: "C1")]).count == 1)
	}

	@Test func searchForYourThreadsMarksTheThreadAlsoForADuplicate() {
		let reply = message(1, channel: "C1", thread: ts(0), isInYourThread: true)
		var duplicate = reply
		duplicate.isInYourThread = false
		#expect(waiting([duplicate, reply]).count == 1)
		#expect(waiting([reply, duplicate]).count == 1)
	}

	@Test func waitingHasTheOpenTextsAndTheNewestMessage() {
		let result = waiting([message(-2, text: "An old question?"), mine(-1), message(0, text: "First new question?"),
			message(1, text: "Second new question?")])
		#expect(result.map(\.texts) == [["First new question?", "Second new question?"]])
		#expect(result.first?.ts == ts(1))
	}

	@Test func newestConversationComesFirst() {
		let result = waiting([message(0, channel: "D1"), message(5, channel: "D2"), message(3, channel: "D3")])
		#expect(result.map(\.conversation) == ["D2", "D3", "D1"])
	}

	@Test func matchBecomesAMessage() throws {
		let users = ["U1": Slack.User(name: "Nils", isBot: false), "U2": Slack.User(name: "Mui", isBot: false)]
		let match: [String: Any] = ["ts": "1.000002", "user": "U2", "channel": ["id": "C1", "name": "dev"], "text": "<@U1|Nils> look?",
			"permalink": "https://x.slack.com/archives/C1/p1000002?thread_ts=1.000001&cid=C1"]
		let parsed = try #require(SlackReplies.message(match, time: base, me: me, users: users))
		#expect(parsed.threadTS == "1.000001")
		#expect(parsed.mentionsYou)
		#expect(parsed.text == "@Nils look?")
		#expect(parsed.user == "Mui")
		#expect(parsed.channel == "#dev")
		#expect(!parsed.isDM)
		#expect(!parsed.isBot)
	}

	@Test func matchKnowsDMsBotsAndTheFirstMessageOfAThread() throws {
		let dm: [String: Any] = ["ts": "1.0", "user": "U2", "bot_id": "B1", "channel": ["id": "D1", "name": "U2"], "text": "x",
			"permalink": "https://x.slack.com/archives/D1/p1?thread_ts=1.0"]
		let parsed = try #require(SlackReplies.message(dm, time: base, me: me, users: [:]))
		#expect(parsed.isDM && parsed.channel == "DM")
		#expect(parsed.isBot)
		#expect(parsed.threadTS == nil)
		#expect(!parsed.mentionsYou)
		let group: [String: Any] = ["ts": "1.0", "user": "U2", "channel": ["id": "G1", "name": "mpdm-a--b-1"], "permalink": "p"]
		#expect(SlackReplies.message(group, time: base, me: me, users: [:])?.channel == "Group DM")
		#expect(SlackReplies.message(["ts": "1.0", "channel": ["id": "C1"], "permalink": "p"], time: base, me: me, users: [:]) == nil)
	}
}

/// A Slack workspace for ``SlackReplies``: the user U1, Mui as U2, the DM matches of `to:me`, and the matches of
/// the posts of all channels in `general`, with the read mark of the channels. The user is a member of #dev and #general.
private func slackAnswer(to request: URLRequest, toMe: [[String: Any]], general: [[String: Any]] = [], alarm: [[String: Any]] = [],
	merge: [[String: Any]] = [], reacted: [[String: Any]] = [], mineWithReaction: [[String: Any]] = [],
	reactions: [[String: Any]]? = [], lastRead: String? = nil,
	queries: Locked<[String]>) -> (Data, Int) {
	let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
	let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
	let json: [String: Any] = switch components.path {
	case "/api/auth.test":
		["ok": true, "user_id": me, "team_id": "T1"]
	case "/api/users.list":
		["ok": true, "members": [["id": "U1", "name": "nils"], ["id": "U2", "name": "mui", "profile": ["display_name": "Mui"]]]]
	case "/api/search.messages":
		["ok": true, "messages": ["matches": (query["query"] ?? "").hasPrefix("to:me") ? toMe
			: (query["query"] ?? "").hasPrefix("hasmy:reaction") ? reacted
			: (query["query"] ?? "").contains("has:reaction") ? mineWithReaction
			: (query["query"] ?? "").hasPrefix("after:") ? general
			: (query["query"] ?? "").hasPrefix("in:#feueralarm") ? alarm
			: (query["query"] ?? "").hasPrefix("in:#bitbucket-merge-watch") ? merge : [], "paging": ["pages": 1]]]
	case "/api/reactions.get":
		reactions.map { ["ok": true, "message": ["reactions": $0]] } ?? ["ok": false, "error": "missing_scope"]
	case "/api/users.conversations":
		["ok": true, "channels": [["id": "C1", "name": "dev"], ["id": "C9", "name": "general"]]]
	case "/api/conversations.info":
		["ok": true, "channel": ["id": query["channel"] ?? ""].merging(lastRead.map { ["last_read": $0] } ?? [:]) { first, _ in first }]
	default:
		["ok": false, "error": "unknown_method"]
	}
	if components.path == "/api/search.messages" { queries.update { $0.append(query["query"] ?? "") } }
	return (try! JSONSerialization.data(withJSONObject: json), 200)
}

private func dmMatch(_ minute: Double) -> [String: Any] {
	["ts": ts(minute), "user": "U2", "channel": ["id": "D1", "name": "U2", "is_im": true], "text": "Can you look at my PR, please?",
		"permalink": "https://x.slack.com/archives/D1/p\(minute)"]
}

/// A message of Mui in #general, with its thread in the link for an answer.
private func generalMatch(_ minute: Double, user: String = "U2", thread: Double? = nil, text: String = "ok") -> [String: Any] {
	["ts": ts(minute), "user": user, "channel": ["id": "C9", "name": "general"], "text": text,
		"permalink": "https://x.slack.com/archives/C9/p\(minute)" + (thread.map { "?thread_ts=\(ts($0))" } ?? "")]
}

/// A message of Mui in #feueralarm.
private func alarmMatch(_ minute: Double) -> [String: Any] {
	["ts": ts(minute), "user": "U2", "channel": ["id": "C8", "name": "feueralarm"], "text": "down",
		"permalink": "https://x.slack.com/archives/C8/p\(minute)"]
}

/// A message of the Bitbucket app in #bitbucket-merge-watch: its text is in an attachment.
private func mergeMatch(_ minute: Double) -> [String: Any] {
	["ts": ts(minute), "user": "U7", "channel": ["id": "C7", "name": "bitbucket-merge-watch"], "text": "",
		"attachments": [["fallback": "@Mui merged pull request #12", "text": "*Fix the list*"]],
		"permalink": "https://x.slack.com/archives/C7/p\(minute)"]
}

/// A message of the user in #dev.
private func mineMatch(_ minute: Double) -> [String: Any] {
	["ts": ts(minute), "user": "U1", "channel": ["id": "C1", "name": "dev"], "text": "The fix is on dev now.",
		"permalink": "https://x.slack.com/archives/C1/p\(minute)"]
}

@MainActor @Suite struct SlackRepliesStoreTests {
	@Test func reactionOfYoursKeepsTheItemUntilDone() async {
		let reacted = Locked<[[String: Any]]>([])
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: [dmMatch(1)], reacted: reacted.update { $0 }, queries: Locked([])) }
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { base.addingTimeInterval(3600) },
			calendar: utcCalendar)
		await replies.refresh()
		#expect(replies.shown.count == 1)

		reacted.update { $0 = [dmMatch(1)] }
		await replies.refresh()
		#expect(replies.shown.count == 1)
		replies.hide(replies.shown[0])
		await replies.refresh()
		#expect(replies.shown.isEmpty)
	}

	@Test func itemStaysAfterYourReplyAndARestartUntilDone() async {
		let toMe = Locked([dmMatch(1)])
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: toMe.update { $0 }, queries: Locked([])) }
		let defaults = MemoryDefaults()
		let replies = SlackReplies(client: { slack }, defaults: defaults, now: { base.addingTimeInterval(3600) }, calendar: utcCalendar)
		await replies.refresh()
		#expect(replies.shown.map(\.ts) == [ts(1)])

		// You answer in Slack, and the search finds the DM no more.
		toMe.update { $0 = [] }
		await replies.refresh()
		#expect(replies.shown.map(\.ts) == [ts(1)])
		#expect(replies.holdsSound)

		// The list stays after a restart of the app, also before the first update.
		let restarted = SlackReplies(client: { slack }, defaults: defaults, now: { base.addingTimeInterval(3600) }, calendar: utcCalendar)
		#expect(restarted.shown.map(\.ts) == [ts(1)])
		await restarted.refresh()
		#expect(restarted.shown.map(\.ts) == [ts(1)])

		restarted.hide(restarted.shown[0])
		await restarted.refresh()
		#expect(restarted.shown.isEmpty)
		#expect(restarted.waiting.isEmpty)
	}

	@Test func mergedKeepsEachItemUntilAFilterRemovesIt() {
		func item(_ conversation: String, _ minute: Double) -> SlackWaiting {
			SlackWaiting(conversation: conversation, user: "Mui", channel: "DM", texts: [], time: base.addingTimeInterval(minute * 60),
				ts: ts(minute), channelID: "D1", permalink: "")
		}
		// A found item replaces the kept item of its conversation.
		#expect(SlackReplies.merged(kept: [item("A", 1), item("B", 5), item("C", 3)], found: [item("A", 2), item("B", 4)], filtered: [])
			== [item("B", 4), item("C", 3), item("A", 2)])
		#expect(SlackReplies.merged(kept: [item("A", 1), item("C", 3)], found: [], filtered: ["C"]) == [item("A", 1)])
	}

	@Test func unreadMergeIsInTheListButRemindsOfNothing() async {
		let lastRead = Locked<String?>(ts(0))
		let toMe = Locked([dmMatch(1)])
		let slack = Slack(token: "t") {
			slackAnswer(to: $0, toMe: toMe.update { $0 }, merge: [mergeMatch(5)], lastRead: lastRead.update { $0 }, queries: Locked([]))
		}
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { base.addingTimeInterval(3600) },
			calendar: utcCalendar)
		await replies.refresh()
		// The merge is newer than the DM.
		#expect(replies.shown.map(\.isMerge) == [false, true])
		#expect(replies.shown.last?.texts == ["@Mui merged pull request #12\nFix the list"])
		#expect(replies.reminders.map(\.channel) == ["DM"])
		#expect(replies.unsilenced.map(\.channel) == ["DM"])

		replies.hide(replies.shown[0])
		await replies.refresh()
		#expect(replies.shown.map(\.channel) == ["#bitbucket-merge-watch"])
		#expect(replies.reminders.isEmpty)
		#expect(!replies.holdsSound)

		// The user read the channel in Slack. The merge stays until »Done«.
		lastRead.update { $0 = ts(5) }
		await replies.refresh()
		#expect(replies.shown.map(\.channel) == ["#bitbucket-merge-watch"])
	}

	@Test func aPostOfYoursInAMergeChannelReadsNoMerge() async {
		let lastRead = Locked<String?>(ts(4))
		let merges = Locked([mergeMatch(4)])
		let slack = Slack(token: "t") {
			slackAnswer(to: $0, toMe: [], merge: merges.update { $0 }, lastRead: lastRead.update { $0 }, queries: Locked([]))
		}
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { base.addingTimeInterval(3600) },
			calendar: utcCalendar)
		await replies.refresh()
		#expect(replies.shown.isEmpty)

		// A merge comes, and then a post of yours. Slack moves the read mark to your post. The merge before it is unread.
		merges.update { $0.insert(contentsOf: [mergeMatch(6).merging(["user": me]) { _, new in new }, mergeMatch(5)], at: 0) }
		lastRead.update { $0 = ts(6) }
		await replies.refresh()
		#expect(replies.shown.map(\.ts) == [ts(5)])
		// A merge after your post is unread too.
		merges.update { $0.insert(mergeMatch(7), at: 0) }
		await replies.refresh()
		#expect(replies.shown.map(\.ts) == [ts(7), ts(5)])
	}

	@Test func readMarkAtAPostOfYoursDoesNotCount() {
		#expect(SlackReplies.readMark(lastRead: 6, mine: [6], known: 2) == 2)
		#expect(SlackReplies.readMark(lastRead: 6, mine: [3], known: 2) == 6)
		// Without a mark before the post, the mark of Slack counts.
		#expect(SlackReplies.readMark(lastRead: 6, mine: [6], known: nil) == 6)
	}

	@Test func unreadAlarmComesFirstAndHoldsTheRingUntilSilencedOrHidden() async {
		let lastRead = Locked<String?>(ts(0))
		let slack = Slack(token: "t") {
			slackAnswer(to: $0, toMe: [dmMatch(5)], alarm: [alarmMatch(1)], lastRead: lastRead.update { $0 }, queries: Locked([]))
		}
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { base.addingTimeInterval(3600) },
			calendar: utcCalendar)
		await replies.refresh()
		// The alarm is older than the DM.
		#expect(replies.shown.map(\.channel) == ["#feueralarm", "DM"])
		#expect(replies.shown.map(\.isAlarm) == [true, false])
		#expect(replies.holdsRing)

		replies.silence(replies.shown[0])
		#expect(!replies.holdsRing)
		replies.unsilence(replies.shown[0])
		#expect(replies.holdsRing)

		// The user read the channel in Slack. The alarm stays until »Done«.
		lastRead.update { $0 = ts(1) }
		await replies.refresh()
		#expect(replies.shown.map(\.channel) == ["#feueralarm", "DM"])
		#expect(replies.holdsRing)
		replies.hide(replies.shown[0])
		#expect(!replies.holdsRing)
		await replies.refresh()
		#expect(replies.waiting.map(\.channel) == ["DM"])
	}

	@Test func unreadMessagesOfGeneralWaitUntilDone() async {
		let lastRead = Locked<String?>(ts(1))
		let general = [generalMatch(4, user: "U1"), generalMatch(3, thread: 2), generalMatch(2), generalMatch(1), generalMatch(0)]
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: [], general: general, lastRead: lastRead.update { $0 }, queries: Locked([])) }
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { base.addingTimeInterval(3600) },
			calendar: utcCalendar)
		await replies.refresh()
		#expect(replies.failure == nil)
		// Not the read messages, the answer in a thread, or your own message.
		#expect(replies.shown.map(\.ts) == [ts(2)])
		#expect(replies.shown.first?.channel == "#general")
		// A post reminds of nothing.
		#expect(replies.shown.map(\.isPost) == [true])
		#expect(replies.reminders.isEmpty)
		#expect(!replies.holdsSound)

		// The user read the channel in Slack. The post stays until »Done«.
		lastRead.update { $0 = ts(2) }
		await replies.refresh()
		#expect(replies.shown.map(\.ts) == [ts(2)])
		replies.hide(replies.shown[0])
		#expect(replies.shown.isEmpty)

		// A channel without the user has no read mark.
		lastRead.update { $0 = nil }
		let other = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { base.addingTimeInterval(3600) }, calendar: utcCalendar)
		await other.refresh()
		#expect(other.shown.isEmpty)
	}

	@Test func onlyThePostsOfYourChannelsWaitAndAMentionInThemReminds() async {
		let posts = [generalMatch(3, text: "Hi <@U1>, can you look at it?"), generalMatch(2).merging(["channel": ["id": "C5", "name": "random"]]) { _, new in new },
			generalMatch(1).merging(["channel": ["id": "C1", "name": "dev"]]) { _, new in new }]
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: [], general: posts, lastRead: ts(0), queries: Locked([])) }
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { base.addingTimeInterval(3600) },
			calendar: utcCalendar)
		await replies.refresh()
		// #random is no channel of the user.
		#expect(replies.shown.map(\.channel) == ["#general", "#dev"])
		#expect(replies.shown.map(\.isPost) == [false, true])
		#expect(replies.reminders.map(\.channel) == ["#general"])
	}

	@Test func filtersHideThePostsOfAChannelButNoMentionOfYou() async {
		let posts = [generalMatch(3, text: "Hi <@U1>, can you look at it?"), generalMatch(2), generalMatch(1, text: "<!here> lunch")]
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: [], general: posts, lastRead: ts(0), queries: Locked([])) }
		let defaults = MemoryDefaults()
		let replies = SlackReplies(client: { slack }, defaults: defaults, now: { base.addingTimeInterval(3600) }, calendar: utcCalendar)
		await replies.refresh()
		#expect(replies.shown.map(\.ts) == [ts(3), ts(2), ts(1)])

		// A new filter applies without a new search.
		SlackFilters(modes: ["general": .mentions]).store(in: defaults)
		replies.filtersChanged()
		#expect(replies.shown.map(\.ts) == [ts(3), ts(1)])

		SlackFilters(modes: ["general": .off]).store(in: defaults)
		await replies.refresh()
		#expect(replies.shown.map(\.ts) == [ts(3)])
		#expect(replies.reminders.map(\.ts) == [ts(3)])
	}

	@Test func loadChannelsReadsTheNamesOfYourChannels() async {
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: [], queries: Locked([])) }
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { base }, calendar: utcCalendar)
		await replies.loadChannels()
		#expect(replies.channels == ["dev", "general"])
	}

	@Test func refreshSearchesAndHideLastsUntilANewMessage() async {
		let toMe = Locked([dmMatch(0)])
		let queries = Locked<[String]>([])
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: toMe.update { $0 }, queries: queries) }
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { base.addingTimeInterval(3600) },
			calendar: utcCalendar)
		await replies.refresh()
		#expect(replies.hasToken)
		#expect(replies.failure == nil)
		#expect(replies.shown.map(\.user) == ["Mui"])
		#expect(queries.update { $0 } == ["with:<@U1> is:thread after:2027-01-07", "<@U1> after:2027-01-07", "to:me after:2027-01-07",
			"from:<@U1> after:2027-01-07", "hasmy:reaction after:2027-01-07", "in:#bitbucket-merge-watch after:2027-01-07", "in:#feueralarm after:2027-01-07", "after:2027-01-07",
			"from:<@U1> has:reaction after:2027-01-07"])

		replies.hide(replies.shown[0])
		#expect(replies.shown.isEmpty)
		await replies.refresh()
		#expect(replies.shown.isEmpty)

		toMe.update { $0.insert(dmMatch(10), at: 0) }
		await replies.refresh()
		#expect(replies.shown.first?.texts.count == 2)
	}

	@Test(arguments: [(true, "slack://channel?team=T1&id=D1&message=\(ts(0))"), (false, "https://x.slack.com/archives/D1/p0.0")])
	func openShowsTheMessageInTheAppElseInTheBrowserAndKeepsTheItem(hasApp: Bool, url: String) async {
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: [dmMatch(0)], queries: Locked([])) }
		let opened = Locked<[URL]>([])
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { base.addingTimeInterval(3600) },
			calendar: utcCalendar, openURL: { url in opened.update { $0.append(url) } }, hasApp: { hasApp })
		await replies.refresh()
		replies.open(replies.shown[0])
		#expect(opened.update { $0 } == [URL(string: url)!])
		#expect(replies.shown.count == 1)
	}

	@Test func onlyTheConversationsOfTheShortCardCountInTheBubble() async {
		let matches = (0...MenuSplit.maxSlack).map { index -> [String: Any] in
			var match = dmMatch(Double(index))
			match["channel"] = ["id": "D\(index)", "name": "U2", "is_im": true]
			return match
		}
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: matches, queries: Locked([])) }
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { base.addingTimeInterval(3600) }, calendar: utcCalendar)
		await replies.refresh()
		#expect(replies.shown.count == MenuSplit.maxSlack + 1)
		#expect(replies.unsilenced == Array(replies.shown.prefix(MenuSplit.maxSlack)))

		// A long silence moves the first one to the full list, so the next one takes its place.
		replies.silence(replies.shown[0], for: 3600)
		#expect(replies.unsilenced == Array(replies.shown.dropFirst()))
		#expect(replies.nextReturnToShortCard == base.addingTimeInterval(3600 + 3600 - MenuSplit.shortSilence))
	}

	@Test func silenceStopsTheSoundUntilItsEndOrANewMessage() async {
		let toMe = Locked([dmMatch(0)])
		let time = Locked(base.addingTimeInterval(3600))
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: toMe.update { $0 }, queries: Locked([])) }
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { time.update { $0 } }, calendar: utcCalendar)
		await replies.refresh()
		#expect(replies.holdsSound)

		// The conversation stays in the menu, without its sound.
		replies.silence(replies.shown[0])
		#expect(!replies.holdsSound)
		#expect(replies.unsilenced.isEmpty)
		#expect(replies.silenceEnd(of: replies.shown[0]) == base.addingTimeInterval(3600 + SessionStore.silenceDuration))
		#expect(replies.shown.count == 1)
		time.update { $0 += SessionStore.silenceDuration }
		#expect(replies.holdsSound)
		#expect(replies.unsilenced.count == 1)
		#expect(replies.silenceEnd(of: replies.shown[0]) == nil)

		replies.silence(replies.shown[0], for: .infinity)
		await replies.refresh()
		#expect(replies.silenceEnd(of: replies.shown[0]) == .distantFuture)
		toMe.update { $0.insert(dmMatch(30), at: 0) }
		await replies.refresh()
		#expect(replies.holdsSound)
		#expect(replies.silences.isEmpty)
	}

	@Test func eachMergeHasItsOwnSilenceAndStaysQuiet() async throws {
		let merges = Locked([mergeMatch(5), mergeMatch(6)])
		let time = Locked(base.addingTimeInterval(3600))
		let slack = Slack(token: "t") {
			slackAnswer(to: $0, toMe: [dmMatch(1)], merge: merges.update { $0 }, lastRead: ts(0), queries: Locked([]))
		}
		let defaults = MemoryDefaults()
		let replies = SlackReplies(client: { slack }, defaults: defaults, now: { time.update { $0 } }, calendar: utcCalendar)
		await replies.refresh()
		// Each merge is a conversation of its own.
		#expect(replies.shown.map(\.conversation) == ["D1", "C7/\(ts(6))", "C7/\(ts(5))"])
		let old = try #require(replies.shown.last)
		replies.silence(old, for: 3600)
		#expect(replies.shown.map { replies.silenceEnd(of: $0) != nil } == [false, false, true])
		// The silence of a merge changes no sound and no count of the bubble.
		#expect(replies.reminders.map(\.channel) == ["DM"])
		#expect(replies.unsilenced.map(\.channel) == ["DM"])
		#expect(replies.holdsSound)
		#expect(!replies.holdsRing)

		// A new merge is a new item. It is not silent, and the old merge stays silent.
		merges.update { $0.insert(mergeMatch(7), at: 0) }
		await replies.refresh()
		#expect(replies.shown.map(\.ts) == [ts(1), ts(7), ts(6), ts(5)])
		#expect(replies.shown.map { replies.silenceEnd(of: $0) != nil } == [false, false, false, true])
		let short = SlackCard.short(SlackCard.parts(shown: replies.shown, failure: nil)) { replies.leavesShortCard($0) }
		#expect(short.map(\.content) == [.header, .row(replies.shown[0]), .row(replies.shown[1]), .row(replies.shown[2]), .more(1)])
		// With less than 3 minutes left, the silent merge stays in the short card.
		time.update { $0 += 3600 - 179 }
		#expect(!replies.leavesShortCard(old))
		#expect(replies.silenceEnd(of: old) != nil)
		time.update { $0 -= 3600 - 179 }

		// The silence stays after a restart of the app.
		let restarted = SlackReplies(client: { slack }, defaults: defaults, now: { time.update { $0 } }, calendar: utcCalendar)
		await restarted.refresh()
		#expect(restarted.shown.map { restarted.silenceEnd(of: $0) != nil } == [false, false, false, true])
		#expect(restarted.unsilenced.map(\.channel) == ["DM"])

		// It ends at its end.
		time.update { $0 += 3600 }
		#expect(replies.silenceEnd(of: old) == nil)
	}

	@Test func aSilentReactionStaysSilentUntilANewReaction() async throws {
		let reactions = Locked<[[String: Any]]?>([])
		let time = Locked(base.addingTimeInterval(3600))
		let slack = Slack(token: "t") {
			slackAnswer(to: $0, toMe: [dmMatch(0)], mineWithReaction: [mineMatch(1), mineMatch(2)], reactions: reactions.update { $0 },
				queries: Locked([]))
		}
		let defaults = MemoryDefaults()
		let replies = SlackReplies(client: { slack }, defaults: defaults, now: { time.update { $0 } }, calendar: utcCalendar)
		await replies.refresh()
		reactions.update { $0 = [["name": "tada", "users": ["U2"]]] }
		time.update { $0 += 60 }
		await replies.refresh()
		// One item for each message with reactions.
		let items = replies.shown.filter { $0.reaction != nil }
		#expect(Set(items.map(\.conversation)) == ["reaction/C1/\(ts(1))", "reaction/C1/\(ts(2))"])
		replies.silence(items[0], for: 3600)
		#expect(replies.silenceEnd(of: items[0]) != nil)
		#expect(replies.silenceEnd(of: items[1]) == nil)
		// The silence of a reaction changes no sound and no count of the bubble.
		#expect(replies.unsilenced.map(\.channel) == ["DM"])
		#expect(replies.holdsSound)

		// The mark is the time at which the app saw the reaction first. It stays the same at the next update.
		time.update { $0 += 60 }
		await replies.refresh()
		#expect(replies.shown.first { $0.conversation == items[0].conversation } == items[0])
		#expect(replies.silenceEnd(of: items[0]) != nil)

		// And after a restart of the app.
		let restarted = SlackReplies(client: { slack }, defaults: defaults, now: { time.update { $0 } }, calendar: utcCalendar)
		await restarted.refresh()
		#expect(restarted.silenceEnd(of: items[0]) != nil)
		#expect(restarted.silenceEnd(of: items[1]) == nil)
		#expect(restarted.unsilenced.map(\.channel) == ["DM"])

		// A new reaction on the message ends the silence, like a new message in a conversation.
		reactions.update { $0 = [["name": "tada", "users": ["U2", "U3"]]] }
		time.update { $0 += 60 }
		await replies.refresh()
		let newer = try #require(replies.shown.first { $0.conversation == items[0].conversation })
		#expect(newer.ts != items[0].ts)
		#expect(replies.silenceEnd(of: newer) == nil)
		#expect(replies.silences.isEmpty)
	}

	@Test func aRemovedReactionKeepsTheSilenceOfAReaction() async throws {
		let reactions = Locked<[[String: Any]]?>([])
		let time = Locked(base.addingTimeInterval(3600))
		let slack = Slack(token: "t") {
			slackAnswer(to: $0, toMe: [dmMatch(0)], mineWithReaction: [mineMatch(1)], reactions: reactions.update { $0 }, queries: Locked([]))
		}
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { time.update { $0 } }, calendar: utcCalendar)
		await replies.refresh()
		reactions.update { $0 = [["name": "+1", "users": ["U2"]]] }
		time.update { $0 += 60 }
		await replies.refresh()
		reactions.update { $0 = [["name": "+1", "users": ["U2"]], ["name": "tada", "users": ["U3"]]] }
		time.update { $0 += 60 }
		await replies.refresh()
		let item = try #require(replies.shown.first { $0.reaction != nil })
		replies.silence(item, for: .infinity)

		// The newest reaction goes away: the item gets the older time of the other reaction, and stays silent.
		reactions.update { $0 = [["name": "+1", "users": ["U2"]]] }
		time.update { $0 += 60 }
		await replies.refresh()
		let older = try #require(replies.shown.first { $0.reaction != nil })
		#expect(older.conversation == item.conversation)
		#expect(older.time < item.time)
		#expect(replies.silenceEnd(of: older) != nil)
		#expect(replies.silences.count == 1)

		// A new reaction still ends the silence.
		reactions.update { $0 = [["name": "+1", "users": ["U2", "U4"]]] }
		time.update { $0 += 60 }
		await replies.refresh()
		let newer = try #require(replies.shown.first { $0.reaction != nil })
		#expect(replies.silenceEnd(of: newer) == nil)
		#expect(replies.silences.isEmpty)
	}

	@Test func aClickSilencesOnlyAConversationThatReminds() async throws {
		let reactions = Locked<[[String: Any]]?>([])
		let slack = Slack(token: "t") {
			slackAnswer(to: $0, toMe: [dmMatch(1)], merge: [mergeMatch(5)], mineWithReaction: [mineMatch(2)],
				reactions: reactions.update { $0 }, lastRead: ts(0), queries: Locked([]))
		}
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { base.addingTimeInterval(3600) },
			calendar: utcCalendar)
		await replies.refresh()
		reactions.update { $0 = [["name": "tada", "users": ["U2"]]] }
		await replies.refresh()
		#expect(replies.shown.map(\.isQuiet).sorted { !$0 && $1 } == [false, true, true])
		// A merge and a reaction never ring, so the click leaves them in the short card.
		for item in replies.shown where item.isQuiet { replies.silenceForOpen(item) }
		#expect(replies.silences.isEmpty)
		let dm = try #require(replies.shown.first { !$0.isQuiet })
		replies.silenceForOpen(dm)
		#expect(replies.silenceEnd(of: dm) == base.addingTimeInterval(3600 + SessionStore.silenceDuration))
	}

	@Test func silenceStaysWhenTheAppRestarts() async {
		let time = Locked(base.addingTimeInterval(3600))
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: [dmMatch(0)], queries: Locked([])) }
		let defaults = MemoryDefaults()
		let replies = SlackReplies(client: { slack }, defaults: defaults, now: { time.update { $0 } }, calendar: utcCalendar)
		await replies.refresh()
		replies.silence(replies.shown[0], for: 3600)

		let restarted = SlackReplies(client: { slack }, defaults: defaults, now: { time.update { $0 } }, calendar: utcCalendar)
		await restarted.refresh()
		#expect(restarted.silenceEnd(of: restarted.shown[0]) == base.addingTimeInterval(7200))
		#expect(!restarted.holdsSound)

		// A silence that ended while the app did not run is gone.
		time.update { $0 += 3600 }
		let later = SlackReplies(client: { slack }, defaults: defaults, now: { time.update { $0 } }, calendar: utcCalendar)
		#expect(later.silences.isEmpty)

		replies.unsilence(replies.shown[0])
		#expect(defaults.object(forKey: SettingsKey.slackSilences) == nil)
	}

	@Test func theNineChoiceLastsUntilTheNextNine() throws {
		let time = Report.timestampFormatter(utcCalendar)
		for (now, end) in [("2026-12-08 17:30", "2026-12-09 09:00"), ("2026-12-08 00:10", "2026-12-08 09:00"),
			("2026-12-08 09:00", "2026-12-09 09:00")] {
			let start = try #require(time.date(from: now))
			let choice = try #require(SilenceKind.session.choices(now: start, calendar: utcCalendar).first { $0.title == "Until 09:00" })
			#expect(time.string(from: start.addingTimeInterval(choice.seconds)) == end)
		}
	}

	@Test func theMondayChoiceLastsUntilNineOnTheNextMonday() throws {
		let time = Report.timestampFormatter(utcCalendar)
		// A Saturday, a Sunday, and a Monday before and after 09:00.
		for (now, end) in [("2026-12-12 17:30", "2026-12-14 09:00"), ("2026-12-13 23:50", "2026-12-14 09:00"),
			("2026-12-14 08:00", "2026-12-14 09:00"), ("2026-12-14 10:00", "2026-12-21 09:00")] {
			let start = try #require(time.date(from: now))
			let choice = try #require(SilenceKind.session.choices(now: start, calendar: utcCalendar).first { $0.title == "Next Monday at 09:00" })
			#expect(time.string(from: start.addingTimeInterval(choice.seconds)) == end)
		}
	}

	@Test func theSilenceChoicesOfAConversationSilenceAndEndTheSilence() async throws {
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: [dmMatch(0)], queries: Locked([])) }
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), calendar: utcCalendar)
		await replies.refresh()
		let waiting = try #require(replies.shown.first)
		let (row, other) = (NSMenuItem(), NSMenuItem())
		let silenceMenu = SilenceMenu()
		silenceMenu.add(SilenceMenu.Rows(items: { [row] }, target: { _ in replies.silenceTarget(for: waiting) }))
		// An item of another group gets no choices.
		silenceMenu.toggle(on: other)
		#expect(other.submenu == nil)
		silenceMenu.toggle(on: row)
		var submenu = try #require(row.submenu)
		#expect(submenu.items.map(\.title) == ["Silence This Conversation", "For 3 Minutes", "For 15 Minutes", "For 30 Minutes", "For 1 Hour",
			"Until 09:00", "Next Monday at 09:00", "Until a New Message Comes"])
		silenceMenu.choose(try #require(submenu.items.first { $0.title == "For 15 Minutes" }))
		let end = try #require(replies.silenceEnd(of: waiting))
		#expect(abs(end.timeIntervalSinceNow - 900) < 5)
		#expect(!replies.holdsSound)

		silenceMenu.openChoices()
		silenceMenu.toggle(on: row)
		silenceMenu.toggle(on: row)
		submenu = try #require(row.submenu)
		#expect(submenu.items.first?.title == SilenceKind.slack.text(end: end))
		silenceMenu.choose(try #require(submenu.items.first { $0.title == "End Silence" }))
		#expect(replies.silences.isEmpty)
		#expect(replies.holdsSound)
	}

	@Test func reactionOfAColleagueIsAnItemUntilDone() async {
		let reactions = Locked<[[String: Any]]?>([["name": "tada", "users": ["U1"]]])
		let now = Locked(base.addingTimeInterval(3600))
		let slack = Slack(token: "t") {
			slackAnswer(to: $0, toMe: [], mineWithReaction: [mineMatch(1)], reactions: reactions.update { $0 }, queries: Locked([]))
		}
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { now.update { $0 } }, calendar: utcCalendar)
		// A reaction of yours is no item.
		await replies.refresh()
		#expect(replies.shown.isEmpty)

		reactions.update { $0 = [["name": "tada", "users": ["U1"]], ["name": "+1::skin-tone-2", "users": ["U2"]]] }
		now.update { $0 = base.addingTimeInterval(4000) }
		await replies.refresh()
		let item = replies.shown.first
		#expect(item.map { SlackReplies.title(of: $0, now: base.addingTimeInterval(4000 + 7200)) } == "Mui · #dev · 2h")
		#expect(item?.reactionIcon == "👍")
		#expect(item?.texts == ["The fix is on dev now."])
		#expect(item.flatMap { SlackReplies.appURL(of: $0, team: "T1") }?.absoluteString == "slack://channel?team=T1&id=C1&message=\(ts(1))")
		// The item is only in the list.
		#expect(replies.reminders.isEmpty)
		#expect(!replies.holdsSound)

		replies.hide(replies.shown[0])
		now.update { $0 = base.addingTimeInterval(5000) }
		await replies.refresh()
		#expect(replies.shown.isEmpty)

		// A new reaction brings the item back, with all reactions of others.
		reactions.update { $0 = [["name": "+1::skin-tone-2", "users": ["U2"]], ["name": "party-parrot", "users": ["U2", "U3"]]] }
		await replies.refresh()
		#expect(replies.shown.map(\.user) == ["Mui, U3"])
		#expect(replies.shown.map(\.reaction) == ["👍 :party-parrot:"])
		// The real emoji is the icon, and the emoji of the workspace stays in the title.
		#expect(replies.shown.map(\.reactionIcon) == ["👍"])
		#expect(replies.shown.map(\.titleReactions) == [":party-parrot:"])
		var custom = replies.shown[0]
		custom.reaction = ":party-parrot:"
		#expect(custom.reactionIcon == nil)
		#expect(custom.titleReactions == ":party-parrot:")
	}

	@Test func reactionsOfTheFirstReadAreOldAndAMissingScopeIsNoFailure() async {
		let reactions = Locked<[[String: Any]]?>(nil)
		let slack = Slack(token: "t") {
			slackAnswer(to: $0, toMe: [dmMatch(0)], mineWithReaction: [mineMatch(1)], reactions: reactions.update { $0 }, queries: Locked([]))
		}
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { base.addingTimeInterval(3600) },
			calendar: utcCalendar)
		await replies.refresh()
		#expect(replies.failure == nil)
		#expect(replies.shown.map(\.user) == ["Mui"])

		// The token has the scope now. The reaction came before the first read.
		reactions.update { $0 = [["name": "tada", "users": ["U2"]]] }
		await replies.refresh()
		#expect(replies.shown.map(\.reaction) == [nil])
		#expect(replies.waiting.map(\.reaction) == [nil, "🎉"])
	}

	/// ``base`` is a Friday at 08:00, so minute 180 is 11:00, in the core hours of ``SlackResponseTime``.
	@Test func yourReplyEndsAWaitAndTheFileKeepsIt() async throws {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SlackRepliesTests-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: folder) }
		let file = folder.appendingPathComponent(SlackResponseTime.historyName)
		var reply = dmMatch(200)
		reply["user"] = "U1"
		let toMe = Locked([dmMatch(180)])
		let time = Locked(base.addingTimeInterval(185 * 60))
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: toMe.update { $0 }, queries: Locked([])) }
		let replies = SlackReplies(client: { slack }, history: file, historyPause: 0, defaults: MemoryDefaults(), now: { time.update { $0 } },
			calendar: utcCalendar)
		await replies.refresh()
		await replies.filling?.value
		// The message still waits. The file marks that the history has its start.
		#expect(replies.responses.isEmpty)
		#expect(try Data(contentsOf: file) == Data("[]".utf8))

		toMe.update { $0.insert(reply, at: 0) }
		time.update { $0 = base.addingTimeInterval(205 * 60) }
		await replies.refresh()
		let wait = SlackResponseTime.Response(key: "D1/\(ts(200))", start: base.addingTimeInterval(180 * 60), end: base.addingTimeInterval(200 * 60),
			isReaction: false)
		#expect(replies.responses == [wait])
		// The item stays until »Done«.
		#expect(replies.shown.map(\.ts) == [ts(180)])

		// The history stays after a restart of the app, also before the first update and when Slack names the messages no more.
		let restarted = SlackReplies(client: { slack }, history: file, historyPause: 0, defaults: MemoryDefaults(), now: { time.update { $0 } },
			calendar: utcCalendar)
		#expect(restarted.responses == [wait])
		toMe.update { $0 = [] }
		time.update { $0 = base.addingTimeInterval(30 * 86_400) }
		await restarted.refresh()
		await restarted.filling?.value
		#expect(restarted.responses == [wait])
		#expect(restarted.responseTimes.all == [20 * 60])
	}

	/// 30 days and 100 days before ``base`` are Wednesdays.
	@Test func aNewHistoryStartsWithTheWaitsOfTheLastMonths() async throws {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SlackRepliesTests-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: folder) }
		let file = folder.appendingPathComponent(SlackResponseTime.historyName)
		let month = 30.0 * 1440
		let hundred = 100.0 * 1440
		var (reply, oldReply, olderReply, tooOldReply) = (dmMatch(200), dmMatch(200 - month), dmMatch(200 - hundred), dmMatch(200 - 25 * month))
		reply["user"] = "U1"
		oldReply["user"] = "U1"
		olderReply["user"] = "U1"
		tooOldReply["user"] = "U1"
		let toMe = [reply, dmMatch(180), oldReply, dmMatch(180 - month), olderReply, dmMatch(180 - hundred), tooOldReply, dmMatch(180 - 25 * month)]
		let queries = Locked<[String]>([])
		let defaults = MemoryDefaults()
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: toMe, queries: queries) }
		let replies = SlackReplies(client: { slack }, history: file, historyPause: 0, defaults: defaults,
			now: { base.addingTimeInterval(205 * 60) }, calendar: utcCalendar)
		#expect(replies.filling == nil)
		await replies.refresh()
		// The update itself reads only the last days.
		let new = SlackResponseTime.Response(key: "D1/\(ts(200))", start: base.addingTimeInterval(180 * 60), end: base.addingTimeInterval(200 * 60),
			isReaction: false)
		#expect(replies.responses == [new])
		let regular = queries.update { $0.count }

		await replies.filling?.value
		let old = SlackResponseTime.Response(key: "D1/\(ts(200 - month))", start: base.addingTimeInterval((180 - month) * 60),
			end: base.addingTimeInterval((200 - month) * 60), isReaction: false)
		let older = SlackResponseTime.Response(key: "D1/\(ts(200 - hundred))", start: base.addingTimeInterval((180 - hundred) * 60),
			end: base.addingTimeInterval((200 - hundred) * 60), isReaction: false)
		#expect(replies.responses == [older, old, new])
		#expect(SlackResponseTime.read(file) == [older, old, new])
		#expect(replies.filling == nil)
		#expect(defaults.object(forKey: SlackResponseTime.filledKey) as? Int == 730)
		// The start of the history has only the five searches of the conversations, for each of 12 parts of the 730 days.
		let filled = queries.update { Array($0.dropFirst(regular)) }
		#expect(filled.count == 60)
		#expect(filled[..<5].allSatisfy { $0.hasSuffix(" after:2026-11-14") })
		#expect(filled[5..<10].allSatisfy { $0.hasSuffix(" after:2026-09-14 before:2026-11-16") })
		#expect(filled[10..<15].allSatisfy { $0.hasSuffix(" after:2026-07-15 before:2026-09-16") })
		// The last part is shorter, so that all parts are the 730 days.
		#expect(filled[55...].allSatisfy { $0.hasSuffix(" after:2025-01-14 before:2025-03-16") })

		// The start comes one time, and the next update keeps its waits.
		await replies.refresh()
		await replies.filling?.value
		#expect(queries.update { $0.count } == 2 * regular + 60)
		#expect(replies.responses == [older, old, new])
	}

	@Test func aHistoryWithAShorterStartReadsTheDaysAgain() async throws {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SlackRepliesTests-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: folder) }
		let file = folder.appendingPathComponent(SlackResponseTime.historyName)
		let hundred = 100.0 * 1440
		var olderReply = dmMatch(200 - hundred)
		olderReply["user"] = "U1"
		let stored = SlackResponseTime.Response(key: "D1/1", start: base.addingTimeInterval(-40 * 86_400 + 180 * 60),
			end: base.addingTimeInterval(-40 * 86_400 + 190 * 60), isReaction: false)
		SlackResponseTime.write([stored], to: file)
		let defaults = MemoryDefaults()
		defaults.set(90, forKey: SlackResponseTime.filledKey)
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: [olderReply, dmMatch(180 - hundred)], queries: Locked([])) }
		let replies = SlackReplies(client: { slack }, history: file, historyPause: 0, defaults: defaults, now: { base.addingTimeInterval(205 * 60) },
			calendar: utcCalendar)
		await replies.refresh()
		await replies.filling?.value
		// The stored wait stays, also when Slack does not name its messages.
		#expect(replies.responses.map(\.key) == ["D1/\(ts(200 - hundred))", "D1/1"])
		#expect(defaults.object(forKey: SlackResponseTime.filledKey) as? Int == 730)
	}

	@Test func aStoreWithoutAFileHasNoStartOfTheHistory() async {
		let queries = Locked<[String]>([])
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: [dmMatch(180)], queries: queries) }
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { base.addingTimeInterval(185 * 60) }, calendar: utcCalendar)
		await replies.refresh()
		#expect(replies.filling == nil)
		let regular = queries.update { $0.count }
		await replies.refresh()
		#expect(queries.update { $0.count } == 2 * regular)
	}

	@Test func aFailedStartOfTheHistoryComesAgainAfterAnHour() async throws {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SlackRepliesTests-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: folder) }
		let month = 30.0 * 1440
		var oldReply = dmMatch(200 - month)
		oldReply["user"] = "U1"
		let fails = Locked(true)
		let slack = Slack(token: "t") { request in
			// Only the searches of the start of the history reach back into 2026.
			if fails.update({ $0 }), request.url?.absoluteString.removingPercentEncoding?.contains("after:2026-") == true { return (Data(), 500) }
			return slackAnswer(to: request, toMe: [oldReply, dmMatch(180 - month)], queries: Locked([]))
		}
		let defaults = MemoryDefaults()
		let time = Locked(base.addingTimeInterval(205 * 60))
		let replies = SlackReplies(client: { slack }, history: folder.appendingPathComponent(SlackResponseTime.historyName), historyPause: 0,
			defaults: defaults, now: { time.update { $0 } }, calendar: utcCalendar)
		await replies.refresh()
		await replies.filling?.value
		#expect(replies.responses.isEmpty)
		#expect(replies.failure == nil)
		#expect(defaults.object(forKey: SlackResponseTime.filledKey) == nil)

		// The next update does not try again.
		fails.update { $0 = false }
		time.update { $0 = base.addingTimeInterval(210 * 60) }
		await replies.refresh()
		#expect(replies.filling == nil)
		#expect(replies.responses.isEmpty)

		time.update { $0 = base.addingTimeInterval(270 * 60) }
		await replies.refresh()
		await replies.filling?.value
		#expect(replies.responses.map(\.key) == ["D1/\(ts(200 - month))"])
		#expect(defaults.object(forKey: SlackResponseTime.filledKey) as? Int == 730)

		// The user deletes the file: the next start of the app reads the days again.
		let file = folder.appendingPathComponent(SlackResponseTime.historyName)
		let kept = SlackReplies(client: { slack }, history: file, historyPause: 0, defaults: defaults, now: { base.addingTimeInterval(205 * 60) },
			calendar: utcCalendar)
		#expect(defaults.object(forKey: SlackResponseTime.filledKey) as? Int == 730)
		#expect(kept.responses.count == 1)
		try FileManager.default.removeItem(at: file)
		let again = SlackReplies(client: { slack }, history: file, historyPause: 0, defaults: defaults, now: { base.addingTimeInterval(205 * 60) },
			calendar: utcCalendar)
		#expect(defaults.object(forKey: SlackResponseTime.filledKey) == nil)
		await again.refresh()
		await again.filling?.value
		#expect(again.responses.map(\.key) == ["D1/\(ts(200 - month))"])
	}

	@Test func aSecondDoneInAConversationKeepsTheFirstHiddenWaitOut() async {
		var reply = dmMatch(260)
		reply["user"] = "U1"
		let toMe = Locked([dmMatch(180)])
		let time = Locked(base.addingTimeInterval(185 * 60))
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: toMe.update { $0 }, queries: Locked([])) }
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { time.update { $0 } }, calendar: utcCalendar)
		await replies.refresh()
		replies.hide(replies.shown[0])

		// A new message gets a reply.
		toMe.update { $0 = [reply, dmMatch(240), dmMatch(180)] }
		time.update { $0 = base.addingTimeInterval(265 * 60) }
		await replies.refresh()
		let wait = SlackResponseTime.Response(key: "D1/\(ts(260))", start: base.addingTimeInterval(240 * 60), end: base.addingTimeInterval(260 * 60),
			isReaction: false)
		#expect(replies.responses == [wait])

		// One more message, and »Done« again.
		toMe.update { $0.insert(dmMatch(300), at: 0) }
		time.update { $0 = base.addingTimeInterval(305 * 60) }
		await replies.refresh()
		replies.hide(replies.shown[0])
		time.update { $0 = base.addingTimeInterval(310 * 60) }
		await replies.refresh()
		#expect(replies.responses == [wait])
	}

	@Test func theDoneMarksStayAsLongAsTheStartOfTheHistoryReadsBack() async {
		let toMe = Locked([dmMatch(180)])
		let time = Locked(base.addingTimeInterval(185 * 60))
		let defaults = MemoryDefaults()
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: toMe.update { $0 }, queries: Locked([])) }
		let replies = SlackReplies(client: { slack }, defaults: defaults, now: { time.update { $0 } }, calendar: utcCalendar)
		await replies.refresh()
		replies.hide(replies.shown[0])
		let marks = { defaults.dictionary(forKey: SlackResponseTime.doneKey) as? [String: [String]] }
		#expect(marks() == ["D1": [ts(180)]])

		toMe.update { $0 = [] }
		time.update { $0 = base.addingTimeInterval(700 * 86_400) }
		await replies.refresh()
		#expect(marks() == ["D1": [ts(180)]])
		time.update { $0 = base.addingTimeInterval(731 * 86_400) }
		await replies.refresh()
		#expect(marks() == [:])
	}

	@Test func aSearchWithMorePagesThanItReadsIsCompleteOnlyFromItsOldestMatchOn() async throws {
		// The DMs have 9 pages with one message each, the newest first. The other searches have one page.
		let slack = Slack(token: "t") { request in
			let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
			let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
			let page = Int(query["page"] ?? "1") ?? 1
			let isDMs = (query["query"] ?? "").hasPrefix("to:me")
			let json: [String: Any] = ["ok": true, "messages": ["matches": isDMs ? [dmMatch(200 - 10 * Double(page))] : [],
				"paging": ["pages": isDMs ? 9 : 1]]]
			return (try! JSONSerialization.data(withJSONObject: json), 200)
		}
		let start = base.addingTimeInterval(-7 * 86_400)
		let cut = try await SlackReplies.search(slack, me: me, users: [:], since: start, calendar: utcCalendar, pages: 5, withChannels: false)
		#expect(cut.messages.count == 5)
		#expect(cut.complete == base.addingTimeInterval(150 * 60))
		let full = try await SlackReplies.search(slack, me: me, users: [:], since: start, calendar: utcCalendar, pages: 9, withChannels: false)
		#expect(full.messages.count == 9)
		#expect(full.complete == start)
	}

	@Test func yourReactionEndsAWaitAtTheUpdateThatSeesItFirst() async {
		let reacted = Locked<[[String: Any]]>([])
		let time = Locked(base.addingTimeInterval(185 * 60))
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: [dmMatch(180)], reacted: reacted.update { $0 }, queries: Locked([])) }
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { time.update { $0 } }, calendar: utcCalendar)
		await replies.refresh()
		#expect(replies.responses.isEmpty)

		reacted.update { $0 = [dmMatch(180)] }
		time.update { $0 = base.addingTimeInterval(189 * 60) }
		await replies.refresh()
		let wait = SlackResponseTime.Response(key: "D1/\(ts(189))", start: base.addingTimeInterval(180 * 60), end: base.addingTimeInterval(189 * 60),
			isReaction: true)
		#expect(replies.responses == [wait])

		// The reaction keeps its time at the next update.
		time.update { $0 = base.addingTimeInterval(194 * 60) }
		await replies.refresh()
		#expect(replies.responses == [wait])
	}

	@Test func aReactionOfTheFirstUpdateHasNoTimeAndGivesNoWait() async {
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: [dmMatch(180)], reacted: [dmMatch(180)], queries: Locked([])) }
		let time = Locked(base.addingTimeInterval(185 * 60))
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { time.update { $0 } }, calendar: utcCalendar)
		await replies.refresh()
		time.update { $0 = base.addingTimeInterval(190 * 60) }
		await replies.refresh()
		#expect(replies.responses.isEmpty)
		#expect(replies.shown.isEmpty)
	}

	@Test func appURLOpensTheThread() {
		let item = SlackWaiting(conversation: "C1/1.0", user: "Mui", channel: "↪ #dev", texts: [], time: base, ts: "2.0",
			channelID: "C1", threadTS: "1.0", permalink: "p")
		#expect(SlackReplies.appURL(of: item, team: "T1")?.absoluteString == "slack://channel?team=T1&id=C1&message=2.0&thread_ts=1.0")
	}

	@Test func withoutATokenTheMenuHasNoSlack() async {
		let replies = SlackReplies(client: { throw Slack.Failure.noToken }, defaults: MemoryDefaults())
		await replies.refresh()
		#expect(!replies.hasToken)
		#expect(replies.failure == nil)
	}

	@Test func failureNamesTheReason() async {
		let replies = SlackReplies(client: { Slack(token: "t") { _ in (Data(), 500) } }, defaults: MemoryDefaults())
		await replies.refresh()
		#expect(replies.failure == "Slack answered with HTTP 500.")
	}
}
