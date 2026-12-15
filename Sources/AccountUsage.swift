import Foundation

// The usage limits of all Claude accounts on this Mac. Each account has its own Claude Code configuration folder, see
// ``AccountUsageStore/configDirectories(home:defaultDirectory:)``. To remove the feature, delete this file,
// `AccountUsageCard.swift`, `AccountsView.swift`, their tests, `addUsageCard(to:)` with its call in `StatusMenu`, and
// the tab `SetupTab.accounts`.

/// The limits of one claude.ai subscription, from the `rate_limit_event` of a `claude -p` run.
struct AccountUsage: Equatable {
	struct Window: Equatable {
		/// 0 to 100.
		var percent: Double
		/// `nil` when the window has no reset time, or when its reset time passed.
		var resetsAt: Date?

		/// From this percentage on, the window is near its limit: its bar is red, see ``UsagePipe``.
		static let nearLimit = 80.0
		var isNearLimit: Bool { percent >= Self.nearLimit }
	}

	/// The percentage of the limit that is used most, `nil` without a limit.
	var percent: Double? { [sevenDay, fable].compactMap { $0?.percent }.max() }

	var sevenDay: Window?
	/// The weekly Fable limit. Only some accounts have it.
	var fable: Window?
	/// The limit of the 5 hours that run, the session limit of Claude Code. Only some accounts have it. It has its own
	/// reset time.
	var fiveHour: Window?

	/// The reset time of the weekly limit. The Fable limit resets at the same time.
	var resetsAt: Date? { sevenDay?.resetsAt ?? fable?.resetsAt }

	/// The limits of the last `rate_limit_event` in the `stream-json` output, or `nil` without one. A window after
	/// its reset time counts as unused, like in the Claude Code extension.
	static func parse(streamJSON output: String, now: Date = Date()) -> AccountUsage? {
		struct Line: Decodable {
			struct Info: Decodable { var unifiedWindows: [String: RawWindow]? }
			struct RawWindow: Decodable {
				var utilization: Double
				var resetsAt: Double?
			}
			var type: String
			var rate_limit_info: Info?
		}
		let windows = output.split(separator: "\n").reversed().lazy
			.compactMap { try? JSONDecoder().decode(Line.self, from: Data($0.utf8)) }
			.first { $0.type == "rate_limit_event" }?.rate_limit_info?.unifiedWindows
		guard let windows else { return nil }
		func window(_ key: String) -> Window? {
			windows[key].map { raw in
				let reset = raw.resetsAt.map { Date(timeIntervalSince1970: $0) }
				if let reset, reset <= now { return Window(percent: 0) }
				return Window(percent: raw.utilization * 100, resetsAt: reset)
			}
		}
		return AccountUsage(sevenDay: window("seven_day"), fable: window("seven_day_overage_included"), fiveHour: window("five_hour"))
	}
}

/// One row of ``AccountUsageCard``.
struct AccountUsageEntry: Identifiable, Equatable {
	let directory: URL
	var email: String?
	var usage: AccountUsage?
	var updated: Date?
	/// The reason of the last failed update. The card keeps the older ``usage``.
	var failure: String?
	/// The folder has no login yet, see ``AccountLogin``.
	var needsLogin = false
	var isLoading = false
	/// The plan of the login, from its `.claude.json`, see ``AccountUsageStore/plan(of:home:)``.
	var plan: AccountPlan?

	var id: String { directory.path }
	/// The sessions in VS Code use this account. They use the login of ``claudeConfigDirectory``, because VS Code sets
	/// no `CLAUDE_CONFIG_DIR`. Another folder can have the same login, see ``AccountUsageStore/accountID(of:)``.
	var isSessionAccount = false
	var name: String { email ?? (directory.path as NSString).abbreviatingWithTildeInPath }
	/// The part of the email before the `@`, because all accounts have the same domain.
	var shortName: String { email.map { String($0.prefix { $0 != "@" }) } ?? name }
}

/// The plan of a login, from the `oauthAccount` of its `.claude.json`.
struct AccountPlan: Decodable, Equatable {
	/// For example »Ultra«.
	var planDisplayName: String?
	/// For example `claude_max`.
	var organizationType: String?
	/// For example `default_claude_max_20x`.
	var organizationRateLimitTier: String?
	var hasExtraUsageEnabled: Bool?

	/// The plan name, for example »Ultra«. Without it, a readable form of ``organizationType``, for example »Claude Max«.
	var name: String? {
		if let planDisplayName, !planDisplayName.isEmpty { return planDisplayName }
		guard let organizationType, !organizationType.isEmpty else { return nil }
		return organizationType.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
	}

