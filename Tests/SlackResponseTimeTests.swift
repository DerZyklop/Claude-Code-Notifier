import Foundation
import Testing
@testable import ClaudeCodeNotifier

private typealias Response = SlackResponseTime.Response

private let me = "U1"

/// A time in January 2027 in UTC: day 11 is a Monday, day 15 a Friday, and day 18 the next Monday.
private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, calendar: Calendar = utcCalendar) -> Date {
	calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))!
}

private func ts(_ time: Date) -> String {
	String(format: "%.6f", time.timeIntervalSince1970)
}

/// A message in the DM `D1`, from Mui, that asks for a reply.
private func message(_ time: Date, user: String = "U2", channel: String = "D1", name: String = "#dev", thread: Date? = nil,
	text: String = "Can you look at my PR, please?", mentionsYou: Bool = false, hasYourReaction: Bool = false) -> SlackSearchMessage {
	let isDM = channel.hasPrefix("D")
	return SlackSearchMessage(channelID: channel, channel: isDM ? "DM" : name, isDM: isDM, userID: user, user: user == me ? "Nils" : "Mui",
		isBot: user.hasPrefix("B"), ts: ts(time), time: time, threadTS: thread.map(ts), text: text, mentionsYou: mentionsYou,
		permalink: "https://x.slack.com/archives/\(channel)/p\(ts(time))", hasYourReaction: hasYourReaction)
}

/// A message of the user.
private func mine(_ time: Date, channel: String = "D1", thread: Date? = nil) -> SlackSearchMessage {
	message(time, user: me, channel: channel, thread: thread, text: "Yes, I look at it now.")
}

private func responses(_ messages: [SlackSearchMessage], reactionTimes: [String: Double] = [:], reactedAfter: [String: Double] = [:],
	done: [String: [String]] = [:], yours: Set<String> = []) -> [Response] {
	SlackResponseTime.responses(messages, me: me, reactionTimes: reactionTimes, reactedAfter: reactedAfter, done: done, yours: yours,
		calendar: utcCalendar)
}

/// The core minutes of each wait.
private func minutes(_ responses: [Response]) -> [Double] {
	responses.map { SlackResponseTime.coreSeconds(from: $0.start, to: $0.end, calendar: utcCalendar) / 60 }
}

/// The time of a reaction on `message`, as ``SlackResponseTime/reactionTimes(of:known:lastRead:now:since:calendar:)`` gives it.
private func seen(_ message: SlackSearchMessage, at time: Date) -> [String: Double] {
	[SlackReplies.key(of: message): time.timeIntervalSince1970]
}

/// Values, and their median.
private let medians: [([Double], Double?)] = [([], nil), ([5], 5), ([1, 9], 5), ([9, 1, 3], 3), ([4, 1, 3, 2], 2.5)]

/// A start, an end, and the core minutes between them.
private let coreTimes: [(Date, Date, Double)] = [(at(11, 9), at(11, 18), 390), (at(11, 11), at(11, 12), 60), (at(11, 16, 30), at(11, 18), 30),
	(at(11, 8), at(11, 10), 0), (at(11, 18), at(11, 23), 0)]

/// A time, and its first core moment.
private let firstMoments: [(Date, Date)] = [(at(15, 16, 59), at(15, 16, 59)), (at(15, 17), at(18, 10, 30)), (at(16, 12), at(18, 10, 30)),
	(at(11, 9), at(11, 10, 30)), (at(11, 10, 30), at(11, 10, 30))]

@Suite struct SlackCoreHoursTests {
	@Test(arguments: coreTimes)
	func coreSecondsCountOnlyTheTimeFromHalfPastTenToFive(start: Date, end: Date, minutes: Double) {
		#expect(SlackResponseTime.coreSeconds(from: start, to: end, calendar: utcCalendar) == minutes * 60)
	}

	@Test func aMessageInTheEveningWithAReplyAtAQuarterToElevenGivesFifteenMinutes() {
		#expect(SlackResponseTime.coreSeconds(from: at(11, 22), to: at(12, 10, 45), calendar: utcCalendar) == 15 * 60)
	}

	@Test func theWeekendDoesNotCount() {
		#expect(SlackResponseTime.coreSeconds(from: at(15, 16), to: at(18, 11), calendar: utcCalendar) == 90 * 60)
		#expect(SlackResponseTime.coreSeconds(from: at(16, 9), to: at(17, 18), calendar: utcCalendar) == 0)
	}

