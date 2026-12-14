import SwiftUI

// To remove the card of the Slack response time, see `SlackResponseTime.swift`.

/// How long persons wait for the user in Slack, above the usage card, see ``SlackResponseTime``: one column for each
/// week that the app recorded, with the average of the waits of the week. The card has the same height with and
/// without data, and for each number of weeks. Its flyout has the same card for each colleague, see ``SlackColleagueCard``.
struct SlackResponseCard: View {
	@ObservedObject var replies: SlackReplies
	/// The time at which the menu opened: the chart ends with its week.
	let now: Date
	/// A hint at the bottom of the card, e.g. for its flyout, see ``MoreHint``.
	var hint: String?
	var isHintHighlighted = false

	static let title = "Slack response time"
	/// The texts of the header differ in their height.
	static let headerHeight: CGFloat = 14
	static let grainKey = "slackResponseGrain"

	var body: some View {
		SlackResponseBox(title: Self.title, tooltip: Self.titleTooltip, times: replies.responseTimes, calendar: replies.calendar, now: now,
			hint: hint, isHintHighlighted: isHintHighlighted)
	}

	/// The text of the button that changes what a column is: it names what a column is now.
	static func grainLabel(_ grain: SlackResponseTime.Grain) -> String {
		grain == .week ? "weeks" : "months"
	}

	static func grainTooltip(_ grain: SlackResponseTime.Grain) -> String {
		"Each column is a \(grain.rawValue). Click to show \(grainLabel(other(grain)))."
	}

	static func other(_ grain: SlackResponseTime.Grain) -> SlackResponseTime.Grain {
		grain == .week ? .month : .week
	}

	/// What the chart counts, with the core hours, e.g. »10:30–17:00«.
	static var titleTooltip: String {
		"How long a person waits in Slack for your reply or your reaction. " + countsTooltip
	}

	/// What the chart of the colleague `name` counts, see ``SlackColleagues``.
	static func colleagueTooltip(_ name: String) -> String {
		"How long a person waits in Slack for a reply of \(name). Only the conversations that you can read count, and no reaction ends a wait. "
			+ countsTooltip
	}

	/// What a column is, with the core hours.
	private static var countsTooltip: String {
		let clock = { (minute: Int) in String(format: "%d:%02d", minute / 60, minute % 60) }
		let day = SlackResponseChart.number(SlackResponseTime.coreDay / 3600)
		return "Each column is the average of a week or of a month. "
			+ "Only the core hours \(clock(SlackResponseTime.coreStartMinute))–\(clock(SlackResponseTime.coreEndMinute)) of Monday to Friday count, "
			+ "so 1 d is \(day) h."
	}

	/// The header counts the waits of these last days.
	static let summaryDays = 14

	/// The average of the waits of the last ``summaryDays`` days, e.g. »avg 42 min«, or that these days have no wait.
	static func summary(_ times: SlackResponseTime.Times, now: Date, calendar: Calendar) -> String {
		let recent = times.last(days: summaryDays, now: now, calendar: calendar)
		return SlackResponseTime.average(recent).map { "avg " + SlackResponseChart.duration($0) } ?? "No data yet"
	}

	/// The averages of the last ``summaryDays`` days, the last month and the last 3 months, each with the number of its waits.
	static func summaryTooltip(_ times: SlackResponseTime.Times, now: Date, calendar: Calendar) -> String {
		let ranges = [
			("Last \(summaryDays) days", times.last(days: summaryDays, now: now, calendar: calendar)),
			("Last month", times.last(months: 1, now: now, calendar: calendar)),
			("Last 3 months", times.last(months: 3, now: now, calendar: calendar)),
		]
		let lines = ranges.map { title, waits in
			guard let average = SlackResponseTime.average(waits) else { return title + ": no responses" }
			return "\(title): \(SlackResponseChart.duration(average)), \(waits.count) \(waits.count == 1 ? "response" : "responses")"
		}
		return (["The average wait, with today."] + lines).joined(separator: "\n")
	}
}

/// Whether the menu highlights the card of the Slack response time.
@MainActor
final class SlackResponseItemModel: ObservableObject {
	@Published var isHighlighted = false
}

/// The card of ``SlackResponseCard`` with the clock of the menu, for the menu item. Its last line is a hint for the
/// flyout with the colleagues. The hint has the text color while the menu highlights the card.
struct SlackResponseItem: View {
	@ObservedObject var replies: SlackReplies
	@ObservedObject var clock: MenuClock
	@ObservedObject var model: SlackResponseItemModel

