import AppKit
import SwiftUI
import Testing
@testable import ClaudeCodeNotifier

private typealias Chart = SlackResponseChart
private typealias Period = SlackResponseTime.Period

/// A time in January 2027 in UTC: day 4, 11 and 25 are Mondays. A day above 31 is in a later month.
private func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
	utcCalendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))!
}

/// One week for each item of `minutes`, from the Monday `first` on: a week with one wait of that many minutes on its Monday, or a week
/// without a wait.
private func times(_ minutes: [Double?], from first: Int = 11) -> SlackResponseTime.Times {
	var times = SlackResponseTime.Times()
	for (index, minutes) in minutes.enumerated() {
		if let minutes { times.add(SlackResponseTime.Place(day: at(first + 7 * index), seconds: minutes * 60, calendar: utcCalendar)) }
	}
	return times
}

/// The chart of the weeks of `minutes`, in the last one of these weeks.
private func model(_ minutes: [Double?], from first: Int = 11, width: CGFloat = Chart.minPlotWidth) -> Chart.Model {
	Chart.model(times(minutes, from: first), width: width, now: at(first + 7 * max(minutes.count - 1, 0), 12), calendar: utcCalendar)
}

/// The chart of `count` weeks with a wait of 30 minutes each.
private func model(weeks count: Int, from first: Int = 11, width: CGFloat = Chart.minPlotWidth) -> Chart.Model {
	model(Array(repeating: 30, count: count), from: first, width: width)
}

/// Numbers of weeks: each number that shows as weeks, and some that show as months.
private let counts = Array(1...60) + [80, 120, 200, 260, 300]

/// Waits in seconds, and their texts.
private let durations: [(Double, String)] = [(30, "< 1 min"), (60, "1 min"), (2520, "42 min"), (3600, "1 h"), (5100, "1 h 25 min"),
	(23_400, "1 d"), (28_080, "1.2 d"), (46_800, "2 d")]

/// Medians in minutes, and the step of their scale in minutes.
private let scales: [(Double, Double)] = [(42, 20), (60, 20), (61, 30), (150, 60), (14, 5), (360, 120)]

@Suite struct SlackResponseChartTests {
	// MARK: Layout

	@Test func fewWeeksGetWideColumns() {
		#expect(Chart.layout(.week, count: 1, width: 220) == Chart.Layout(grain: .week, count: 1, slot: 44, column: 16))
		#expect(Chart.layout(.week, count: 5, width: 220) == Chart.Layout(grain: .week, count: 5, slot: 44, column: 16))
		#expect(Chart.layout(.week, count: 13, width: 220) == Chart.Layout(grain: .week, count: 13, slot: 16, column: 14))
	}

	@Test func manyWeeksGetThinColumns() {
		#expect(Chart.layout(.week, count: 20, width: 220) == Chart.Layout(grain: .week, count: 20, slot: 11, column: 9))
		#expect(Chart.layout(.week, count: 55, width: 220) == Chart.Layout(grain: .week, count: 55, slot: 4, column: 3))
	}

	@Test func eachWeekIsAColumn() {
		#expect(model(weeks: 13).layout == Chart.Layout(grain: .week, count: 13, slot: 16, column: 14))
		#expect(model(weeks: 13).columns.count == 13)
		#expect(model(weeks: 55).layout.grain == .week)
	}

	@Test func aColumnHasTheRatingOfItsMedian() {
		#expect(Chart.Rating(median: 60) == .good)
		#expect(Chart.Rating(median: 3600) == .good)
		#expect(Chart.Rating(median: 3600 + 1) == .medium)
		#expect(Chart.Rating(median: 2 * 3600) == .medium)
		#expect(Chart.Rating(median: 2 * 3600 + 1) == .bad)
	}

	@Test func moreWeeksThanFitShowAsMonths() {
		#expect(Chart.grain(weeks: 55) == .week)
		#expect(Chart.grain(weeks: 56) == .month)
		// 56 weeks from 2027-01-11 on end in January 2028.
		#expect(model(weeks: 56).layout == Chart.Layout(grain: .month, count: 13, slot: 16, column: 14))
	}

