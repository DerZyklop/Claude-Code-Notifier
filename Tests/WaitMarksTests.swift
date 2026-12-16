import Foundation
import Testing
@testable import ClaudeCodeNotifier

@Suite struct WaitMarksTests {
	/// A time of the week of the tests in UTC, e.g. `("10-23", "15:00")` for Friday 15:00.
	private static func time(_ day: String, _ hour: String) -> Date {
		Bitbucket.date("2026-\(day)T\(hour):00+00:00")!
	}

	private static func text(_ day: String, _ hour: String) -> String { "2026-\(day)T\(hour):00.123456+00:00" }

	/// A pull request of Nils with Rui as reviewer that waits for Rui.
	private static func waiting(id: Int = 12, title: String = "Fix", updated: String = text("10-23", "15:00"),
		reaction: String? = nil) -> [String: Any] {
		["id": id, "title": title, "draft": false, "author": ["display_name": "Nils"], "isMyTurn": false, "updated_on": updated,
			"participants": [["user": ["display_name": "Rui"], "role": "REVIEWER", "participated_on": reaction as Any? ?? NSNull()]]]
	}

	@Test(arguments: [
		("⌛⌛ Fix", "Fix"), ("⌛️ ⌛ Fix", "Fix"), ("⌛ 🚫 Fix", "🚫 Fix"), ("Fix ⌛", "Fix ⌛"), ("Fix", "Fix"),
	])
	func withoutWaitMarks(title: String, result: String) {
		#expect(MorningOverview.withoutWaitMarks(title) == result)
	}

	@Test func withWaitMarksReplacesTheOldMarks() {
		#expect(MorningOverview.withWaitMarks(2, title: "⌛ Fix") == "⌛⌛ Fix")
		#expect(MorningOverview.withWaitMarks(1, title: "🚫 Fix") == "⌛ 🚫 Fix")
		#expect(MorningOverview.withWaitMarks(0, title: "⌛⌛ Fix") == "Fix")
	}

	@Test(arguments: [
		// Monday 10:00 to Tuesday 7:00 is 21 hours.
		(time("10-26", "10:00"), time("10-27", "07:00"), 0),
		(time("10-26", "10:00"), time("10-28", "08:00"), 1),
		(time("10-26", "10:00"), time("10-29", "10:00"), 3),
		// Friday 15:00 to Monday 8:00 has 9 + 8 hours of workdays.
		(time("10-23", "15:00"), time("10-26", "08:00"), 0),
		(time("10-23", "15:00"), time("10-27", "07:00"), 1),
		// The hours of a Saturday do not count.
		(time("10-24", "12:00"), time("10-27", "07:00"), 1),
		(time("10-27", "07:00"), time("10-26", "07:00"), 0),
	])
	func workdaysCountOnlyMondayToFriday(start: Date, now: Date, count: Int) {
		#expect(MorningOverview.workdays(from: start, to: now, calendar: utcCalendar) == count)
	}

	@Test func waitDaysStartAtTheLastChangeOfTheUser() {
		let wednesday = Self.time("10-28", "07:00")
		let days = { (pullRequest: [String: Any]) in
			MorningOverview.waitDays(of: pullRequest, me: "Nils", now: wednesday, calendar: utcCalendar)
		}
		// Friday 9 hours, Monday and Tuesday, Wednesday 7 hours.
		#expect(days(Self.waiting()) == 2)
		// A reaction of the reviewer does not start the count again.
		#expect(days(Self.waiting(reaction: Self.text("10-26", "12:00"))) == 2)
		// The reviewer changed the pull request on Tuesday, after the last change of the user on Friday.
		#expect(days(Self.waiting(updated: Self.text("10-27", "08:00")).merging([MorningOverview.ownChangeKey: Self.text("10-23", "15:00")]) { $1 }) == 2)
		// The user merged the target branch on Tuesday. The last change that counts stays.
		#expect(days(Self.waiting().merging([MorningOverview.ownChangeKey: Self.text("10-27", "08:00")]) { $1 }) == 2)
		#expect(days(Self.waiting(updated: Self.text("10-27", "08:00"))) == 0)
		#expect(days(Self.waiting().merging(["draft": true]) { $1 }) == 0)
		#expect(days(Self.waiting().merging(["isMyTurn": true]) { $1 }) == 0)
		#expect(days(Self.waiting().merging(["author": ["display_name": "Rui"]]) { $1 }) == 0)
		#expect(days(Self.waiting().merging(["participants": [["user": ["display_name": "Rui"], "role": "PARTICIPANT"]]]) { $1 }) == 0)
	}

