import Foundation

/// A reaction of another person on a message of yours.
struct SlackReaction: Equatable {
	/// The message of yours.
	var message: SlackSearchMessage
	var userID: String
	var user: String
	/// The name of the emoji in Slack, e.g. `+1`.
	var emoji: String

	/// The key of the reaction in ``SlackReplies/seenReactionsKey``.
	var key: String { "\(message.channelID)/\(message.ts)/\(userID)/\(emoji)" }
}

/// The reactions of others on your messages, as items of the Slack card. An item is only in the list: it has no
/// light, no sound and no place in the bubble, see ``SlackWaiting/isQuiet``. »Done« removes it until a new reaction
/// comes on the same message, and a new reaction also ends its silence.
extension SlackReplies {
	/// The app reads the reactions of this many of your messages, the newest first.
	nonisolated static let maxReactionMessages = 20
	/// The time at which the app saw each reaction first, by ``SlackReaction/key``. Slack names no time for a reaction.
	nonisolated static let seenReactionsKey = "seenSlackReactions"

	/// The reactions of others on your messages from `start` on, or `nil` when the token has no scope
	/// `reactions:read`.
	nonisolated static func reactions(_ slack: Slack, me: String, users: [String: Slack.User], since start: Date, calendar: Calendar)
		async throws -> [SlackReaction]? {
		let mine = try await slack.search("from:<@\(me)> has:reaction", since: start, calendar: calendar, maxPages: 1).matches
			.compactMap { message($0.match, time: $0.time, me: me, users: users) }.prefix(maxReactionMessages)
		var reactions: [SlackReaction] = []
		do {
			for message in mine {
				for reaction in try await slack.reactions(channel: message.channelID, ts: message.ts) {
					for userID in reaction.users where userID != me {
						reactions.append(SlackReaction(message: message, userID: userID, user: users[userID]?.name ?? userID, emoji: reaction.name))
					}
				}
			}
		} catch Slack.Failure.api("missing_scope") {
			return nil
		}
		return reactions
	}

	/// The time at which the app saw each reaction first: the times of `known` from `start` on, and `now` for a new
	/// reaction. Without `known`, at the first read, a reaction has the time of its message.
	nonisolated static func seenTimes(of reactions: [SlackReaction], known: [String: Double]?, now: Date, since start: Date)
		-> [String: Double] {
		var seen = (known ?? [:]).filter { $0.value >= start.timeIntervalSince1970 }
		for reaction in reactions where seen[reaction.key] == nil {
			seen[reaction.key] = (known == nil ? reaction.message.time : now).timeIntervalSince1970
		}
		return seen
	}

	/// One item for each message with reactions: the persons and the emojis, with the time of the newest reaction in
	/// `seen`.
	nonisolated static func reactionItems(_ reactions: [SlackReaction], seen: [String: Double]) -> [SlackWaiting] {
		Dictionary(grouping: reactions) { "\($0.message.channelID)/\($0.message.ts)" }.compactMap { key, reactions -> SlackWaiting? in
			guard let message = reactions.first?.message, let newest = reactions.compactMap({ seen[$0.key] }).max() else { return nil }
			return SlackWaiting(conversation: "reaction/" + key, user: unique(reactions.map(\.user)).joined(separator: ", "),
				channel: message.threadTS == nil ? message.channel : "↪ \(message.channel)", texts: [message.text],
				time: Date(timeIntervalSince1970: newest), ts: String(format: "%.6f", newest), channelID: message.channelID,
				threadTS: message.threadTS, permalink: message.permalink,
				reaction: unique(reactions.map(\.emoji)).map(Slack.emoji(named:)).joined(separator: " "), messageTS: message.ts)
		}
	}

	/// `values` without repeats, in their order.
	private nonisolated static func unique(_ values: [String]) -> [String] {
		values.reduce(into: []) { result, value in
			if !result.contains(value) { result.append(value) }
		}
	}
}

extension SlackWaiting {
	/// The first emoji of the reactions that is a real emoji, for the icon of the row. `nil` without one, e.g. with
	/// only emojis of the workspace: they are names, see ``Slack/emoji(named:)``.
	var reactionIcon: String? {
		reaction?.split(separator: " ").first { !$0.hasPrefix(":") }.map(String.init)
	}

	/// The emojis of the reactions without ``reactionIcon``, for the title. `nil` without one.
	var titleReactions: String? {
		guard let reaction else { return nil }
		var emojis = reaction.split(separator: " ").map(String.init)
		if let icon = reactionIcon, let index = emojis.firstIndex(of: icon) { emojis.remove(at: index) }
		return emojis.isEmpty ? nil : emojis.joined(separator: " ")
	}
}

extension Slack {
	/// The usual emojis of a reaction by their name in Slack.
	static let emojis: [String: String] = [
		"+1": "👍", "thumbsup": "👍", "-1": "👎", "thumbsdown": "👎", "heart": "❤️", "white_check_mark": "✅", "heavy_check_mark": "✔️",
		"eyes": "👀", "pray": "🙏", "tada": "🎉", "joy": "😂", "rocket": "🚀", "fire": "🔥", "raised_hands": "🙌", "clap": "👏", "100": "💯",
		"smile": "😄", "slightly_smiling_face": "🙂", "grin": "😁", "grinning": "😀", "sweat_smile": "😅", "laughing": "😆",
		"rolling_on_the_floor_laughing": "🤣", "wink": "😉", "blush": "😊", "sunglasses": "😎", "partying_face": "🥳", "heart_eyes": "😍",
		"thinking_face": "🤔", "ok_hand": "👌", "muscle": "💪", "wave": "👋", "sob": "😭", "cry": "😢", "scream": "😱", "open_mouth": "😮",
		"x": "❌", "star": "⭐", "sparkles": "✨", "bulb": "💡", "warning": "⚠️", "question": "❓", "exclamation": "❗", "point_up": "☝️",
		"face_palm": "🤦", "shrug": "🤷", "see_no_evil": "🙈", "handshake": "🤝", "saluting_face": "🫡", "melting_face": "🫠",
		"upside_down_face": "🙃", "hugging_face": "🤗", "bow": "🙇", "crossed_fingers": "🤞", "green_heart": "💚", "blue_heart": "💙",
		"purple_heart": "💜", "yellow_heart": "💛", "heavy_plus_sign": "➕", "mag": "🔍", "bug": "🐛", "coffee": "☕", "beers": "🍻",
	]

	/// The emoji with the name `name` of Slack, e.g. »👍« for `+1`, also with a skin tone, e.g. `+1::skin-tone-2`. An
	/// emoji that ``emojis`` does not have, e.g. one of the workspace, stays a name: `:name:`.
	static func emoji(named name: String) -> String {
		let plain = name.components(separatedBy: "::").first ?? name
		return emojis[plain] ?? ":\(plain):"
	}
}