	/// For example »Max 20x« for the tier `default_claude_max_20x`, or `nil` when the tier has no such part.
	var tier: String? {
		guard let tier = organizationRateLimitTier, let range = tier.range(of: #"_max_(\d+)x$"#, options: .regularExpression)
		else { return nil }
		return "Max " + tier[range].dropFirst("_max_".count)
	}
}

/// The usage of each account. The app updates it once at the start. The menu updates it when it opens and the data is
/// older than ``maxAge``. Each update sends a prompt of one token to Fable per account, so it uses a little of the
/// Fable limit.
@MainActor
final class AccountUsageStore: ObservableObject {
	static let shared = AccountUsageStore()
	static let maxAge: TimeInterval = 10 * 60

	struct Fetch: Equatable {
		var email: String?
		var usage: AccountUsage?
		var failure: String?
		var needsLogin = false
	}

	/// The folders that »Remove« took off the list, but that the app did not create, see ``remove(_:)``.
	static let hiddenKey = "hiddenAccountFolders"

	@Published private(set) var entries: [AccountUsageEntry] = []
	private let directories: () -> [URL]
	private let fetch: (URL) async -> Fetch
	private let defaults: UserDefaults
	private let accountID: (URL) -> String?
	private let plan: (URL) -> AccountPlan?
	private let sessionDirectory: URL

	init(directories: @escaping () -> [URL] = { AccountUsageStore.configDirectories() },
		fetch: @escaping (URL) async -> Fetch = AccountUsageProbe.run, defaults: UserDefaults = .standard,
		accountID: @escaping (URL) -> String? = { AccountUsageStore.accountID(of: $0) },
		plan: @escaping (URL) -> AccountPlan? = { AccountUsageStore.plan(of: $0) }, sessionDirectory: URL = claudeConfigDirectory) {
		self.directories = directories
		self.fetch = fetch
		self.defaults = defaults
		self.accountID = accountID
		self.plan = plan
		self.sessionDirectory = sessionDirectory
	}

	/// The new folders of logins that run now. They join the list in ``adopt(_:email:)``.
	private var held: Set<String> = []

	func hold(_ directory: URL) {
		held.insert(directory.path)
	}

	private var hidden: Set<String> {
		get { Set(defaults.stringArray(forKey: Self.hiddenKey) ?? []) }
		set { defaults.set(newValue.sorted(), forKey: Self.hiddenKey) }
	}

	var isLoading: Bool { entries.contains(where: \.isLoading) }

	/// The percentage of the limit that the account of VS Code used most, see ``AccountUsage/percent``. The keyboard
	/// shows it, see ``KeyboardLight/usageLEDs(percent:)``. The data is as old as the last update.
	var sessionPercent: Double? { entries.filter(\.isSessionAccount).compactMap { $0.usage?.percent }.max() }

	/// Reads the folders again, then updates the accounts without data or with data older than ``maxAge``.
	func refreshIfStale(now: Date = Date()) {
		syncDirectories()
		refresh(entries.filter { entry in entry.updated.map { now.timeIntervalSince($0) > Self.maxAge } ?? true }.map(\.id))
	}

	func refreshAll() {
		syncDirectories()
		refresh(entries.map(\.id))
	}

	/// Whether the folder is the folder of the VS Code sessions, see ``AccountUsageEntry/isSessionAccount``.
	func isSessionDirectory(_ directory: URL) -> Bool {
		directory.standardizedFileURL.path == sessionDirectory.standardizedFileURL.path
	}

	/// The folder of the VS Code sessions is on the list only while no other folder of the list has its account.
	private func syncDirectories() {
		let old = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
		let excluded = hidden.union(held)
		let sessionAccount = accountID(sessionDirectory)
		let listed = directories().filter { !excluded.contains($0.path) }
		let hasOwnFolder = sessionAccount != nil && listed.contains { !isSessionDirectory($0) && accountID($0) == sessionAccount }
		let new = listed.filter { !hasOwnFolder || !isSessionDirectory($0) }.map { directory in
			var entry = old[directory.path] ?? AccountUsageEntry(directory: directory)
			entry.isSessionAccount = isSessionDirectory(directory) || sessionAccount != nil && accountID(directory) == sessionAccount
			entry.plan = plan(directory)
			return entry
		}
		if new != entries { entries = new }
	}

