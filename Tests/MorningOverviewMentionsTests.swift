import Foundation
import Testing
@testable import ClaudeCodeNotifier

@Suite struct MorningOverviewMentionTests {
	private static let me = ReportFixture.accountID
	/// Midnight of the Tuesday of the tests, in UTC.
	private static let midnight = tuesdayMorning.addingTimeInterval(-7 * 60 * 60)

	@Test func aCommentOfAColleagueThatNamesTheUserIsAMention() {
		let comment = ReportFixture.mentionComment(2, by: "Rui", at: "06:30")
		#expect(MorningOverview.mention(in: comment, pullRequest: 30, me: Self.me, since: Self.midnight) == MorningOverview.Mention(
			pullRequest: 30, author: "Rui", time: tuesdayMorning.addingTimeInterval(-30 * 60), text: #"Can you check \<app-list> here?"#,
			url: "https://bb/30#comment-2"))
	}

	@Test func aMentionInOnlyTheMarkdownOrOnlyTheHTMLCounts() {
		let comment = ReportFixture.mentionComment(2, by: "Rui", at: "06:30")
		let content = comment["content"] as! [String: String]
		for key in ["raw", "html"] {
			let one = comment.merging(["content": [key: content[key]!]]) { $1 }
			#expect(MorningOverview.mention(in: one, pullRequest: 30, me: Self.me, since: Self.midnight)?.url == "https://bb/30#comment-2", "\(key)")
		}
	}

	@Test(arguments: [
		("an app", ReportFixture.mentionComment(1, by: "Pipeline", type: "app_user", at: "06:30")),
		("the user", ReportFixture.mentionComment(1, by: "Nils", account: ReportFixture.accountID, at: "06:30")),
		("before the start", ReportFixture.mentionComment(1, by: "Rui", at: "06:30").merging(["created_on": "2026-10-26T23:59:59.000000+00:00"]) { $1 }),
		("deleted", ReportFixture.mentionComment(1, by: "Rui", at: "06:30").merging(["deleted": true]) { $1 }),
		("another user", ReportFixture.mentionComment(1, by: "Rui", at: "06:30").merging(["content": ["raw": "@{557058:other} and @Nils",
			"html": "<span class=\"ap-mention\" data-atlassian-id=\"557058:other\">@Milad</span> and @Nils"]]) { $1 }),
		("no link", ReportFixture.mentionComment(1, by: "Rui", at: "06:30").merging(["links": [String: Any]()]) { $1 }),
	] as [(String, [String: Any])])
	func otherCommentsAreNoMention(reason: String, comment: [String: Any]) {
		#expect(MorningOverview.mention(in: comment, pullRequest: 30, me: Self.me, since: Self.midnight) == nil, "\(reason)")
	}

	@Test func theTextOfAMentionIsOnePlainLineWithoutTheNameOfTheUserAtItsStart() {
		let mine = "<span class=\"ap-mention ap-mention-me\" data-atlassian-id=\"\(Self.me)\">@Nils P&amp;S</span>"
		let other = "<span class=\"ap-mention\" data-atlassian-id=\"557058:other\">@Milad</span>"
		let html = "<p>\(mine), please ask \(other)</p>\n<ul>\n<li>about <a href=\"https://x.io/a_b\">the plan</a></li>\n</ul>\n"
			+ "<p><img alt=\"\" src=\"https://x.io/a.png\"> and \(mine) again &#39;now&#x27;</p>"
		#expect(MorningOverview.mentionText(html: html, me: Self.me) == #"please ask @Milad about the plan and @Nils P\&S again 'now'"#)
		// A comment with only the mention keeps it.
		#expect(MorningOverview.mentionText(html: "<p>\(mine)</p>", me: Self.me) == #"@Nils P\&S"#)
		#expect(MorningOverview.mentionText(html: "", me: Self.me) == "")
	}

	@Test func theTextOfAMentionIsCutBeforeTheMarkupGetsItsBackslashes() {
		let text = MorningOverview.mentionText(html: "<p>" + String(repeating: "*", count: 300) + "</p>", me: Self.me)
		#expect(text == String(repeating: #"\*"#, count: MorningOverview.mentionTextLimit) + "…")
	}

	@Test(arguments: [
		("Use <ng-container> and *ngIf", #"Use \<ng-container> and \*ngIf"#),
		("50 %% of [[notes]] cost $5 & `a_b` #dev ~~x~~", ##"50 \%\% of \[\[notes\]\] cost \$5 \& \`a\_b\` \#dev \~\~x\~\~"##),
		(#"a\b"#, #"a\\b"#),
		// A URL stays a link.
		("See https://x.io/a_b?c=1&d=%20#e_f, and _this_", #"See https://x.io/a_b?c=1&d=%20#e_f, and \_this\_"#),
		("plain text: a -> b (ok)", "plain text: a -> b (ok)"),
	])
	func markupCharactersGetABackslash(text: String, expected: String) {
		#expect(MorningOverview.withoutMarkup(text) == expected)
	}

	@Test(arguments: [
		// Tuesday: yesterday.
		(0, "2026-10-26 00:00"),
		// Monday, Sunday and Saturday: Friday, so that the weekend is in the time.
		(-1, "2026-10-23 00:00"), (-2, "2026-10-23 00:00"), (-3, "2026-10-23 00:00"),
		// Friday, late in the evening: Thursday.
		(-4 + 0.7, "2026-10-22 00:00"),
	])
	func theMentionsStartAtMidnightOfTheLastDayOfTheSchedule(days: Double, start: String) throws {
		let now = tuesdayMorning.addingTimeInterval(days * 24 * 60 * 60)
		let expected = try #require(Report.timestampFormatter(utcCalendar).date(from: start))
		#expect(MorningOverview.mentionsStart(now: now, calendar: utcCalendar, weekdays: [2, 3, 4, 5, 6]) == expected)
	}

	@Test func theMentionsStartYesterdayWithoutADayInTheSchedule() throws {
		let monday = tuesdayMorning.addingTimeInterval(-24 * 60 * 60)
		let sunday = try #require(Report.timestampFormatter(utcCalendar).date(from: "2026-10-25 00:00"))
		#expect(MorningOverview.mentionsStart(now: monday, calendar: utcCalendar, weekdays: []) == sunday)
		// A schedule with only this weekday: the same day of the week before.
		#expect(MorningOverview.mentionsStart(now: monday, calendar: utcCalendar, weekdays: [2]) == sunday.addingTimeInterval(-6 * 24 * 60 * 60))
	}

	@Test(arguments: [
		// The overview of Friday is the newest one, e.g. after a Monday without a run: Friday.
		("2026-10-23 06:00", "2026-10-23 00:00"),
		// The overview of yesterday: yesterday, as without it.
		("2026-10-26 06:00", "2026-10-26 00:00"),
		("2026-10-26 00:00", "2026-10-26 00:00"),
	])
	func theMentionsStartAtTheDayOfTheLastOverviewAfterADayWithoutOne(lastOverview: String, start: String) throws {
		let time = Report.timestampFormatter(utcCalendar)
		let last = try #require(time.date(from: lastOverview))
		let expected = try #require(time.date(from: start))
		#expect(MorningOverview.mentionsStart(now: tuesdayMorning, calendar: utcCalendar, weekdays: [2, 3, 4, 5, 6], lastOverview: last) == expected)
	}

	@Test func anOverviewOfADayThatIsNoDayOfTheScheduleDoesNotMoveTheStart() throws {
		// Monday, with an overview of Saturday: the time still starts on Friday.
		let time = Report.timestampFormatter(utcCalendar)
		let monday = tuesdayMorning.addingTimeInterval(-24 * 60 * 60)
		let saturday = try #require(time.date(from: "2026-10-24 10:00"))
		let friday = try #require(time.date(from: "2026-10-23 00:00"))
		#expect(MorningOverview.mentionsStart(now: monday, calendar: utcCalendar, weekdays: [2, 3, 4, 5, 6], lastOverview: saturday) == friday)
	}

	@Test func theMentionsStartAtLocalMidnightAlsoAfterAChangeOfTheClock() throws {
		var berlin = Calendar(identifier: .gregorian)
		berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
		// Monday, 2026-10-26, 8:00 in Berlin. The clock changed on Sunday, so Friday 0:00 is 22:00 of Thursday in UTC.
		let monday = tuesdayMorning.addingTimeInterval(-24 * 60 * 60)
		let friday = try #require(Report.timestampFormatter(utcCalendar).date(from: "2026-10-22 22:00"))
		#expect(MorningOverview.mentionsStart(now: monday, calendar: berlin, weekdays: [2, 3, 4, 5, 6]) == friday)
	}

	@Test func theSectionHasATaskForEachMention() {
		var berlin = Calendar(identifier: .gregorian)
		berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
		let mentions = [
			MorningOverview.Mention(pullRequest: 31, author: "Milad", time: tuesdayMorning, text: "Second", url: "https://bb/31#comment-9"),
			MorningOverview.Mention(pullRequest: 30, author: "Rui Costa", time: Self.midnight, text: "", url: "https://bb/30#comment-2"),
			// 23:30 in UTC is 0:30 of the next day in Berlin, so this one is of today there.
			MorningOverview.Mention(pullRequest: 30, author: "Rui Costa", time: Self.midnight.addingTimeInterval(-30 * 60), text: "Night",
				url: "https://bb/30#comment-1"),
			MorningOverview.Mention(pullRequest: 29, author: "Milad", time: tuesdayMorning.addingTimeInterval(-16 * 60 * 60), text: "First",
				url: "https://bb/29#comment-7"),
			// 6 days before: Wednesday. 7 days before is a Tuesday too, so it shows its date.
			MorningOverview.Mention(pullRequest: 28, author: "Milad", time: tuesdayMorning.addingTimeInterval(-6 * 24 * 60 * 60), text: "",
				url: "https://bb/28#comment-6"),
			MorningOverview.Mention(pullRequest: 27, author: "Milad", time: tuesdayMorning.addingTimeInterval(-7 * 24 * 60 * 60), text: "",
				url: "https://bb/27#comment-5"),
		]
		// 7:00 in UTC is 8:00 in Berlin on this day, and 9:00 before the change of the clock on 2026-10-25. A mention of a
		// day before today shows its weekday.
		#expect(MorningOverview.mentionsSection(mentions, old: "", now: tuesdayMorning, calendar: berlin) == "## Mentions\n\n"
			+ "- [ ] [`#31`](https://bb/31#comment-9) Milad, 08:00: Second\n- [ ] [`#30`](https://bb/30#comment-2) Rui Costa, 01:00\n"
			+ "- [ ] [`#30`](https://bb/30#comment-1) Rui Costa, 00:30: Night\n- [ ] [`#29`](https://bb/29#comment-7) Milad, Mon 16:00: First\n"
			+ "- [ ] [`#28`](https://bb/28#comment-6) Milad, Wed 09:00\n- [ ] [`#27`](https://bb/27#comment-5) Milad, 20 Oct 09:00\n\n")
		#expect(MorningOverview.mentionsSection([], old: "", now: tuesdayMorning, calendar: berlin) == nil)
	}

	@Test func aTickedMentionOfTheOldSectionKeepsItsTick() {
		let mentions = [
			MorningOverview.Mention(pullRequest: 30, author: "Rui", time: tuesdayMorning, text: "Done", url: "https://bb/30#comment-2"),
			MorningOverview.Mention(pullRequest: 30, author: "Rui", time: tuesdayMorning, text: "Open", url: "https://bb/30#comment-20"),
		]
		// The link tells which mention is ticked. The old text of the line does not count, and a tick in another section does not either.
		let old = "# Morning overview\n\n## My Notes\n\n## 2 × Mentions\n\n- [X] [`#30`](https://bb/30#comment-2) Rui, 07:00: Old text\n"
			+ "- [ ] [`#30`](https://bb/30#comment-20) Rui, 07:00: Open\n\n## Daily\n\n- [x] [`#30`](https://bb/30#comment-20) Not a mention\n"
		#expect(MorningOverview.mentionsSection(mentions, old: old, now: tuesdayMorning, calendar: utcCalendar) == "## Mentions\n\n"
			+ "- [x] [`#30`](https://bb/30#comment-2) Rui, 07:00: Done\n- [ ] [`#30`](https://bb/30#comment-20) Rui, 07:00: Open\n\n")
	}

	@Test func anOpenTaskOfAnOlderMentionStaysUntilItsTick() {
		let new = MorningOverview.Mention(pullRequest: 30, author: "Rui", time: tuesdayMorning, text: "New", url: "https://bb/30#comment-2")
		let old = "# Morning overview\n\n## Mentions\n\n- [ ] [`#30`](https://bb/30#comment-2) Rui, 07:00: Old text\n"
			+ "- [ ] [`#20`](https://bb/20#comment-1) Milad, Thu 09:00: Still open\n- [x] [`#21`](https://bb/21#comment-5) Milad, Thu 10:00: Done\n"
			+ "- [ ] My own line\n\n## Daily\n"
		// The mention of Bitbucket comes once, with its new text. The ticked older task goes away.
		#expect(MorningOverview.mentionsSection([new], old: old, now: tuesdayMorning, calendar: utcCalendar) == "## Mentions\n\n"
			+ "- [ ] [`#30`](https://bb/30#comment-2) Rui, 07:00: New\n- [ ] [`#20`](https://bb/20#comment-1) Milad, Thu 09:00: Still open\n"
			+ "- [ ] My own line\n\n")
		#expect(MorningOverview.mentionsSection([], old: old.replacingOccurrences(of: "- [ ] ", with: "- [x] "), now: tuesdayMorning,
			calendar: utcCalendar) == nil)
	}

	@Test func theSectionComesBetweenTheNotesAndCleanupWork() {
		let old = "# Morning overview\n\n## My Notes\n\nNote\n\n## Mentions\n\n- [ ] Old mention\n\n## Daily\n\n- [ ] Mail\n"
		let overview = MorningOverview.numbered(MorningOverview.withoutAppSections(
			"# Morning overview\n\n## Mentions\n\n- [ ] Of Claude\n\n## Optional Work\n\n- [ ] Work\n\n## Cleanup Work\n\n- [ ] Delete\n"))
		let section = "## Mentions\n\n- [ ] [`#30`](https://bb/30#comment-2) Rui, 07:00: New\n\n"
		#expect(MorningOverview.withKeptSections(from: old, keepingTicks: true, belowNotes: section, in: overview)
			== "# Morning overview\n\n## My Notes\n\nNote\n\n\(section)## 1 × Cleanup Work\n\n- [ ] `C1` Delete\n\n## Daily\n\n- [ ] Mail\n\n"
			+ "## 1 × Optional Work\n\n- [ ] `O1` Work\n")
	}

	@Test func aMentionGetsNoIDAndTheSectionNoCount() {
		let overview = "## My Notes\n\n## Mentions\n\n- [ ] [`#30`](https://bb/30#comment-2) Rui, 07:00: New\n\n## Optional Work\n\n- [ ] Work\n"
		#expect(MorningOverview.numbered(overview)
			== "## My Notes\n\n## Mentions\n\n- [ ] [`#30`](https://bb/30#comment-2) Rui, 07:00: New\n\n## 1 × Optional Work\n\n- [ ] `O1` Work\n")
	}
}

