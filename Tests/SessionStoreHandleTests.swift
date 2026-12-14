import Foundation
import Testing
import UserNotifications
@testable import ClaudeCodeNotifier

private let titleLine = #"{"type":"ai-title","aiTitle":"New title"}"#
private let timeLine = #"{"type":"user","timestamp":"2026-10-21T08:30:15.250Z"}"#
/// The time of ``timeLine``.
private let transcriptStart = Date(timeIntervalSince1970: 1_792_571_415.25)

/// The parts of a notification that the tests compare.
private struct Sent: Equatable {
	let identifier: String
	let title: String
	let subtitle: String
	let body: String

	init(_ identifier: String, _ title: String, _ kind: NotificationKind, _ body: String) {
		self.identifier = identifier
		self.title = title
		subtitle = kind.subtitle
		self.body = body
	}

	init(_ request: UNNotificationRequest) {
		identifier = request.identifier
		title = request.content.title
		subtitle = request.content.subtitle
		body = request.content.body
	}
}

/// Keeps the notifications that the store adds and removes.
private final class NotificationLog {
	var added: [UNNotificationRequest] = []
	var removed: [String] = []
	/// The calls that pulse the light for an ended session.
	var ended = 0

	var sent: [Sent] { added.map { Sent($0) } }
	var isEmpty: Bool { added.isEmpty && removed.isEmpty }
}

/// The JSON of a hook event. The working directory is `/work/project` unless the fields set another one.
private func hookJSON(_ name: String, _ fields: [String: String] = [:], id: String = "s1") -> Data {
	var object = ["cwd": "/work/project"].merging(fields) { $1 }
	object["hook_event_name"] = name
	object["session_id"] = id
	return try! JSONSerialization.data(withJSONObject: object)
}

private func hookEvent(_ name: String, _ fields: [String: String] = [:], id: String = "s1") throws -> HookEvent {
	try JSONDecoder().decode(HookEvent.self, from: hookJSON(name, fields, id: id))
}

/// Polls the condition every 10 ms, for at most 5 s. Returns whether the condition became true.
@MainActor
private func waitUntil(_ condition: () -> Bool) async throws -> Bool {
	let deadline = Date().addingTimeInterval(5)
	while !condition() {
		if Date() >= deadline { return false }
		try await Task.sleep(nanoseconds: 10_000_000)
	}
	return true
}

/// Waits until the clock is past the date, so that the next session is newer.
private func waitForClock(after date: Date) {
	while Date() <= date {}
}

/// A store with a fake system, its own defaults and a new folder for one test.
@MainActor
private struct Fixture {
	let store: SessionStore
	let setup: HookSetup
	let defaults: UserDefaults
	let folder: URL
	let log: NotificationLog

	init() throws {
		let defaults = MemoryDefaults()
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		let setup = HookSetup(settingsURL: folder.appendingPathComponent("settings.json"), readNotificationsAllowed: { $0(nil) })
		let log = NotificationLog()
		store = SessionStore(system: SessionStore.System(
			runningSessions: { [] },
			archivedSessionIDs: { nil },
			shellCommandCounts: { _ in [:] },
			addNotification: { log.added.append($0) },
			removeNotifications: { log.removed += $0 },
			sessionEnded: { log.ended += 1 },
			defaults: defaults
		), setup: setup, checksSessions: false)
		self.defaults = defaults
		self.folder = folder
		self.setup = setup
		self.log = log
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
	}

	func cleanUp() {
		try? FileManager.default.removeItem(at: folder)
	}

	/// A new store with the same defaults, as after a restart of the app.
	func restartedStore() -> SessionStore {
		SessionStore(system: SessionStore.System(
			runningSessions: { [] },
			archivedSessionIDs: { nil },
			shellCommandCounts: { _ in [:] },
			addNotification: { _ in },
			removeNotifications: { _ in },
			sessionEnded: {},
			defaults: defaults
		), setup: setup, checksSessions: false)
	}

	func handle(_ name: String, _ fields: [String: String] = [:], id: String = "s1") {
		store.handle(hookJSON(name, fields, id: id))
	}

	/// Adds a session in the state, with no notification. The pid comes from an earlier state of the session.
	func add(_ state: SessionState, id: String = "s1", pid: Int32? = nil) throws {
		let previous = pid.map { Session(id: id, cwd: nil, started: Date(), state: state, updated: Date(), pid: $0) }
		store.set(state, for: try hookEvent("SessionStart", id: id), previous: previous)
	}

	/// Writes the lines to a new transcript in the folder and returns its path.
	func transcript(_ lines: [String]) throws -> String {
		let url = folder.appendingPathComponent("\(UUID().uuidString).jsonl")
		try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
		return url.path
	}
}

@MainActor @Suite struct SessionStoreHandleTests {
	@Test(arguments: ["no json", #"{"hook_event_name":"Stop"}"#, #"{"session_id":"s1"}"#, #"{"hook_event_name":"Stop","session_id":1}"#])
	func invalidEventChangesNothing(json: String) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.store.handle(Data(json.utf8))
		#expect(fixture.store.sessions.isEmpty)
		#expect(fixture.log.isEmpty)
		#expect(fixture.setup.lastClaudeEvent == nil)
	}

	@Test func selfTestEventCreatesNoSession() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.handle(HookSetup.selfTestEventName, id: "token")
		#expect(fixture.store.sessions.isEmpty)
		#expect(fixture.log.isEmpty)
		#expect(fixture.setup.lastClaudeEvent == nil)
		#expect(fixture.setup.commandTest == .notRun)
	}