	@Test func aWaitOverSeveralDaysAddsTheCoreHoursOfEachWorkday() {
		#expect(SlackResponseTime.coreSeconds(from: at(11, 16), to: at(13, 11), calendar: utcCalendar) == 8 * 3600)
		#expect(SlackResponseTime.coreDay == 6.5 * 3600)
	}

	@Test func anEndBeforeTheStartGivesZero() {
		#expect(SlackResponseTime.coreSeconds(from: at(11, 12), to: at(11, 11), calendar: utcCalendar) == 0)
	}

	@Test func theCoreHoursKeepTheirLengthOverAChangeOfTheClock() throws {
		var berlin = Calendar(identifier: .gregorian)
		berlin.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
		// The clock changes on Sunday 2027-03-28.
		let friday = try #require(berlin.date(from: DateComponents(year: 2027, month: 3, day: 26, hour: 16)))
		let monday = try #require(berlin.date(from: DateComponents(year: 2027, month: 3, day: 29, hour: 11)))
		#expect(SlackResponseTime.coreSeconds(from: friday, to: monday, calendar: berlin) == 90 * 60)
	}

	@Test func theCoreHoursFollowTheTimeZoneOfTheCalendar() throws {
		var tokyo = Calendar(identifier: .gregorian)
		tokyo.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
		// 02:00 to 03:00 in UTC is 11:00 to 12:00 in Tokyo.
		#expect(SlackResponseTime.coreSeconds(from: at(11, 2), to: at(11, 3), calendar: tokyo) == 3600)
		#expect(SlackResponseTime.coreSeconds(from: at(11, 2), to: at(11, 3), calendar: utcCalendar) == 0)
	}

	@Test(arguments: firstMoments)
	func theFirstCoreMomentIsTheTimeItselfOrTheStartOfTheNextCoreHours(time: Date, first: Date) {
		#expect(SlackResponseTime.firstCoreMoment(atOrAfter: time, calendar: utcCalendar) == first)
	}
}

@Suite struct SlackResponseTimeTests {
	@Test func aDMWithYourReplyGivesOneWait() {
		let found = responses([message(at(11, 11)), mine(at(11, 11, 20))])
		#expect(found == [Response(key: "D1/\(ts(at(11, 11, 20)))", start: at(11, 11), end: at(11, 11, 20), isReaction: false)])
		#expect(minutes(found) == [20])
	}

	@Test func severalMessagesBeforeOneReplyAreOneWaitFromTheOldest() {
		let found = responses([message(at(11, 11, 5)), message(at(11, 11)), message(at(11, 11, 10)), mine(at(11, 11, 30))])
		#expect(found.map(\.start) == [at(11, 11)])
		#expect(minutes(found) == [30])
	}

	@Test func eachReplyEndsOneWait() {
		let found = responses([message(at(11, 11)), mine(at(11, 11, 10)), message(at(11, 12)), mine(at(11, 12, 30))])
		#expect(minutes(found) == [10, 30])
	}

	@Test func anOpenMessageGivesNoWait() {
		#expect(responses([message(at(11, 11))]).isEmpty)
		#expect(responses([mine(at(11, 11)), message(at(11, 12))]).isEmpty)
	}

	@Test func yourOwnMessagesStartNoWait() {
		#expect(responses([mine(at(11, 11)), mine(at(11, 12))]).isEmpty)
	}

	@Test func aShortMessageAndABotStartNoWait() {
		#expect(responses([message(at(11, 11), text: "merged"), mine(at(11, 12))]).isEmpty)
		#expect(responses([message(at(11, 11), user: "B1"), mine(at(11, 12))]).isEmpty)
		#expect(responses([message(at(11, 11), text: "ok?"), mine(at(11, 12))]).count == 1)
	}

	@Test func aReplyInAThreadOfTheDMEndsTheWaitOfTheDM() {
		#expect(minutes(responses([message(at(11, 11)), mine(at(11, 11, 5), thread: at(11, 11))])) == [5])
	}

	@Test func aReplyInTheDMEndsNoWaitOfAThread() {
		let reply = message(at(11, 11), thread: at(11, 10, 40))
		#expect(responses([mine(at(11, 10, 40)), reply, mine(at(11, 11, 10))]).isEmpty)
		#expect(minutes(responses([mine(at(11, 10, 40)), reply, mine(at(11, 11, 10), thread: at(11, 10, 40))])) == [10])
	}

