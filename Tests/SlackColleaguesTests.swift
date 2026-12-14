import Foundation
import Testing
@testable import ClaudeCodeNotifier

/// Tuesday, 2026-10-20, 11:00 UTC, in the core hours.
private let start = Date(timeIntervalSince1970: 1_792_494_000)

private func match(_ minute: Double, user: String, text: String) -> [String: Any] {
	["ts": String(format: "%.6f", start.timeIntervalSince1970 + minute * 60), "user": user, "channel": ["id": "C1", "name": "dev"], "text": text,
		"permalink": "https://x.slack.com/archives/C1/p\(Int(minute))"]
}

/// A workspace in which a person waited 30 minutes for the reply of Milad. It notes the query of each search, and it
/// answers with HTTP 500 from the search `failsFrom` on.
private func workspace(_ queries: Locked<[String]>, failsFrom: Int = .max) -> Slack {
	Slack(token: "t") { request in
		let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
		let count = queries.update { all -> Int in
			all.append(components.queryItems?.first { $0.name == "query" }?.value ?? "")
			return all.count
		}
		guard count < failsFrom else { return (Data(), 500) }
		let matches = [match(40, user: "U2", text: "Yes, I look at it now."), match(10, user: "U1", text: "<@U2> can you look at my PR, please?")]
		return (try! JSONSerialization.data(withJSONObject: ["ok": true, "messages": ["matches": matches, "paging": ["pages": 1]]]), 200)
	}
}

@MainActor @Suite struct SlackColleaguesTests {
	private let users = ["U1": Slack.User(name: "Nils", isBot: false), "U2": Slack.User(name: "Milad M", isBot: false),
		"U3": Slack.User(name: "milad.bot", isBot: true), "U4": Slack.User(name: "Miladina", isBot: false)]

	private func folder() throws -> URL {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SlackColleaguesTests-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		return folder
	}

	@Test func aFirstNameFindsTheActivePerson() {
		#expect(SlackColleagues.userID(of: "Milad", in: users) == "U2")
		#expect(SlackColleagues.userID(of: "Mui", in: users) == nil)
		// The full name counts too, and an account that is not active does not.
		let others = ["U5": Slack.User(name: "mm", isBot: false, realName: "Mui Li"), "U1": Slack.User(name: "Mui", isBot: false, isDeleted: true)]
		#expect(SlackColleagues.userID(of: "Mui", in: others) == "U5")
	}

	@Test func anotherPersonHasNoSearchForReactions() {
		#expect(SlackReplies.queries(for: "U1", isSelf: true) == ["with:<@U1> is:thread", "<@U1>", "to:me", "from:<@U1>", "hasmy:reaction"])
		#expect(SlackReplies.queries(for: "U2", isSelf: false) == ["with:<@U2> is:thread", "<@U2>", "in:<@U2>", "from:<@U2>"])
	}

	@Test func aReadRecordsTheWaitsForAColleagueOneTimeInAnHour() async throws {
		let folder = try folder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let queries = Locked<[String]>([])
		let slack = workspace(queries)
		let defaults = MemoryDefaults()
		let time = Locked(start.addingTimeInterval(2 * 3600))
		let store = SlackColleagues(folder: folder, pause: 0, defaults: defaults, now: { time.update { $0 } }, calendar: utcCalendar)
		#expect(store.note(for: "Milad")?.text == "Not read yet")
		#expect(store.note(for: "Milad", slackFailure: "Slack answered with HTTP 500.")?.text == "No Slack update")
		store.update(slack, users: users)
		#expect(store.running != nil)
		await store.running?.value
		// Only Milad is in the workspace. A person waited 30 minutes for the reply. The history has 12 parts with 4 searches each.
		#expect(store.times["Milad"]?.all == [1800])
		#expect(store.times["Mui"]?.all == [])
		#expect(queries.update { $0 }.allSatisfy { $0.contains("<@U2>") })
		#expect(queries.update { $0.count } == 48)
		#expect(SlackResponseTime.read(try #require(store.file(of: "Milad"))).count == 1)
		// A colleague with the full history has no note. The others are not in the workspace.
		#expect(store.isFilled("Milad"))
		#expect(store.note(for: "Milad", slackFailure: "x") == nil)
		#expect(store.states == ["Masoud": .noPerson, "Mui": .noPerson])
		#expect(store.note(for: "Mui")?.text == "Not found in Slack")
		// The next read comes an hour after the end of the last one, and it reads only the last days.
		time.update { $0 += 3599 }
		store.update(slack, users: users)
		#expect(store.running == nil)
		time.update { $0 += 1 }
		store.update(slack, users: users)
		await store.running?.value
		#expect(queries.update { $0.count } == 52)
		#expect(store.times["Milad"]?.all == [1800])
		// A failure names its reason, and the waits stay.
		time.update { $0 += 3600 }
		store.update(Slack(token: "t") { _ in (Data(), 500) }, users: users)
		await store.running?.value
		#expect(store.note(for: "Milad")?.text == "Read failed")
		#expect(store.note(for: "Milad")?.tooltip == "Slack answered with HTTP 500. The app tries again after one hour.")
		#expect(store.times["Milad"]?.all == [1800])
		// A new store reads the file.
		#expect(SlackColleagues(folder: folder, defaults: defaults, calendar: utcCalendar).times["Milad"]?.all == [1800])
	}

	@Test func aReadGoesOnWhereTheLastOneStopped() async throws {
		let folder = try folder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let defaults = MemoryDefaults()
		let time = Locked(start.addingTimeInterval(2 * 3600))
		// The third part of the history fails.
		let first = SlackColleagues(folder: folder, pause: 0, defaults: defaults, now: { time.update { $0 } }, calendar: utcCalendar)
		first.update(workspace(Locked([]), failsFrom: 10), users: users)
		await first.running?.value
		#expect(first.note(for: "Milad")?.text == "Read failed")
		#expect(first.daysRead("Milad") == 122)
		#expect(first.times["Milad"]?.all == [1800])
		// After a start of the app, the store knows the two parts.
		let queries = Locked<[String]>([])
		let second = SlackColleagues(folder: folder, pause: 0, defaults: defaults, now: { time.update { $0 } }, calendar: utcCalendar)
		#expect(second.note(for: "Milad")?.text == "History 122/730 d")
		second.update(workspace(queries), users: users)
		#expect(second.running == nil)
		time.update { $0 += 3600 }
		second.update(workspace(queries), users: users)
		await second.running?.value
		// The last days, then the 10 other parts.
		#expect(queries.update { $0.count } == 44)
		#expect(second.isFilled("Milad"))
		#expect(second.note(for: "Milad") == nil)
		#expect(second.times["Milad"]?.all == [1800])
	}

	@Test func aFileThatTheStoreCannotReadStartsTheHistoryAgain() throws {
		let folder = try folder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let defaults = MemoryDefaults()
		defaults.set(["Milad": 1.0], forKey: SlackColleagues.completeKey)
		defaults.set(["Milad": 2.0], forKey: SlackColleagues.goalKey)
		try Data("no JSON".utf8).write(to: folder.appendingPathComponent("slack-response-times-milad.json"))
		let store = SlackColleagues(folder: folder, defaults: defaults, calendar: utcCalendar)
		#expect(!store.isFilled("Milad"))
		#expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("slack-response-times-milad.broken.json").path))
	}
}