	@Test func theChoiceOfTheUserSetsWhatAColumnIs() {
		#expect(Chart.grain(weeks: 13, choice: .month) == .month)
		#expect(Chart.grain(weeks: 56, choice: .week) == .week)
		let (first, count) = (11, 13)
		let now = at(first + 7 * (count - 1), 12)
		let months = Chart.model(times(Array(repeating: 30, count: count)), width: 220, now: now, calendar: utcCalendar, choice: .month)
		// 13 weeks from 2027-01-11 on end in April.
		#expect(months.layout.grain == .month)
		#expect(months.columns.count == 4)
		#expect(SlackResponseCard.grainLabel(.week) == "weeks")
		#expect(SlackResponseCard.grainTooltip(.month) == "Each column is a month. Click to show weeks.")
	}

	@Test func ofMoreMonthsThanFitOnlyTheNewestShow() {
		#expect(Chart.layout(.month, count: 70, width: 220) == Chart.Layout(grain: .month, count: 55, slot: 4, column: 3))
		// 260 weeks are 60 months.
		#expect(model(weeks: 260).columns.count == 55)
		#expect(model(weeks: 260).columns.last?.tooltip.hasPrefix("December 2031\n") == true)
	}

	@Test func aWiderMenuChangesOnlyTheWidthOfTheColumns() {
		for count in [1, 13, 55, 56, 120] {
			let (narrow, wide) = (model(weeks: count).layout, model(weeks: count, width: 400).layout)
			#expect(narrow.grain == wide.grain)
			#expect(narrow.count == wide.count)
			#expect(wide.slot >= narrow.slot)
		}
	}

	@Test func theColumnsAlwaysFitIntoThePlot() {
		for count in counts {
			let layout = model(weeks: count).layout
			#expect(CGFloat(layout.count) * layout.slot <= Chart.minPlotWidth)
			#expect(layout.slot == layout.slot.rounded())
			#expect(layout.column >= 3)
			#expect(layout.column < layout.slot)
		}
	}

	@Test func withoutWaitsTheChartHasNoColumns() {
		let empty = model([])
		#expect(empty.columns.isEmpty)
		#expect(empty.labels.isEmpty)
		#expect(empty.scale == Chart.steps[0])
	}

	@Test func aWeekWithoutAWaitIsAColumnWithoutAHeight() {
		// The chart ends with the week of today, also without a wait in it.
		let quiet = Chart.model(times([30]), width: 220, now: at(27, 12), calendar: utcCalendar)
		#expect(quiet.columns.map(\.fraction) == [1, nil, nil])
		#expect(quiet.columns.last?.tooltip == "KW04, from 25 Jan\nNo responses")
	}

	// MARK: Scale

	@Test(arguments: scales)
	func theScaleIsTheSmallestOneWithRoomForTheLargestMedian(median: Double, step: Double) {
		#expect(Chart.scale(for: [median * 60, 60]) == Chart.Scale(step: step * 60, isInCoreDays: false))
	}

	@Test func withoutMediansTheScaleIsTheSmallestOne() {
		#expect(Chart.scale(for: []) == Chart.Scale(step: 300, isInCoreDays: false))
		#expect(Chart.scale(for: [0]) == Chart.Scale(step: 300, isInCoreDays: false))
	}

	@Test func aMedianAboveSixHoursGetsAScaleInCoreDays() {
		#expect(Chart.scale(for: [6.2 * 3600]) == Chart.Scale(step: 0.5 * SlackResponseTime.coreDay, isInCoreDays: true))
		#expect(Chart.scale(for: [2 * SlackResponseTime.coreDay]) == Chart.Scale(step: SlackResponseTime.coreDay, isInCoreDays: true))
	}

	@Test func oneSlowColumnDoesNotSetTheScale() {
		#expect(Chart.scale(for: [600, 720, 7200]) == Chart.Scale(step: 300, isInCoreDays: false))
		// Two columns always fit.
		#expect(Chart.scale(for: [600, 7200]) == Chart.Scale(step: 3600, isInCoreDays: false))
		// A column that is not much higher sets the scale.
		#expect(Chart.scale(for: [600, 720, 1800]) == Chart.Scale(step: 600, isInCoreDays: false))
	}

	@Test func onlyTheColumnsFarAboveTheOthersAreCut() {
		// 18 weeks with 10 minutes, one with 25 minutes and one with 100 minutes.
		let medians = Array(repeating: 600.0, count: 18) + [1500, 6000]
		#expect(Chart.scale(for: medians) == Chart.Scale(step: 600, isInCoreDays: false))
		let minutes: [Double?] = Array(repeating: 10, count: 18) + [25, 100]
		#expect(model(minutes).columns.filter(\.isCut).count == 1)
	}

