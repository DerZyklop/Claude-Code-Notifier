import AppKit
import Testing
@testable import ClaudeCodeNotifier

/// A menu with a section between two items.
@MainActor
private struct SectionFixture {
	let menu = NSMenu()
	let section = MenuSection()

	init() {
		menu.addItem(item("Above"))
		section.add(to: menu)
		menu.addItem(item("Below"))
	}

	func item(_ title: String) -> NSMenuItem {
		NSMenuItem(title: title, action: nil, keyEquivalent: "")
	}

	/// The titles of the items that show.
	var titles: [String] { menu.items.filter { !$0.isHidden }.map(\.title) }
}

@MainActor @Suite struct MenuSectionTests {
	@Test func theItemsKeepThePlaceBetweenTheirNeighbors() {
		let fixture = SectionFixture()
		fixture.section.replace(with: [fixture.item("a"), fixture.item("b")])
		#expect(fixture.titles == ["Above", "a", "b", "Below"])
		#expect(fixture.section.items.map(\.title) == ["a", "b"])
		fixture.section.replace(with: [fixture.item("c")])
		#expect(fixture.titles == ["Above", "c", "Below"])
		fixture.section.replace(with: [fixture.item("d"), fixture.item("e"), fixture.item("f")])
		#expect(fixture.titles == ["Above", "d", "e", "f", "Below"])
	}

	/// The card of the Slack response time and the usage card are below the section of the Slack card, see ``StatusMenu``.
	@Test func theItemsBelowASectionKeepTheirOrderWhenTheSectionChanges() {
		let fixture = SectionFixture()
		fixture.menu.addItem(fixture.item("Last"))
		for count in [3, 1, 0, 2] {
			fixture.section.replace(with: (0..<count).map { fixture.item("row \($0)") })
			#expect(fixture.titles == ["Above"] + (0..<count).map { "row \($0)" } + ["Below", "Last"])
		}
	}

	@Test func anEmptySectionKeepsItsPlace() {
		let fixture = SectionFixture()
		#expect(fixture.titles == ["Above", "Below"])
		fixture.section.replace(with: [fixture.item("a")])
		fixture.section.replace(with: [])
		#expect(fixture.titles == ["Above", "Below"])
		#expect(fixture.section.items.isEmpty)
		fixture.section.replace(with: [fixture.item("b")])
		#expect(fixture.titles == ["Above", "b", "Below"])
		#expect(fixture.menu.index(of: fixture.section.items[0]) == fixture.menu.index(of: fixture.section.anchor) + 1)
	}

	@Test func theAnchorIsHiddenAndStays() {
		let fixture = SectionFixture()
		let anchor = fixture.section.anchor
		#expect(anchor.isHidden)
		#expect(!anchor.isEnabled)
		#expect(fixture.menu.index(of: anchor) == 1)
		fixture.section.replace(with: [fixture.item("a")])
		fixture.section.replace(with: [])
		#expect(fixture.section.anchor === anchor)
		#expect(fixture.menu.index(of: anchor) == 1)
		#expect(fixture.menu.numberOfItems == 3)
	}

	@Test func twoSectionsInARowKeepTheirOrder() {
		let menu = NSMenu()
		let (first, second) = (MenuSection(), MenuSection())
		first.add(to: menu)
		second.add(to: menu)
		second.replace(with: [NSMenuItem(title: "b", action: nil, keyEquivalent: "")])
		first.replace(with: [NSMenuItem(title: "a", action: nil, keyEquivalent: "")])
		#expect(menu.items.filter { !$0.isHidden }.map(\.title) == ["a", "b"])
	}

	@Test func theSectionGoesIntoTheMenuAgainAfterTheMenuLostAllItems() {
		let fixture = SectionFixture()
		fixture.section.replace(with: [fixture.item("a")])
		fixture.menu.removeAllItems()
		fixture.menu.addItem(fixture.item("Top"))
		fixture.section.add(to: fixture.menu)
		#expect(fixture.section.items.isEmpty)
		#expect(fixture.titles == ["Top"])
		fixture.section.replace(with: [fixture.item("b")])
		#expect(fixture.titles == ["Top", "b"])
	}

	@Test func theSectionMovesToAnotherMenu() {
		let fixture = SectionFixture()
		let other = NSMenu()
		fixture.section.add(to: other)
		#expect(fixture.menu.numberOfItems == 2)
		fixture.section.replace(with: [fixture.item("a")])
		#expect(other.items.filter { !$0.isHidden }.map(\.title) == ["a"])
		#expect(fixture.titles == ["Above", "Below"])
	}

	@Test func anItemThatLeftTheMenuIsNoProblem() {
		let fixture = SectionFixture()
		let (a, b) = (fixture.item("a"), fixture.item("b"))
		fixture.section.replace(with: [a, b])
		fixture.menu.removeItem(a)
		fixture.section.replace(with: [fixture.item("c")])
		#expect(fixture.titles == ["Above", "c", "Below"])
	}

	@Test func aSectionWithoutAMenuOnlyKeepsItsItems() {
		let section = MenuSection()
		let item = NSMenuItem(title: "a", action: nil, keyEquivalent: "")
		section.replace(with: [item])
		#expect(section.items == [item])
		#expect(item.menu == nil)
	}

	@Test func anItemOfBothSetsStaysInTheMenu() {
		let fixture = SectionFixture()
		let (a, fold) = (fixture.item("a"), fixture.item("fold"))
		fixture.section.replace(with: [a, fold])
		// The menu removes only the items that go. So it keeps its highlight on the item that stays.
		let (b, c) = (fixture.item("b"), fixture.item("c"))
		fixture.section.replace(with: [b, c, fold])
		#expect(fixture.titles == ["Above", "b", "c", "fold", "Below"])
		#expect(fixture.section.items == [b, c, fold])
		#expect(a.menu == nil && fold.menu === fixture.menu)
		fixture.section.replace(with: [fixture.item("d"), fold])
		#expect(fixture.titles == ["Above", "d", "fold", "Below"])
	}
}