	static let hint = "Colleagues ›"

	var body: some View {
		SlackResponseCard(replies: replies, now: clock.now, hint: Self.hint, isHintHighlighted: model.isHighlighted)
	}
}

/// The card of the waits for one colleague in the flyout of ``SlackResponseCard``, see ``SlackColleagues``. It has the
/// name of the colleague as its title.
struct SlackColleagueCard: View {
	@ObservedObject var store: SlackColleagues
	/// For the failure of the last update of the Slack card: no read of the colleagues starts after it.
	@ObservedObject var replies: SlackReplies
	@ObservedObject var clock: MenuClock
	let name: String

	var body: some View {
		let note = store.note(for: name, slackFailure: replies.failure)
		SlackResponseBox(title: name, tooltip: SlackResponseCard.colleagueTooltip(name), times: store.times[name] ?? .init(),
			calendar: store.calendar, now: clock.now, note: note?.text, noteTooltip: note?.tooltip)
	}
}

/// A card with the waits of `times`: the header with the title, the choice of the columns and the average, and the
/// chart below it, see ``SlackResponseCard``.
struct SlackResponseBox: View {
	let title: String
	/// The tooltip of the title.
	let tooltip: String
	let times: SlackResponseTime.Times
	/// The calendar of the weeks and the months in ``times``.
	let calendar: Calendar
	/// The time at which the menu opened: the chart ends with its week.
	let now: Date
	/// A text in place of the average, e.g. while the waits are not complete, with its tooltip.
	var note: String?
	var noteTooltip: String?
	/// A hint at the bottom of the card, see ``MoreHint``.
	var hint: String?
	var isHintHighlighted = false
	@State private var isHovered = false
	/// The raw value of the ``SlackResponseTime/Grain`` that the user chose, or an empty text without a choice.
	@AppStorage(SlackResponseCard.grainKey) private var storedGrain = ""
	@State private var isOnGrainButton = false

	var body: some View {
		let choice = SlackResponseTime.Grain(rawValue: storedGrain)
		let grain = SlackResponseChart.grain(weeks: SlackResponseTime.count(times, by: .week, now: now, calendar: calendar), choice: choice)
		VStack(spacing: 0) {
			HStack(spacing: 6) {
				Text(title).cardTitle().menuTooltip(tooltip)
				Spacer(minLength: 4)
				Button { storedGrain = SlackResponseCard.other(grain).rawValue } label: {
					Text(SlackResponseCard.grainLabel(grain)).underline(isOnGrainButton).contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.foregroundStyle(isOnGrainButton ? .primary : .secondary)
				.onHover { isOnGrainButton = $0 }
				.menuTooltip(SlackResponseCard.grainTooltip(grain), alignment: .trailing)
				Text(note ?? SlackResponseCard.summary(times, now: now, calendar: calendar))
					.monospacedDigit()
					.foregroundStyle(.secondary)
					.menuTooltip(note == nil ? SlackResponseCard.summaryTooltip(times, now: now, calendar: calendar) : noteTooltip ?? "")
			}
			.lineLimit(1)
			.frame(height: SlackResponseCard.headerHeight)
			.cardHeader()
			SlackResponseChart(times: times, now: now, calendar: calendar, choice: choice, showsRating: isHovered)
				.padding(.horizontal, 6)
				.padding(.bottom, 2)
			if let hint { MoreHint(text: hint, isHighlighted: isHintHighlighted) }
		}
		.menuCard()
		.onHover { isHovered = $0 }
	}
}

/// The columns of ``SlackResponseCard``: the time on the y axis, the weeks on the x axis. The chart shows all weeks
/// from the first wait on. More weeks than fit show as months, see ``grain(weeks:choice:)``. On hover, a column names its
/// values. While the pointer is on the card, each column has the color of its ``Rating``.
struct SlackResponseChart: View {
	typealias Period = SlackResponseTime.Period
	typealias Grain = SlackResponseTime.Grain

	let times: SlackResponseTime.Times
	let now: Date
	/// The calendar of the weeks and the months in ``times``.
	var calendar: Calendar = .current
	/// What a column is, or `nil` without a choice of the user.
	var choice: Grain?
	/// The columns have the colors of their ratings.
	var showsRating = false

	/// How good the average of a column is.
	enum Rating: Equatable {
		case good, medium, bad

