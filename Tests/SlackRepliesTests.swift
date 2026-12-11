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
/// `in:#general` with the read mark of the channel.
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
			: (query["query"] ?? "").hasPrefix("in:#general") ? general
			: (query["query"] ?? "").hasPrefix("in:#feueralarm") ? alarm
			: (query["query"] ?? "").hasPrefix("in:#bitbucket-merge-watch") ? merge : [], "paging": ["pages": 1]]]
	case "/api/reactions.get":
		reactions.map { ["ok": true, "message": ["reactions": $0]] } ?? ["ok": false, "error": "missing_scope"]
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
	@Test func reactionOfYoursRemovesTheConversation() async {
		let reacted = Locked<[[String: Any]]>([])
		let slack = Slack(token: "t") { slackAnswer(to: $0, toMe: [dmMatch(1)], reacted: reacted.update { $0 }, queries: Locked([])) }
		let replies = SlackReplies(client: { slack }, defaults: MemoryDefaults(), now: { base.addingTimeInterval(3600) },
			calendar: utcCalendar)
		await replies.refresh()
		#expect(replies.shown.count == 1)

		reacted.update { $0 = [dmMatch(1)] }
		await replies.refresh()
		#expect(replies.shown.isEmpty)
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

		toMe.update { $0 = [] }
		await replies.refresh()
		#expect(replies.shown.map(\.channel) == ["#bitbucket-merge-watch"])
		#expect(replies.reminders.isEmpty)
		#expect(!replies.holdsSound)

		// The user read the channel in Slack.
		lastRead.update { $0 = ts(5) }
		await replies.refresh()
		#expect(replies.shown.isEmpty)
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
		replies.hide(replies.shown[0])
		#expect(!replies.holdsRing)

		// The user read the channel in Slack.
		lastRead.update { $0 = ts(1) }
		await replies.refresh()
		#expect(replies.waiting.map(\.channel) == ["DM"])
	}

	@Test func unreadMessagesOfGeneralWaitUntilYouReadThem() async {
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

		lastRead.update { $0 = ts(2) }
		await replies.refresh()
		#expect(replies.shown.isEmpty)

		// A channel without the user has no read mark.
		lastRead.update { $0 = nil }
		await replies.refresh()
		#expect(replies.shown.isEmpty)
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
			"from:<@U1> after:2027-01-07", "hasmy:reaction after:2027-01-07", "in:#bitbucket-merge-watch after:2027-01-07", "in:#feueralarm after:2027-01-07", "in:#general after:2027-01-07",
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

	@Test func theTomorrowChoiceLastsUntilNineOnTheNextDay() throws {
		let time = Report.timestampFormatter(utcCalendar)
		for (now, end) in [("2026-12-08 17:30", "2026-12-09 09:00"), ("2026-12-08 00:10", "2026-12-09 09:00")] {
			let start = try #require(time.date(from: now))
			let choice = try #require(SilenceKind.session.choices(now: start, calendar: utcCalendar).first { $0.title == "Tomorrow at 09:00" })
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
			"Tomorrow at 09:00", "Until a New Message Comes"])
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
