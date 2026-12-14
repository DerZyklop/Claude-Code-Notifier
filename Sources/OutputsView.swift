import AppKit
import Combine
import SwiftUI

/// The settings of the app as bindings for the setup window. The view updates also when the menu changes a setting.
@MainActor
final class SettingsStore: ObservableObject {
	static let shared = SettingsStore()

	let defaults: UserDefaults
	private var subscription: AnyCancellable?

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		subscription = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
			.receive(on: DispatchQueue.main)
			.sink { [weak self] _ in self?.objectWillChange.send() }
	}

	var mapping: LightMapping { LightMapping(defaults: defaults) }

	/// - Parameter isInverted: Is on while the setting is off.
	func binding(_ key: String, isInverted: Bool = false) -> Binding<Bool> {
		Binding(get: { SettingsKey.isOn(key, in: self.defaults) != isInverted }, set: { value in
			self.objectWillChange.send()
			SettingsKey.set(key, to: value != isInverted, in: self.defaults)
		})
	}

	var soundMode: Binding<SoundMode> {
		Binding(get: { SoundMode.current(in: self.defaults) }, set: { mode in
			self.objectWillChange.send()
			mode.store(in: self.defaults)
		})
	}

	/// The sound of `kind`, an empty name for no sound. A new choice plays once, so that the user hears it.
	func holdSound(_ kind: HoldSound.Kind) -> Binding<String> {
		Binding(get: { HoldSound.current(kind, in: self.defaults) ?? "" }, set: { name in
			self.objectWillChange.send()
			HoldSound.store(name.isEmpty ? nil : name, for: kind, in: self.defaults)
			if !name.isEmpty { HoldSound.play(name) }
		})
	}

	func area(_ area: LightArea, of signal: LightSignal) -> Binding<Bool> {
		Binding(get: { self.mapping.areas(of: signal).contains(area) }, set: { isOn in
			self.objectWillChange.send()
			let areas = self.mapping.areas(of: signal).filter { $0 != area }
			self.mapping.setAreas(isOn ? areas + [area] : areas, of: signal)
		})
	}

	/// The filters of the Slack channels. A change applies to the Slack card at once.
	var slackFilters: SlackFilters {
		get { SlackFilters.load(from: defaults) }
		set {
			objectWillChange.send()
			newValue.store(in: defaults)
			SlackReplies.shared.filtersChanged()
		}
	}

	/// A text setting. An empty text removes the setting.
	func text(_ key: String) -> Binding<String> {
		Binding(get: { self.defaults.object(forKey: key) as? String ?? "" }, set: { value in
			self.objectWillChange.send()
			if value.isEmpty { self.defaults.removeObject(forKey: key) } else { self.defaults.set(value, forKey: key) }
		})
	}

	/// - Parameter weekday: The weekday of `Calendar`: 1 is Sunday.
	func weekday(_ weekday: Int, of kind: Report.Kind) -> Binding<Bool> {
		Binding(get: { kind.schedule(in: self.defaults).weekdays.contains(weekday) }, set: { isOn in
			self.objectWillChange.send()
			var schedule = kind.schedule(in: self.defaults)
			if isOn { schedule.weekdays.insert(weekday) } else { schedule.weekdays.remove(weekday) }
			kind.setSchedule(schedule, in: self.defaults)
		})
	}

	/// The time of today with the hour and the minute of the schedule.
	func time(of kind: Report.Kind) -> Binding<Date> {
		Binding(get: {
			let schedule = kind.schedule(in: self.defaults)
			return Calendar.current.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: Date()) ?? Date()
		}, set: { date in
			self.objectWillChange.send()
			var schedule = kind.schedule(in: self.defaults)
			(schedule.hour, schedule.minute) = (Calendar.current.component(.hour, from: date), Calendar.current.component(.minute, from: date))
			kind.setSchedule(schedule, in: self.defaults)
		})
	}

	func brightness(of signal: LightSignal) -> Binding<Double> {
		Binding(get: { self.mapping.brightness(of: signal) }, set: { value in
			self.objectWillChange.send()
			self.mapping.setBrightness(value, of: signal)
		})
	}
}

/// The tab »Outputs« of the setup window: which outputs show the state, and how the lights show it. The areas and the
/// brightness of each signal apply to both lights. Each signal has a switch that simulates it in the menu bar, on the
/// blink(1) and on the keyboard. The section »Slack« has the light, the sound and the bubble of the Slack messages that
/// wait for your reply, see ``SlackReplies``.
struct OutputsView: View {
	@EnvironmentObject private var settings: SettingsStore
	@EnvironmentObject private var simulation: LightSimulation
	@EnvironmentObject private var setup: HookSetup