	@Test func aMedianAboveTheLastScaleIsCut() {
		let slow = model([40 * SlackResponseTime.coreDay / 60])
		#expect(slow.scale == Chart.steps.last)
		#expect(slow.columns.map(\.fraction) == [1])
		#expect(slow.columns.map(\.isCut) == [true])
	}

	// MARK: Texts

	@Test func theTicksNameMinutesHoursAndCoreDays() {
		#expect(Chart.Scale(step: 1200, isInCoreDays: false).labels == ["20 min", "40 min", "1 h"])
		#expect(Chart.Scale(step: 1800, isInCoreDays: false).labels == ["30 min", "1 h", "1.5 h"])
		#expect(Chart.Scale(step: 0.5 * SlackResponseTime.coreDay, isInCoreDays: true).labels == ["0.5 d", "1 d", "1.5 d"])
		#expect(Chart.Scale(step: 1800, isInCoreDays: false).ticks == [1800, 3600, 5400])
	}

	@Test func eachTickLabelFitsIntoItsRoom() {
		let font = NSFont.monospacedDigitSystemFont(ofSize: Chart.labelSize, weight: .regular)
		for label in Chart.steps.flatMap(\.labels) {
			#expect(NSAttributedString(string: label, attributes: [.font: font]).size().width <= Chart.gutter, "\(label)")
		}
	}

	@Test(arguments: durations)
	func aDurationHasItsLargestUnits(seconds: Double, text: String) {
		#expect(Chart.duration(seconds) == text)
	}

	@Test func theTooltipNamesTheWeekTheMedianTheLongestWaitAndTheCount() {
		let week = Period(date: at(11), times: [600, 2520, 7800])
		#expect(Chart.tooltip(week, title: "KW02, from 11 Jan") == "KW02, from 11 Jan\nMedian: 42 min\nLongest: 2 h 10 min\nResponses: 3")
		#expect(Chart.tooltip(Period(date: at(11), times: []), title: "KW02, from 11 Jan") == "KW02, from 11 Jan\nNo responses")
	}

	@Test func aMonthHasItsNameAndAWeekOfAnotherYearNamesTheYear() {
		#expect(Chart.titles(of: [at(11), at(18)], grain: .week, now: at(40), calendar: utcCalendar) == ["KW02, from 11 Jan", "KW03, from 18 Jan"])
		#expect(Chart.titles(of: [at(1), at(32)], grain: .month, now: at(40), calendar: utcCalendar) == ["January 2027", "February 2027"])
		#expect(Chart.titles(of: [at(11), at(368)], grain: .week, now: at(370), calendar: utcCalendar) == ["KW02, from 11 Jan 2027", "KW01, from 3 Jan"])
	}

	// MARK: Columns

	@Test func aColumnHasTheHeightOfItsMedian() {
		let columns = model([10, 20, nil, 30]).columns
		let fractions: [Double?] = [1.0 / 3, 2.0 / 3, nil, 1]
		#expect(columns.map(\.fraction) == fractions)
		#expect(columns.map(\.isCut) == [false, false, false, false])
	}

	@Test func aColumnAboveTheScaleIsCut() {
		let columns = model([10, 12, 120]).columns
		#expect(columns.map(\.isCut) == [false, false, true])
		#expect(columns.last?.fraction == 1)
		#expect(columns.last?.tooltip.contains("Median: 2 h") == true)
	}

	@Test func aColumnOfAWeekHasTheMedianOfAllItsDays() {
		// Monday and Wednesday of one week.
		var times = SlackResponseTime.Times()
		for (day, seconds) in [(11, 600.0), (11, 1800), (13, 1200)] { times.add(SlackResponseTime.Place(day: at(day), seconds: seconds, calendar: utcCalendar)) }
		let model = Chart.model(times, width: 220, now: at(15, 12), calendar: utcCalendar)
		#expect(model.columns.map(\.tooltip) == ["KW02, from 11 Jan\nMedian: 20 min\nLongest: 30 min\nResponses: 3"])
	}

	// MARK: Axis labels

	@Test func fewWeeksNameTheCalendarWeekOfEachWeek() {
		let few = model(weeks: 6)
		#expect(few.labels.map(\.text) == ["KW02", "KW03", "KW04", "KW05", "KW06", "KW07"])
		#expect(few.labels.map(\.index) == [0, 1, 2, 3, 4, 5])
		#expect(few.labels.allSatisfy { $0.isCentered })
		#expect(few.prefix == nil)
	}