	private func refresh(_ ids: [String]) {
		for index in entries.indices where ids.contains(entries[index].id) && !entries[index].isLoading {
			entries[index].isLoading = true
			let directory = entries[index].directory
			Task {
				let result = await fetch(directory)
				guard let index = entries.firstIndex(where: { $0.directory == directory }) else { return }
				entries[index].isLoading = false
				entries[index].email = result.email ?? entries[index].email
				entries[index].failure = result.failure
				entries[index].needsLogin = result.needsLogin
				if let usage = result.usage {
					entries[index].usage = usage
					entries[index].updated = Date()
				}
			}
		}
	}

	/// Takes the account off the list. A folder that the app created loses its login and goes away. Any other folder
	/// stays as it is, because Claude Code can use it, and only leaves the list.
	func remove(_ directory: URL) async {
		held.remove(directory.path)
		if Self.isCreatedByApp(directory) {
			await AccountUsageProbe.logout(directory: directory)
			try? FileManager.default.removeItem(at: directory)
		} else {
			hidden.insert(directory.path)
		}
		syncDirectories()
	}

	/// Puts a folder that »Remove« took off the list on the list again.
	func show(_ directory: URL) {
		hidden.remove(directory.path)
	}

	/// Keeps the folder of a new login when the login has the email of the folder name. Then each other folder with the
	/// same account goes away, but not the folder of the VS Code sessions. With another email, the new folder goes
	/// away. Gives the reason then.
	func adopt(_ directory: URL, email expected: String) async -> String? {
		let email = await AccountUsageProbe.email(directory: directory)
		guard let email, email.lowercased() == expected.lowercased() else {
			await remove(directory)
			return "You logged in as \(email ?? "no account"), not as \(expected). Add the account with its own email."
		}
		held.remove(directory.path)
		if let account = accountID(directory) {
			for other in directories() where other.path != directory.path && !isSessionDirectory(other) && accountID(other) == account {
				await remove(other)
			}
		}
		refreshAll()
		return nil
	}

	/// The ID of the login in the folder, from the `oauthAccount` of its `.claude.json`, or `nil` without a login.
	nonisolated static func accountID(of directory: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
		struct Account: Decodable { var accountUuid: String? }
		return oauthAccount(of: directory, home: home, as: Account.self)?.accountUuid
	}

	/// The plan of the login in the folder, or `nil` without a login.
	nonisolated static func plan(of directory: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> AccountPlan? {
		oauthAccount(of: directory, home: home, as: AccountPlan.self)
	}

	/// The `oauthAccount` of the `.claude.json` of the folder. The file holds no token. The default folder `~/.claude`
	/// keeps it in `~/.claude.json`.
	nonisolated private static func oauthAccount<Account: Decodable>(of directory: URL, home: URL, as type: Account.Type) -> Account? {
		guard let data = try? Data(contentsOf: configFile(of: directory, home: home)) else { return nil }
		return (try? JSONDecoder().decode(ClaudeConfig<Account>.self, from: data))?.oauthAccount
	}

	private struct ClaudeConfig<Account: Decodable>: Decodable { var oauthAccount: Account? }

	nonisolated private static func configFile(of directory: URL, home: URL) -> URL {
		let isDefault = directory.standardizedFileURL.path == home.appendingPathComponent(".claude").standardizedFileURL.path
		return isDefault ? home.appendingPathComponent(".claude.json") : directory.appendingPathComponent(".claude.json")
	}

	/// The name of the marker file in each folder that the app creates.
	nonisolated static let markerName = ".claude-code-pulse"

	nonisolated static func isCreatedByApp(_ directory: URL) -> Bool {
		FileManager.default.fileExists(atPath: directory.appendingPathComponent(markerName).path)
	}

	/// The folder of the account with the email: `~/.claude-<email>`, the email in lower case. `nil` when the text is
	/// no email. Claude Code keeps a login under the path of its folder, so a folder cannot get a new name later.
	nonisolated static func directory(forEmail email: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
		let email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard email.range(of: #"^[^@/\s]+@[^@/\s]+\.[^@/\s]+$"#, options: .regularExpression) != nil else { return nil }
		return home.appendingPathComponent(".claude-\(email)", isDirectory: true)
	}

	/// Creates the folder with the marker of the app.
	nonisolated static func createDirectory(_ directory: URL) throws {
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		FileManager.default.createFile(atPath: directory.appendingPathComponent(markerName).path, contents: Data())
	}

	/// The default folder first, then each folder `~/.claude-*` that Claude Code uses: it holds a `.claude.json`.
	nonisolated static func configDirectories(home: URL = FileManager.default.homeDirectoryForCurrentUser,
		defaultDirectory: URL = claudeConfigDirectory) -> [URL] {
		let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
		let others = names.filter { $0.hasPrefix(".claude-") }.sorted()
			.map { home.appendingPathComponent($0, isDirectory: true) }
			.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent(".claude.json").path) }
			.filter { $0.standardizedFileURL.path != defaultDirectory.standardizedFileURL.path }
		return [defaultDirectory] + others
	}
}

/// Reads the usage of one account with the `claude` command of the user, so that the app never reads a token.
@MainActor
enum AccountUsageProbe {
	static func run(directory: URL) async -> AccountUsageStore.Fetch {
		let status = await claude(["auth", "status"], directory: directory, timeout: 20)
		let auth = try? JSONDecoder().decode(AuthStatus.self, from: Data(status.output.utf8))
		guard let auth else { return .init(failure: failureText(status) ?? "»claude auth status« gave no answer.") }
		guard auth.loggedIn else {
			return .init(failure: "Not logged in.", needsLogin: true)
		}
		guard auth.authMethod == nil || auth.authMethod == "claude.ai" else {
			return .init(email: auth.email, failure: "Uses an API key, which has no subscription limits.")
		}
		// Only a Fable request gets the Fable window. Without Fable, the account gets the other windows from Haiku.
		var probe = await claude(probeArguments(model: "fable"), directory: directory, timeout: 60)
		if AccountUsage.parse(streamJSON: probe.output) == nil {
			probe = await claude(probeArguments(model: "haiku"), directory: directory, timeout: 60)
		}
		guard let usage = AccountUsage.parse(streamJSON: probe.output) else {
			return .init(email: auth.email, failure: failureText(probe) ?? "Claude Code sent no usage limits.")
		}
		return .init(email: auth.email, usage: usage)
	}