	@Test func aMentionInAChannelIsAnsweredOutsideThreadsOrInItsThread() {
		let mention = message(at(11, 11), channel: "C1", mentionsYou: true)
		#expect(minutes(responses([mention, mine(at(11, 11, 30), channel: "C1")])) == [30])
		#expect(minutes(responses([mention, mine(at(11, 11, 20), channel: "C1", thread: at(11, 11))])) == [20])
		#expect(responses([mention, mine(at(11, 11, 30), channel: "C1", thread: at(11, 9))]).isEmpty)
	}

	@Test func aChannelMessageWithoutYouCountsNot() {
		#expect(responses([message(at(11, 11), channel: "C1"), mine(at(11, 11, 30), channel: "C1")]).isEmpty)
	}

	@Test func severalPersonsInYourThreadAreOneWait() {
		let root = at(11, 10, 40)
		let found = responses([mine(root, channel: "C1"), message(at(11, 11), channel: "C1", thread: root),
			message(at(11, 11, 5), user: "U3", channel: "C1", thread: root), mine(at(11, 11, 20), channel: "C1", thread: root)])
		#expect(found.map(\.start) == [at(11, 11)])
		#expect(found.map(\.key) == ["C1/\(ts(root))/\(ts(at(11, 11, 20)))"])
	}

	@Test func anUnreadMessageOfGeneralCountsNotButAMentionInItCounts() {
		var unread = message(at(11, 11), channel: "C9", name: "#general")
		unread.isUnread = true
		let reply = mine(at(11, 11, 30), channel: "C9")
		#expect(responses([unread, reply]).isEmpty)
		unread.mentionsYou = true
		#expect(minutes(responses([unread, reply])) == [30])
	}

	@Test func theChannelsOfAlarmsAndMergesCountNotAlsoAfterYouReadThem() {
		for name in ["#feueralarm", "#bitbucket-merge-watch"] {
			let read = message(at(11, 11), channel: "C8", name: name, mentionsYou: true)
			#expect(responses([read, mine(at(11, 11, 30), channel: "C8")]).isEmpty)
		}
	}

	@Test func aDuplicateOfAnotherSearchCountsOnce() {
		#expect(responses([message(at(11, 11)), message(at(11, 11)), mine(at(11, 11, 20)), mine(at(11, 11, 20))]).count == 1)
	}

	@Test func aWaitWithoutCoreTimeCountsNot() {
		#expect(responses([message(at(11, 22)), mine(at(11, 22, 30))]).isEmpty)
		#expect(responses([message(at(16, 12)), mine(at(17, 12))]).isEmpty)
		// The reply comes in the first core minute.
		#expect(minutes(responses([message(at(11, 22)), mine(at(12, 10, 31))])) == [1])
	}

	@Test func aHiddenWaitCountsNotAlsoWhenYouWriteLater() {
		let done = ["D1": [ts(at(11, 11, 5))]]
		#expect(responses([message(at(11, 11)), message(at(11, 11, 5)), mine(at(12, 14))], done: done).isEmpty)
	}

	@Test func aMessageAfterDoneStartsANewWait() {
		let found = responses([message(at(11, 11)), message(at(11, 12)), mine(at(11, 12, 30))], done: ["D1": [ts(at(11, 11))]])
		#expect(found.map(\.start) == [at(11, 12)])
	}

	@Test func anEarlierWaitStaysWhenALaterOneIsHidden() {
		let found = responses([message(at(11, 11)), mine(at(11, 11, 10)), message(at(11, 12)), mine(at(11, 13))], done: ["D1": [ts(at(11, 12))]])
		#expect(minutes(found) == [10])
	}

	@Test func aSecondDoneInTheConversationKeepsTheFirstHiddenWaitOut() {
		// The first message is hidden, the second one has a reply, and the third one is hidden while it is open.
		let messages = [message(at(11, 11)), message(at(11, 12)), mine(at(11, 13)), message(at(11, 14))]
		let found = responses(messages, done: ["D1": [ts(at(11, 11)), ts(at(11, 14))]])
		#expect(found.map(\.start) == [at(11, 12)])
		#expect(minutes(found) == [60])
	}

	@Test func aConversationWithARecordedWaitStaysYours() {
		// The mention at the top of the thread is too old for the search, so only the answer in the thread is left.
		let root = at(4, 11)
		let reacted = message(at(11, 11), channel: "C1", thread: root, hasYourReaction: true)
		let times = seen(reacted, at: at(11, 11, 20))
		#expect(responses([reacted], reactionTimes: times).isEmpty)
		#expect(minutes(responses([reacted], reactionTimes: times, yours: ["C1/\(ts(root))"])) == [20])
		#expect(SlackResponseTime.conversation(ofKey: "C1/\(ts(root))/\(ts(at(11, 11, 20)))") == "C1/\(ts(root))")
		#expect(SlackResponseTime.conversation(ofKey: "D1/\(ts(at(11, 11, 20)))") == "D1")
	}

