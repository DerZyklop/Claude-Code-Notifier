import SwiftUI

/// The tab »Slack« of the setup window: the filters for the unread posts of the channels, see ``SlackFilters``. The
/// tab reads the channels of the user from Slack when it opens.
struct SlackFiltersView: View {
	@EnvironmentObject private var settings: SettingsStore
	@ObservedObject private var replies = SlackReplies.shared
	@State private var newText = ""
	/// The text in the filter field of each channel with an open field, as the user typed it.
	@State private var drafts: [String: String] = [:]

	var body: some View {
		Form {
			Section {
				if replies.channels.isEmpty {
					Text(replies.hasToken ? "Reads the channels from Slack …" : "Needs SLACK_USER_TOKEN in the login shell, see the README.")
						.foregroundStyle(.secondary)
				}
				ForEach(replies.channels, id: \.self) { channel in
					HStack {
						Picker(selection: mode(of: channel)) {
							ForEach(SlackFilters.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
						} label: {
							Text("#" + channel)
							if let role = role(of: channel) { Text(role) }
						}
						Button("Add Filter") { drafts[channel] = "" }
							.buttonStyle(.borderless)
							.disabled(hasFilter(channel))
							.help("Block texts in this channel only")
					}
					if hasFilter(channel) {
						HStack {
							TextField("Texts", text: texts(of: channel), prompt: Text("Texts to block, with commas between them")).labelsHidden()
							Button {
								drafts[channel] = nil
								settings.slackFilters.channelBlockedTexts[channel] = nil
							} label: {
								Image(systemName: "minus.circle")
							}
							.buttonStyle(.borderless)
							.help("Remove")
						}
					}
				}
			} header: {
				Text("Channels")
			} footer: {
				footer("»Only Mentions« keeps the posts that mention you, @here, @channel or @everyone. A DM, a thread of yours and a mention of you always wait. »Add Filter« blocks texts in one channel only, with the rules of »Blocked Texts«.")
			}
			Section {
				Toggle(isOn: Binding(get: { settings.slackFilters.hidesBots }, set: { settings.slackFilters.hidesBots = $0 })) {
					Text("Hide Posts of Bots and Apps")
					Text("An alarm and a merge stay.")
				}
			}
			Section {
				ForEach(settings.slackFilters.blockedTexts, id: \.self) { text in
					HStack {
						Text(text)
						Spacer()
						Button {
							settings.slackFilters.blockedTexts.removeAll { $0 == text }
						} label: {
							Image(systemName: "minus.circle")
						}
						.buttonStyle(.borderless)
						.help("Remove")
					}
				}
				HStack {
					TextField("Text", text: $newText, prompt: Text("Text to block")).labelsHidden().onSubmit(add)
					Button("Add", action: add).disabled(trimmed.isEmpty)
				}
			} header: {
				Text("Blocked Texts")
			} footer: {
				footer("A post or a merge that contains one of these texts does not show. The case does not count. An alarm stays.")
			}
		}
		.formStyle(.grouped)
		.frame(width: 600, height: 640)
		.task { await replies.loadChannels() }
	}

	private var trimmed: String {
		newText.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	private func add() {
		guard !trimmed.isEmpty else { return }
		if !settings.slackFilters.blockedTexts.contains(trimmed) { settings.slackFilters.blockedTexts.append(trimmed) }
		newText = ""
	}

	/// Whether the channel shows its filter field: it has texts, or the user opened the field.
	private func hasFilter(_ channel: String) -> Bool {
		drafts[channel] != nil || !(settings.slackFilters.channelBlockedTexts[channel] ?? []).isEmpty
	}

	/// The texts of the channel as one list with commas. Each change of the list is stored at once.
	private func texts(of channel: String) -> Binding<String> {
		Binding(get: { drafts[channel] ?? (settings.slackFilters.channelBlockedTexts[channel] ?? []).joined(separator: ", ") }, set: { list in
			guard list != drafts[channel] else { return }
			drafts[channel] = list
			settings.slackFilters.channelBlockedTexts[channel] = SlackFilters.texts(in: list)
		})
	}

	private func mode(of channel: String) -> Binding<SlackFilters.Mode> {
		Binding(get: { settings.slackFilters.mode(of: channel) }, set: { settings.slackFilters.modes[channel] = $0 })
	}

	/// What the app does with each unread message of the channel, for an alarm or a merge channel.
	private func role(of channel: String) -> String? {
		SlackReplies.alarmChannels.contains(channel) ? "Alarm" : SlackReplies.mergeChannels.contains(channel) ? "Merges" : nil
	}

	private func footer(_ text: String) -> some View {
		Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
	}
}
