import AppKit
import SwiftUI

/// The first line of the menu: one pipe for the work of the last 7 days, see ``WorkGoal``. The full width is the
/// goal. Each day with work is one segment, the oldest on the left. The color of a segment names its source. The
/// tooltip names the hours of each source, and the days of the assumption. Behind the pipe: the hours that are missing
/// to the goal. At the end, a ``RefreshButton`` for both pipes. Below the pipe, a second pipe for the over- or underwork of the year, see ``WorkGoal/Balance``.
struct WorkGoalBar: View {
	@ObservedObject var store: WorkGoalStore
	@ObservedObject var clock: MenuClock
	var calendar = Calendar.current

	/// Bootstrap 4 info and its darker hover color, as in ``UsagePipe``, and Bootstrap success.
	static let bookedColor = UsagePipe.weekColor
	static let todayColor = UsagePipe.fableColor
	static let reachedColor = Color(red: 0x28 / 255, green: 0xa7 / 255, blue: 0x45 / 255)
	/// Bootstrap warning: the hours of an assumption are not sure.
	static let assumedColor = Color(red: 0xff / 255, green: 0xc1 / 255, blue: 0x07 / 255)
	/// Bootstrap orange. Not the yellow of an assumption.
	static let underworkColor = Color(red: 0xfd / 255, green: 0x7e / 255, blue: 0x14 / 255)
	static let height: CGFloat = 8
	/// The hours of over- or underwork that fill a half of the second pipe: the target of one week.
	static let balanceScale: Double = 30

	var body: some View {
		let days = store.days(at: clock.now)
		let balance = store.balance(at: clock.now)
		HStack(spacing: 8) {
			bars(days, balance)
				.contentShape(Rectangle())
				.menuTooltip(Self.tooltip(days, balance: balance, failure: store.failure, updated: store.updated, calendar: calendar))
			// A click asks Dr. Plano now, also when the data is newer than one hour.
			RefreshButton(isLoading: store.isRefreshing, updated: store.updated, now: clock.now, showsLabel: false) {
				store.refreshToday()
				Task { await store.refresh() }
			}
		}
		.font(.system(size: NSFont.smallSystemFontSize))
		.lineLimit(1)
		.padding(.horizontal, 14)
		.padding(.vertical, 5)
		.frame(minWidth: 300)
	}

