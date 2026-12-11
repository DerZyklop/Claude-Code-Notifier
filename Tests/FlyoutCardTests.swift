import AppKit
import SwiftUI
import Testing
@testable import ClaudeCodeNotifier

/// A card with the short session card of a ``SessionCardFixture`` as its content.
@MainActor
private struct FlyoutFixture {
	let sessions: SessionCardFixture
	let model = SessionCardModel()
	let card: FlyoutCard

	init(sessions count: Int) throws {
		sessions = try SessionCardFixture(states: Array(repeating: .yourTurn, count: count), cwds: Array(repeating: "/tmp/one", count: count))
		card = FlyoutCard(title: "Sessions") { [model, sessions] in
			ShortSessionCard(model: model, store: sessions.store, setup: sessions.setup, clock: MenuClock())
		}
		sync()
	}

	/// Gives the card the sessions of the store, like the menu does.
	func sync() {
		model.parts = SessionCard.shortParts(of: sessions.store, max: MenuSplit.maxSessions)
		card.show(hasMore: model.parts != SessionCard.parts(of: sessions.store))
	}

	var size: NSSize { card.item.view?.frame.size ?? .zero }
}

@MainActor @Suite struct FlyoutCardTests {
	@Test func aCardWithMoreRowsHasTheFlyout() throws {
		let fixture = try FlyoutFixture(sessions: 7)
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		// The arrow keys stop at the card.
		#expect(fixture.card.item.isEnabled)
		#expect(fixture.card.item.title == "Sessions")
		#expect(fixture.card.item.view != nil)
		// The rows of the flyout enable their items themselves.
		#expect(!fixture.card.flyout.autoenablesItems)
		#expect(!fixture.card.isOpen)
	}

	@Test func aCardWithoutMoreRowsHasNoFlyout() throws {
		let fixture = try FlyoutFixture(sessions: 5)
		#expect(fixture.card.item.submenu == nil)
		#expect(!fixture.card.item.isEnabled)
		// A card that never got its rows has none too.
		let card = FlyoutCard(title: "Empty") { Text("Empty") }
		#expect(card.item.submenu == nil)
		#expect(!card.item.isEnabled)
	}

	@Test func aCardWithASilentSessionHasTheFlyout() throws {
		let fixture = try FlyoutFixture(sessions: 3)
		#expect(fixture.card.item.submenu == nil)
		// The silent session is only in the flyout, so the card needs it also with few sessions.
		fixture.sessions.store.silence("session-1", for: 900)
		fixture.sync()
		#expect(fixture.model.parts.compactMap(\.session?.id).sorted() == ["session-0", "session-2"])
		#expect(fixture.model.parts.last?.content == .more(1))
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		#expect(fixture.card.item.isEnabled)
		// The silence ends: the card shows all sessions and loses the flyout.
		fixture.sessions.store.unsilence("session-1")
		fixture.sync()
		#expect(fixture.model.parts == SessionCard.parts(of: fixture.sessions.store))
		#expect(fixture.card.item.submenu == nil)
		#expect(!fixture.card.item.isEnabled)
	}

	@Test func aCardWithOnlySilentSessionsKeepsTheFlyout() throws {
		let fixture = try FlyoutFixture(sessions: 2)
		for id in fixture.sessions.store.sessions.keys { fixture.sessions.store.silence(id, for: 900) }
		fixture.sync()
		#expect(fixture.model.parts.map(\.content) == [.header, .empty(hasHidden: true), .more(2)])
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		#expect(fixture.size.height > 0)
	}