	/// A fake Bitbucket. It answers a GET of a pull request with `pullRequest`, a GET of its commits with `commits`, a GET
	/// of its activity with `activity`, and a PUT with `status`.
	private static func bitbucket(_ pullRequest: [String: Any] = [:], commits: [[String: Any]] = [],
		activity: [[String: Any]] = [], status: Int = 200) throws -> (Bitbucket, Locked<[URLRequest]>) {
		let requests = Locked<[URLRequest]>([])
		let body = try JSONSerialization.data(withJSONObject: pullRequest)
		let bitbucket = try Bitbucket(remote: "git@bitbucket.org:ws/repo.git",
			environment: [Bitbucket.emailVariable: "me@example.com", Bitbucket.tokenVariable: "token"]) { request in
			requests.update { $0.append(request) }
			if request.httpMethod == "PUT" {
				return (try! JSONSerialization.data(withJSONObject: ["updated_on": "2026-10-28T07:00:05.5+00:00"]), status)
			}
			if request.url!.path.hasSuffix("/commits") { return (bitbucketPage(commits), 200) }
			if request.url!.path.hasSuffix("/activity") { return (bitbucketPage(activity), 200) }
			return (body, 200)
		}
		return (bitbucket, requests)
	}

	private static func commit(_ hash: String, parents: [String]) -> [String: Any] {
		["hash": hash, "parents": parents.map { ["hash": $0] }]
	}

	/// The `updated_on` of the pull request 12 after ``MorningOverview/withCountedChanges(_:last:bitbucket:me:)``, with
	/// its head `new` and the head `old` at the last run.
	private static func counted(updated: String, new: String = "aaa", old: String? = "aaa",
		commits: [[String: Any]] = []) async throws -> (updated: String?, requests: Int) {
		let (bitbucket, requests) = try Self.bitbucket(commits: commits)
		let pullRequest = Self.waiting(updated: updated).merging(["source": ["commit": ["hash": new]]]) { $1 }
		let last = old.map { ["12": MorningOverview.LastChange(updated: Self.text("10-27", "07:00"), counted: Self.text("10-23", "15:00"), head: $0)] }
		let result = await MorningOverview.withCountedChanges([pullRequest], last: last ?? [:], bitbucket: bitbucket, me: "Nils")
		#expect(result.changes["12"] == MorningOverview.LastChange(updated: updated, counted: result.pullRequests[0]["updated_on"] as! String, head: new))
		return (result.pullRequests[0]["updated_on"] as? String, requests.update { $0.count })
	}

	@Test func aRenameOfTheAppIsNoChange() async throws {
		// The same time as at the last run, but with other digits of the second.
		let result = try await Self.counted(updated: "2026-10-27T07:00:00.9+00:00")
		#expect(result.updated == Self.text("10-23", "15:00"))
		#expect(result.requests == 0)
	}

	@Test func aMergeOfTheTargetBranchIsNoChange() async throws {
		let commits = [Self.commit("bbb111", parents: ["aaa111", "dev999"]), Self.commit("aaa111", parents: ["first"])]
		#expect(try await Self.counted(updated: Self.text("10-27", "09:00"), new: "bbb", commits: commits).updated == Self.text("10-23", "15:00"))
	}

	@Test func aNewCommitARebaseAndOtherChangesCount() async throws {
		let new = Self.text("10-27", "09:00")
		let commit = [Self.commit("bbb111", parents: ["aaa111"]), Self.commit("aaa111", parents: ["first"])]
		#expect(try await Self.counted(updated: new, new: "bbb", commits: commit).updated == new)
		// After a rebase, the old head is not in the commits.
		let rebased = [Self.commit("bbb111", parents: ["ccc111", "dev999"]), Self.commit("ccc111", parents: ["first"])]
		#expect(try await Self.counted(updated: new, new: "bbb", commits: rebased).updated == new)
		// The same head, e.g. after a comment.
		let comment = try await Self.counted(updated: new)
		#expect(comment.updated == new)
		#expect(comment.requests == 0)
		#expect(try await Self.counted(updated: new, old: nil).updated == new)
	}

	@Test func aPullRequestOfOthersKeepsItsTime() async throws {
		let (bitbucket, _) = try Self.bitbucket()
		let pullRequest = Self.waiting(updated: Self.text("10-27", "09:00")).merging(["author": ["display_name": "Rui"],
			"source": ["commit": ["hash": "aaa"]]]) { $1 }
		let result = await MorningOverview.withCountedChanges([pullRequest], last: ["12": MorningOverview.LastChange(
			updated: Self.text("10-27", "09:00"), counted: Self.text("10-23", "15:00"), head: "aaa")], bitbucket: bitbucket, me: "Nils")
		#expect(result.pullRequests[0]["updated_on"] as? String == Self.text("10-27", "09:00"))
		#expect(result.changes.isEmpty)
	}