		/// A average up to this wait is good, and up to twice this wait medium.
		static let goodLimit: TimeInterval = 3600

		init(average: TimeInterval) {
			self = average <= Self.goodLimit ? .good : average <= 2 * Self.goodLimit ? .medium : .bad
		}

		/// Bootstrap 4 success, warning and danger.
		var color: Color {
			switch self {
				case .good: Color(red: 0x28 / 255, green: 0xa7 / 255, blue: 0x45 / 255)
				case .medium: Color(red: 0xff / 255, green: 0xc1 / 255, blue: 0x07 / 255)
				case .bad: Color(red: 0xdc / 255, green: 0x35 / 255, blue: 0x45 / 255)
			}
		}
	}

	/// The y axis: three lines at `step`, two steps and three steps.
	struct Scale: Equatable {
		var step: TimeInterval
		/// The labels name core days, not hours.
		var isInCoreDays: Bool

		var upper: TimeInterval { 3 * step }
		var ticks: [TimeInterval] { [step, 2 * step, 3 * step] }
		var labels: [String] { ticks.map { SlackResponseChart.tickLabel($0, inCoreDays: isInCoreDays) } }
	}

	/// The x axis: what a column is, how many columns show, and their widths.
	struct Layout: Equatable {
		var grain: Grain
		/// The newest weeks or months that show.
		var count: Int
		/// The width of a column with its gap.
		var slot: CGFloat
		var column: CGFloat
	}

	struct Column: Equatable {
		/// The height as a part of the plot, or `nil` without a wait.
		var fraction: Double?
		/// The average is above the scale: the column has a break mark.
		var isCut: Bool
		/// The rating of the average, or `nil` without a wait.
		var rating: Rating?
		var tooltip: String
	}

	struct AxisLabel: Equatable {
		/// The column of the label.
		var index: Int
		var text: String
		/// Below the middle of its column, not from its left edge on.
		var isCentered: Bool
	}

	/// All that the chart draws.
	struct Model: Equatable {
		var layout: Layout
		var scale: Scale
		var columns: [Column]
		var labels: [AxisLabel]
		/// The text before the labels of the x axis, or `nil`, see ``axisPrefix(_:slot:)``.
		var prefix: String?
	}

	/// Bootstrap 4 info, as in ``UsagePipe``.
	static let columnColor = Color(red: 0x17 / 255, green: 0xa2 / 255, blue: 0xb8 / 255)
	static let gridColor = Color.primary.opacity(0.1)
	static let axisColor = Color.primary.opacity(0.25)
	static let plotHeight: CGFloat = 60
	/// The room above the plot for the highest label of the y axis and for a break mark.
	static let topInset: CGFloat = 6
	/// The height of the labels below the plot.
	static let labelHeight: CGFloat = 14
	static let labelSize = NSFont.smallSystemFontSize - 1
	/// The width of the labels of the y axis, and the space after them.
	static let gutter: CGFloat = 36
	static let gutterGap: CGFloat = 4
	/// The width of the plot in a card of the least width, see `menuCard()`.
	static let minPlotWidth: CGFloat = 220
	static let minSlot: CGFloat = 4
	static let maxSlot: CGFloat = 44
	static let maxColumnWidth: CGFloat = 16
	static let minColumnHeight: CGFloat = 2
	/// The widths that a label of the x axis needs: a calendar week like »KW50«, and a month or a year.
	static let weekLabelWidth: CGFloat = 30
	/// The width of the number of a calendar week, e.g. »50«, and the least space to the next number.
	static let numberLabelWidth: CGFloat = 13
	static let numberGap: CGFloat = 2
	/// The German short form of »calendar week«.
	static let weekPrefix = "KW"
	static let monthLabelWidth: CGFloat = 28
	static let labelGap: CGFloat = 4
	/// A column that is this many times higher than most columns does not set the scale.
	static let outlierFactor = 3.0
	/// The break mark of a column above the scale: a small part above a gap.
	static let cutHeight: CGFloat = 3
	static let cutGap: CGFloat = 2
	/// The steps of the y axis, the smallest first: minutes and hours, then parts of a core day.
	static let steps: [Scale] = {
		let minutes: [TimeInterval] = [5, 10, 20, 30, 60, 120]
		let coreDays: [TimeInterval] = [0.5, 1, 2, 5]
		let short = minutes.map { Scale(step: $0 * 60, isInCoreDays: false) }
		return short + coreDays.map { Scale(step: $0 * SlackResponseTime.coreDay, isInCoreDays: true) }
	}()
	static var height: CGFloat { topInset + plotHeight + labelHeight }
	/// The most columns: the number that fits into the plot of the narrowest card.
	static var capacity: Int { Int(minPlotWidth / minSlot) }