	@Test func moreWeeksNameTheNumberOfEachWeekAfterOnePrefix() {
		// 13 weeks from Monday 2027-01-11 on, each 16 points wide.
		let more = model(weeks: 13)
		#expect(more.labels.map(\.text) == ["02", "03", "04", "05", "06", "07", "08", "09", "10", "11", "12", "13", "14"])
		#expect(more.labels.map(\.index) == Array(0...12))
		#expect(more.labels.allSatisfy { $0.isCentered })
		#expect(more.prefix == "KW")
		// 14 weeks are the most that 90 days touch.
		#expect(model(weeks: 14).labels.count == 14)
		#expect(model(weeks: 7).prefix == "KW")
	}

	@Test func theCalendarWeeksFollowISOOverTheEndOfAYear() {
		// 4 weeks from Monday 2026-12-14 on. The year 2026 has 53 weeks.
		#expect(model(weeks: 4, from: -17).labels.map(\.text) == ["KW51", "KW52", "KW53", "KW01"])
		#expect(Chart.weekNumber(of: at(4), calendar: utcCalendar) == "01")
		// Friday 2027-01-01 is in the last week of 2026.
		#expect(Chart.weekNumber(of: at(1), calendar: utcCalendar) == "53")
	}

	@Test func eachNumberOfAWeekFitsIntoItsRoom() {
		let font = NSFont.monospacedDigitSystemFont(ofSize: Chart.labelSize, weight: .regular)
		let width = { (text: String) in NSAttributedString(string: text, attributes: [.font: font]).size().width }
		for week in 1...53 {
			#expect(width(String(format: "%02d", week)) <= Chart.numberLabelWidth, "\(week)")
			#expect(width(String(format: "KW%02d", week)) <= Chart.weekLabelWidth, "\(week)")
		}
		#expect(width(Chart.weekPrefix) <= Chart.gutter)
	}

	@Test func narrowWeeksNameOnlyEachSecondOrLaterWeekFromTheNewestOn() {
		// 20 weeks, each 11 points wide.
		let twenty = model(weeks: 20)
		#expect(twenty.labels.map(\.index) == [1, 3, 5, 7, 9, 11, 13, 15, 17, 19])
		#expect(twenty.labels.map(\.text) == ["03", "05", "07", "09", "11", "13", "15", "17", "19", "21"])
		#expect(twenty.prefix == "KW")
		// 55 weeks, each 4 points wide.
		#expect(model(weeks: 55).labels.map(\.index) == Array(stride(from: 2, through: 54, by: 4)))
	}

	@Test func monthsNameOnlyTheMonthsThatHaveRoomAndJanuaryNamesTheYear() {
		// 13 months, each 16 points wide.
		let months = model(weeks: 56)
		#expect(months.labels.map(\.text) == ["2027", "Mar", "May", "Jul", "Sep", "Nov", "2028"])
		#expect(months.labels.map(\.index) == [0, 2, 4, 6, 8, 10, 12])
		#expect(months.prefix == nil)
		// 5 years of months, each 4 points wide: only the years have room.
		#expect(model(weeks: 260).labels.map(\.text) == ["2028", "2029", "2030", "2031"])
		// 127 weeks from Monday 2027-02-01 on are 30 months, each 7 points wide. The first column names its month, because it has room.
		#expect(model(weeks: 127, from: 32).labels.map(\.text) == ["Feb", "Jul", "2028", "Jul", "2029"])
	}

	@Test func theAxisAlwaysHasALabelAndTheLabelsHaveRoom() {
		for first in [4, 11, 25] {
			for count in counts {
				let model = model(weeks: count, from: first)
				#expect(!model.labels.isEmpty, "\(first) \(count)")
				let starts = model.labels.map { CGFloat($0.index) * model.layout.slot }
				let gaps = zip(starts, starts.dropFirst()).map { $1 - $0 }
				if model.layout.grain == .week {
					let room = model.prefix == nil ? Chart.weekLabelWidth + Chart.labelGap : Chart.numberLabelWidth + Chart.numberGap
					#expect(gaps.allSatisfy { $0 >= room }, "\(first) \(count)")
					#expect(model.labels.last?.index == count - 1, "\(first) \(count)")
				} else if model.labels.count > 1 {
					#expect(gaps.allSatisfy { $0 >= Chart.monthLabelWidth + Chart.labelGap }, "\(first) \(count)")
					#expect((starts.last ?? 0) + Chart.monthLabelWidth <= Chart.minPlotWidth, "\(first) \(count)")
				}
			}
		}
	}
}