	var body: some View {
		let usesBlink1 = SettingsKey.isOn(SettingsKey.usesBlink1, in: settings.defaults)
		let usesLights = usesBlink1 || SettingsKey.isOn(SettingsKey.usesKeyboard, in: settings.defaults)
		Form {
			Section("Lights") {
				Toggle("blink(1)", isOn: settings.binding(SettingsKey.usesBlink1))
				Toggle("Blink When a Session or a Report Ends", isOn: settings.binding(SettingsKey.blinksAtEnd))
					.padding(.leading, Space.l)
					.disabled(!usesBlink1)
				Toggle("Keyboard", isOn: settings.binding(SettingsKey.usesKeyboard))
				Toggle(isOn: settings.binding(SettingsKey.showsSessionsOnKeyboard)) {
					Text("Sessions on the Letter Keys")
					Text("Each session lights its letter key. A session without activity for 5 hours stays dark.")
				}
					.padding(.leading, Space.l)
					.disabled(!SettingsKey.isOn(SettingsKey.usesKeyboard, in: settings.defaults))
				Toggle(isOn: settings.binding(SettingsKey.showsUsageOnKeyboard)) {
					Text("Usage on the Key Rows")
					Text("From 95 % of a limit of the VS Code account on, the bottom key row is red. Each further percent adds the row above it. At 100 %, all rows are red.")
				}
					.padding(.leading, Space.l)
					.disabled(!SettingsKey.isOn(SettingsKey.usesKeyboard, in: settings.defaults))
				Toggle(isOn: settings.binding(SettingsKey.usesMacBookBacklight)) {
					Text("MacBook Keyboard Backlight")
					Text("Blinks while sessions work or a report runs. At all other times, macOS controls the backlight.")
				}
			}
			Section {
				LabeledContent("Push Notifications") {
					HStack {
						Menu("Send Test") {
							ForEach(NotificationKind.allCases, id: \.self) { kind in
								Button(kind.subtitle) { SessionStore.shared.sendTestNotification(kind) }
							}
						}
						.fixedSize()
						.disabled(setup.notificationsAllowed != true)
						Toggle("Push Notifications", isOn: settings.binding(SettingsKey.muted, isInverted: true)).labelsHidden()
					}
				}
			}
			Section {
				LabeledContent("Sound") {
					HStack {
						Button("Play") { AttentionBubble.playChimeSound() }
						Picker("Sound", selection: settings.soundMode) {
							ForEach(SoundMode.allCases, id: \.self) { Text($0.title).tag($0) }
						}
						.labelsHidden()
						.fixedSize()
					}
				}
				Picker(selection: settings.holdSound(.important)) {
					soundNames
				} label: {
					Text("Important Sessions")
					Text("Plays every \(Int(AttentionBubble.holdInterval)) s while an important session waits for you.")
				}
			}
			Section {
				ForEach(LightSignal.allCases.filter { $0 != .slack }, id: \.self) { signal in
					signalRow(signal, isEnabled: usesLights)
				}
			} header: {
				Text("Signals")
			} footer: {
				Text("Each area has its LEDs on the keyboard and on the blink(1). Where the areas of two signals overlap, the upper one wins. A blink(1) LED without a signal shows the other LED. Simulate shows a signal in the menu bar and on the lights while this tab is open.")
					.font(Typo.small).foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			slackSection(usesLights: usesLights)
		}
		.formStyle(.grouped)
		.frame(width: 600, height: 640)
	}

	/// The knocks of the app, then the sounds of macOS.
	@ViewBuilder private var soundNames: some View {
		ForEach(HoldSound.knockNames, id: \.self) { Text($0).tag($0) }
		Divider()
		ForEach(HoldSound.systemNames, id: \.self) { Text($0).tag($0) }
	}

	/// The light, the sound and the bubble of the Slack messages that wait for your reply.
	private func slackSection(usesLights: Bool) -> some View {
		Section {
			signalRow(.slack, title: "Lights", isEnabled: usesLights)
			Picker(selection: settings.holdSound(.slack)) {
				Text("Off").tag("")
				Divider()
				soundNames
			} label: {
				Text("Sound")
				Text("Plays every \(Int(AttentionBubble.holdInterval)) s while a Slack message waits for your reply. An important session plays its own sound instead.")
			}
			Toggle(isOn: settings.binding(SettingsKey.slackInBubble)) {
				Text("Bubble in the Menu Bar")
				Text("Counts the waiting Slack messages in the orange bubble, but not the silent ones. They do not let it ring.")
			}
		} header: {
			Text("Slack")
		} footer: {
			Text(slackFooter)
				.font(Typo.small).foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	private var slackFooter: String {
		let text = "The app looks for new Slack messages every \(Int(SlackReplies.interval / 60)) minutes. The reminder of a conversation stays on until you reply or click »Done« in the menu. Where the areas overlap, Red Ring and Waiting win over Slack."
		return SlackReplies.shared.hasToken ? text : "Needs SLACK_USER_TOKEN in the login shell, see the README. " + text
	}

	private func signalRow(_ signal: LightSignal, title: String? = nil, isEnabled: Bool) -> some View {
		VStack(alignment: .leading, spacing: Space.s) {
			LabeledContent(title ?? signal.title) { simulate(signal) }
			HStack(spacing: Space.m) {
				VStack(alignment: .leading, spacing: Space.xxs) {
					Menu(areasTitle(of: signal)) {
						ForEach(LightArea.allCases, id: \.self) { area in
							Toggle("\(area.title) · blink(1) \(area.blink1Title)", isOn: settings.area(area, of: signal))
						}
					}
					.frame(width: 240, alignment: .leading)
					Text("blink(1): \(blink1Title(of: signal))").font(Typo.small).foregroundStyle(.secondary)
				}
				.frame(width: 260, alignment: .leading)
				Slider(value: settings.brightness(of: signal), in: 0...1) { Text("Brightness") }
			}
			.disabled(!isEnabled)
		}
	}

	@ViewBuilder private func simulate(_ signal: LightSignal) -> some View {
		switch signal {
		case .work:
			Toggle("Simulate", isOn: $simulation.work)
		case .report:
			Toggle("Simulate", isOn: $simulation.report)
		case .waiting:
			Toggle("Simulate", isOn: $simulation.waiting)
		case .ring:
			// The bubble always rings, so the simulation of »Waiting« shows the ring too.
			Text("Rings with Waiting").foregroundStyle(.secondary)
		case .unread:
			Toggle("Simulate", isOn: $simulation.unread)
		case .slack:
			Toggle("Simulate", isOn: $simulation.slack)
		}
	}

	private func areasTitle(of signal: LightSignal) -> String {
		let areas = settings.mapping.areas(of: signal)
		return areas.isEmpty ? "No Keys" : areas.map(\.title).joined(separator: ", ")
	}

	private func blink1Title(of signal: LightSignal) -> String {
		switch Set(settings.mapping.areas(of: signal).flatMap(\.blink1LEDs)) {
		case []: "No LED"
		case [1]: "LED 1"
		case [2]: "LED 2"
		default: "Both LEDs"
		}
	}
}

/// The tab »Schedules« of the setup window: the automatic run of each report, its weekdays and its time.
struct SchedulesView: View {
	@EnvironmentObject private var settings: SettingsStore

	/// Monday first.
	private static let weekdays = [2, 3, 4, 5, 6, 7, 1]

	var body: some View {
		Form {
			ForEach(Report.all.map(\.kind), id: \.settingsKey) { kind in
				Section(kind.title) {
					Toggle("Automatic Update", isOn: settings.binding(kind.settingsKey))
					LabeledContent("Weekdays") {
						HStack {
							ForEach(Self.weekdays, id: \.self) { weekday in
								Toggle(Calendar.current.shortWeekdaySymbols[weekday - 1], isOn: settings.weekday(weekday, of: kind))
									.toggleStyle(.checkbox)
							}
						}
					}
					DatePicker("Time", selection: settings.time(of: kind), displayedComponents: .hourAndMinute)
					if let key = kind.folderKey { FolderField(path: settings.text(key)) }
					if !kind.readFolderKeys.isEmpty {
						FolderField(label: "Plans Folder", prompt: "Optional, e.g. ~/Project/plans", path: settings.text(SettingsKey.morningOverviewPlansFolder))
						FolderField(label: "Reviews Folder", prompt: "Optional, e.g. ~/Project/reviews", path: settings.text(SettingsKey.morningOverviewReviewsFolder))
						Text("The overview reads the .md files directly in these folders. The plans of Claude Code in \((MorningOverview.plansFolder.path as NSString).abbreviatingWithTildeInPath) are always included.")
							.font(Typo.small)
							.foregroundStyle(.secondary)
					}
				}
			}
		}
		.formStyle(.grouped)
		.frame(width: 600, height: 640)
	}
}

/// A folder of a report, e.g. the folder of its dated files: a path to type, or a folder to choose.
struct FolderField: View {
	var label = "Folder"
	var prompt = "Required, e.g. ~/Notes/Morning"
	@Binding var path: String

	var body: some View {
		LabeledContent(label) {
			HStack {
				TextField(label, text: $path, prompt: Text(prompt))
					.labelsHidden()
				Button("Choose …") {
					let panel = NSOpenPanel()
					panel.canChooseFiles = false
					panel.canChooseDirectories = true
					panel.canCreateDirectories = true
					if panel.runModal() == .OK, let url = panel.url { path = url.path }
				}
			}
		}
	}
}
