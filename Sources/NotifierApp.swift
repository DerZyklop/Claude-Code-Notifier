import AppKit
import Intents
import SwiftUI
import UserNotifications

@main
struct NotifierApp: App {
	@NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

	/// The menu bar item is ``StatusMenu``, and the setup window is ``SetupWindow``. A SwiftUI app needs a scene anyway.
	var body: some Scene {
		// No »Settings…« item: its window would be empty and would store its frame in the settings file.
		Settings { EmptyView() }
			.commands { CommandGroup(replacing: .appSettings) {} }
	}
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
	private let server = EventServer(port: eventPort)
	private var statusMenu: StatusMenu?
	/// The handlers of the quit signals, see ``quitOnSignals()``.
	private var signalSources: [DispatchSourceSignal] = []

	func applicationDidFinishLaunching(_ notification: Notification) {
		Self.migrateSettings()
		LightMapping().copyWorkToReport()
		quitOnSignals()
		statusMenu = StatusMenu()
		LightSimulation.shared.showAll()
		let center = UNUserNotificationCenter.current()
		center.delegate = self
		center.requestAuthorization(options: [.alert]) { _, _ in }
		// The chime reads the Focus state, see ``AttentionBubble``.
		INFocusStatusCenter.default.requestAuthorization(completionHandler: nil)

		server.start(
			onEvent: { data in Task { @MainActor in if !VSCodeWindows.shared.handle(data) { SessionStore.shared.handle(data) } } },
			onStateChange: { error in Task { @MainActor in self.listenerStateChanged(error: error) } }
		)

		// Notices when the hooks are removed or changed later. The test reruns only when the hook commands change.
		Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in
			Task { @MainActor in HookSetup.shared.refresh() }
		}

		// The first start, wake or unlock after the due time updates the reports. The timer covers a Mac that stays awake.
		let runIfDue: (Notification) -> Void = { _ in Task { @MainActor in await Report.runAllIfDue() } }
		for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
			NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main, using: runIfDue)
		}
		DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main, using: runIfDue)
		Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { _ in
			Task { @MainActor in await Report.runAllIfDue() }
		}
		MorningOverview.countKeeper.start()
		Task { @MainActor in await Report.runAllIfDue() }
		// The first update runs at the start, so the menu has data when it opens.
		AccountUsageStore.shared.refreshIfStale()
		SlackReplies.shared.start()
		SentryIssues.shared.start()
		WorkGoalStore.shared.start()
	}

	func applicationWillTerminate(_ notification: Notification) {
		MainActor.assumeIsolated {
			Lights.turnOff()
			AccountLogin.shared.stop()
		}
	}

	/// `kill` and `npm run restart` send `SIGTERM`, and Ctrl-C in a terminal sends `SIGINT`. The app then quits the normal
	/// way, so that ``applicationWillTerminate(_:)`` turns the light off. A crash or `kill -9` skips it.
	private func quitOnSignals() {
		for number in [SIGTERM, SIGINT] {
			// Without this, the signal ends the app before the handler runs.
			signal(number, SIG_IGN)
			let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
			source.setEventHandler { NSApp.terminate(nil) }
			source.resume()
			signalSources.append(source)
		}
	}

	/// The settings file of the first bundle ID, `local.claude-code-notifier`. The app got a new ID because Notification
	/// Center kept showing a placeholder icon for the old one.
	static let oldSettingsFile = FileManager.default.homeDirectoryForCurrentUser
		.appendingPathComponent("Library/Preferences/local.claude-code-notifier.plist")

	/// Copies the changed settings from the old settings file and deletes that file. Also removes the values that older
	/// versions stored but the app does not need.
	static func migrateSettings(from oldFile: URL = oldSettingsFile, to current: UserDefaults = .standard) {
		// Only existing keys: removing a missing key creates an empty settings file.
		for key in ["lastClaudeEvent", "migratedSettings", "notifyOnDone"] where current.object(forKey: key) != nil {
			current.removeObject(forKey: key)
		}
		for (key, value) in SettingsKey.defaultValues where current.object(forKey: key) as? Bool == value {
			current.removeObject(forKey: key)
		}

		guard let data = try? Data(contentsOf: oldFile) else { return }
		let old = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] ?? [:]
		for (key, defaultValue) in SettingsKey.defaultValues where current.object(forKey: key) == nil {
			if let value = old[key] as? Bool, value != defaultValue { current.set(value, forKey: key) }
		}
		// Only the file: `removePersistentDomain(forName:)` leaves an empty file.
		try? FileManager.default.removeItem(at: oldFile)
	}

	/// Checks the setup once the server knows whether it listens, and shows the setup window if anything is missing.
	@MainActor
	private func listenerStateChanged(error: String?) {
		let setup = HookSetup.shared
		let isFirstState = setup.listenerError == nil
		setup.listenerError = .some(error)
		guard isFirstState else { return }

		setup.refresh()
		// Waits for the command test and the notification permission.
		Task {
			try? await Task.sleep(nanoseconds: 3_500_000_000)
			if !setup.isComplete { SetupWindow.show() }
		}
	}

	/// Show the banner even while this app counts as active, e.g. while its menu is open.
	func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
		completionHandler([.banner])
	}

	/// A click on a ready report opens its file. A click on the notification of a session opens its chat, like a click on
	/// its row in the card. Any other click brings VS Code to the front.
	func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
		let identifier = response.notification.request.identifier
		Task { @MainActor in
			if let report = Report.forNotification(identifier) {
				report.openFile()
			} else if let session = SessionStore.shared.sessions[identifier] {
				VSCodeWindows.shared.open(session)
			} else {
				activateVSCode()
			}
		}
		completionHandler()
	}
}

/// Brings VS Code to the front, if it runs. It does not ask VS Code to open anything: VS Code would open a new window for
/// a folder that a window shows only as part of a workspace, and there is no way to name a window from outside.
@MainActor
func activateVSCode() {
	NSRunningApplication.runningApplications(withBundleIdentifier: "com.microsoft.VSCode").first?.activate()
}

/// Opens a file in the first of the apps that is installed, or in the default app for its type.
/// - Parameter bundleIDs: The bundle IDs of the apps, the preferred one first.
@MainActor
func openDocument(_ url: URL, preferring bundleIDs: [String]) {
	if let app = bundleIDs.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first {
		NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
	} else {
		NSWorkspace.shared.open(url)
	}
}

extension HookSetup {
	/// Something keeps the notifications from working. A missing first event from Claude Code does not count.
	var hasProblem: Bool { problem != nil }

	/// The problem that keeps the notifications from working, for the menu, or `nil` if there is none.
	var problem: String? {
		if !isListening { return "Not Listening" }
		if notificationsAllowed == false { return "Notifications Blocked" }
		if case .failed = commandTest { return "Hooks Not Working" }
		if !hooksConfigured { return "Hooks Not Working" }
		return nil
	}
}
