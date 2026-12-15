import Foundation
import Testing
@testable import ClaudeCodeNotifier

@Suite struct SentryTests {
	private static let page = "https://my-org.sentry.io/issues/?groupStatsPeriod=auto&project=5187494"
		+ "&query=is%3Aunresolved%20assigned%3A%5Bme%2Cmy_teams%2Cnone%2C%23frontend%5D&referrer=issue-list&sort=recommended&statsPeriod=90d"
	private static let environment = [Sentry.urlVariable: page, Sentry.tokenVariable: "sentry-token"]

	/// A Sentry that answers each request with `answer`, and the requests that it got.
	private static func sentry(_ answer: @escaping @Sendable (URLRequest) -> Sentry.Answer) throws -> (Sentry, Locked<[URLRequest]>) {
		let requests = Locked<[URLRequest]>([])
		let sentry = try Sentry(environment: environment) { request in
			requests.update { $0.append(request) }
			return answer(request)
		}
		return (sentry, requests)
	}

	@Test func theRequestHasOnlyTheFilterOfThePage() throws {
		let api = try #require(Sentry.api(of: URL(string: Self.page)!))
		let components = try #require(URLComponents(url: api, resolvingAgainstBaseURL: false))
		#expect(components.host == "my-org.sentry.io")
		#expect(components.path == "/api/0/organizations/my-org/issues/")
		let query = (components.queryItems ?? []).map { "\($0.name)=\($0.value ?? "")" }
		#expect(query == ["project=5187494", "query=is:unresolved assigned:[me,my_teams,none,#frontend]", "statsPeriod=90d", "sort=freq", "limit=5"])
		// The `#` of a team must not start the fragment of the URL.
		#expect(api.fragment == nil)
	}

	@Test(arguments: [
		("https://sentry.example.com/organizations/acme/issues/?query=is%3Aunresolved", "https://sentry.example.com/api/0/organizations/acme/issues/?query=is:unresolved&sort=freq&limit=5"),
		("https://sentry.example.com/issues/", nil),
		("http://my-org.sentry.io/issues/", nil),
		("https://my.org.sentry.io/issues/", nil),
		("https://sentry.io/issues/", nil),
	] as [(String, String?)])
	func theOrganizationOfAPage(page: String, api: String?) throws {
		let url = try #require(URL(string: page))
		#expect(Sentry.api(of: url)?.absoluteString.removingPercentEncoding == api)
	}

	@Test func thePageOfTheBrowserHasTheOrderOfTheCard() throws {
		let (sentry, _) = try Self.sentry { _ in Sentry.Answer(status: 200) }
		let items = URLComponents(url: sentry.page, resolvingAgainstBaseURL: false)?.queryItems ?? []
		#expect(items.filter { $0.name == "sort" }.map(\.value) == ["freq"])
		#expect(items.first { $0.name == "query" }?.value == "is:unresolved assigned:[me,my_teams,none,#frontend]")
		#expect(sentry.page.fragment == nil)
	}

	@Test func theCountIsTheHitsHeaderAndTheTokenGoesInTheHeader() async throws {
		let (sentry, requests) = try Self.sentry { _ in Sentry.Answer(status: 200, hits: "12", maxHits: "1000") }
		#expect(try await sentry.issues() == Sentry.List(count: .init(issues: 12), feedbackCount: 12))
		let request = try #require(requests.update { $0.first })
		#expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sentry-token")
		#expect(request.url?.absoluteString.contains("sentry-token") == false)
	}

	@Test func aCountAtTheLimitOfSentryIsCut() async throws {
		let (sentry, _) = try Self.sentry { _ in Sentry.Answer(status: 200, hits: "1000", maxHits: "1000") }
		let count = try await sentry.issues().count
		#expect(count == Sentry.Count(issues: 1000, isCut: true))
		#expect(count.text == "1000+ issues")
	}