	@Test func theWaitsAreSortedByTheirStart() {
		let found = responses([message(at(12, 11), channel: "D2"), mine(at(12, 12), channel: "D2"), message(at(11, 11)), mine(at(11, 12))])
		#expect(found.map(\.start) == [at(11, 11), at(12, 11)])
	}

	// MARK: Reactions

	@Test func yourReactionEndsTheWaitAtTheTimeTheAppSawIt() {
		let reacted = message(at(11, 11), hasYourReaction: true)
		let found = responses([reacted], reactionTimes: seen(reacted, at: at(11, 11, 7)))
		#expect(found == [Response(key: "D1/\(ts(at(11, 11, 7)))", start: at(11, 11), end: at(11, 11, 7), isReaction: true)])
	}

	@Test func yourReactionAnswersTheOlderMessagesButNotTheNewerOnes() {
		let reacted = message(at(11, 11, 5), hasYourReaction: true)
		let found = responses([message(at(11, 11)), reacted, message(at(11, 11, 30))], reactionTimes: seen(reacted, at: at(11, 11, 10)))
		#expect(found.map(\.start) == [at(11, 11)])
		#expect(minutes(found) == [10])
	}

	@Test func aReactionInAThreadAnswersNothingOutsideOfIt() {
		let reacted = message(at(11, 11, 5), thread: at(11, 11), hasYourReaction: true)
		let found = responses([message(at(11, 11)), reacted], reactionTimes: seen(reacted, at: at(11, 11, 10)))
		#expect(found.map(\.key) == ["D1/\(ts(at(11, 11)))/\(ts(at(11, 11, 10)))"])
	}

	@Test func theEarlierOneOfYourReplyAndYourReactionEndsTheWait() {
		let reacted = message(at(11, 11), hasYourReaction: true)
		#expect(responses([reacted, mine(at(11, 11, 10))], reactionTimes: seen(reacted, at: at(11, 11, 20))).map(\.isReaction) == [false])
		#expect(responses([reacted, mine(at(11, 11, 20))], reactionTimes: seen(reacted, at: at(11, 11, 10))).map(\.isReaction) == [true])
	}

	@Test func aReactionWithoutATimeGivesNoWait() {
		let reacted = message(at(11, 11), hasYourReaction: true)
		#expect(responses([reacted], reactionTimes: seen(reacted, at: at(11, 11))).isEmpty)
		#expect(responses([reacted]).isEmpty)
		// A later reply is not the first response.
		#expect(responses([reacted, mine(at(11, 13))], reactionTimes: seen(reacted, at: at(11, 11))).isEmpty)
	}

	@Test func aReplyBeforeAReactionWithoutATimeStillCounts() {
		let reacted = message(at(11, 12), hasYourReaction: true)
		let found = responses([message(at(11, 11)), mine(at(11, 11, 10)), reacted], reactionTimes: seen(reacted, at: at(11, 12)))
		#expect(found.map(\.start) == [at(11, 11)])
	}

	@Test func aReplyBeforeTheLimitOfAReactionWithoutATimeStillCounts() {
		// The reaction on the question came after 12:00, so the reply of 11:20 was the first response.
		let reacted = message(at(11, 11), hasYourReaction: true)
		let after = seen(reacted, at: at(11, 12))
		#expect(minutes(responses([reacted, mine(at(11, 11, 20))], reactedAfter: after)) == [20])
		// A reply after the limit can be later than the reaction.
		#expect(responses([reacted, mine(at(11, 12, 30))], reactedAfter: after).isEmpty)
		#expect(responses([reacted], reactedAfter: after).isEmpty)
	}

	@Test func aNewReactionCameAfterTheReadBeforeIt() {
		let reacted = message(at(11, 11), hasYourReaction: true)
		let limits = SlackResponseTime.reactionLimits(of: [reacted, message(at(11, 11, 1))], known: [:], seen: [:], lastRead: at(11, 12),
			now: at(11, 13), since: at(4, 13))
		#expect(limits == seen(reacted, at: at(11, 12)))
		// A message after the read is the limit itself.
		let early = SlackResponseTime.reactionLimits(of: [reacted], known: [:], seen: [:], lastRead: at(11, 10), now: at(11, 13), since: at(4, 13))
		#expect(early == seen(reacted, at: at(11, 11)))
	}