	/// A grid, so that the two pipes have the same width behind texts of different widths.
	private func bars(_ days: [WorkGoal.Day]?, _ balance: WorkGoal.Balance?) -> some View {
		Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 5) {
			GridRow {
				pipe(days ?? [])
				label(days)
			}
			if days != nil, let balance {
				GridRow {
					balancePipe(balance.hours)
					Text(WorkGoal.signedHours(balance.hours))
						.monospacedDigit()
						.foregroundStyle(.secondary)
				}
			}
		}
	}

	private func pipe(_ days: [WorkGoal.Day]) -> some View {
		let total = WorkGoal.total(days)
		return GeometryReader { geometry in
			HStack(spacing: 1) {
				ForEach(Array(days.enumerated()), id: \.offset) { _, day in
					Rectangle()
						.fill(Self.color(of: day.source, isReached: total >= WorkGoal.goal))
						// More work than the goal fills the pipe, and the segments keep their shares.
						.frame(width: max(0, geometry.size.width * day.seconds / max(WorkGoal.goal, total) - 1))
				}
			}
		}
		.frame(height: Self.height)
		.background(Color.primary.opacity(0.12))
		.clipShape(Capsule())
	}

	/// The second pipe: the balance of the year. The line in the center is zero. Underwork goes from it to the left,
	/// overwork to the right. A half of the pipe is ``balanceScale``.
	private func balancePipe(_ hours: Double) -> some View {
		GeometryReader { geometry in
			let half = geometry.size.width / 2
			let width = half * Self.balanceShare(hours)
			Rectangle()
				.fill(hours < 0 ? Self.underworkColor : Self.reachedColor)
				.frame(width: width)
				.offset(x: hours < 0 ? half - width : half)
			Rectangle()
				.fill(Color.primary.opacity(0.55))
				.frame(width: 1)
				.offset(x: half - 0.5)
		}
		.frame(height: Self.height)
		.background(Color.primary.opacity(0.12))
		.clipShape(Capsule())
	}

	/// The share of a half of the second pipe that `hours` fill, from 0 to 1.
	static func balanceShare(_ hours: Double) -> Double {
		min(1, abs(hours) / balanceScale)
	}

	@ViewBuilder
	private func label(_ days: [WorkGoal.Day]?) -> some View {
		if let days {
			HStack(spacing: 3) {
				if store.failure != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
				if let remaining = Self.remaining(days) {
					Text(remaining)
						.monospacedDigit()
						.foregroundStyle(.secondary)
				} else {
					Image(systemName: "checkmark").foregroundStyle(.secondary)
				}
			}
		} else if let failure = store.failure {
			FailureLabel(text: "Work goal failed", full: failure, alignment: .trailing)
		} else {
			Text("Work goal …").foregroundStyle(.secondary)
		}
	}

	/// The time that is missing to the goal, for example »8.5 h left«, or `nil` when the goal is reached. The bar then shows
	/// a check mark.
	static func remaining(_ days: [WorkGoal.Day]) -> String? {
		let total = WorkGoal.total(days)
		return total >= WorkGoal.goal ? nil : "\(WorkGoal.hours(WorkGoal.goal - total)) left"
	}

	static func color(of source: WorkGoal.Day.Source, isReached: Bool) -> Color {
		switch source {
		case .assumed: assumedColor
		case .booked: isReached ? reachedColor : bookedColor
		case .today: isReached ? reachedColor.opacity(0.7) : todayColor
		}
	}

	/// For example:
	///
	///     Work in the last 7 days: 21.5 h of 30 h
	///     Dr. Plano: 10 h (Tue, Wed)
	///     Assumption: 8 h for Mon. Dr. Plano has no working time for this day.
	///     Today, from Timing: 3.5 h
	///     8.5 h are missing.
	///     Year, from »Target weekly working hours«: −12.7 h before this period, −39.2 h with it.
	///     This counts 8 h and 11.5 h that Dr. Plano does not have yet: the assumption and today.
	///     A negative number is underwork: less work than your target. A positive number is overwork.
	static func tooltip(_ days: [WorkGoal.Day]?, balance: WorkGoal.Balance? = nil, failure: String?, updated: Date?, calendar: Calendar) -> String {
		guard let days else { return failure ?? "Asks Dr. Plano for your working times …" }
		func names(_ source: WorkGoal.Day.Source) -> String {
			let formatter = TimeTracking.formatter("EEE", calendar)
			return days.filter { $0.source == source }.map { formatter.string(from: $0.day) }.joined(separator: ", ")
		}
		func seconds(_ source: WorkGoal.Day.Source) -> TimeInterval {
			WorkGoal.total(days.filter { $0.source == source })
		}
		let total = WorkGoal.total(days)
		var lines = ["Work in the last 7 days: \(WorkGoal.hours(total)) of \(WorkGoal.hours(WorkGoal.goal))"]
		if seconds(.booked) > 0 { lines.append("Dr. Plano: \(WorkGoal.hours(seconds(.booked))) (\(names(.booked)))") }
		let assumed = days.filter { $0.source == .assumed }
		if !assumed.isEmpty {
			lines.append("Assumption: \(WorkGoal.hours(WorkGoal.assumedDay)) for \(names(.assumed)). Dr. Plano has no working time for "
				+ (assumed.count == 1 ? "this day." : "these days."))
		}
		if seconds(.today) > 0 { lines.append("Today, from Timing: \(WorkGoal.hours(seconds(.today)))") }
		lines.append(total >= WorkGoal.goal ? "The goal is reached." : "\(WorkGoal.hours(WorkGoal.goal - total)) are missing.")
		if let balance {
			let rule = balance.ruleName.isEmpty ? "the ledger of Dr. Plano" : "»\(balance.ruleName)«"
			lines.append("Year, from \(rule): \(WorkGoal.signedHours(balance.hours))" + (balance.runningHours == balance.hours ? "."
				: " before this period, \(WorkGoal.signedHours(balance.runningHours)) with it."))
			if balance.runningAddedHours > 0 {
				let hours = balance.runningHours == balance.hours || balance.addedHours == balance.runningAddedHours
					? WorkGoal.hours(balance.runningAddedHours * 3600)
					: "\(WorkGoal.hours(balance.addedHours * 3600)) and \(WorkGoal.hours(balance.runningAddedHours * 3600))"
				lines.append("This counts \(hours) that Dr. Plano does not have yet: the assumption and today.")
			}
			lines.append("A negative number is underwork: less work than your target. A positive number is overwork.")
		}
		if let failure {
			lines.append("The last update failed: \(failure)")
		}
		if let updated { lines.append("Dr. Plano data from \(TimeTracking.formatter("EEE HH:mm", calendar).string(from: updated))") }
		return lines.joined(separator: "\n")
	}
}