	@Test func theIssuesComeFromTheBodyWithLinksOnTheHostOfTheFilter() async throws {
		let body = #"""
			[{"id": "101", "shortId": "FRONTEND-1A", "title": "TypeError: x is undefined", "permalink": "https://evil.example.com/issues/101/",
			  "count": "1234", "userCount": 3, "level": "warning"},
			 {"id": "102", "shortId": "FRONTEND-1B", "title": ""},
			 {"id": "../x", "title": "No valid ID"},
			 {"title": "No ID"}]
			"""#
		let (sentry, _) = try Self.sentry { _ in Sentry.Answer(data: Data(body.utf8), status: 200, hits: "2") }
		let list = try await sentry.issues()
		// Without a message of a user, a feedback has the title of its issue.
		#expect(list.feedback.map(\.title) == ["TypeError: x is undefined", "FRONTEND-1B"])
		let issues = list.issues
		#expect(issues.map(\.title) == ["TypeError: x is undefined", "FRONTEND-1B"])
		#expect(issues.map(\.url.absoluteString) == ["https://my-org.sentry.io/issues/101/", "https://my-org.sentry.io/issues/102/"])
		#expect(issues.map(\.shortID) == ["FRONTEND-1A", "FRONTEND-1B"])
		#expect(issues.map(\.level) == [.warning, .other])
		#expect(issues.map(\.events) == [1234, nil])
		#expect(issues.map(\.users) == [3, nil])
	}

	@Test func theFeedbackRequestHasTheProjectOfThePageAndItsOwnQuery() throws {
		let api = try #require(Sentry.feedbackAPI(of: URL(string: Self.page)!))
		let components = try #require(URLComponents(url: api, resolvingAgainstBaseURL: false))
		#expect(components.path == "/api/0/organizations/my-org/issues/")
		let query = (components.queryItems ?? []).map { "\($0.name)=\($0.value ?? "")" }
		#expect(query == ["project=5187494", "query=issue.category:feedback is:unresolved", "sort=new", "limit=3"])
	}

	@Test func theFeedbackOfUsersComesFromASecondRequest() async throws {
		let feedback = #"""
			[{"id": "201", "shortId": "FRONTEND-2A", "title": "User Feedback", "metadata": {"message": " The button\ndoes nothing "},
			  "count": "1", "userCount": 1, "level": "info"},
			 {"id": "202", "title": "User Feedback"}, {"id": "203", "title": "c"}, {"id": "204", "title": "d"}]
			"""#
		let (sentry, requests) = try Self.sentry { request in
			let isFeedback = request.url?.absoluteString.contains("feedback") == true
			return Sentry.Answer(data: Data((isFeedback ? feedback : #"[{"id": "101", "title": "Boom"}]"#).utf8), status: 200, hits: isFeedback ? "4" : "12")
		}
		let list = try await sentry.issues()
		#expect(requests.update { $0.count } == 2)
		#expect(list.issues.map(\.id) == ["101"])
		#expect(list.feedback.map(\.title) == ["The button does nothing", "User Feedback", "c"])
		#expect(list.feedback.map(\.url.absoluteString).first == "https://my-org.sentry.io/issues/201/")
		#expect(list.feedback.allSatisfy { $0.isFeedback && $0.events == nil && $0.users == nil })
		#expect(list.feedback[0].kindName == "Feedback" && list.issues[0].kindName == "Other")
		// The feedback is above the issues, and the header names its count.
		#expect(list.rows.map(\.id) == ["201", "202", "203", "101"])
		// The count is the count of all feedback, also of the feedback without a row.
		#expect(list.text == "12 issues · 4 feedback")
		#expect(Sentry.List(count: .init(issues: 12)).text == "12 issues · 0 feedback")
		#expect(SentryCard.moreText(of: list) == "11 more in Sentry")
		#expect(SentryCard.parts(of: .list(list)).filter(\.isRow).count == 4)
		#expect(SentryCard.found(list, query: "button").filter(\.isRow).count == 1)
	}

	@Test func theCardListsAtMostFiveIssues() async throws {
		let body = "[" + (1...8).map { #"{"id": "\#($0)", "title": "Issue \#($0)"}"# }.joined(separator: ",") + "]"
		let (sentry, _) = try Self.sentry { _ in Sentry.Answer(data: Data(body.utf8), status: 200, hits: "8") }
		#expect(try await sentry.issues().issues.map(\.id) == ["1", "2", "3", "4", "5"])
	}

	@Test(arguments: [("fatal", Sentry.Level.error), ("error", .error), ("warning", .warning), ("info", .info), ("debug", .other), (nil, .other)] as [(String?, Sentry.Level)])
	func theLevelOfAnIssue(name: String?, level: Sentry.Level) {
		#expect(Sentry.Level(name) == level)
	}

	@Test func theTextOfACount() {
		#expect(Sentry.Count(issues: 0).text == "0 issues")
		#expect(Sentry.Count(issues: 1).text == "1 issue")
		#expect(Sentry.Count(issues: 12).text == "12 issues")
	}

	@Test func aFailureNamesItsReason() async throws {
		let (refused, _) = try Self.sentry { _ in Sentry.Answer(status: 403) }
		await #expect { try await refused.issues() } throws: {
			($0 as? Sentry.Failure)?.description == "HTTP 403: SENTRY_AUTH_TOKEN needs the scope event:read."
		}
		let (silent, _) = try Self.sentry { _ in Sentry.Answer(status: 200) }
		await #expect { try await silent.issues() } throws: { ($0 as? Sentry.Failure)?.description == "Sentry gave no count." }
		let (broken, _) = try Self.sentry { _ in Sentry.Answer(data: Data(#"[{"id": "1"}]"#.utf8), status: 200) }
		await #expect(throws: Sentry.Failure.self) { try await broken.issues() }
	}

	@Test func anEmptyListWithoutACountHasNoIssues() async throws {
		let (empty, _) = try Self.sentry { _ in Sentry.Answer(data: Data("[]".utf8), status: 200) }
		#expect(try await empty.issues() == Sentry.List(count: Sentry.Count(issues: 0)))
	}

	@Test func aShortNetworkErrorGetsASecondTry() async throws {
		let tries = Locked(0)
		let sentry = try Sentry(environment: Self.environment) { _ in
			if tries.update({ count in count += 1; return count }) == 1 { throw URLError(.networkConnectionLost) }
			return Sentry.Answer(status: 200, hits: "3")
		}
		#expect(try await sentry.issues().count == Sentry.Count(issues: 3))
	}

	@Test func theEnvironmentNeedsTheFilterAndTheToken() {
		#expect(throws: Sentry.Failure.self) { try Sentry(environment: [Sentry.tokenVariable: "t"]) { _ in Sentry.Answer(status: 200) } }
		#expect { try Sentry(environment: [Sentry.urlVariable: Self.page]) { _ in Sentry.Answer(status: 200) } } throws: {
			($0 as? Sentry.Failure)?.description == "SENTRY_AUTH_TOKEN is not set in the login shell."
		}
		#expect { try Sentry(environment: [Sentry.urlVariable: "nonsense", Sentry.tokenVariable: "t"]) { _ in Sentry.Answer(status: 200) } } throws: {
			($0 as? Sentry.Failure)?.description == "The URL of the issue list is no URL of a Sentry issue list."
		}
	}
}

@MainActor
@Suite struct SentryIssuesTests {
	private static let page = "https://my-org.sentry.io/issues/?query=is%3Aunresolved"

	private static func issues(_ answer: Sentry.Answer) -> SentryIssues {
		SentryIssues(client: { try Sentry(environment: [Sentry.urlVariable: page, Sentry.tokenVariable: "t"]) { _ in answer } })
	}

	private static func list(_ count: Int, shown: Int, isCut: Bool = false) -> Sentry.List {
		Sentry.List(count: .init(issues: count, isCut: isCut), issues: (0..<shown).map {
			Sentry.Issue(id: "\($0)", title: "Issue \($0)", url: URL(string: "https://my-org.sentry.io/issues/\($0)/")!)
		})
	}

	@Test func theStoreHasTheListAndThePage() async {
		let issues = Self.issues(Sentry.Answer(data: Data(#"[{"id": "7", "title": "Boom"}]"#.utf8), status: 200, hits: "12"))
		#expect(issues.state == .loading)
		await issues.refresh()
		guard case .list(let list) = issues.state else {
			Issue.record("No list")
			return
		}
		#expect(list.count.text == "12 issues")
		#expect(list.issues.map(\.title) == ["Boom"])
		// The browser lists the issues in the order of the card.
		#expect(issues.page?.absoluteString.removingPercentEncoding == "https://my-org.sentry.io/issues/?query=is:unresolved&sort=freq")
	}

	@Test func theURLOfTheSetupWindowWinsOverTheVariable() {
		let login = [Sentry.urlVariable: "https://old.sentry.io/issues/", Sentry.tokenVariable: "t"]
		#expect(Sentry.environment(login, setting: " \(Self.page)\n") == [Sentry.urlVariable: Self.page, Sentry.tokenVariable: "t"])
		#expect(Sentry.environment(login, setting: nil) == login)
		#expect(Sentry.environment(login, setting: " ") == login)
	}

	@Test func withoutAFilterTheCardNamesTheSetupWindow() async {
		let issues = SentryIssues(client: { try Sentry(environment: [:]) { _ in Sentry.Answer(status: 200) } })
		await issues.refresh()
		#expect(issues.state == .failure("No issue list is set. Open »Setup …« in the menu, then enter the URL in the tab »Sentry«."))
		#expect(issues.page == nil)
	}

	@Test func aFailureShowsInTheCard() async {
		let issues = Self.issues(Sentry.Answer(status: 401))
		await issues.refresh()
		#expect(issues.state == .failure("HTTP 401: SENTRY_AUTH_TOKEN is wrong or expired."))
	}

	@Test func theMenuUpdatesOnlyAnOldList() async {
		let now = Locked(Date(timeIntervalSince1970: 1_000))
		let calls = Locked(0)
		let issues = SentryIssues(client: {
			calls.update { $0 += 1 }
			return try Sentry(environment: [Sentry.urlVariable: Self.page, Sentry.tokenVariable: "t"]) { _ in Sentry.Answer(status: 200, hits: "1") }
		}, now: { now.update { $0 } })
		await issues.refresh()
		issues.refreshIfStale()
		await Task.yield()
		#expect(calls.update { $0 } == 1)
		#expect(issues.updated == Date(timeIntervalSince1970: 1_000))
	}

	/// A store whose list has one error and one warning. `lastSeen` is the time of the newest event of the error.
	private static func silenceFixture(defaults: UserDefaults, lastSeen: Locked<String>, time: Locked<Date>) -> SentryIssues {
		SentryIssues(client: {
			try Sentry(environment: [Sentry.urlVariable: page, Sentry.tokenVariable: "t"]) { request in
				if request.url == Sentry.feedbackAPI(of: URL(string: page)!) { return Sentry.Answer(data: Data("[]".utf8), status: 200) }
				let body = #"[{"id": "1", "title": "Boom", "level": "error", "lastSeen": "\#(lastSeen.update { $0 })"}, {"id": "2", "title": "Hm", "level": "warning"}]"#
				return Sentry.Answer(data: Data(body.utf8), status: 200, hits: "2")
			}
		}, defaults: defaults, now: { time.update { $0 } })
	}

	private static func shown(_ issues: SentryIssues) -> [Sentry.Issue] {
		if case .list(let list) = issues.state { list.issues } else { [] }
	}

	@Test func aSilentIssueDoesNotCountForTheDotUntilItsSilenceEnds() async throws {
		let (defaults, lastSeen, time) = (MemoryDefaults(), Locked("a"), Locked(Date(timeIntervalSince1970: 1_000)))
		let issues = Self.silenceFixture(defaults: defaults, lastSeen: lastSeen, time: time)
		await issues.refresh()
		let error = try #require(Self.shown(issues).first)
		#expect(issues.mostUrgent == .error)
		issues.silence(error, for: 900)
		#expect(issues.silenceEnd(of: error) == Date(timeIntervalSince1970: 1_900))
		#expect(issues.mostUrgent == .warning)
		// A new event does not end a silence with a time.
		lastSeen.update { $0 = "b" }
		await issues.refresh()
		#expect(issues.silenceEnd(of: try #require(Self.shown(issues).first)) != nil)
		// The silence stays when the app restarts.
		let later = Self.silenceFixture(defaults: defaults, lastSeen: lastSeen, time: time)
		#expect(later.silences.count == 1)
		time.update { $0 += 900 }
		#expect(issues.silenceEnd(of: error) == nil)
		#expect(issues.mostUrgent == .error)
		#expect(Self.silenceFixture(defaults: defaults, lastSeen: lastSeen, time: time).silences.isEmpty)
	}

	@Test func aSilenceWithoutATimeEndsWithANewEvent() async throws {
		let (defaults, lastSeen, time) = (MemoryDefaults(), Locked("a"), Locked(Date(timeIntervalSince1970: 1_000)))
		let issues = Self.silenceFixture(defaults: defaults, lastSeen: lastSeen, time: time)
		await issues.refresh()
		let target = issues.silenceTarget(for: try #require(Self.shown(issues).first))
		#expect(target.kind == .sentry)
		target.silence(.infinity)
		await issues.refresh()
		#expect(issues.silenceEnd(of: try #require(Self.shown(issues).first)) == .distantFuture)
		#expect(issues.mostUrgent == .warning)
		lastSeen.update { $0 = "b" }
		await issues.refresh()
		#expect(issues.silences.isEmpty)
		#expect(defaults.object(forKey: SettingsKey.sentrySilences) == nil)
		#expect(issues.mostUrgent == .error)
	}

	@Test func theChoicesOfAnIssueSilenceItAndEndTheSilence() async throws {
		let issues = Self.silenceFixture(defaults: MemoryDefaults(), lastSeen: Locked("a"), time: Locked(Date()))
		await issues.refresh()
		let issue = try #require(Self.shown(issues).first)
		let silenceMenu = SilenceMenu()
		var choices = silenceMenu.menu(for: issues.silenceTarget(for: issue))
		#expect(choices.items.map(\.title) == ["Silence This Issue", "For 3 Minutes", "For 15 Minutes", "For 30 Minutes", "For 1 Hour",
			"Until 09:00", "Next Monday at 09:00", "Until It Has New Events"])
		silenceMenu.choose(try #require(choices.items.first { $0.title == "For 15 Minutes" }))
		#expect(issues.silenceEnd(of: issue) != nil)
		choices = silenceMenu.menu(for: issues.silenceTarget(for: issue))
		silenceMenu.choose(try #require(choices.items.first { $0.title == "End Silence" }))
		#expect(issues.silenceEnd(of: issue) == nil)
	}

	@Test func theLastLineNamesTheIssuesThatTheCardDoesNotShow() {
		#expect(SentryCard.moreText(of: Self.list(12, shown: 5)) == "7 more in Sentry")
		#expect(SentryCard.moreText(of: Self.list(1000, shown: 5, isCut: true)) == "995+ more in Sentry")
		#expect(SentryCard.moreText(of: Self.list(5, shown: 5)) == nil)
		#expect(SentryCard.moreText(of: Self.list(0, shown: 0)) == nil)
	}

	@Test func theCardHasOnePartForEachIssueAndForTheRest() {
		typealias Part = SentryCard.Part
		#expect(SentryCard.parts(of: .loading) == [Part(content: .header), Part(content: .text("Loading …"), isLast: true)])
		#expect(SentryCard.parts(of: .failure("x")) == [Part(content: .header), Part(content: .failure("x"), isLast: true)])
		#expect(SentryCard.parts(of: .list(Self.list(0, shown: 0))).last == Part(content: .text(SentryCard.noIssues), isLast: true))
		let list = Self.list(12, shown: 2)
		#expect(SentryCard.parts(of: .list(list)) == [
			Part(content: .header), Part(content: .row(list.issues[0])), Part(content: .row(list.issues[1]), hasDivider: true),
			Part(content: .more("10 more in Sentry"), isLast: true),
		])
	}

	@Test func theFoldRowShowsTheSilentIssuesAtTheirPlaces() {
		typealias Part = SentryCard.Part
		let list = Self.list(12, shown: 4)
		let isSilent = { (issue: Sentry.Issue) in ["1", "3"].contains(issue.id) }
		#expect(SentryCard.parts(of: .list(list), isSilent: isSilent) == [
			Part(content: .header), Part(content: .row(list.issues[0])), Part(content: .row(list.issues[2]), hasDivider: true),
			Part(content: .fold(2)), Part(content: .more("8 more in Sentry"), isLast: true),
		])
		#expect(SentryCard.parts(of: .list(list), isExpanded: true, isSilent: isSilent) == [
			Part(content: .header), Part(content: .row(list.issues[0])), Part(content: .row(list.issues[1]), hasDivider: true),
			Part(content: .row(list.issues[2]), hasDivider: true), Part(content: .row(list.issues[3]), hasDivider: true),
			Part(content: .fold(2)), Part(content: .more("8 more in Sentry"), isLast: true),
		])
		// A card with only silent issues says that it has none. Its fold row is its last part.
		let few = Self.list(2, shown: 2)
		#expect(SentryCard.parts(of: .list(few)) { _ in true } == [
			Part(content: .header), Part(content: .text(SentryCard.noIssues)), Part(content: .fold(2), isLast: true),
		])
		// A card without a silent issue has no fold row.
		#expect(SentryCard.parts(of: .list(list), isExpanded: true).filter(\.isFold).isEmpty)
		#expect(SentryCard.foldText(2) == "2 silent")
		#expect(Part(content: .fold(2)).isFold && !Part(content: .fold(2)).isRow)
		#expect(Part(content: .row(list.issues[0])).isRow)
	}

	@Test func aRowNamesTheEventsAndTheUsers() {
		#expect(SentryCard.eventsText(1234) == "1.2k events")
		#expect(SentryCard.eventsText(1) == "1 event")
		#expect(SentryCard.usersText(3) == "3 users")
		#expect(SentryCard.usersText(1) == "1 user")
		// The column of a count is as wide as its longest text.
		#expect(SentryCard.short(SentryRow.widestCount) == "999k")
	}

	@Test(arguments: [(0, "0"), (950, "950"), (1000, "1k"), (1290, "1.2k"), (35_900, "35k"), (2_400_000, "2.4M")])
	func aCountInAFewCharacters(count: Int, text: String) {
		#expect(SentryCard.short(count) == text)
	}

	@Test func theTooltipOfAnIssueHasItsID() {
		var issue = Self.list(1, shown: 1).issues[0]
		#expect(SentryCard.tooltip(of: issue) == "Issue 0")
		issue.shortID = "FRONTEND-1A"
		#expect(SentryCard.tooltip(of: issue) == "FRONTEND-1A: Issue 0")
	}
}