@MainActor @Suite struct SlackResponseCardTests {
	/// A store that read `count` weeks with a wait each from the file of the history.
	private func replies(weeks count: Int) throws -> SlackReplies {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SlackResponseCardTests-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: folder) }
		let file = folder.appendingPathComponent(SlackResponseTime.historyName)
		SlackResponseTime.write((0..<count).map { index in
			let start = at(11 + 7 * index, 11)
			return SlackResponseTime.Response(key: "D1/\(index)", start: start, end: start.addingTimeInterval(Double(index % 7 + 1) * 600), isReaction: false)
		}, to: file)
		let replies = SlackReplies(client: { throw CancellationError() }, history: file, defaults: MemoryDefaults(), calendar: utcCalendar,
			openURL: { _ in }, hasApp: { false })
		try #require(replies.responses.count == count)
		try #require(replies.responseTimes.weeks.count == count)
		return replies
	}

	@Test func thePairGivesTheFirstCardSeventyPercent() throws {
		let folders = ["/a", "/b"].map { URL(fileURLWithPath: $0) }
		let store = AccountUsageStore(directories: { folders }, fetch: { _ in .init() }, accountID: { _ in nil }, sessionDirectory: folders[1])
		store.refreshIfStale()
		let replies = try replies(weeks: 6)
		let pair = StatsPair {
			SlackResponseCard(replies: replies, now: at(11 + 35, 12), inPair: true)
		} second: {
			AccountUsageCard(store: store, clock: MenuClock(), isCompact: true)
		}
		let view = NSHostingView(rootView: pair)
		// The pair is as high as the card of the response time alone.
		let alone = NSHostingView(rootView: SlackResponseCard(replies: replies, now: at(11 + 35, 12))).fittingSize.height
		#expect(view.fittingSize.height == alone)
		#expect(StatsLayout.widths(in: 406).first == 280)
		#expect(StatsLayout.widths(in: 406).second == 120)
	}

	private func size(weeks count: Int) throws -> CGSize {
		let now = at(11 + 7 * max(count - 1, 0), 12)
		return NSHostingView(rootView: SlackResponseCard(replies: try replies(weeks: count), now: now)).fittingSize
	}

	/// The menu measures the card one time, so the card must not change its height with its data.
	@Test func theCardHasTheSameHeightForEachNumberOfWeeks() throws {
		for count in [0, 1, 5, 13, 55, 56, 300] {
			#expect(try size(weeks: count).height == 120, "\(count)")
		}
	}

	@Test func theCardIsNotWiderThanACardOfTheLeastWidth() throws {
		#expect(try size(weeks: 0).width == 300)
		#expect(try size(weeks: 300).width == 300)
	}

	@Test func theHeaderNamesTheMedianOfTheLast14Days() {
		let summary = { SlackResponseCard.summary($0, now: $1, calendar: utcCalendar) }
		#expect(summary(SlackResponseTime.Times(), at(11)) == "No data yet")
		// The waits are on 11, 18 and 25 Jan. The 14 days of 31 Jan start on 18 Jan.
		#expect(summary(times([10, 42, 90]), at(31, 12)) == "median 1 h 6 min")
		#expect(summary(times([10, 42]), at(24, 12)) == "median 26 min")
		#expect(summary(times([10, 42, 90]), at(1 + 31 + 8, 12)) == "No data yet")
	}

	@Test func theTooltipOfTheHeaderListsTheMediansOf14DaysOf1MonthAndOf3Months() {
		let tooltip = { SlackResponseCard.summaryTooltip($0, now: $1, calendar: utcCalendar) }
		let head = "The median wait, with today: half of the waits are shorter."
		// The waits are on 11, 18 and 25 Jan. On 22 Feb, the month starts on 23 Jan.
		#expect(tooltip(times([10, 42, 90]), at(11 + 42, 12))
			== head + "\nLast 14 days: no responses\nLast month: 1 h 30 min, 1 response\nLast 3 months: 42 min, 3 responses")
		#expect(tooltip(times([10, 42, 90]), at(31, 12))
			== head + "\nLast 14 days: 1 h 6 min, 2 responses\nLast month: 42 min, 3 responses\nLast 3 months: 42 min, 3 responses")
	}

	@Test func theTooltipOfTheTitleNamesTheCoreHours() {
		#expect(SlackResponseCard.titleTooltip.contains("10:30–17:00"))
		#expect(SlackResponseCard.titleTooltip.contains("the median of a week or of a month."))
		#expect(SlackResponseCard.titleTooltip.hasSuffix("so 1 d is 6.5 h."))
	}
}
