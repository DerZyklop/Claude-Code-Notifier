import AppKit
import SwiftUI
import Testing
@testable import ClaudeCodeNotifier

/// The rows of the card of a ``FlyoutFixture``.
@MainActor
private final class RowsModel: ObservableObject {
	@Published var rows = 0
	/// The most rows that the card shows.
	static let max = 5
}

/// The content of the card of a ``FlyoutFixture``: one line for each row up to ``RowsModel/max``, and the hint with
/// the count of the others.
private struct Rows: View {
	@ObservedObject var model: RowsModel

	var body: some View {
		VStack(spacing: 0) {
			ForEach(0..<min(model.rows, RowsModel.max), id: \.self) { Text("Row \($0)").frame(minWidth: 300) }
			if model.rows > RowsModel.max { MoreHint(count: model.rows - RowsModel.max, isHighlighted: false) }
		}
	}
}

/// A card with rows as its content.
@MainActor
private struct FlyoutFixture {
	let model = RowsModel()
	let card: FlyoutCard

	init(rows: Int) {
		card = FlyoutCard(title: "Rows") { [model] in Rows(model: model) }
		set(rows)
	}

	/// Gives the card `rows` rows, like the menu does.
	func set(_ rows: Int) {
		model.rows = rows
		card.show(hasMore: rows > RowsModel.max)
	}

	var size: NSSize { card.item.view?.frame.size ?? .zero }
}

@MainActor @Suite struct FlyoutCardTests {
	@Test func aCardWithMoreRowsHasTheFlyout() throws {
		let fixture = FlyoutFixture(rows: 7)
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		// The arrow keys stop at the card.
		#expect(fixture.card.item.isEnabled)
		#expect(fixture.card.item.title == "Rows")
		#expect(fixture.card.item.view != nil)
		// The rows of the flyout enable their items themselves.
		#expect(!fixture.card.flyout.autoenablesItems)
		#expect(!fixture.card.isOpen)
	}

	@Test func aCardWithoutMoreRowsHasNoFlyout() throws {
		let fixture = FlyoutFixture(rows: 5)
		#expect(fixture.card.item.submenu == nil)
		#expect(!fixture.card.item.isEnabled)
		// A card that never got its rows has none too.
		let card = FlyoutCard(title: "Empty") { Text("Empty") }
		#expect(card.item.submenu == nil)
		#expect(!card.item.isEnabled)
	}

	@Test func theSilenceChoicesOfARowTakeThePlaceOfTheFlyout() throws {
		let fixture = FlyoutFixture(rows: 6)
		var silenced: [TimeInterval] = []
		let silenceMenu = SilenceMenu()
		let target = SilenceTarget(kind: .session, end: nil, silence: { silenced.append($0) }, unsilence: {})
		silenceMenu.toggle(on: fixture.card.item, rowID: "row-0", target: target) { fixture.card.replaceFlyout(with: $0) }
		let choices = try #require(fixture.card.item.submenu)
		#expect(choices !== fixture.card.flyout)
		silenceMenu.choose(try #require(choices.items.first { $0.title == "For 30 Minutes" }))
		#expect(silenced == [1800])
		// The choices go, and the card has its flyout again.
		silenceMenu.remove()
		#expect(silenceMenu.row == nil)
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		#expect(fixture.card.item.isEnabled)
	}

	@Test func theFlyoutStaysWhileItIsOpen() throws {
		let fixture = FlyoutFixture(rows: 6)
		#expect(fixture.card.opens == 0)
		fixture.card.opened()
		#expect(fixture.card.isOpen)
		#expect(fixture.card.opens == 1)
		fixture.set(5)
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		#expect(fixture.card.item.isEnabled)
		fixture.card.closed()
		#expect(!fixture.card.isOpen)
		#expect(fixture.card.item.submenu == nil)
		#expect(!fixture.card.item.isEnabled)
		// The count of the opens tells a flyout that opened again.
		fixture.card.opened()
		#expect(fixture.card.opens == 2)
	}

	@Test func theFlyoutComesBackWithMoreRows() throws {
		let fixture = FlyoutFixture(rows: 5)
		fixture.set(6)
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		#expect(fixture.card.item.isEnabled)
		// A flyout that closes stays with a card that has more rows.
		fixture.card.opened()
		fixture.card.closed()
		#expect(fixture.card.item.submenu === fixture.card.flyout)
	}

	@Test func theItemGetsTheSizeOfItsContent() throws {
		let fixture = FlyoutFixture(rows: 2)
		let small = fixture.size
		#expect(small.width >= 300)
		#expect(small.height > 0 && small.height == small.height.rounded())
		fixture.set(3)
		let large = fixture.size
		#expect(large.height > small.height)
		#expect(large.height == large.height.rounded())
		// The same content in a new card measures the same.
		let fresh = FlyoutFixture(rows: 3)
		#expect(fresh.size.height == large.height)
		// The hint adds a line.
		let cut = FlyoutFixture(rows: 6)
		let full = FlyoutFixture(rows: 5)
		#expect(cut.size.height > full.size.height)
	}

	@Test func theCardTakesTheControlClick() throws {
		let fixture = FlyoutFixture(rows: 7)
		let view = try #require(fixture.card.item.view as? MenuItemKeyView)
		// Else the click opens the row below the pointer, see ``MenuItemKeyView/hitTest(_:)``.
		#expect(view.rightClick != nil)
		// The arrow keys stop at the card once, and the card takes no key.
		#expect(!view.takesKeys)
		#expect(view.autoresizingMask == [.width])
	}

	@Test func theContentFillsTheItemAlsoAfterTheCardGrows() throws {
		let fixture = FlyoutFixture(rows: 0)
		let view = try #require(fixture.card.item.view)
		let content = try #require(view.subviews.first)
		// A card without rows has no height.
		#expect(view.frame.height == 0)
		fixture.set(2)
		#expect(view.frame.height > 0)
		#expect(content.frame == view.bounds)
	}

	@Test func theCardTellsItsHighlightOnce() throws {
		let fixture = FlyoutFixture(rows: 7)
		var told: [Bool] = []
		fixture.card.onHighlight = { told.append($0) }
		let other = NSMenuItem(title: "Other", action: nil, keyEquivalent: "")
		fixture.card.highlight(other)
		fixture.card.highlight(nil)
		#expect(told == [])
		fixture.card.highlight(fixture.card.item)
		// The menu tells the same highlight more than once.
		fixture.card.highlight(fixture.card.item)
		#expect(told == [true])
		fixture.card.highlight(other)
		fixture.card.highlight(nil)
		#expect(told == [true, false])
	}

	@Test func theHintShowsTheCount() {
		let size = NSHostingView(rootView: MoreHint(count: 6, isHighlighted: false)).fittingSize
		#expect(size.height > 0)
		#expect(NSHostingView(rootView: MoreHint(count: 6, isHighlighted: true)).fittingSize.height == size.height)
	}

	@Test func theFoldRowShowsTheCountAndKeepsItsHeight() {
		#expect(MenuSplit.foldText(6) == "6 more")
		let size = NSHostingView(rootView: FoldHint(count: 6, isExpanded: false)).fittingSize
		#expect(size.height > 0)
		#expect(NSHostingView(rootView: FoldHint(count: 6, isExpanded: true, isHighlighted: true)).fittingSize.height == size.height)
		#expect(MenuSplit.unfoldedText == "Show less")
		// The row follows the fold of its card.
		let fold = FoldState()
		#expect(!fold.isExpanded)
		#expect(NSHostingView(rootView: FoldRow(text: "2 silent", fold: fold, focus: MenuButtonFocus())).fittingSize.height == size.height)
	}
}