	@Test func selfTestEventPassesTheCommandTest() async throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let event = fixture.folder.appendingPathComponent("event.json")
		let pidFile = fixture.folder.appendingPathComponent("pid")
		// The command keeps the test event and the PID of its shell in files. The comment makes it a hook of this app.
		let command = "echo $$ > '\(pidFile.path)'; cat > '\(event.path).part' && mv '\(event.path).part' '\(event.path)' # :\(eventPort)/event"
		let settings = ["hooks": ["Stop": [["hooks": [["type": "command", "command": command]]]]]]
		try JSONSerialization.data(withJSONObject: settings).write(to: fixture.folder.appendingPathComponent("settings.json"))
		fixture.setup.listenerError = .some(nil)
		fixture.setup.refresh()
		#expect(fixture.setup.commandTest == .running)
		// Only the token of the running test passes it.
		fixture.handle(HookSetup.selfTestEventName, id: "other token")
		#expect(fixture.setup.commandTest == .running)

		try #require(try await waitUntil { FileManager.default.fileExists(atPath: event.path) })
		let pid = try #require(Int32(try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
		#expect(try await waitUntil { kill(pid, 0) != 0 })
		fixture.store.handle(try Data(contentsOf: event))
		#expect(fixture.setup.commandTest == .passed)
		#expect(fixture.store.sessions.isEmpty)
		#expect(fixture.log.isEmpty)
		#expect(fixture.setup.lastClaudeEvent == nil)
	}

	@Test(arguments: ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Notification", "Stop", "StopFailure", "SessionEnd", "SubagentStart", "SubagentStop", "PreCompact"])
	func everyClaudeEventIsRecorded(name: String) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let before = Date()
		fixture.handle(name)
		let last = try #require(fixture.setup.lastClaudeEvent)
		#expect(last >= before && last <= Date())
		#expect(fixture.defaults.dictionaryRepresentation().isEmpty)
	}

	@Test func sessionStartIsYourTurn() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.handle("SessionStart")
		let session = try #require(fixture.store.sessions["s1"])
		#expect(session.state == .yourTurn)
		#expect(session.cwd == "/work/project")
		#expect(fixture.log.isEmpty)
	}

	@Test func sessionStartKeepsTheTimeOfTheLastPrompt() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let path = try fixture.transcript([#"{"type":"user","timestamp":"2026-11-04T09:40:58.000Z"}"#])
		fixture.handle("SessionStart", ["transcript_path": path])
		#expect(fixture.store.sessions["s1"]?.updated == Date(timeIntervalSince1970: 1_793_785_258))
		fixture.handle("Stop", ["transcript_path": path])
		#expect(try #require(fixture.store.sessions["s1"]).updated > Date(timeIntervalSince1970: 1_793_785_258))
	}

	@Test(arguments: ["UserPromptSubmit", "PostToolUse"])
	func promptOrToolUseIsWorking(name: String) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.asksYou)
		fixture.handle(name)
		#expect(fixture.store.sessions["s1"]?.state == .working)
		#expect(fixture.log.removed == ["s1"])
		#expect(fixture.log.added.isEmpty)
	}

	@Test(arguments: [("AskUserQuestion", "Claude has a question for you."), ("ExitPlanMode", "Claude wants you to approve the plan.")])
	func questionOrPlanAsksYou(tool: String, body: String) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.working)
		fixture.handle("PreToolUse", ["tool_name": tool])
		#expect(fixture.store.sessions["s1"]?.state == .asksYou)
		#expect(fixture.log.sent == [Sent("s1", "project", .asksYou, body)])
		#expect(fixture.log.removed.isEmpty)
	}

	@Test(arguments: ["Bash", nil] as [String?])
	func otherToolChangesNothing(tool: String?) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.working)
		let before = fixture.store.sessions["s1"]
		let fields = tool.map { ["tool_name": $0] } ?? [:]
		fixture.handle("PreToolUse", fields)
		fixture.handle("PreToolUse", fields, id: "s2")
		#expect(fixture.store.sessions["s1"] == before)
		#expect(fixture.store.sessions["s2"] == nil)
		#expect(fixture.log.isEmpty)
	}

	@Test(arguments: [nil, .working] as [SessionState?])
	func idleReminderIsYourTurn(previous: SessionState?) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		if let previous { try fixture.add(previous) }
		fixture.handle("Notification", ["notification_type": "idle_prompt", "message": "Claude is waiting for your input"])
		#expect(fixture.store.sessions["s1"]?.state == .yourTurn)
		#expect(fixture.log.sent == [Sent("s1", "project", .yourTurn, "Claude is waiting for your input")])
	}

	@Test(arguments: [SessionState.yourTurn, .asksYou])
	func idleReminderAfterTurnOrQuestionChangesNothing(previous: SessionState) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(previous)
		let before = fixture.store.sessions["s1"]
		fixture.handle("Notification", ["notification_type": "idle_prompt", "message": "Claude is waiting for your input"])
		#expect(fixture.store.sessions["s1"] == before)
		#expect(fixture.log.isEmpty)
	}

	@Test func idleReminderWithoutMessage() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.handle("Notification", ["notification_type": "idle_prompt"])
		#expect(fixture.store.sessions["s1"]?.state == .yourTurn)
		#expect(fixture.log.sent == [Sent("s1", "project", .yourTurn, "Claude is waiting for your input.")])
	}

	@Test func messageAloneMakesAnIdleReminder() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.handle("Notification", ["message": "Claude is WAITING for your input"])
		#expect(fixture.store.sessions["s1"]?.state == .yourTurn)
		#expect(fixture.log.sent == [Sent("s1", "project", .yourTurn, "Claude is WAITING for your input")])
	}

	@Test(arguments: [nil, .working, .yourTurn] as [SessionState?])
	func notificationAsksYou(previous: SessionState?) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		if let previous { try fixture.add(previous) }
		fixture.handle("Notification", ["notification_type": "permission_prompt", "message": "Claude needs your permission to use Bash"])
		#expect(fixture.store.sessions["s1"]?.state == .asksYou)
		#expect(fixture.log.sent == [Sent("s1", "project", .asksYou, "Claude needs your permission to use Bash")])
	}

	@Test func notificationWithoutMessage() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.handle("Notification", ["notification_type": "permission_prompt"])
		#expect(fixture.store.sessions["s1"]?.state == .asksYou)
		#expect(fixture.log.sent == [Sent("s1", "project", .asksYou, "Claude needs your input.")])
	}

	@Test func notificationAfterQuestionChangesNothing() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.asksYou)
		let before = fixture.store.sessions["s1"]
		fixture.handle("Notification", ["notification_type": "permission_prompt", "message": "Claude needs your permission to use Bash"])
		#expect(fixture.store.sessions["s1"] == before)
		#expect(fixture.log.isEmpty)
	}

	@Test func stopIsYourTurn() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.working)
		fixture.handle("Stop")
		#expect(fixture.store.sessions["s1"]?.state == .yourTurn)
		#expect(fixture.log.sent == [Sent("s1", "project", .yourTurn, "Claude has finished.")])
		#expect(fixture.log.removed.isEmpty)
	}

	@Test(arguments: [
		("First line\n\n  Second line  \n", "First line Second line"),
		(" \n\t\n", "Claude has finished."),
		(String(repeating: "a", count: 180), String(repeating: "a", count: 180)),
		(String(repeating: "a", count: 181), String(repeating: "a", count: 180) + "…"),
	])
	func stopShowsTheLastMessage(message: String, body: String) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.handle("Stop", ["last_assistant_message": message])
		#expect(fixture.log.sent == [Sent("s1", "project", .yourTurn, body)])
	}

	@Test(arguments: [
		("rate_limit", "Claude stopped because of an error: rate_limit."),
		(nil, "Claude stopped because of an error: unknown."),
	] as [(String?, String)])
	func stopFailureIsYourTurn(error: String?, body: String) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.working)
		fixture.handle("StopFailure", error.map { ["error": $0] } ?? [:])
		#expect(fixture.store.sessions["s1"]?.state == .yourTurn)
		#expect(fixture.log.sent == [Sent("s1", "project", .yourTurn, body)])
	}

	@Test(arguments: [
		("PreToolUse", ["tool_name": "AskUserQuestion"], SessionState.asksYou),
		("Notification", ["notification_type": "permission_prompt"], .asksYou),
		("Notification", ["notification_type": "idle_prompt"], .yourTurn),
		("Stop", [:], .yourTurn),
		("StopFailure", ["error": "rate_limit"], .yourTurn),
	])
	func mutedStoreChangesTheStateButSendsNothing(name: String, fields: [String: String], state: SessionState) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.defaults.set(true, forKey: SettingsKey.muted)
		fixture.handle(name, fields)
		#expect(fixture.store.sessions["s1"]?.state == state)
		#expect(fixture.log.added.isEmpty)
	}

	@Test func notificationShowsTheTitleOfTheTranscript() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let path = try fixture.transcript([timeLine, titleLine])
		fixture.handle("UserPromptSubmit", ["transcript_path": path])
		// The Stop event has no transcript path, so the session keeps the one of the prompt.
		fixture.handle("Stop")
		let session = try #require(fixture.store.sessions["s1"])
		#expect(session.transcriptPath == path)
		#expect(session.started == transcriptStart)
		#expect(fixture.log.sent == [Sent("s1", "New title", .yourTurn, "Claude has finished.")])
	}

	@Test func clearRemovesTheSession() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.working)
		fixture.handle("SessionEnd", ["reason": "clear"])
		#expect(fixture.store.sessions["s1"] == nil)
		#expect(fixture.log.removed == ["s1"])
		#expect(fixture.log.added.isEmpty)
		#expect(fixture.log.ended == 0)
	}

	@Test(arguments: ["logout", "prompt_input_exit", nil] as [String?])
	func sessionEndRemovesTheSession(reason: String?) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.working)
		fixture.handle("SessionEnd", reason.map { ["reason": $0] } ?? [:])
		#expect(fixture.store.sessions["s1"] == nil)
		#expect(fixture.log.removed == ["s1"])
		#expect(fixture.log.added.isEmpty)
		#expect(fixture.log.ended == 1)
	}

	@Test func sessionEndOfAnIdleSessionDoesNotPulse() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn)
		fixture.handle("SessionEnd")
		#expect(fixture.store.sessions["s1"] == nil)
		#expect(fixture.log.ended == 0)
	}

	@Test(arguments: [SessionState.asksYou, .working])
	func sessionEndOfABusySessionPulses(state: SessionState) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(state)
		fixture.handle("SessionEnd")
		#expect(fixture.log.ended == 1)
	}

	@Test func secondSessionEndDoesNotPulseAgain() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.working)
		fixture.handle("SessionEnd")
		fixture.handle("SessionEnd")
		#expect(fixture.log.ended == 1)
	}

	@Test func subagentStartIsWorkingAndCountsTheAgent() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.asksYou)
		fixture.handle("SubagentStart", ["agent_id": "a1"])
		fixture.handle("SubagentStart", ["agent_id": "a2"])
		let session = try #require(fixture.store.sessions["s1"])
		#expect(session.state == .working)
		#expect(session.agents == ["a1", "a2"])
		#expect(fixture.log.removed == ["s1", "s1"])
		#expect(fixture.log.added.isEmpty)
	}

	@Test func otherEventsKeepTheAgents() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.handle("SubagentStart", ["agent_id": "a1"])
		fixture.handle("PostToolUse")
		fixture.handle("Stop")
		#expect(fixture.store.sessions["s1"]?.agents == ["a1"])
	}

	@Test func subagentStopRemovesTheAgentAndKeepsTheState() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.handle("SubagentStart", ["agent_id": "a1"])
		fixture.handle("SubagentStart", ["agent_id": "a2"])
		fixture.handle("Stop")
		#expect(fixture.store.sessions["s1"]?.shownState == .working)

		fixture.handle("SubagentStop", ["agent_id": "a1"])
		#expect(fixture.store.sessions["s1"]?.agents == ["a2"])
		#expect(fixture.store.sessions["s1"]?.shownState == .working)

		fixture.handle("SubagentStop", ["agent_id": "a2"])
		let session = try #require(fixture.store.sessions["s1"])
		#expect(session.agents.isEmpty)
		#expect(session.state == .yourTurn)
		#expect(session.shownState == .yourTurn)
	}

	@Test func subagentStopOfAnUnknownAgentChangesNothing() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.handle("SubagentStart", ["agent_id": "a1"])
		let before = fixture.store.sessions["s1"]
		fixture.handle("SubagentStop", ["agent_id": "a2"])
		fixture.handle("SubagentStop")
		fixture.handle("SubagentStop", ["agent_id": "a1"], id: "s2")
		#expect(fixture.store.sessions["s1"] == before)
		#expect(fixture.store.sessions["s2"] == nil)
	}

	@Test func unknownEventChangesNothing() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.working)
		let before = fixture.store.sessions["s1"]
		fixture.handle("PreCompact")
		fixture.handle("PreCompact", id: "s2")
		#expect(fixture.store.sessions["s1"] == before)
		#expect(fixture.store.sessions["s2"] == nil)
		#expect(fixture.log.isEmpty)
	}
}