	var body: some View {
		GeometryReader { geometry in
			let width = max(geometry.size.width - Self.gutter - Self.gutterGap, 1)
			let model = Self.model(times, width: width, now: now, calendar: calendar, choice: choice)
			HStack(alignment: .top, spacing: Self.gutterGap) {
				ticks(model.scale, prefix: model.prefix)
				plot(model, width: width)
			}
		}
		.frame(height: Self.height)
	}

	/// The labels of the y axis, each at the height of its line. `prefix` is in the line of the labels of the x axis.
	private func ticks(_ scale: Scale, prefix: String?) -> some View {
		let height = Self.topInset * 2
		return ZStack(alignment: .topTrailing) {
			ForEach(Array(zip(scale.ticks, scale.labels)), id: \.0) { tick, label in
				Text(label)
					.fixedSize()
					.frame(height: height)
					.offset(y: Self.y(of: tick / scale.upper) - height / 2)
			}
			if let prefix {
				Text(prefix)
					.fixedSize()
					.frame(height: Self.labelHeight - 1)
					.offset(y: Self.y(of: 0) + 1)
			}
		}
		.frame(width: Self.gutter, height: Self.height, alignment: .topTrailing)
		.font(.system(size: Self.labelSize))
		.monospacedDigit()
		.foregroundStyle(.secondary)
	}

	/// The lines, the columns and the labels of the x axis.
	private func plot(_ model: Model, width: CGFloat) -> some View {
		let layout = model.layout
		return ZStack(alignment: .topLeading) {
			ForEach(model.scale.ticks, id: \.self) { tick in
				Rectangle().fill(Self.gridColor).frame(width: width, height: 1).offset(y: Self.y(of: tick / model.scale.upper))
			}
			Rectangle().fill(Self.axisColor).frame(width: width, height: 1).offset(y: Self.y(of: 0))
			ForEach(model.labels, id: \.index) { label in
				axisLabel(label, slot: layout.slot).offset(x: CGFloat(label.index) * layout.slot, y: Self.y(of: 0) + 1)
			}
			ForEach(Array(model.columns.enumerated()), id: \.offset) { index, column in
				slot(column, layout: layout, alignsTrailing: index * 2 >= model.columns.count).offset(x: CGFloat(index) * layout.slot)
			}
		}
		.frame(width: width, height: Self.height, alignment: .topLeading)
	}

	/// One column in its slot. The tooltip shows on the full height of the chart, also for a thin or an empty column.
	private func slot(_ column: Column, layout: Layout, alignsTrailing: Bool) -> some View {
		mark(column, width: layout.column)
			.frame(width: layout.slot, height: Self.topInset + Self.plotHeight, alignment: .bottom)
			.frame(height: Self.height, alignment: .top)
			.contentShape(Rectangle())
			.menuTooltip(column.tooltip, alignment: alignsTrailing ? .trailing : .leading)
	}

	/// The column, with a break mark above it when it is cut. Without a wait, a dot.
	@ViewBuilder
	private func mark(_ column: Column, width: CGFloat) -> some View {
		if let fraction = column.fraction {
			let radius = min(3, width / 2)
			let color = showsRating ? column.rating?.color ?? Self.columnColor : Self.columnColor
			VStack(spacing: Self.cutGap) {
				if column.isCut {
					UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius)
						.fill(color)
						.frame(width: width, height: Self.cutHeight)
				}
				UnevenRoundedRectangle(topLeadingRadius: column.isCut ? 0 : radius, topTrailingRadius: column.isCut ? 0 : radius)
					.fill(color)
					.frame(width: width, height: max(Self.minColumnHeight, Self.plotHeight * fraction))
			}
		} else {
			Circle()
				.fill(Self.axisColor)
				.frame(width: min(5, width), height: min(5, width))
				.padding(.bottom, 4)
		}
	}

