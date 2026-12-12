import Foundation
import Testing
@testable import ClaudeCodeNotifier

@Suite struct RefreshButtonTests {
	private let now = Date(timeIntervalSince1970: 1_000_000)

	@Test func youngDataNamesItsAgeInTheTooltip() {
		let updated = now.addingTimeInterval(-59)
		#expect(RefreshButton.label(updated: updated, now: now) == nil)
		#expect(RefreshButton.tooltip(updated: updated, now: now) == "Updated less than 1m ago. Click to update now.")
		#expect(RefreshButton.tooltip(updated: nil, now: now, note: "It costs a token.") == "Click to update now. It costs a token.")
	}

	@Test func oldDataShowsItsAgeAsText() {
		let updated = now.addingTimeInterval(-202)
		#expect(RefreshButton.label(updated: updated, now: now) == "Updated 3m ago")
		#expect(RefreshButton.tooltip(updated: updated, now: now) == "Click to update now.")
		#expect(RefreshButton.label(updated: now.addingTimeInterval(-60), now: now) == "Updated 1m ago")
		#expect(RefreshButton.label(updated: now.addingTimeInterval(-7300), now: now) == "Updated 2h ago")
		#expect(RefreshButton.label(updated: now.addingTimeInterval(-4 * 86_400), now: now) == "Updated 4d ago")
	}

	@Test func aButtonWithoutTextKeepsTheAgeInTheTooltip() {
		let updated = now.addingTimeInterval(-202)
		#expect(RefreshButton.label(updated: updated, now: now, showsLabel: false) == nil)
		#expect(RefreshButton.tooltip(updated: updated, now: now, showsLabel: false) == "Updated 3m ago. Click to update now.")
	}

	@Test func theArrowStartsAtTheAngleOfTheStillArrowAndTurnsOncePerSecond() {
		#expect(RefreshButton.angle(from: now, to: now) == 0)
		#expect(RefreshButton.angle(from: now, to: now.addingTimeInterval(0.25)) == 90)
		#expect(RefreshButton.angle(from: now, to: now.addingTimeInterval(1.5)) == 180)
	}
}
