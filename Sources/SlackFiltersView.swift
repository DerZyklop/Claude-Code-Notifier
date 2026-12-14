import SwiftUI

/// The tab »Slack« of the setup window: the filters for the unread posts of the channels, see ``SlackFilters``. The
/// tab reads the channels of the user from Slack when it opens.
struct SlackFiltersView: View {
	@EnvironmentObject private var settings: SettingsStore
	@ObservedObject private var replies = SlackReplies.shared
	@State private var newText = ""
	/// The text in the filter field of each channel with an open field.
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
							.disabled(drafts[channel] != nil)
							.help("Block a text in this channel only")
					}
					ForEach(settings.slackFilters.channelBlockedTexts[channel] ?? [], id: \.self) { text in
						HStack {
							Text(text).padding(.leading, Space.l)
							Spacer()
							Button {
								settings.slackFilters.channelBlockedTexts[channel]?.removeAll { $0 == text }
							} label: {
								Image(systemName: "minus.circle")
							}
							.buttonStyle(.borderless)
							.help("Remove")
						}
					}
					if let draft = drafts[channel] {
						HStack {
							TextField("Text", text: Binding(get: { draft }, set: { drafts[channel] = $0 }), prompt: Text("Text to block in #" + channel))
								.labelsHidden().padding(.leading, Space.l).onSubmit { add(to: channel) }
							Button("Add") { add(to: channel) }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
							Button {
								drafts[channel] = nil
							} label: {
								Image(systemName: "xmark.circle")
							}
							.buttonStyle(.borderless)
							.help("Close")
						}
					}
				}
			} header: {
				Text("Channels")
			} footer: {
				footer("»Only Mentions« keeps the posts that mention you, @here, @channel or @everyone. A DM, a thread of yours and a mention of you always wait. »Add Filter« blocks a text in one channel only, with the rules of »Blocked Texts«.")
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

	/// Adds the text in the filter field of the channel to its blocked texts. The field stays open for the next text.
	private func add(to channel: String) {
		let text = (drafts[channel] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
		guard !text.isEmpty else { return }
		if !(settings.slackFilters.channelBlockedTexts[channel] ?? []).contains(text) {
			settings.slackFilters.channelBlockedTexts[channel, default: []].append(text)
		}
		drafts[channel] = ""
	}

	private func mode(of channel: String) -> Binding<SlackFilters.Mode> {
		Binding(get: { settings.slackFilters.mode(of: channel) }, set: { settings.slackFilters.modes[channel] = $0 })
	}

	/// What the app does with each unread message of the channel, for an alarm or a merge channel.
	private func role(of channel: String) -> String? {
		SlackReplies.alarmChannels.contains(channel) ? "Alarm" : SlackReplies.mergeChannels.contains(channel) ? "Merges" : nil
	}

	private func footer(_ text: String) -> some View {
		Text(text).font(Typo.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
	}
}