	private func axisLabel(_ label: AxisLabel, slot: CGFloat) -> some View {
		Text(label.text)
			.font(.system(size: Self.labelSize))
			.monospacedDigit()
			.foregroundStyle(.secondary)
			.fixedSize()
			.frame(width: label.isCentered ? slot : nil, height: Self.labelHeight - 1, alignment: label.isCentered ? .center : .leading)
			.allowsHitTesting(false)
	}

	/// The distance from the top of the chart to the height `fraction` of the plot.
	static func y(of fraction: Double) -> CGFloat {
		topInset + plotHeight * (1 - fraction)
	}

	// MARK: - Rules

	/// All that the chart draws in a plot of `width`.
	static func model(_ times: SlackResponseTime.Times, width: CGFloat, now: Date, calendar: Calendar, choice: Grain? = nil) -> Model {
		let grain = grain(weeks: SlackResponseTime.count(times, by: .week, now: now, calendar: calendar), choice: choice)
		let periods = SlackResponseTime.periods(times, by: grain, now: now, calendar: calendar, limit: capacity)
		let layout = layout(grain, count: periods.count, width: width)
		let scale = scale(for: periods.compactMap(\.average))
		return Model(layout: layout, scale: scale, columns: columns(periods, grain: grain, scale: scale, now: now, calendar: calendar),
			labels: axisLabels(starts: periods.map(\.date), grain: grain, slot: layout.slot, width: width, calendar: calendar),
			prefix: periods.isEmpty ? nil : axisPrefix(grain, slot: layout.slot))
	}

	/// What a column is: `choice`, the choice of the user. Without a choice, a week, or a month when the chart has more
	/// weeks than columns, see ``capacity``. So the columns do not change from months to weeks when the menu is wider.
	/// Of more weeks or months than fit, only the newest show.
	static func grain(weeks: Int, choice: Grain? = nil) -> Grain {
		choice ?? (weeks <= capacity ? .week : .month)
	}

	/// The widths of `count` columns in a plot of `width`.
	static func layout(_ grain: Grain, count: Int, width: CGFloat) -> Layout {
		let count = min(count, capacity)
		// Whole points keep the gaps sharp.
		let slot = max(2, min(maxSlot, (width / CGFloat(max(count, 1))).rounded(.down)))
		return Layout(grain: grain, count: count, slot: slot, column: max(1, min(maxColumnWidth, slot - (slot >= 6 ? 2 : 1))))
	}

	/// The scale for the averages of the columns: the smallest one of ``steps`` that has room for the largest average.
	/// A column that is much higher than most columns does not set the scale, see ``outlierFactor``: it is cut. The
	/// highest one of the other columns sets the scale.
	static func scale(for averages: [TimeInterval]) -> Scale {
		let sorted = averages.filter { $0 > 0 }.sorted()
		var reference = sorted.last ?? 0
		if sorted.count >= 3 {
			let typical = sorted[Int(0.9 * Double(sorted.count - 1))]
			reference = sorted.last { $0 <= outlierFactor * typical } ?? reference
		}
		return steps.first { $0.upper >= reference } ?? steps[steps.count - 1]
	}

	static func columns(_ periods: [Period], grain: Grain, scale: Scale, now: Date, calendar: Calendar) -> [Column] {
		zip(periods, titles(of: periods.map(\.date), grain: grain, now: now, calendar: calendar)).map { period, title in
			Column(fraction: period.average.map { min($0 / scale.upper, 1) }, isCut: (period.average ?? 0) > scale.upper,
				rating: period.average.map(Rating.init(average:)),
				tooltip: tooltip(period, title: title))
		}
	}

	/// The number of the calendar week of `date`, as ISO 8601 counts it, with two digits, e.g. »07«.
	static func weekNumber(of date: Date, calendar: Calendar) -> String {
		var iso = Calendar(identifier: .iso8601)
		iso.timeZone = calendar.timeZone
		return String(format: "%02d", iso.component(.weekOfYear, from: date))
	}

	/// The text before the labels of the x axis: »KW« when the weeks have no room for it and show only their numbers.
	static func axisPrefix(_ grain: Grain, slot: CGFloat) -> String? {
		grain == .week && slot < weekLabelWidth + labelGap ? weekPrefix : nil
	}