	@Test func theFirstReadAndAKnownReactionGiveNoNewLimit() {
		let reacted = message(at(11, 11), hasYourReaction: true)
		#expect(SlackResponseTime.reactionLimits(of: [reacted], known: [:], seen: [:], lastRead: nil, now: at(11, 13), since: at(4, 13)).isEmpty)
		let known = seen(reacted, at: at(11, 12))
		let limits = SlackResponseTime.reactionLimits(of: [reacted], known: known, seen: seen(reacted, at: at(11, 11)), lastRead: at(11, 14),
			now: at(11, 14, 5), since: at(4, 14))
		#expect(limits == known)
		// The limits from before the window go away.
		#expect(SlackResponseTime.reactionLimits(of: [], known: known, seen: [:], lastRead: at(20, 11), now: at(20, 11, 5), since: at(13, 11)).isEmpty)
	}

	@Test func aNewReactionGetsTheTimeOfItsFirstSight() {
		let reacted = message(at(11, 11), hasYourReaction: true)
		let times = SlackResponseTime.reactionTimes(of: [reacted, message(at(11, 11, 1))], known: [:], lastRead: at(11, 11, 2), now: at(11, 11, 7),
			since: at(4, 11), calendar: utcCalendar)
		#expect(times == seen(reacted, at: at(11, 11, 7)))
	}

	@Test func aKnownReactionKeepsItsTime() {
		let reacted = message(at(11, 11), hasYourReaction: true)
		let times = SlackResponseTime.reactionTimes(of: [reacted], known: seen(reacted, at: at(11, 11, 7)), lastRead: at(11, 11, 7),
			now: at(11, 11, 12), since: at(4, 11), calendar: utcCalendar)
		#expect(times == seen(reacted, at: at(11, 11, 7)))
	}

	@Test func theFirstReadGivesAReactionNoTime() {
		let reacted = message(at(11, 11), hasYourReaction: true)
		let times = SlackResponseTime.reactionTimes(of: [reacted], known: [:], lastRead: nil, now: at(11, 11, 7), since: at(4, 11),
			calendar: utcCalendar)
		#expect(times == seen(reacted, at: at(11, 11)))
	}

	@Test func aReactionAfterALongGapInTheCoreHoursHasNoTime() {
		let reacted = message(at(11, 11), hasYourReaction: true)
		let times = SlackResponseTime.reactionTimes(of: [reacted], known: [:], lastRead: at(11, 11), now: at(11, 12), since: at(4, 11),
			calendar: utcCalendar)
		#expect(times == seen(reacted, at: at(11, 11)))
	}

	@Test func aReactionAfterANightHasTheTimeOfItsFirstSight() {
		let reacted = message(at(11, 16, 50), hasYourReaction: true)
		let times = SlackResponseTime.reactionTimes(of: [reacted], known: [:], lastRead: at(11, 17, 30), now: at(12, 9), since: at(5, 9),
			calendar: utcCalendar)
		#expect(times == seen(reacted, at: at(12, 9)))
		// The night has no core time, so the wait has only the last minutes of the day before.
		#expect(minutes(responses([reacted], reactionTimes: times)) == [10])
	}

	@Test func theTimesOfReactionsBeforeTheWindowGoAway() {
		let old = message(at(1, 11), hasYourReaction: true)
		let times = SlackResponseTime.reactionTimes(of: [], known: seen(old, at: at(1, 12)), lastRead: at(11, 11), now: at(11, 11, 5),
			since: at(4, 11), calendar: utcCalendar)
		#expect(times.isEmpty)
	}

	// MARK: Weeks and months

	@Test(arguments: medians)
	func theMedianIsTheMiddleValueOrTheMeanOfTheTwoMiddleValues(values: [Double], median: Double?) {
		#expect(SlackResponseTime.median(values) == median)
	}

	private func wait(_ start: Date, minutes: Double) -> Response {
		Response(key: ts(start), start: start, end: start.addingTimeInterval(minutes * 60), isReaction: false)
	}