	/// A prompt of one token with a short system prompt, so that the run costs less than 1000 tokens.
	/// `--setting-sources ""` skips the hooks, so that the run does not show as a session.
	static func probeArguments(model: String) -> [String] {
		["-p", ".", "--model", model, "--effort", "low", "--system-prompt", "Answer with one word.", "--tools", "",
			"--disallowedTools", "mcp__*", "--strict-mcp-config", "--setting-sources", "", "--no-session-persistence",
			"--output-format", "stream-json", "--verbose"]
	}

		/// The email of the login in the folder, or `nil` without a login.
	static func email(directory: URL) async -> String? {
		let status = await claude(["auth", "status"], directory: directory, timeout: 20)
		guard let auth = try? JSONDecoder().decode(AuthStatus.self, from: Data(status.output.utf8)), auth.loggedIn else { return nil }
		return auth.email
	}

	/// Removes the login of the folder from the Keychain.
	static func logout(directory: URL) async {
		_ = await claude(["auth", "logout"], directory: directory, timeout: 20)
	}

	private struct AuthStatus: Decodable {
		var loggedIn: Bool
		var authMethod: String?
		var email: String?
	}

	private static func failureText(_ result: Report.CommandResult) -> String? {
		if result.timedOut { return "»claude« did not answer in time." }
		let error = result.error.trimmingCharacters(in: .whitespacesAndNewlines)
		return error.isEmpty ? nil : String(error.prefix(200))
	}

	private static func claude(_ arguments: [String], directory: URL, timeout: TimeInterval) async -> Report.CommandResult {
		await Report.execute(command(arguments, directory: directory, timeout: timeout))
	}

	/// Runs `claude` through the login shell for its `PATH`, in an empty folder. The default folder runs without
	/// `CLAUDE_CONFIG_DIR`, because its login belongs to the unset variable.
	static func command(_ arguments: [String], directory: URL, timeout: TimeInterval) -> Report.Command {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClaudeCodePulse-usage", isDirectory: true)
		try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		let isDefault = directory.standardizedFileURL.path == FileManager.default.homeDirectoryForCurrentUser
			.appendingPathComponent(".claude").standardizedFileURL.path
		let account = isDefault ? ["-u", "CLAUDE_CONFIG_DIR"] : ["CLAUDE_CONFIG_DIR=\(directory.path)"]
		let secrets = Report.secretVariables.flatMap { ["-u", $0] }
		let shell = getpwuid(getuid()).map { String(cString: $0.pointee.pw_shell) } ?? "/bin/zsh"
		return Report.Command(executable: shell, arguments: ["-lc", #"exec "$0" "$@""#, "/usr/bin/env"] + secrets + account
			+ ["claude"] + arguments, directory: folder, timeout: timeout)
	}
}
