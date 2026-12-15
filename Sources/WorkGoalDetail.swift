import SwiftUI

/// The view next to the menu for ``WorkGoalBar``: what the two pipes of the bar mean. One row for each of the 7 days,
/// with a bar, its hours and its source. Below them, the pipe of the menu for their sum, with a line at the goal, and the balance of the year with labels for zero, underwork and
/// overwork. The last lines name a failure and the time of the data.
struct WorkGoalDetail: View {
	@ObservedObject var store: WorkGoalStore
	@ObservedObject var clock: MenuClock
	var calendar = Calendar.current

	static let title = "Work Goal"
	static let barWidth: CGFloat = 110
	/// The hours that fill the bar of a day. A day with more work fills its bar, and the other bars get shorter.
	static let dayScale: TimeInterval = 10 * 60 * 60

	/// One day of the 7 days.
	struct Row: Equatable {
		/// The weekday, e.g. »Tue«.
		var name: String
		/// `nil` for a day without work.
		var day: WorkGoal.Day?
	}

	var body: some View {
		let days = store.days(at: clock.now)
		VStack(alignment: .leading, spacing: Space.s) {
			HStack {
				Text("\(Self.title) · Last 7 Days").cardTitle()
				Spacer(minLength: Space.l)
				if let days { Text(Self.totalText(days)).cardRowValue() }
			}
			if let days {
				week(days)
				if let balance = store.balance(at: clock.now) {
					Divider()
					year(balance)
				}
			} else if store.failure == nil {
				Text("Asks Dr. Plano for your working times …").foregroundStyle(.secondary)
			}
			if let failure = store.failure { FailureLabel(text: failure, wraps: true) }
			if let updated = store.updated { Text(Self.updatedText(updated, calendar: calendar)).foregroundStyle(.secondary) }
		}
		.font(Typo.small)
		.padding(.horizontal, Space.s)
		.padding(.vertical, Space.xs)
		.frame(width: 300)
		.menuPlain()
	}

	private func week(_ days: [WorkGoal.Day]) -> some View {
		let total = WorkGoal.total(days)
		let scale = max(Self.dayScale, days.map(\.seconds).max() ?? 0)
		return VStack(alignment: .trailing, spacing: Space.xs) {
			Grid(alignment: .leading, horizontalSpacing: Space.s, verticalSpacing: Space.xs) {
				ForEach(Array(Self.rows(days, dates: store.dates(at: clock.now), calendar: calendar).enumerated()), id: \.offset) { _, row in
					GridRow {
						Text(row.name).foregroundStyle(.secondary)
						Capsule()
							.fill(row.day.map { WorkGoalBar.color(of: $0.source, isReached: total >= WorkGoal.goal) } ?? Color.clear)
							.frame(width: Self.barWidth * (row.day?.seconds ?? 0) / scale, height: WorkGoalBar.height)
							.frame(width: Self.barWidth, alignment: .leading)
							.background(Capsule().fill(Shade.track))
						Text(row.day.map { WorkGoal.hours($0.seconds) } ?? "–")
							.monospacedDigit()
							.gridColumnAlignment(.trailing)
						Text(row.day.map { Self.sourceName($0.source) } ?? "").foregroundStyle(.secondary)
					}
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			// The sum of the rows, like in the menu. The line is the goal, and the red part right of it is too much work.
			WorkGoalBar.pipe(days, showsGoal: true)
			if let remaining = WorkGoalBar.remaining(days) {
				Text(remaining).monospacedDigit()
			} else if let over = WorkGoalBar.over(days) {
				Text(over).monospacedDigit().foregroundStyle(WorkGoalBar.overColor)
			} else {
				Label("Goal reached", systemImage: "checkmark")
			}
		}
	}

	private func year(_ balance: WorkGoal.Balance) -> some View {
		VStack(alignment: .leading, spacing: Space.xs) {
			HStack {
				Text(balance.ruleName.isEmpty ? "Year" : "Year · \(balance.ruleName)").cardTitle().lineLimit(1)
				Spacer(minLength: Space.l)
				Text(WorkGoal.signedHours(balance.hours)).cardRowValue().menuTooltip(Self.balanceTooltip(balance), alignment: .trailing)
			}
			WorkGoalBar.balancePipe(balance.hours)
			HStack {
				Text("underwork")
				Spacer()
				Text("overwork")
			}
			.overlay { Text("0") }
			.font(Typo.micro)
			.foregroundStyle(.secondary)
			if let text = Self.addedText(balance) {
				Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
			}
		}
	}

	/// One row for each date of `dates`, with the work of that day from `days`.
	static func rows(_ days: [WorkGoal.Day], dates: [Date], calendar: Calendar) -> [Row] {
		let formatter = TimeTracking.formatter("EEE", calendar)
		return dates.map { date in Row(name: formatter.string(from: date), day: days.first { $0.day == date }) }
	}

	/// For example »25.5 h of 30 h«.
	static func totalText(_ days: [WorkGoal.Day]) -> String {
		"\(WorkGoal.hours(WorkGoal.total(days))) of \(WorkGoal.hours(WorkGoal.goal))"
	}

	static func sourceName(_ source: WorkGoal.Day.Source) -> String {
		switch source {
		case .booked: "Dr. Plano"
		case .assumed: "Assumption"
		case .today: "Today, from Timing"
		}
	}

	/// The length of a period of the work rule as a word.
	static func periodName(_ balance: WorkGoal.Balance) -> String {
		balance.periodDays == 7 ? "week" : (28...31).contains(balance.periodDays) ? "month" : "period"
	}

	/// What the number of the year counts. The period that runs is not in it: its full target counts from its start,
	/// so it looks like underwork until its end.
	static func balanceTooltip(_ balance: WorkGoal.Balance) -> String {
		"Your work of this year minus your target, up to the end of the last \(periodName(balance))."
	}

	/// The work in the number of the year that Dr. Plano does not have yet, or `nil` without such work.
	static func addedText(_ balance: WorkGoal.Balance) -> String? {
		balance.addedHours > 0 ? "Counts \(WorkGoal.hours(balance.addedHours * 3600)) that Dr. Plano does not have yet." : nil
	}

	/// For example »Dr. Plano data from Mon 09:05«.
	static func updatedText(_ updated: Date, calendar: Calendar) -> String {
		"Dr. Plano data from \(TimeTracking.formatter("EEE HH:mm", calendar).string(from: updated))"
	}
}