	/// A day of 2027 in UTC.
	private func on(_ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
		utcCalendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour))!
	}

	@Test func theTimesOfTheWaitsAreByTheirWeekAndTheirMonth() {
		// Wednesday 2027-01-27, and Monday and Tuesday of the next week, in February.
		let waits = [wait(at(32, 11), minutes: 30), wait(at(27, 11), minutes: 20), wait(at(33, 12), minutes: 10)]
		let times = SlackResponseTime.times(of: waits, calendar: utcCalendar)
		// A week of the calendar starts on Sunday.
		#expect(times.weeks == [at(24, 0): [1200], at(31, 0): [1800, 600]])
		#expect(times.months == [at(1, 0): [1200], at(32, 0): [1800, 600]])
		#expect(times.all.sorted() == [600, 1200, 1800])
		#expect(SlackResponseTime.times(of: [], calendar: utcCalendar) == SlackResponseTime.Times())
	}

	@Test func aWaitBelongsToTheDayOfItsFirstCoreMoment() {
		// From Friday evening to Monday, over the end of January.
		let wait = Response(key: "a", start: at(29, 18), end: at(32, 11), isReaction: false)
		#expect(SlackResponseTime.place(of: wait, calendar: utcCalendar) == SlackResponseTime.Place(day: at(32, 0), seconds: 1800, calendar: utcCalendar))
		#expect(SlackResponseTime.times(of: [wait], calendar: utcCalendar).months == [at(32, 0): [1800]])
		// A wait without core time has no place.
		#expect(SlackResponseTime.place(of: Response(key: "b", start: at(29, 18), end: at(29, 19), isReaction: false), calendar: utcCalendar) == nil)
	}

	@Test func theWeeksAreAllWeeksFromTheFirstWaitToThisWeek() {
		let waits = [wait(at(13, 11), minutes: 30), wait(at(11, 11), minutes: 20), wait(at(27, 11), minutes: 10)]
		let times = SlackResponseTime.times(of: waits, calendar: utcCalendar)
		// Wednesday 2027-02-03.
		let weeks = SlackResponseTime.periods(times, by: .week, now: at(34, 9), calendar: utcCalendar)
		#expect(weeks.map(\.date) == [at(11, 0), at(18, 0), at(25, 0), at(32, 0)])
		#expect(weeks.map(\.times) == [[1200, 1800], [], [600], []])
		#expect(weeks.map(\.count) == [2, 0, 1, 0])
		#expect(weeks.map(\.median) == [1500, nil, 600, nil])
		#expect(weeks.map(\.longest) == [1800, nil, 600, nil])
		// A week that starts on Monday has the same workdays.
		var monday = utcCalendar
		monday.firstWeekday = 2
		let mondayTimes = SlackResponseTime.times(of: waits, calendar: monday)
		#expect(mondayTimes.weeks.keys.sorted() == [at(11, 0), at(25, 0)])
		#expect(SlackResponseTime.periods(mondayTimes, by: .week, now: at(34, 9), calendar: monday) == weeks)
	}

	@Test func withoutWaitsThereAreNoWeeks() {
		let none = SlackResponseTime.Times()
		#expect(SlackResponseTime.periods(none, by: .week, now: at(18, 9), calendar: utcCalendar).isEmpty)
		#expect(SlackResponseTime.periods(none, by: .month, now: at(18, 9), calendar: utcCalendar).isEmpty)
		#expect(SlackResponseTime.count(none, by: .week, now: at(18, 9), calendar: utcCalendar) == 0)
	}

	@Test func ofMoreWeeksThanTheLimitOnlyTheNewestCome() {
		let times = SlackResponseTime.times(of: [wait(at(11, 11), minutes: 20), wait(at(27, 11), minutes: 10)], calendar: utcCalendar)
		#expect(SlackResponseTime.count(times, by: .week, now: at(34, 9), calendar: utcCalendar) == 4)
		#expect(SlackResponseTime.count(times, by: .month, now: at(34, 9), calendar: utcCalendar) == 2)
		let newest = SlackResponseTime.periods(times, by: .week, now: at(34, 9), calendar: utcCalendar, limit: 2)
		#expect(newest.map(\.date) == [at(25, 0), at(32, 0)])
		#expect(newest.map(\.times) == [[600], []])
		#expect(SlackResponseTime.periods(times, by: .week, now: at(34, 9), calendar: utcCalendar, limit: 9).count == 4)
		#expect(SlackResponseTime.periods(times, by: .month, now: at(34, 9), calendar: utcCalendar, limit: 1).map(\.date) == [at(32, 0)])
	}

	@Test func theNumberOfWeeksIsRightOverAChangeOfTheClock() throws {
		var berlin = Calendar(identifier: .gregorian)
		berlin.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
		// The clock changes on Sunday 2027-03-28 and on Sunday 2027-10-31.
		let day = { (month: Int, day: Int) in berlin.date(from: DateComponents(year: 2027, month: month, day: day, hour: 11))! }
		let times = SlackResponseTime.times(of: [wait(day(3, 22), minutes: 10), wait(day(10, 25), minutes: 10)], calendar: berlin)
		let weeks = SlackResponseTime.periods(times, by: .week, now: day(11, 3), calendar: berlin)
		#expect(weeks.count == 33)
		#expect(SlackResponseTime.count(times, by: .week, now: day(11, 3), calendar: berlin) == 33)
		#expect(SlackResponseTime.count(times, by: .month, now: day(11, 3), calendar: berlin) == 9)
		#expect(SlackResponseTime.periods(times, by: .month, now: day(11, 3), calendar: berlin).count == 9)
	}

	@Test func aWeekCanBeInTwoMonthsAndAMonthHasSeveralWeeks() {
		// Monday 2027-03-22 to Friday 2027-04-09. The week from 29 March has days of March and of April.
		let waits = [wait(on(3, 22, 11), minutes: 10), wait(on(3, 31, 11), minutes: 20), wait(on(4, 1, 11), minutes: 30), wait(on(4, 5, 11), minutes: 40)]
		let times = SlackResponseTime.times(of: waits, calendar: utcCalendar)
		let weeks = SlackResponseTime.periods(times, by: .week, now: on(4, 9, 12), calendar: utcCalendar)
		#expect(weeks.map(\.date) == [on(3, 22), on(3, 29), on(4, 5)])
		#expect(weeks.map(\.times) == [[600], [1200, 1800], [2400]])
		let months = SlackResponseTime.periods(times, by: .month, now: on(4, 9, 12), calendar: utcCalendar)
		#expect(months.map(\.date) == [on(3, 1), on(4, 1)])
		#expect(months.map(\.times) == [[600, 1200], [1800, 2400]])
		#expect(months.map(\.median) == [900, 2100])
	}

	@Test func aWeekAndAMonthHaveTheDateOfTheirFirstWorkday() {
		// May 2027 starts on a Saturday.
		#expect(SlackResponseTime.firstWorkday(from: on(5, 1), calendar: utcCalendar) == on(5, 3))
		let times = SlackResponseTime.times(of: [wait(on(5, 20, 11), minutes: 10)], calendar: utcCalendar)
		#expect(SlackResponseTime.periods(times, by: .month, now: on(6, 2, 12), calendar: utcCalendar).map(\.date) == [on(5, 3), on(6, 1)])
		#expect(SlackResponseTime.periods(times, by: .week, now: on(5, 21, 12), calendar: utcCalendar).map(\.date) == [on(5, 17)])
	}

	@Test func theWeeksKeepTheirWaitsOverAChangeOfTheClockAtMidnight() throws {
		var cairo = Calendar(identifier: .gregorian)
		cairo.timeZone = try #require(TimeZone(identifier: "Africa/Cairo"))
		// In Cairo, the clock changes on Friday 2026-04-24 at 00:00.
		let day = { (day: Int) in cairo.date(from: DateComponents(year: 2026, month: 4, day: day, hour: 11))! }
		let waits = [wait(day(23), minutes: 10), wait(day(24), minutes: 20), wait(day(27), minutes: 30), wait(day(28), minutes: 40)]
		let times = SlackResponseTime.times(of: waits, calendar: cairo)
		let weeks = SlackResponseTime.periods(times, by: .week, now: day(29), calendar: cairo)
		#expect(weeks.map(\.times) == [[600, 1200], [1800, 2400]])
		#expect(SlackResponseTime.periods(times, by: .month, now: day(29), calendar: cairo).map(\.times) == [[600, 1200, 1800, 2400]])
	}

	// MARK: History

	@Test func theHistoryKeepsTheWaitsBeforeTheWindowAndTakesTheFoundOnes() {
		let old = wait(at(1, 11), minutes: 10)
		let gone = wait(at(12, 11), minutes: 10)
		let found = wait(at(13, 11), minutes: 10)
		let merged = SlackResponseTime.merged(stored: [old, gone], found: [found], since: at(8, 11))
		#expect(merged == [old, found])
	}

	@Test func theHistoryKeepsTheOlderStartOfAResponse() {
		// The oldest message of the wait left the window, so the found wait starts later.
		let stored = Response(key: "D1/1", start: at(8, 10), end: at(14, 11), isReaction: false)
		var later = stored
		later.start = at(11, 11)
		#expect(SlackResponseTime.merged(stored: [stored], found: [later], since: at(8, 11)) == [stored])
		// Inside the window, the found wait is right, also with a later start.
		#expect(SlackResponseTime.merged(stored: [later], found: [stored], since: at(1, 11)) == [stored])
		var corrected = later
		corrected.start = at(11, 12)
		#expect(SlackResponseTime.merged(stored: [later], found: [corrected], since: at(1, 11)) == [corrected])
	}

	@Test func theStartOfTheHistoryReadsItsDaysInParts() {
		let now = at(11, 11)
		let day = { (days: Double) in now.addingTimeInterval(-days * 86_400) }
		#expect(SlackResponseTime.slices(before: now, days: 182, length: 61)
			== [DateInterval(start: day(61), end: now), DateInterval(start: day(122), end: day(61)), DateInterval(start: day(182), end: day(122))])
		#expect(SlackResponseTime.slices(before: now, days: 90, length: 90) == [DateInterval(start: day(90), end: now)])
		#expect(SlackResponseTime.slices(before: now, days: 0, length: 61).isEmpty)
		#expect(SlackResponseTime.slices(before: now).last?.start == day(Double(SlackResponseTime.historyDays)))
	}

	@Test func aLongConversationFindsTheFirstLaterReply() {
		// 40 questions, each with a reply 5 minutes later, and one more reply at the end.
		var messages: [SlackSearchMessage] = []
		for index in 0..<40 { messages += [message(at(11, 11, index * 7)), mine(at(11, 11, index * 7 + 5))] }
		let found = responses(messages.shuffled() + [mine(at(11, 16, 59))])
		#expect(found.count == 40)
		#expect(minutes(found) == Array(repeating: 5, count: 40))
	}

	@Test func aResponseAfterMoreThanSevenDaysEndsNoWait() {
		// The reply on Monday, day 25, comes 14 days after the first question and 4 days after the second one.
		let reply = mine(at(25, 11))
		#expect(responses([message(at(11, 11)), reply]).isEmpty)
		#expect(responses([message(at(11, 11)), message(at(21, 11)), reply]).map(\.start) == [at(21, 11)])
		// Exactly 7 days still count.
		#expect(responses([message(at(18, 11)), reply]).map(\.start) == [at(18, 11)])
	}

	@Test func theStartOfTheHistoryKeepsEachStoredWait() {
		let stored = wait(at(12, 11), minutes: 10)
		let old = wait(at(1, 11), minutes: 20)
		// The same response with an older start, and with a later start.
		var older = stored
		older.start = at(11, 16)
		var later = stored
		later.start = at(12, 11, 5)
		#expect(SlackResponseTime.filled(stored: [stored], found: [old]) == [old, stored])
		#expect(SlackResponseTime.filled(stored: [stored], found: []) == [stored])
		#expect(SlackResponseTime.filled(stored: [stored], found: [older]) == [older])
		#expect(SlackResponseTime.filled(stored: [stored], found: [later]) == [stored])
		// A stored wait of more than 7 days goes away, and the found wait with its response takes its place.
		var long = stored
		long.start = at(4, 11)
		#expect(SlackResponseTime.filled(stored: [long, old], found: []) == [old])
		#expect(SlackResponseTime.filled(stored: [long], found: [stored]) == [stored])
	}

	@Test func aFileThatTheAppCannotReadStaysUnderAnotherName() throws {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SlackResponseTimeTests-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: folder) }
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		let file = folder.appendingPathComponent(SlackResponseTime.historyName)
		try Data("[{\"key\": \"D1/1\"},]".utf8).write(to: file)
		#expect(SlackResponseTime.read(file).isEmpty)
		#expect(!FileManager.default.fileExists(atPath: file.path))
		let broken = folder.appendingPathComponent(SlackResponseTime.brokenName)
		#expect(try String(contentsOf: broken, encoding: .utf8) == "[{\"key\": \"D1/1\"},]")
	}

	@Test func theFileKeepsTheHistory() throws {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SlackResponseTimeTests-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: folder) }
		let file = folder.appendingPathComponent("support").appendingPathComponent(SlackResponseTime.historyName)
		#expect(SlackResponseTime.read(file).isEmpty)
		let waits = [wait(at(11, 11), minutes: 10), Response(key: "D1/2", start: at(12, 11), end: at(12, 11, 7), isReaction: true)]
		SlackResponseTime.write(waits, to: file)
		#expect(SlackResponseTime.read(file) == waits)
	}
}