@MainActor @Suite struct SessionStoreSetTests {
	@Test func newSessionTakesTheEventAndTheTranscript() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let path = try fixture.transcript([timeLine, titleLine])
		let event = try hookEvent("UserPromptSubmit", ["transcript_path": path])
		let before = Date()
		let session = fixture.store.set(.working, for: event, previous: nil)
		#expect(session.id == "s1")
		#expect(session.cwd == "/work/project")
		#expect(session.state == .working)
		#expect(session.transcriptPath == path)
		#expect(session.title == "New title")
		#expect(session.started == transcriptStart)
		#expect(session.updated >= before && session.updated <= Date())
		#expect(session.pid == nil)
		#expect(fixture.store.sessions["s1"] == session)
	}

	@Test func keepsCwdStartPidAndTranscriptOfThePreviousSession() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let path = try fixture.transcript([timeLine, titleLine])
		let started = Date(timeIntervalSince1970: 1_000_000)
		let previous = Session(id: "s1", cwd: "/old/project", started: started, state: .working, updated: started, transcriptPath: path, pid: 42)
		let session = fixture.store.set(.yourTurn, for: try hookEvent("Stop", ["cwd": "/new/project"]), previous: previous)
		#expect(session.cwd == "/old/project")
		#expect(session.started == started)
		#expect(session.pid == 42)
		#expect(session.transcriptPath == path)
		#expect(session.state == .yourTurn)
		#expect(session.updated > started)
	}

	@Test func toolCallOfAWorkingSessionKeepsItsPlace() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let old = Date(timeIntervalSince1970: 1_000_000)
		let previous = Session(id: "s1", cwd: nil, started: old, state: .working, updated: old)
		let session = fixture.store.set(.working, for: try hookEvent("PostToolUse"), previous: previous)
		#expect(session.updated > old)
		#expect(session.sortDate == old)
		#expect(fixture.store.set(.yourTurn, for: try hookEvent("Stop"), previous: session).sortDate > old)
	}

	@Test func promptIsAnInteraction() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let old = Date(timeIntervalSince1970: 0)
		let previous = Session(id: "s1", cwd: nil, started: old, state: .yourTurn, updated: old, interacted: old)
		let session = fixture.store.set(.working, for: try hookEvent("UserPromptSubmit"), previous: previous)
		#expect(try #require(session.interacted) > old)
	}

	@Test func lastInteractionIsTheNewestOneOfAllSessions() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		#expect(fixture.store.lastInteraction == nil)
		fixture.handle("Stop", id: "s1")
		#expect(fixture.store.lastInteraction == nil)
		fixture.handle("UserPromptSubmit", id: "s2")
		let first = try #require(fixture.store.lastInteraction)
		// The work of Claude is no interaction.
		fixture.handle("PostToolUse", id: "s2")
		fixture.handle("Stop", id: "s2")
		#expect(fixture.store.lastInteraction == first)
		fixture.handle("UserPromptSubmit", id: "s1")
		#expect(try #require(fixture.store.lastInteraction) > first)
	}

	@Test func answerToAQuestionIsAnInteraction() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let old = Date(timeIntervalSince1970: 0)
		let previous = Session(id: "s1", cwd: nil, started: old, state: .asksYou, updated: old, interacted: old)
		let session = fixture.store.set(.working, for: try hookEvent("PostToolUse"), previous: previous)
		#expect(try #require(session.interacted) > old)
	}

	@Test(arguments: ["PostToolUse", "Stop", "SubagentStart"])
	func workOfClaudeIsNoInteraction(name: String) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let old = Date(timeIntervalSince1970: 0)
		let previous = Session(id: "s1", cwd: nil, started: old, state: .working, updated: old, interacted: old)
		let session = fixture.store.set(name == "Stop" ? .yourTurn : .working, for: try hookEvent(name), previous: previous)
		#expect(session.interacted == old)
	}

	@Test func newSessionReadsTheLastPrompt() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let path = try fixture.transcript([#"{"type":"user","timestamp":"2026-10-21T08:30:15.250Z","message":{"content":"Hi"}}"#])
		let session = fixture.store.set(.yourTurn, for: try hookEvent("SessionStart", ["transcript_path": path]), previous: nil)
		#expect(session.interacted == transcriptStart)
	}

	@Test func previousWithoutCwdTakesTheCwdOfTheEvent() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let previous = Session(id: "s1", cwd: nil, started: Date(), state: .working, updated: Date())
		let session = fixture.store.set(.yourTurn, for: try hookEvent("Stop"), previous: previous)
		#expect(session.cwd == "/work/project")
	}

	@Test func transcriptOfTheEventWins() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let path = try fixture.transcript([titleLine])
		let previous = Session(id: "s1", cwd: nil, started: Date(), state: .working, updated: Date(), transcriptPath: "/nonexistent/transcript.jsonl")
		let session = fixture.store.set(.yourTurn, for: try hookEvent("Stop", ["transcript_path": path]), previous: previous)
		#expect(session.transcriptPath == path)
		#expect(session.title == "New title")
	}

	@Test(arguments: ["SessionStart", "UserPromptSubmit", "PreToolUse", "Notification", "Stop"])
	func eventReadsTheTitleAgain(name: String) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let path = try fixture.transcript([titleLine])
		let previous = Session(id: "s1", cwd: nil, started: Date(), state: .working, updated: Date(), transcriptPath: path, title: "Old title")
		let session = fixture.store.set(.yourTurn, for: try hookEvent(name), previous: previous)
		#expect(session.title == "New title")
	}

	@Test func toolUseKeepsTheTitle() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let path = try fixture.transcript([titleLine])
		let previous = Session(id: "s1", cwd: nil, started: Date(), state: .working, updated: Date(), transcriptPath: path, title: "Old title")
		let session = fixture.store.set(.working, for: try hookEvent("PostToolUse"), previous: previous)
		#expect(session.title == "Old title")
	}

	@Test func toolUseReadsTheTitleWhenThereIsNone() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let path = try fixture.transcript([titleLine])
		let previous = Session(id: "s1", cwd: nil, started: Date(), state: .working, updated: Date(), transcriptPath: path)
		let session = fixture.store.set(.working, for: try hookEvent("PostToolUse"), previous: previous)
		#expect(session.title == "New title")
	}

	@Test func transcriptWithoutTitleKeepsTheTitle() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		for path in [try fixture.transcript([]), fixture.folder.appendingPathComponent("missing.jsonl").path] {
			let previous = Session(id: "s1", cwd: nil, started: Date(), state: .working, updated: Date(), transcriptPath: path, title: "Old title")
			let session = fixture.store.set(.yourTurn, for: try hookEvent("Stop"), previous: previous)
			#expect(session.title == "Old title")
		}
	}

	@Test func withoutTimeInTheTranscriptTheStartIsNow() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let paths: [String?] = [nil, try fixture.transcript([titleLine]), fixture.folder.appendingPathComponent("missing.jsonl").path]
		for path in paths {
			let event = try hookEvent("UserPromptSubmit", path.map { ["transcript_path": $0] } ?? [:])
			let before = Date()
			let session = fixture.store.set(.working, for: event, previous: nil)
			#expect(session.started >= before && session.started <= Date())
		}
	}
}

