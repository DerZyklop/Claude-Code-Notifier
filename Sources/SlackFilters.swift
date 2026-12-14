import Foundation

/// The filters of the user for the unread messages in the channels, see ``SlackReplies/posts(_:me:users:since:calendar:)``.
/// The user sets them in the tab »Slack« of the setup window, see ``SlackFiltersView``. A filter hides only the unread
/// mark of a message: a DM, a thread of the user and a mention of the user wait as before.
struct SlackFilters: Equatable {
	/// Which unread messages of a channel wait.
	enum Mode: String, CaseIterable {
		case all, mentions, off

		var title: String {
			switch self {
			case .all: "All Posts"
			case .mentions: "Only Mentions"
			case .off: "Off"
			}
		}
	}

	/// The mode of each channel, by its name without »#«. A channel without a mode has ``Mode/all``.
	var modes: [String: Mode] = [:]
	/// Hides the posts of bots and apps. An alarm and a merge stay.
	var hidesBots = false
	/// A post or a merge with one of these texts does not wait. The case does not count. An alarm stays.
	var blockedTexts: [String] = []
	/// The texts that hide a post or a merge of one channel only, by the name of the channel without »#«. The same
	/// rules as for ``blockedTexts`` apply.
	var channelBlockedTexts: [String: [String]] = [:]

	/// The texts of a list with commas between them, without spaces around them, each text one time.
	static func texts(in list: String) -> [String] {
		var texts: [String] = []
		for text in list.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !text.isEmpty && !texts.contains(text) {
			texts.append(text)
		}
		return texts
	}

	static func load(from defaults: UserDefaults = .standard) -> SlackFilters {
		let stored = defaults.dictionary(forKey: SettingsKey.slackChannelModes) as? [String: String] ?? [:]
		return SlackFilters(modes: stored.compactMapValues(Mode.init), hidesBots: SettingsKey.isOn(SettingsKey.slackHidesBots, in: defaults),
			blockedTexts: defaults.stringArray(forKey: SettingsKey.slackBlockedTexts) ?? [],
			channelBlockedTexts: defaults.dictionary(forKey: SettingsKey.slackChannelBlockedTexts) as? [String: [String]] ?? [:])
	}

	/// Only a changed filter is stored, see ``SettingsKey/set(_:to:in:)``.
	func store(in defaults: UserDefaults = .standard) {
		let changed = modes.filter { $0.value != .all }.mapValues(\.rawValue)
		if changed.isEmpty { defaults.removeObject(forKey: SettingsKey.slackChannelModes) } else { defaults.set(changed, forKey: SettingsKey.slackChannelModes) }
		SettingsKey.set(SettingsKey.slackHidesBots, to: hidesBots, in: defaults)
		if blockedTexts.isEmpty { defaults.removeObject(forKey: SettingsKey.slackBlockedTexts) } else { defaults.set(blockedTexts, forKey: SettingsKey.slackBlockedTexts) }
		let texts = channelBlockedTexts.filter { !$0.value.isEmpty }
		if texts.isEmpty { defaults.removeObject(forKey: SettingsKey.slackChannelBlockedTexts) } else { defaults.set(texts, forKey: SettingsKey.slackChannelBlockedTexts) }
	}

	func mode(of channel: String) -> Mode {
		modes[channel] ?? .all
	}

	/// Whether a filter hides the unread message.
	func hides(_ message: SlackSearchMessage) -> Bool {
		let channel = String(message.channel.dropFirst())
		switch mode(of: channel) {
		case .off: return true
		case .mentions: if !message.mentionsYou && !message.mentionsAll { return true }
		case .all: break
		}
		if message.isAlarm { return false }
		if hidesBots && message.isBot && !message.isMerge { return true }
		return (blockedTexts + (channelBlockedTexts[channel] ?? [])).contains { message.text.localizedCaseInsensitiveContains($0) }
	}

	/// The messages without the unread mark of the ones that a filter hides.
	func applied(to messages: [SlackSearchMessage]) -> [SlackSearchMessage] {
		messages.map { message in
			guard message.isUnread, hides(message) else { return message }
			var message = message
			message.isUnread = false
			return message
		}
	}
}