	/// The labels below the columns that start at `starts`:
	/// - Weeks: each week has its calendar week, e.g. »KW50«. A narrow column has only the number, see
	///   ``axisPrefix(_:slot:)``. With still narrower columns, only each second, third, … week has its number, counted
	///   from the newest week.
	/// - Months: each month has its name, e.g. »Dec«, and January has the year. With narrow columns, only each second,
	///   third, sixth or twelfth month has a label, always counted from January. A label that has no room is left out.
	///   The first column also names its month when it has room, so the axis always names a time.
	static func axisLabels(starts: [Date], grain: Grain, slot: CGFloat, width: CGFloat, calendar: Calendar) -> [AxisLabel] {
		if grain == .week {
			let isShort = axisPrefix(grain, slot: slot) != nil
			let every = isShort ? max(1, Int(((numberLabelWidth + numberGap) / slot).rounded(.up))) : 1
			return starts.indices.filter { (starts.count - 1 - $0) % every == 0 }.map { index in
				AxisLabel(index: index, text: (isShort ? "" : weekPrefix) + weekNumber(of: starts[index], calendar: calendar), isCentered: true)
			}
		}
		let room = monthLabelWidth + labelGap
		let every = [1, 2, 3, 6, 12].first { CGFloat($0) * slot >= room } ?? 12
		let (month, year) = (formatter("MMM", calendar), formatter("yyyy", calendar))
		var labels: [AxisLabel] = []
		var free: CGFloat = 0
		for index in starts.indices {
			let number = calendar.component(.month, from: starts[index])
			let x = CGFloat(index) * slot
			guard (number - 1) % every == 0, x >= free, x + monthLabelWidth <= width else { continue }
			labels.append(AxisLabel(index: index, text: (number == 1 ? year : month).string(from: starts[index]), isCentered: false))
			free = x + room
		}
		if let first = starts.first, labels.first.map({ CGFloat($0.index) * slot >= room }) ?? true {
			labels.insert(AxisLabel(index: 0, text: formatter(labels.isEmpty ? "MMM yyyy" : "MMM", calendar).string(from: first), isCentered: false),
				at: 0)
		}
		return labels
	}

	/// The names of the weeks or the months that start at `dates`, e.g. »KW50, from 7 Dec« or »December 2026«. A week of
	/// another year than the one of `now` names its year.
	static func titles(of dates: [Date], grain: Grain, now: Date, calendar: Calendar) -> [String] {
		if grain == .month { return dates.map(formatter("MMMM yyyy", calendar).string(from:)) }
		let (short, long) = (formatter("d MMM", calendar), formatter("d MMM yyyy", calendar))
		return dates.map { date in
			let day = (calendar.isDate(date, equalTo: now, toGranularity: .year) ? short : long).string(from: date)
			return weekPrefix + weekNumber(of: date, calendar: calendar) + ", from " + day
		}
	}

	/// The title of the week or the month, then its average, its longest wait and its count, each in a line.
	static func tooltip(_ period: Period, title: String) -> String {
		guard let average = period.average, let longest = period.longest else { return title + "\nNo responses" }
		return [title, "Average: " + duration(average), "Longest: " + duration(longest), "Responses: \(period.count)"].joined(separator: "\n")
	}

	/// A label of the y axis, e.g. »40 min«, »1.5 h« or, in core days, »0.5 d«.
	static func tickLabel(_ value: TimeInterval, inCoreDays: Bool) -> String {
		if inCoreDays { return number(value / SlackResponseTime.coreDay) + " d" }
		return value < 3600 ? "\(Int((value / 60).rounded())) min" : number(value / 3600) + " h"
	}

	/// A wait in its largest units, e.g. »< 1 min«, »42 min« or »1 h 25 min«. From one core day on, in core days with
	/// one decimal, e.g. »1.2 d«.
	static func duration(_ value: TimeInterval) -> String {
		guard value >= 60 else { return "< 1 min" }
		let minutes = Int((value / 60).rounded())
		if minutes < 60 { return "\(minutes) min" }
		if Double(minutes) * 60 < SlackResponseTime.coreDay { return "\(minutes / 60) h" + (minutes % 60 > 0 ? " \(minutes % 60) min" : "") }
		return number(value / SlackResponseTime.coreDay) + " d"
	}

	/// A number with one decimal at most, e.g. »2« or »1.5«.
	static func number(_ value: Double) -> String {
		let text = String(format: "%.1f", value)
		return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
	}

	/// A formatter for the fixed English texts of the chart, in the time zone of `calendar`.
	static func formatter(_ format: String, _ calendar: Calendar) -> DateFormatter {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.calendar = calendar
		formatter.timeZone = calendar.timeZone
		formatter.dateFormat = format
		return formatter
	}
}