@MainActor @Suite struct SessionStoreNotificationTests {
	@Test(arguments: [
		("Fix the bug", "/work/project", "Fix the bug"),
		(nil, "/work/project", "project"),
		(nil, nil, "Claude Code"),
	] as [(String?, String?, String)])
	func notifyUsesTheSessionIDAndName(title: String?, cwd: String?, name: String) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let session = Session(id: "s1", cwd: cwd, started: Date(), state: .asksYou, updated: Date(), title: title)
		fixture.store.notify(.asksYou, session: session, body: "Body")
		#expect(fixture.log.sent == [Sent("s1", name, .asksYou, "Body")])
	}

	@Test(arguments: NotificationKind.allCases)
	func mutedNotifySendsNothing(kind: NotificationKind) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.defaults.set(true, forKey: SettingsKey.muted)
		fixture.store.notify(kind, session: Session(id: "s1", cwd: nil, started: Date(), state: .yourTurn, updated: Date()), body: "Body")
		#expect(fixture.log.added.isEmpty)
	}

	@Test(arguments: NotificationKind.allCases)
	func postFillsTheRequest(kind: NotificationKind) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.store.post(kind, title: "Title", body: "Body", identifier: "id")
		#expect(fixture.log.sent == [Sent("id", "Title", kind, "Body")])
		let request = try #require(fixture.log.added.first)
		#expect(request.content.sound == nil)
		#expect(request.content.threadIdentifier.isEmpty)
		#expect(request.trigger == nil)
	}

	@Test(arguments: [(NotificationKind.asksYou, "test-asksYou"), (.yourTurn, "test-yourTurn")])
	func testNotificationNamesItsKind(kind: NotificationKind, identifier: String) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.store.sendTestNotification(kind)
		#expect(fixture.log.sent == [Sent(identifier, "Test notification", kind, kind.testBody)])
	}

	@Test(arguments: NotificationKind.allCases)
	func testNotificationIgnoresMute(kind: NotificationKind) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.defaults.set(true, forKey: SettingsKey.muted)
		fixture.store.sendTestNotification(kind)
		#expect(fixture.log.added.count == 1)
	}

	@Test func removeNotificationRemovesTheOneOfTheSession() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.store.removeNotification(of: "s1")
		#expect(fixture.log.removed == ["s1"])
		#expect(fixture.log.added.isEmpty)
	}
}