	@Test func onlyACommentOfTheUserStartsTheWait() {
		var pullRequest = Self.waiting()
		pullRequest["newestComments"] = [["user": ["display_name": "Milad"], "created_on": Self.text("10-27", "09:00")],
			["user": ["display_name": "Nils"], "created_on": Self.text("10-26", "09:00")]]
		#expect(MorningOverview.waitStart(of: pullRequest, me: "Nils") == Self.time("10-26", "09:00"))
		pullRequest["newestComments"] = [["user": ["display_name": "Rui"], "created_on": Self.text("10-27", "06:00")]]
		#expect(MorningOverview.waitStart(of: pullRequest, me: "Nils") == Self.time("10-23", "15:00"))
	}

	@Test func theLastOwnChangeIsTheNewestChangeOfTheUserThatIsNoRenameAndNoDescriptionChange() async throws {
		let update = { (author: String, day: String, changes: [String: Any]) -> [String: Any] in
			["update": ["author": ["display_name": author], "date": Self.text(day, "09:00"), "changes": changes]]
		}
		let (bitbucket, requests) = try Self.bitbucket(activity: [
			update("Nils", "10-28", ["title": ["old": "Fix", "new": "⌛ Fix"]]),
			update("Nils", "10-27", ["description": ["old": "a", "new": "b"]]),
			["comment": ["user": ["display_name": "Nils"], "created_on": Self.text("10-27", "12:00")]],
			update("Rui", "10-27", ["description": ["old": "a", "new": "b"]]),
			update("Nils", "10-22", [:]),
			update("Nils", "10-23", ["title": ["old": "Fix", "new": "Fix it"]]),
		])
		#expect(await MorningOverview.lastOwnChange(12, bitbucket: bitbucket, me: "Nils") == Self.text("10-23", "09:00"))
		#expect(requests.update { $0 }.map(\.url?.path) == ["/2.0/repositories/ws/repo/pullrequests/12/activity"])
		#expect(await MorningOverview.lastOwnChange(12, bitbucket: try Self.bitbucket().0, me: "Nils") == nil)
	}

	@Test func aChangeOfTheReviewerDoesNotStartTheCountAgain() async throws {
		let (bitbucket, _) = try Self.bitbucket(["title": "Fix", "reviewers": [["uuid": "{r1}"]]],
			activity: [["update": ["author": ["display_name": "Nils"], "date": Self.text("10-23", "15:00")]]])
		// Rui changed the description on Tuesday.
		let result = await MorningOverview.withWaitMarks(Self.changes([Self.waiting(updated: Self.text("10-27", "08:00"))]),
			bitbucket: bitbucket, me: "Nils", now: Self.time("10-28", "07:00"), calendar: utcCalendar)
		#expect(result.pullRequests[0][MorningOverview.ownChangeKey] as? String == Self.text("10-23", "15:00"))
		#expect(MorningOverview.waitDays(of: result.pullRequests[0], me: "Nils", now: Self.time("10-28", "07:00"), calendar: utcCalendar) == 2)
	}

	/// The input of ``MorningOverview/withWaitMarks(_:bitbucket:me:now:calendar:)`` with a ``MorningOverview/LastChange`` for
	/// each pull request of Nils.
	private static func changes(_ pullRequests: [[String: Any]]) -> MorningOverview.CountedChanges {
		MorningOverview.CountedChanges(pullRequests: pullRequests, changes: Dictionary(uniqueKeysWithValues: pullRequests
			.filter { Bitbucket.isAuthor(of: $0, me: "Nils") }.map { pullRequest in
				(String(pullRequest["id"] as! Int), MorningOverview.LastChange(updated: pullRequest["updated_on"] as! String,
					counted: pullRequest["updated_on"] as! String, head: "aaa"))
			}))
	}