@MainActor @Suite struct MorningOverviewMentionRunTests {
	private static let task = "- [ ] [`#30`](https://bb/30#comment-2) Rui, 06:30: Can you check \\<app-list> here?\n"

	private static func fixture() throws -> ReportFixture {
		try ReportFixture(kind: .morningOverview, claudeOutput: overviewText, body: { ReportFixture.morningBody(of: $0, mention: true) })
	}

	@Test func aMentionGetsATaskRightBelowTheNotes() async throws {
		let fixture = try Self.fixture()
		defer { fixture.cleanUp() }
		await fixture.report.update()
		let text = try String(contentsOf: fixture.fileURL, encoding: .utf8)
		#expect(text.contains("\n## My Notes\n\n## Mentions\n\n\(Self.task)\n## 1 × Cleanup Work\n\n- [ ] `C1` Run `/nn-declutter`.\n\n## Daily\n"))
		// Claude does not get the mentions.
		#expect(try fixture.input["Mentions"] == nil)
		#expect(!String(decoding: try #require(fixture.claudeRun?.input), as: UTF8.self).contains("app-list"))
		#expect(fixture.log.posts.first?.body == "4 open tasks. Click to open the file.")

		// The start of Monday, the day before the Tuesday of the tests: the pull requests that changed since then, then
		// their comments since then.
		let queries = fixture.log.requests.compactMap { $0.url }.filter { $0.query?.contains("2026-10-26T00:00:00%2B00:00") == true }
		#expect(Set(queries.map(\.path)) == ["/2.0/repositories/ws/repo/pullrequests", "/2.0/repositories/ws/repo/pullrequests/30/comments"])
		// All states, so that a mention on a merged or declined pull request counts too.
		#expect(queries.contains { $0.query?.contains("q=updated_on%20%3E%202026-10-26T00:00:00%2B00:00%20AND%20(state%3D%22OPEN%22%20OR%20"
			+ "state%3D%22MERGED%22%20OR%20state%3D%22DECLINED%22%20OR%20state%3D%22SUPERSEDED%22)&") == true })
		#expect(queries.contains { $0.query?.contains("q=created_on%20%3E%202026-10-26T00:00:00%2B00:00&") == true })
		// The pull request 31 has no comment.
		#expect(!fixture.log.requests.contains { $0.url!.path.hasSuffix("/31/comments") })
		let account = try #require(fixture.log.requests.first { $0.url!.path == "/2.0/user" })
		#expect(account.value(forHTTPHeaderField: "Authorization") == "Basic " + Data("me@example.com:token".utf8).base64EncodedString())
	}

	@Test func aTickedMentionKeepsItsTickInEachLaterOverview() async throws {
		let fixture = try Self.fixture()
		defer { fixture.cleanUp() }
		await fixture.report.update()
		let first = try String(contentsOf: fixture.fileURL, encoding: .utf8)
		await fixture.report.update()
		#expect(try String(contentsOf: fixture.fileURL, encoding: .utf8) == first)
		let ticked = first.replacingOccurrences(of: Self.task, with: Self.task.replacingOccurrences(of: "- [ ] ", with: "- [x] "))
		#expect(ticked != first)
		try ticked.write(to: fixture.fileURL, atomically: true, encoding: .utf8)
		// Bitbucket gives the comment again in each later run.
		for _ in 1...3 {
			await fixture.report.update()
			#expect(try String(contentsOf: fixture.fileURL, encoding: .utf8) == ticked)
		}
		// The ticked mention is no open task.
		#expect(fixture.log.posts.last?.body == "3 open tasks. Click to open the file.")
	}

	@Test func theMentionsOfAllPullRequestsComeNewestFirst() async throws {
		let fixture = try ReportFixture(kind: .morningOverview, claudeOutput: overviewText, body: { request in
			let path = request.url!.path
			// The pull request 30 changed last, but its mention is the older one.
			if request.url!.query?.contains("q=updated_on") == true { return bitbucketPage([["id": 30, "comment_count": 1], ["id": 31, "comment_count": 1]]) }
			if path.hasSuffix("/30/comments") { return bitbucketPage([ReportFixture.mentionComment(2, by: "Rui", at: "06:30")]) }
			if path.hasSuffix("/31/comments") { return bitbucketPage([ReportFixture.mentionComment(4, by: "Milad", at: "06:45", text: "Newer")]) }
			return ReportFixture.morningBody(of: request)
		})
		defer { fixture.cleanUp() }
		await fixture.report.update()
		let text = try String(contentsOf: fixture.fileURL, encoding: .utf8)
		#expect(text.contains("## Mentions\n\n- [ ] [`#31`](https://bb/30#comment-4) Milad, 06:45: Newer\n\(Self.task)\n## 1 × Cleanup Work\n\n- [ ] `C1` Run `/nn-declutter`.\n\n## Daily\n"))
	}

	@Test func theTimeStartsAtMidnightOfYesterdayInTheTimeZoneOfTheUser() async throws {
		var berlin = Calendar(identifier: .gregorian)
		berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
		let fixture = try ReportFixture(kind: .morningOverview, calendar: berlin, claudeOutput: overviewText,
			body: { ReportFixture.morningBody(of: $0, mention: true) })
		defer { fixture.cleanUp() }
		await fixture.report.update()
		// 0:00 of Monday in Berlin is 23:00 of Sunday in UTC.
		let queries = fixture.log.requests.compactMap { $0.url?.query }
		#expect(queries.contains { $0.contains("q=updated_on%20%3E%202026-10-25T23:00:00%2B00:00%20AND") })
		#expect(queries.contains { $0.contains("q=created_on%20%3E%202026-10-25T23:00:00%2B00:00&") })
		#expect(try String(contentsOf: fixture.fileURL, encoding: .utf8).contains("Rui, 07:30: Can you check"))
	}

	@Test func aMentionThatIsTickedInTheOverviewOfTheDayBeforeKeepsItsTick() async throws {
		// Wednesday, 7:00. The comment of the fake Bitbucket is of Tuesday.
		let fixture = try ReportFixture(kind: .morningOverview, now: tuesdayMorning.addingTimeInterval(24 * 60 * 60), claudeOutput: overviewText,
			body: { ReportFixture.morningBody(of: $0, mention: true) })
		defer { fixture.cleanUp() }
		// The overview of Tuesday, with the tick of the user.
		try ("# Morning overview\n\nUpdated: 2026-10-27 07:00\n\n## My Notes\n\n## Mentions\n\n" + Self.task.replacingOccurrences(of: "- [ ] ", with: "- [x] "))
			.write(to: fixture.overviewFolder.appendingPathComponent("2026-10-27.md"), atomically: true, encoding: .utf8)
		await fixture.report.update()
		#expect(fixture.fileURL.lastPathComponent == "2026-10-28.md")
		#expect(try String(contentsOf: fixture.fileURL, encoding: .utf8).contains("- [x] [`#30`](https://bb/30#comment-2) Rui, Tue 06:30: Can you check"))
	}

	@Test func afterADayWithoutAnOverviewTheTimeStartsAtTheDayOfTheLastOverview() async throws {
		// Wednesday, 7:00. Tuesday had no overview, so the newest one is of Monday.
		let fixture = try ReportFixture(kind: .morningOverview, now: tuesdayMorning.addingTimeInterval(24 * 60 * 60), claudeOutput: overviewText,
			body: { ReportFixture.morningBody(of: $0, mention: true) })
		defer { fixture.cleanUp() }
		try "# Morning overview\n\nUpdated: 2026-10-26 07:00\n".write(to: fixture.overviewFolder.appendingPathComponent("2026-10-26.md"),
			atomically: true, encoding: .utf8)
		// A daily note of another app has no time and does not count.
		try "# Note\n".write(to: fixture.overviewFolder.appendingPathComponent("2026-10-27.md"), atomically: true, encoding: .utf8)
		// The second run has the overview of today as its old file, and starts at the same time.
		for run in 1...2 {
			await fixture.report.update()
			let queries = fixture.log.requests.compactMap { $0.url?.query }.filter { $0.contains("q=updated_on") }
			#expect(queries.count == run)
			#expect(queries.allSatisfy { $0.contains("q=updated_on%20%3E%202026-10-26T00:00:00%2B00:00%20AND") })
		}
	}

	@Test func theTimeStartsAtTheLastDayOfTheScheduleAndAnOlderMentionShowsItsWeekday() async throws {
		// Wednesday, 7:00. The schedule of this test has only Monday and Wednesday, so the time starts on Monday.
		let fixture = try ReportFixture(kind: .morningOverview, now: tuesdayMorning.addingTimeInterval(24 * 60 * 60), claudeOutput: overviewText,
			body: { ReportFixture.morningBody(of: $0, mention: true) })
		defer { fixture.cleanUp() }
		var schedule = fixture.report.schedule
		schedule.weekdays = [2, 4]
		Report.Kind.morningOverview.setSchedule(schedule, in: fixture.defaults)
		await fixture.report.update()
		let queries = fixture.log.requests.compactMap { $0.url?.query }
		#expect(queries.contains { $0.contains("q=updated_on%20%3E%202026-10-26T00:00:00%2B00:00%20AND") })
		#expect(queries.contains { $0.contains("q=created_on%20%3E%202026-10-26T00:00:00%2B00:00&") })
		// The comment of the fake Bitbucket is of Tuesday.
		#expect(try String(contentsOf: fixture.fileURL, encoding: .utf8).contains("Rui, Tue 06:30: Can you check"))
	}

	@Test func anOverviewWithoutAMentionHasNoSection() async throws {
		let fixture = try ReportFixture()
		defer { fixture.cleanUp() }
		await fixture.report.update()
		let text = try String(contentsOf: fixture.fileURL, encoding: .utf8)
		#expect(text.contains("\n## My Notes\n\n## 1 × Cleanup Work\n\n- [ ] `C1` Run `/nn-declutter`.\n\n## Daily\n") && !text.contains("Mentions"))
	}

	@Test func aFailedMentionRequestFailsTheRunWithoutWritingAnOverview() async throws {
		let fixture = try ReportFixture(kind: .morningOverview, claudeOutput: overviewText,
			body: { $0.url!.path == "/2.0/user" ? Data("{}".utf8) : ReportFixture.morningBody(of: $0, mention: true) })
		defer { fixture.cleanUp() }
		await fixture.report.update()
		#expect(fixture.claudeRun == nil)
		#expect(fixture.report.failure == "Bitbucket: Bitbucket gave no account ID for the user of the token.")
		#expect(!FileManager.default.fileExists(atPath: fixture.fileURL.path))
	}
}