@MainActor @Suite struct SessionStoreListTests {
	@Test func aSessionKeepsItsLetterAndANewOneTakesTheFirstFree() {
		let old = ["a": 0, "b": 1, "c": 2]
		#expect(SessionStore.letters(keeping: old, for: ["c", "a", "d", "e"], count: 26) == ["a": 0, "c": 2, "d": 1, "e": 3])
		#expect(SessionStore.letters(keeping: [:], for: ["a", "b", "c"], count: 2) == ["a": 0, "b": 1])
	}

	@Test func anEndedSessionFreesItsLetter() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.working, id: "first")
		try fixture.add(.working, id: "second")
		#expect(fixture.store.letters == ["first": 0, "second": 1])
		fixture.handle("SessionEnd", id: "first")
		#expect(fixture.store.letters == ["second": 1])
		try fixture.add(.working, id: "third")
		#expect(fixture.store.letters == ["second": 1, "third": 0])
	}

	@Test func aNewChatGetsItsLetterWithTheFirstPrompt() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.handle("SessionStart")
		#expect(fixture.store.letters.isEmpty)
		fixture.handle("UserPromptSubmit")
		#expect(fixture.store.letters == ["s1": 0])
		fixture.handle("Stop")
		#expect(fixture.store.letters == ["s1": 0])
	}

	@Test func sortedByShownStateThenNewestFirst() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		// Each session is newer than the one before.
		let sessions = [("working old", SessionState.working), ("background", .yourTurn), ("turn", .yourTurn), ("asks", .asksYou), ("working new", .working)]
		for (id, state) in sessions {
			try fixture.add(state, id: id, pid: id == "background" ? 7 : nil)
			waitForClock(after: try #require(fixture.store.sessions[id]).updated)
		}
		// A shell command in the background shows the turn as working.
		fixture.store.apply(shellCommands: [7: 1])
		#expect(fixture.store.sortedSessions.map(\.id) == ["asks", "working new", "background", "working old", "turn"])
	}

	@Test func hideRemovesTheSessionFromTheList() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn, id: "s1")
		try fixture.add(.working, id: "s2")
		fixture.store.hide("s1")
		#expect(fixture.store.sortedSessions.map(\.id) == ["s2"])
		#expect(fixture.store.sessions["s1"] != nil)
	}

	@Test func hiddenSessionComesBackWhenTheStateChanges() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn, id: "s1")
		fixture.store.hide("s1")
		fixture.store.handle(hookJSON("Stop"))
		#expect(fixture.store.sortedSessions.isEmpty)
		fixture.store.handle(hookJSON("UserPromptSubmit"))
		#expect(fixture.store.sortedSessions.map(\.id) == ["s1"])
		// The next turn does not hide it again.
		fixture.store.handle(hookJSON("Stop"))
		#expect(fixture.store.sortedSessions.map(\.id) == ["s1"])
		#expect(fixture.store.hiddenStates.isEmpty)
	}

	@Test func hiddenSessionComesBackWithABackgroundTask() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn, id: "s1", pid: 7)
		fixture.store.hide("s1")
		fixture.store.apply(shellCommands: [7: 1])
		#expect(fixture.store.sortedSessions.map(\.id) == ["s1"])
	}

	@Test func importantSessionHoldsTheRingOnlyWhileItWaitsForYou() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.working, id: "s1")
		fixture.store.toggleImportant("s1")
		#expect(fixture.store.sessions["s1"]?.isImportant == true)
		#expect(fixture.store.sessions["s1"]?.holdsRing == false)
		// The mark stays with the next state.
		fixture.store.handle(hookJSON("PreToolUse", ["tool_name": "AskUserQuestion"]))
		#expect(fixture.store.sessions["s1"]?.holdsRing == true)
		fixture.store.handle(hookJSON("PostToolUse"))
		#expect(fixture.store.sessions["s1"]?.holdsRing == false)
		fixture.store.handle(hookJSON("Stop"))
		#expect(fixture.store.sessions["s1"]?.holdsRing == true)
		fixture.store.toggleImportant("s1")
		#expect(fixture.store.sessions["s1"]?.holdsRing == false)
	}

	@Test func silenceStopsTheRingOfOneSessionForATime() async throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn, id: "s1")
		fixture.store.toggleImportant("s1")
		#expect(fixture.store.holdsRing)
		fixture.store.silence("s1", for: 0.1)
		#expect(!fixture.store.holdsRing)
		#expect(try await waitUntil { fixture.store.holdsRing })
	}

	@Test func silenceOfOneSessionKeepsTheRingOfAnother() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn, id: "s1")
		try fixture.add(.yourTurn, id: "s2")
		fixture.store.toggleImportant("s1")
		fixture.store.toggleImportant("s2")
		fixture.store.silence("s1")
		#expect(fixture.store.holdsRing)
	}

	@Test func newSilenceReplacesTheOldOne() async throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn, id: "s1")
		fixture.store.toggleImportant("s1")
		fixture.store.silence("s1", for: 0.05)
		fixture.store.silence("s1", for: 60)
		try await Task.sleep(nanoseconds: 200_000_000)
		#expect(!fixture.store.holdsRing)
	}

	@Test func endlessSilenceLastsUntilTheStateChanges() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn, id: "s1")
		fixture.store.toggleImportant("s1")
		fixture.store.silence("s1", for: .infinity)
		#expect(fixture.store.silences["s1"]?.end == .distantFuture)
		#expect(!fixture.store.holdsRing)
		fixture.store.handle(hookJSON("UserPromptSubmit"))
		#expect(fixture.store.silences.isEmpty)
	}

	@Test func unsilenceEndsTheSilenceAtOnce() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn, id: "s1")
		fixture.store.toggleImportant("s1")
		fixture.store.silence("s1", for: 60)
		fixture.store.unsilence("s1")
		#expect(fixture.store.holdsRing)
	}

	@Test func silenceEndsWhenTheUserContinuesTheSession() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn, id: "s1")
		fixture.store.toggleImportant("s1")
		fixture.store.silence("s1")
		fixture.store.handle(hookJSON("UserPromptSubmit"))
		#expect(fixture.store.silences.isEmpty)
		fixture.store.handle(hookJSON("Stop"))
		#expect(fixture.store.holdsRing)
	}

	@Test func silenceStaysWhenVSCodeRestartsTheSession() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn, id: "s1")
		fixture.store.toggleImportant("s1")
		fixture.store.silence("s1")
		fixture.store.handle(hookJSON("SessionEnd"))
		fixture.store.handle(hookJSON("SessionStart"))
		#expect(!fixture.store.holdsRing)
	}

	@Test func silenceStaysWhenTheAppRestarts() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn, id: "s1")
		try fixture.add(.yourTurn, id: "s2")
		fixture.store.silence("s1", for: 60)
		fixture.store.silence("s2", for: .infinity)
		#expect(fixture.restartedStore().silences == fixture.store.silences)

		fixture.store.unsilence("s1")
		fixture.store.unsilence("s2")
		#expect(fixture.restartedStore().silences.isEmpty)
		#expect(fixture.defaults.object(forKey: SettingsKey.sessionSilences) == nil)
	}

	@Test func silenceThatEndedWhileTheAppDidNotRunIsGone() throws {
		let defaults = MemoryDefaults()
		let silences = ["old": Silence(mark: SessionState.yourTurn, for: 60, from: Date(timeIntervalSinceNow: -120)),
			"new": Silence(mark: SessionState.yourTurn, for: 60)]
		SilenceStorage.store(silences, as: "key", in: defaults)
		let loaded: [String: Silence<SessionState>] = SilenceStorage.load("key", from: defaults)
		#expect(Array(loaded.keys) == ["new"])
	}

	@Test func newImportantMarkEndsTheSilence() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn, id: "s1")
		fixture.store.toggleImportant("s1")
		fixture.store.silence("s1")
		fixture.store.toggleImportant("s1")
		fixture.store.toggleImportant("s1")
		#expect(fixture.store.holdsRing)
	}

	@Test func silenceStopsTheBubbleOfASessionThatAsksForATime() async throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.asksYou, id: "s1")
		#expect(fixture.store.ringsBubble)
		fixture.store.silence("s1", for: 0.1)
		#expect(!fixture.store.ringsBubble)
		#expect(try await waitUntil { fixture.store.ringsBubble })
	}

	@Test func sessionRemovedFromTheCardHasNoBubble() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.asksYou, id: "s1")
		#expect(fixture.store.asking.map(\.id) == ["s1"])
		fixture.store.hide("s1")
		#expect(fixture.store.asking.isEmpty)
		#expect(!fixture.store.ringsBubble)
	}

	@Test func onlyTheSessionsOfTheShortCardCountInTheBubble() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		for index in 0...MenuSplit.maxSessions { try fixture.add(.asksYou, id: "s\(index)") }
		#expect(fixture.store.asking.count == MenuSplit.maxSessions)
	}

	@Test func aWorkingSessionBehindTheFoldRowMovesTheWave() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		for index in 0..<MenuSplit.maxSessions { try fixture.add(.asksYou, id: "s\(index)") }
		#expect(!fixture.store.isWorking)
		try fixture.add(.working, id: "hidden")
		#expect(!fixture.store.firstSessions.contains { $0.id == "hidden" })
		#expect(fixture.store.isWorking)
	}

	@Test func silentSessionHasNoBubble() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.asksYou, id: "s1")
		fixture.store.silence("s1", for: 3600)
		#expect(fixture.store.asking.isEmpty)
		#expect(fixture.store.nextReturnToShortCard != nil)
		// A short silence keeps the row in the short card, but the row has no bubble and no sound.
		fixture.store.silence("s1", for: MenuSplit.shortSilence - 10)
		#expect(fixture.store.firstSessions.map(\.id) == ["s1"])
		#expect(fixture.store.asking.isEmpty)
		#expect(!fixture.store.ringsBubble)
		fixture.store.silence("s1", for: .infinity)
		#expect(fixture.store.asking.isEmpty)
		#expect(fixture.store.nextReturnToShortCard == nil)
	}

	@Test func silenceOfOneAskingSessionKeepsTheBubbleOfAnother() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.asksYou, id: "s1")
		try fixture.add(.asksYou, id: "s2")
		fixture.store.silence("s1")
		#expect(fixture.store.ringsBubble)
	}

	@Test func silenceEndsWhenTheUserAnswersTheQuestion() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.asksYou, id: "s1")
		fixture.store.silence("s1")
		fixture.store.handle(hookJSON("PostToolUse"))
		#expect(fixture.store.silences.isEmpty)
		fixture.store.handle(hookJSON("PreToolUse", ["tool_name": "AskUserQuestion"]))
		#expect(fixture.store.ringsBubble)
	}

	@Test func importantSessionComesFirstInTheList() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn, id: "turn")
		try fixture.add(.asksYou, id: "asks")
		fixture.store.toggleImportant("turn")
		#expect(fixture.store.sortedSessions.map(\.id) == ["turn", "asks"])
	}

	@Test func oldestImportantSessionComesFirst() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		// Each session is newer than the one before.
		for (id, state) in [("old turn", SessionState.yourTurn), ("working", .working), ("asks", .asksYou), ("other", .asksYou)] {
			try fixture.add(state, id: id)
			waitForClock(after: try #require(fixture.store.sessions[id]).updated)
		}
		for id in ["old turn", "working", "asks"] { fixture.store.toggleImportant(id) }
		#expect(fixture.store.sortedSessions.map(\.id) == ["old turn", "working", "asks", "other"])
	}

	@Test func importantMarkStaysWhenVSCodeRestartsTheSession() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn, id: "s1")
		fixture.store.toggleImportant("s1")
		fixture.store.handle(hookJSON("SessionEnd"))
		fixture.store.handle(hookJSON("SessionStart"))
		#expect(fixture.store.sessions["s1"]?.isImportant == true)
	}

	@Test func importantMarkStaysWhenTheAppRestarts() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn, id: "s1")
		try fixture.add(.yourTurn, id: "s2")
		fixture.store.toggleImportant("s1")
		let store = fixture.restartedStore()
		store.set(.yourTurn, for: try hookEvent("SessionStart", id: "s1"), previous: nil)
		store.set(.yourTurn, for: try hookEvent("SessionStart", id: "s2"), previous: nil)
		#expect(store.sessions["s1"]?.isImportant == true)
		#expect(store.sessions["s2"]?.isImportant == false)
	}

	@Test func hideOfAnUnknownSessionDoesNothing() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.store.hide("nope")
		#expect(fixture.store.hiddenStates.isEmpty)
	}
}

