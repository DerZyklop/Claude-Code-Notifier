import Foundation
import Testing
@testable import ClaudeCodeNotifier

/// An unread post of Mui in the channel `name`.
private func post(in name: String = "general", text: String = "The release is out.", isBot: Bool = false, mentionsYou: Bool = false,
	mentionsAll: Bool = false, isAlarm: Bool = false, isMerge: Bool = false) -> SlackSearchMessage {
	SlackSearchMessage(channelID: "C1", channel: "#" + name, isDM: false, userID: "U2", user: "Mui", isBot: isBot, ts: "1.0",
		time: Date(timeIntervalSince1970: 1), text: text, mentionsYou: mentionsYou, permalink: "p", isUnread: true, isAlarm: isAlarm,
		isMerge: isMerge, mentionsAll: mentionsAll)
}

@Suite struct SlackFiltersTests {
	@Test func withoutAFilterEachPostStays() {
		let filters = SlackFilters()
		#expect(!filters.hides(post()))
		#expect(!filters.hides(post(isBot: true)))
		#expect(filters.applied(to: [post()]) == [post()])
	}

	@Test func aChannelThatIsOffHidesAllItsMessages() {
		let filters = SlackFilters(modes: ["general": .off, "feueralarm": .off, "bitbucket-merge-watch": .off])
		#expect(filters.hides(post()))
		#expect(filters.hides(post(mentionsYou: true)))
		#expect(filters.hides(post(in: "feueralarm", isAlarm: true)))
		#expect(filters.hides(post(in: "bitbucket-merge-watch", isMerge: true)))
		#expect(!filters.hides(post(in: "dev")))
	}

	@Test func onlyMentionsKeepsThePostsThatMentionYouOrAll() {
		let filters = SlackFilters(modes: ["general": .mentions])
		#expect(filters.hides(post()))
		#expect(!filters.hides(post(mentionsYou: true)))
		#expect(!filters.hides(post(mentionsAll: true)))
		#expect(!filters.hides(post(in: "dev")))
	}

	@Test func botFilterHidesBotPostsButNoAlarmAndNoMerge() {
		let filters = SlackFilters(hidesBots: true)
		#expect(filters.hides(post(isBot: true)))
		#expect(!filters.hides(post()))
		#expect(!filters.hides(post(isBot: true, isAlarm: true)))
		#expect(!filters.hides(post(isBot: true, isMerge: true)))
	}

	@Test func blockedTextHidesPostsAndMergesButNoAlarm() {
		let filters = SlackFilters(blockedTexts: ["RELEASE"])
		#expect(filters.hides(post()))
		#expect(filters.hides(post(isMerge: true)))
		#expect(!filters.hides(post(isAlarm: true)))
		#expect(!filters.hides(post(text: "Lunch?")))
	}

	@Test func aBlockedTextOfAChannelHidesOnlyPostsOfThisChannel() {
		let filters = SlackFilters(channelBlockedTexts: ["general": ["lunch", "RELEASE"]])
		#expect(filters.hides(post()))
		#expect(filters.hides(post(isMerge: true)))
		#expect(!filters.hides(post(isAlarm: true)))
		#expect(!filters.hides(post(text: "Standup at 10")))
		#expect(!filters.hides(post(in: "dev")))
	}

	@Test func aListWithCommasGivesItsTexts() {
		#expect(SlackFilters.texts(in: " deployed, release notes ,,deployed, ") == ["deployed", "release notes"])
		#expect(SlackFilters.texts(in: " , ").isEmpty)
	}

	@Test func aHiddenMessageStaysButIsNotUnread() {
		var read = post()
		read.isUnread = false
		// A message that is not unread, e.g. a DM, stays as it is.
		#expect(SlackFilters(modes: ["general": .off]).applied(to: [post(), read, post(in: "dev")]).map(\.isUnread) == [false, false, true])
	}

	@Test func onlyChangedFiltersAreStored() {
		let defaults = MemoryDefaults()
		#expect(SlackFilters.load(from: defaults) == SlackFilters())
		let filters = SlackFilters(modes: ["general": .mentions, "sentry": .off, "dev": .all], hidesBots: true, blockedTexts: ["deployed"],
			channelBlockedTexts: ["general": ["lunch"], "dev": []])
		filters.store(in: defaults)
		#expect(defaults.dictionary(forKey: SettingsKey.slackChannelModes) as? [String: String] == ["general": "mentions", "sentry": "off"])
		#expect(SlackFilters.load(from: defaults) == SlackFilters(modes: ["general": .mentions, "sentry": .off], hidesBots: true,
			blockedTexts: ["deployed"], channelBlockedTexts: ["general": ["lunch"]]))

		SlackFilters().store(in: defaults)
		#expect(defaults.dictionaryRepresentation().isEmpty)
	}
}
