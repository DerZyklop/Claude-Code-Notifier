import AppKit
import SwiftUI

/// The first line of the menu: one pipe for the work of the last 7 days, see ``WorkGoal``. The full width is the
/// goal. Each day with work is one segment, the oldest on the left. The color of a segment names its source. Work
/// above the goal is a red part at the right end, which grows and pushes the segments to the left. The
/// view next to the menu explains both pipes, see ``WorkGoalDetail``. Behind the pipe: the hours that are missing
/// to the goal. At the end, a ``RefreshButton`` for both pipes. Below the pipe, a second pipe for the over- or underwork of the year, see ``WorkGoal/Balance``.
struct WorkGoalBar: View {
	@ObservedObject var store: WorkGoalStore
	@ObservedObject var clock: MenuClock

	/// The colors of ``UsagePipe``, and the green of a reached goal.
	static let bookedColor = UsagePipe.weekColor
	static let todayColor = UsagePipe.fableColor
	static let reachedColor = Tint.good
	/// The work above the goal.
	static let overColor = Tint.bad
	/// The hours of an assumption are not sure.
	static let assumedColor = Tint.caution
	/// Not the yellow of an assumption.
	static let underworkColor = Tint.warn
	static let height: CGFloat = 8
	/// The hours of over- or underwork that fill a half of the second pipe: the target of one week.
	static let balanceScale: Double = 30

	var body: some View {
		let days = store.days(at: clock.now)
		let balance = store.balance(at: clock.now)
		HStack(spacing: Space.s) {
			bars(days, balance)
			// A click asks Dr. Plano now, also when the data is newer than one hour.
			RefreshButton(isLoading: store.isRefreshing, updated: store.updated, now: clock.now, showsLabel: false) {
				store.refreshToday()
				Task { await store.refresh() }
			}
		}
		.font(Typo.small)
		.lineLimit(1)
		.padding(.horizontal, Space.m)
		.padding(.vertical, Space.xs)
		.frame(minWidth: 300)
	}

	/// A grid, so that the two pipes have the same width behind texts of different widths.
	private func bars(_ days: [WorkGoal.Day]?, _ balance: WorkGoal.Balance?) -> some View {
		Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 5) {
			GridRow {
				Self.pipe(days ?? [])
				label(days)
			}
			if days != nil, let balance {
				GridRow {
					Self.balancePipe(balance.hours)
					Text(WorkGoal.signedHours(balance.hours))
						.monospacedDigit()
						.foregroundStyle(.secondary)
				}
			}
		}
	}

	/// The first pipe: the work of the 7 days.
	/// - Parameter showsGoal: A line marks the goal when the work is above it, like the zero of ``balancePipe(_:)``.
	static func pipe(_ days: [WorkGoal.Day], showsGoal: Bool = false) -> some View {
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
			// The red part lies above the right end of the segments.
			Rectangle()
				.fill(Self.overColor)
				.frame(width: geometry.size.width * Self.overShare(total))
				.offset(x: geometry.size.width * (1 - Self.overShare(total)))
			if showsGoal, Self.overShare(total) > 0 {
				Rectangle()
					.fill(Color.primary.opacity(0.55))
					.frame(width: 1)
					.offset(x: geometry.size.width * (1 - Self.overShare(total)) - 0.5)
			}
		}
		.frame(height: Self.height)
		.background(Shade.track)
		.clipShape(Capsule())
	}

	/// The share of the pipe that the work above the goal fills, from 0 to 1. At 60 h of work, it is a half.
	static func overShare(_ total: TimeInterval) -> Double {
		total > WorkGoal.goal ? (total - WorkGoal.goal) / total : 0
	}

	/// The work above the goal, for example »2.5 h over«, or `nil` when no tenth of an hour is above it.
	static func over(_ days: [WorkGoal.Day]) -> String? {
		let text = WorkGoal.hours(WorkGoal.total(days) - WorkGoal.goal)
		return WorkGoal.total(days) > WorkGoal.goal && text != "0 h" ? "\(text) over" : nil
	}

	/// The second pipe: the balance of the year. The line in the center is zero. Underwork goes from it to the left,
	/// overwork to the right. A half of the pipe is ``balanceScale``.
	static func balancePipe(_ hours: Double) -> some View {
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
		.background(Shade.track)
		.clipShape(Capsule())
	}

	/// The share of a half of the second pipe that `hours` fill, from 0 to 1.
	static func balanceShare(_ hours: Double) -> Double {
		min(1, abs(hours) / balanceScale)
	}

	@ViewBuilder
	private func label(_ days: [WorkGoal.Day]?) -> some View {
		if let days {
			HStack(spacing: Space.xs) {
				if store.failure != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Tint.warn) }
				if let remaining = Self.remaining(days) {
					Text(remaining)
						.monospacedDigit()
						.foregroundStyle(.secondary)
				} else if let over = Self.over(days) {
					Text(over)
						.monospacedDigit()
						.foregroundStyle(Self.overColor)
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
	/// a check mark, or the work above the goal, see ``over(_:)``.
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
}