/// The JSON that the VS Code extension sends for a Claude tab, or for no tab.
private func tabFocusJSON(_ title: String?, folders: [String] = ["/work"]) -> Data {
	let tab: Any = title.map { ["title": $0, "folders": folders] } ?? NSNull()
	return try! JSONSerialization.data(withJSONObject: ["hook_event_name": "TabFocus", "tab": tab])
}

@MainActor @Suite struct SessionStoreFocusTests {
	@Test func focusClosesTheNotificationOfTheSession() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn, id: "s1")
		fixture.store.handle(tabFocusJSON("Claude Code"))
		#expect(fixture.log.removed == ["s1"])
		#expect(fixture.store.focusedTab == FocusedTab(title: "Claude Code", folders: ["/work"]))
	}

	@Test(arguments: [("Other title", ["/work"]), ("Claude Code", ["/other"]), ("Claude Code", ["/work/proj"])])
	func focusKeepsTheNotificationsOfOtherSessions(title: String, folders: [String]) throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		try fixture.add(.yourTurn, id: "s1")
		fixture.store.handle(tabFocusJSON(title, folders: folders))
		#expect(fixture.log.removed.isEmpty)
	}

	@Test func focusedSessionGetsNoNotification() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.store.handle(tabFocusJSON("Claude Code"))
		fixture.handle("Stop")
		#expect(fixture.log.added.isEmpty)

		fixture.store.handle(tabFocusJSON(nil))
		#expect(fixture.store.focusedTab == nil)
		fixture.handle("Stop")
		#expect(fixture.log.added.count == 1)
	}

	@Test func tabFocusIsNoClaudeEvent() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.store.handle(tabFocusJSON("Claude Code"))
		#expect(fixture.store.sessions.isEmpty)
		#expect(fixture.setup.lastClaudeEvent == nil)
	}

	@Test(arguments: [
		(nil, "Claude Code"),
		("", "Claude Code"),
		("Fix the login page", "Fix the login page"),
		("1234567890123456789012345", "1234567890123456789012345"),
		("12345678901234567890123456", "123456789012345678901234…"),
		("🛎️ Claude Notification App", "🛎️ Claude Notification …"),
	] as [(String?, String)])
	func labelShortensLikeTheExtension(title: String?, label: String) {
		#expect(FocusedTab.label(of: title) == label)
	}
}