	@Test func theSilenceChoicesOfARowThatGetsSilentGiveTheFlyoutBack() throws {
		let fixture = try FlyoutFixture(sessions: 6)
		let store = fixture.sessions.store
		let session = try #require(fixture.model.parts.compactMap(\.session).first)
		let silenceMenu = SilenceMenu()
		let target = SilenceTarget(kind: .session, end: nil, silence: { store.silence(session.id, for: $0) }, unsilence: { store.unsilence(session.id) })
		silenceMenu.toggle(on: fixture.card.item, rowID: session.id, target: target) { fixture.card.replaceFlyout(with: $0) }
		let choices = try #require(fixture.card.item.submenu)
		#expect(choices !== fixture.card.flyout)
		silenceMenu.choose(try #require(choices.items.first { $0.title == "For 30 Minutes" }))
		#expect(store.silences[session.id] != nil)
		// The menu does this for the change of the store: the row is gone, so its choices go too.
		fixture.sync()
		#expect(!fixture.model.parts.contains { $0.session?.id == session.id })
		if !fixture.model.parts.contains(where: { $0.session?.id == silenceMenu.rowID }) { silenceMenu.remove() }
		#expect(silenceMenu.row == nil)
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		#expect(fixture.card.item.isEnabled)
		#expect(fixture.model.parts.compactMap(\.session).count == 5)
		#expect(fixture.model.parts.last?.content == .more(1))
	}

	@Test func theFlyoutStaysWhileItIsOpen() throws {
		let fixture = try FlyoutFixture(sessions: 6)
		#expect(fixture.card.opens == 0)
		fixture.card.opened()
		#expect(fixture.card.isOpen)
		#expect(fixture.card.opens == 1)
		fixture.sessions.store.hide("session-0")
		fixture.sync()
		#expect(fixture.model.parts.last?.content != .more(1))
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
		let fixture = try FlyoutFixture(sessions: 5)
		try fixture.sessions.set(.yourTurn, session: 5, cwd: "/tmp/one")
		fixture.sync()
		#expect(fixture.model.parts.last?.content == .more(1))
		#expect(fixture.card.item.submenu === fixture.card.flyout)
		#expect(fixture.card.item.isEnabled)
		// A flyout that closes stays with a card that has more rows.
		fixture.card.opened()
		fixture.card.closed()
		#expect(fixture.card.item.submenu === fixture.card.flyout)
	}

	@Test func theItemGetsTheSizeOfItsContent() throws {
		let fixture = try FlyoutFixture(sessions: 2)
		let small = fixture.size
		#expect(small.width >= 300)
		#expect(small.height > 0 && small.height == small.height.rounded())
		try fixture.sessions.set(.yourTurn, session: 2, cwd: "/tmp/one")
		fixture.sync()
		let large = fixture.size
		#expect(large.height > small.height)
		#expect(large.height == large.height.rounded())
		// The same content in a new card measures the same.
		let fresh = try FlyoutFixture(sessions: 3)
		#expect(fresh.size.height == large.height)
		// The hint adds a line.
		let cut = try FlyoutFixture(sessions: 6)
		let full = try FlyoutFixture(sessions: 5)
		#expect(cut.size.height > full.size.height)
	}

	@Test func theCardTakesTheControlClick() throws {
		let fixture = try FlyoutFixture(sessions: 7)
		let view = try #require(fixture.card.item.view as? MenuItemKeyView)
		// Else the click opens the row below the pointer, see ``MenuItemKeyView/hitTest(_:)``.
		#expect(view.rightClick != nil)
		// The arrow keys stop at the card once, and the card takes no key.
		#expect(!view.takesKeys)
		#expect(view.autoresizingMask == [.width])
	}

	@Test func theContentFillsTheItemAlsoAfterTheCardGrows() throws {
		let sessions = try SessionCardFixture(states: [.working, .yourTurn])
		let model = SessionCardModel()
		let card = FlyoutCard(title: "Sessions") {
			ShortSessionCard(model: model, store: sessions.store, setup: sessions.setup, clock: MenuClock())
		}
		let view = try #require(card.item.view)
		let content = try #require(view.subviews.first)
		// A card without parts has no height.
		#expect(view.frame.height == 0)
		model.parts = SessionCard.parts(of: sessions.store)
		card.show(hasMore: false)
		#expect(view.frame.height > 0)
		#expect(content.frame == view.bounds)
	}

	@Test func theCardTellsItsHighlightOnce() throws {
		let fixture = try FlyoutFixture(sessions: 7)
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
}