	@Test func theTitlesGetTheirMarksOnBitbucket() async throws {
		let (bitbucket, requests) = try Self.bitbucket(["title": "⌛ Fix", "description": "Text", "close_source_branch": true,
			"reviewers": [["uuid": "{r1}", "display_name": "Rui"]]])
		let pullRequests = [
			Self.waiting(title: "⌛ Fix"),
			Self.waiting(id: 13, title: "Plain", updated: Self.text("10-27", "08:00")),
			Self.waiting(id: 14, title: "⌛ Theirs").merging(["author": ["display_name": "Rui"]]) { $1 },
			// No details, so the turn is not known.
			Self.waiting(id: 15, title: "⌛ Unknown").filter { $0.key != "isMyTurn" },
		]
		let result = await MorningOverview.withWaitMarks(Self.changes(pullRequests), bitbucket: bitbucket, me: "Nils",
			now: Self.time("10-28", "07:00"), calendar: utcCalendar)
		#expect(result.pullRequests.map { $0["title"] as? String } == ["Fix", "Plain", "Theirs", "Unknown"])
		#expect(result.failures.isEmpty)
		#expect(result.changes["12"] == MorningOverview.LastChange(updated: "2026-10-28T07:00:05.5+00:00", counted: Self.text("10-23", "15:00"),
			head: "aaa"))
		#expect(result.changes["13"]?.updated == Self.text("10-27", "08:00"))
		let sent = requests.update { $0 }
		#expect(sent.map(\.httpMethod) == ["GET", "GET", "PUT", "GET"])
		#expect(sent.map(\.url?.path) == ["/2.0/repositories/ws/repo/pullrequests/12/activity", "/2.0/repositories/ws/repo/pullrequests/12",
			"/2.0/repositories/ws/repo/pullrequests/12", "/2.0/repositories/ws/repo/pullrequests/13/activity"])
		let put = try #require(sent.first { $0.httpMethod == "PUT" })
		let data = try #require(put.httpBody)
		let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
		#expect(body["title"] as? String == "⌛⌛ Fix")
		#expect(body["reviewers"] as? [[String: String]] == [["uuid": "{r1}"]])
		#expect(body["description"] as? String == MorningOverview.waitNote + "\n\nText")
		#expect(body["close_source_branch"] as? Bool == true)
		#expect(put.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Basic ") == true)
		// On the next day, Bitbucket gives the time of the rename, but the count goes on from Friday.
		let nextDay = await MorningOverview.withCountedChanges(
			[Self.waiting(title: "⌛⌛ Fix", updated: "2026-10-28T07:00:05.123456+00:00").merging(["source": ["commit": ["hash": "aaa"]]]) { $1 }],
			last: result.changes, bitbucket: bitbucket, me: "Nils")
		#expect(MorningOverview.waitDays(of: nextDay.pullRequests[0], me: "Nils", now: Self.time("10-29", "07:00"), calendar: utcCalendar) == 3)
	}

	@Test func theDescriptionHasTheNoteOnlyOnce() {
		let note = MorningOverview.waitNote
		#expect(MorningOverview.withWaitNote(2, description: "") == note)
		#expect(MorningOverview.withWaitNote(2, description: note + "\n\nText") == note + "\n\nText")
		#expect(MorningOverview.withWaitNote(0, description: note) == "")
		#expect(MorningOverview.withWaitNote(0, description: "Text") == "Text")
	}

	@Test func aPullRequestThatDoesNotWaitLosesItsMarks() async throws {
		let (bitbucket, requests) = try Self.bitbucket(["title": "⌛⌛ Fix", "description": MorningOverview.waitNote + "\n\nText", "reviewers": []])
		let pullRequest = Self.waiting(title: "⌛⌛ Fix").merging(["isMyTurn": true]) { $1 }
		let result = await MorningOverview.withWaitMarks(Self.changes([pullRequest]), bitbucket: bitbucket, me: "Nils",
			now: Self.time("10-28", "07:00"), calendar: utcCalendar)
		let data = try #require(requests.update { $0 }.last?.httpBody)
		let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
		#expect(body["title"] as? String == "Fix")
		#expect(body["description"] as? String == "Text")
		#expect(result.changes["12"]?.updated == "2026-10-28T07:00:05.5+00:00")
	}

	@Test func aRenameWithoutTheReviewersOrWithoutTheScopeFails() async throws {
		for (pullRequest, status) in [(["title": "Fix"], 200), (["title": "Fix", "reviewers": [["display_name": "Rui"]]], 200),
			(["title": "Fix", "reviewers": [["uuid": "{r1}"]]], 403)] as [([String: Any], Int)] {
			let (bitbucket, requests) = try Self.bitbucket(pullRequest, status: status)
			let result = await MorningOverview.withWaitMarks(Self.changes([Self.waiting()]), bitbucket: bitbucket, me: "Nils",
				now: Self.time("10-28", "07:00"), calendar: utcCalendar)
			#expect(result.failures.count == 1)
			#expect(result.failures.first?.hasPrefix("#12: ") == true)
			#expect(result.changes["12"]?.updated == Self.text("10-23", "15:00"))
			#expect(requests.update { $0 }.filter { $0.httpMethod == "PUT" }.count == (status == 403 ? 1 : 0))
		}
	}
}
