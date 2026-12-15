import AppKit
import SwiftUI

/// The parts of ``SessionCard`` that the menu shows now. The view of each menu item reads its part from here, so a
/// change of the sessions changes the views in place.
@MainActor
final class SessionCardModel: ObservableObject {
	@Published var parts: [SessionCard.Part] = []
	/// The place of the part whose menu item is highlighted, by the pointer or by the arrow keys.
	@Published var highlightedSlot: Int?
	/// Whether the menu highlights an item at all, also one outside the card.
	@Published var hasHighlight = false
	/// The end of the silence of each silent session, by its ID, see ``SessionStore/silences``.
	@Published var silenceEnds: [String: Date] = [:]
	/// Whether the card shows its hidden sessions too, see ``FoldHint``.
	@Published var isExpanded = false
}

/// The menu items of ``SessionCard``: one item for each part, so that the arrow keys reach each session. Return opens
/// the chat of the highlighted session, like a click on its row. Only the items of the sessions and of the fold row
/// are enabled, so the arrow keys skip the other parts. Return on the fold row shows or hides the hidden sessions.
/// An item shows the part at its place, not a fixed session. When the order of the sessions changes, the items stay
/// and their views change. So the highlight of the menu keeps its place.
/// Two cards can share one store and one silence menu.
@MainActor
final class SessionCardItems {
	let model = SessionCardModel()
	/// The items of the last ``add(to:)``, in the order of ``SessionCardModel/parts``.
	private(set) var items: [NSMenuItem] = []
	private weak var menu: NSMenu?
	private let store: SessionStore
	private let setup: HookSetup
	private let clock: MenuClock
	private let running: () -> [(title: String, started: Date?)]
	private let hasHeader: Bool
	private let isBoxed: Bool
	/// Whether the card hides its silent sessions and the sessions above its limit, and has a fold row for them.
	private let folds: Bool
	private let open: (Session) -> Void
	/// The silence choices of the rows, see ``SilenceMenu``.
	let silenceMenu: SilenceMenu
	/// The text of the search of the menu. With a text, the card shows each session that fits it, see
	/// ``SessionCard/foundParts(of:running:query:)``. ``sync()`` shows a new text.
	var query = ""

	/// - Parameters:
	///   - running: The title and the start of each running report. They get a row above the sessions.
	///   - silenceMenu: Opens the silence choices of a session for a right-click on its row and for a press on its
	///     bell. The owner of the menu starts and closes it. Without one, the card gets its own.
	///   - open: Opens the chat of a session, for a click and for a key of ``MenuItemKeyView/chooseKeys``.
	///   - hasHeader: Without it, the first row is the top of the card.
	///   - isBoxed: Without it, the card has no border and no fill.
	///   - folds: The card then shows only the sessions that need you most, and a fold row for the others, see
	///     ``SessionCard/foldedParts(of:running:isExpanded:max:now:)``.
	init(store: SessionStore, setup: HookSetup, clock: MenuClock, running: @escaping () -> [(title: String, started: Date?)] = { [] },
		silenceMenu: SilenceMenu? = nil, open: @escaping (Session) -> Void, hasHeader: Bool = true,
		isBoxed: Bool = true, folds: Bool = false) {
		self.store = store
		self.setup = setup
		self.clock = clock
		self.running = running
		self.hasHeader = hasHeader
		self.isBoxed = isBoxed
		self.folds = folds
		let silenceMenu = silenceMenu ?? SilenceMenu()
		self.silenceMenu = silenceMenu
		self.open = open
		silenceMenu.add(SilenceMenu.Rows(items: { [weak self] in self?.items ?? [] },
			target: { [weak self] item in self.flatMap { card in card.session(of: item).map(card.silenceTarget(for:)) } }))
	}

	/// Adds the items of the card at the end of `menu`. The card enables only the items of the sessions, also while
	/// the menu is open. So the menu does not enable its items itself from now on.
	func add(to menu: NSMenu) {
		menu.autoenablesItems = false
		self.menu = menu
		query = ""
		items = []
		model.parts = []
		model.isExpanded = false
		highlight(nil)
		sync()
	}

	/// Forgets the menu. Only the items of an open menu need ``sync()``. The card hides its hidden sessions again.
	func close() {
		menu = nil
		query = ""
		model.isExpanded = false
		highlight(nil)
	}

	/// Shows or hides the hidden sessions. The fold row is the last part of the card in both cases.
	func toggleFold() {
		model.isExpanded.toggle()
		sync()
		// TEMP-GROW-LOG
		logSizes("at once")
		let timer = Timer(timeInterval: 0.3, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.logSizes("later") } }
		RunLoop.main.add(timer, forMode: .common)
	}

	// TEMP-GROW-LOG
	private func logSizes(_ label: String) {
		guard let menu else { return }
		let window = items.first?.view?.window
		let all = menu.items.map { item in
			item.view.map { "\(Int($0.frame.width))x\(Int($0.frame.height))\(items.contains(item) ? "*" : "")" } ?? "-"
		}.joined(separator: " ")
		BellLog.write("GROW \(label) expanded=\(model.isExpanded) window=\(window?.frame.size ?? .zero) items=\(all)")
	}

	/// What the row of `session` silences: this session only.
	func silenceTarget(for session: Session) -> SilenceTarget {
		let id = session.id
		return SilenceTarget(kind: .session, end: store.silences[id]?.end, silence: { [store] in store.silence(id, for: $0) },
			unsilence: { [store] in store.unsilence(id) })
	}

	/// Makes the items match the sessions and the running reports, e.g. when a session starts while the menu is open.
	func sync() {
		guard let menu else { return }
		let old = model.parts
		let parts = !query.isEmpty ? SessionCard.foundParts(of: store, running: running(), query: query)
			: folds ? SessionCard.foldedParts(of: store, running: running(), isExpanded: model.isExpanded)
			: SessionCard.parts(of: store, running: running(), hasHeader: hasHeader)
		// A new item measures its part, so the parts come first.
		if parts != old { model.parts = parts }
		let silenceEnds = store.silences.mapValues(\.end)
		if model.silenceEnds != silenceEnds { model.silenceEnds = silenceEnds }
		if let item = silenceMenu.row, items.firstIndex(of: item).map({ $0 >= parts.count }) == true { silenceMenu.remove() }
		// A closed menu did not set the width of its views, so each view gets the width that its part needs.
		let isShown = items.first?.view?.window != nil
		// An item that comes later gets the width of the card, so that the open menu does not get wider.
		let width = old.isEmpty || !isShown ? nil : items.first?.view?.frame.width
		for slot in 0..<min(items.count, old.count, parts.count) where isShown ? !parts[slot].hasHeight(of: old[slot]) : parts[slot] != old[slot] {
			guard isShown else {
				// In a closed menu, the view of a new part gets its width too.
				items[slot].view?.frame.size = size(ofSlot: slot)
				continue
			}
			// The open menu does not always give an item the new height of its view, e.g. for the item below the
			// pointer. Then it leaves gaps between the items. So a part with another height gets a new item.
			let item = items[slot]
			let new = makeItem(slot: slot, width: width)
			let index = menu.index(of: item)
			if silenceMenu.row === item { silenceMenu.remove() }
			if model.highlightedSlot == slot { highlight(nil) }
			menu.removeItem(item)
			menu.insertItem(new, at: index)
			items[slot] = new
		}
		while items.count > parts.count { menu.removeItem(items.removeLast()) }
		while items.count < parts.count {
			let item = makeItem(slot: items.count, width: width)
			menu.insertItem(item, at: items.last.map { menu.index(of: $0) + 1 } ?? menu.numberOfItems)
			items.append(item)
		}
		for (slot, part) in parts.enumerated() {
			let item = items[slot]
			// The view draws the item. The title is for the type-select of the menu.
			let title = part.session?.name ?? ""
			if item.title != title { item.title = title }
			// The arrow keys stop only at the sessions and at the fold row.
			let takesKeys = part.session != nil || part.isFold
			if item.isEnabled != takesKeys { item.isEnabled = takesKeys }
		}
		// The highlighted item can show a part without a session now, or be gone.
		if let slot = model.highlightedSlot, !(slot < parts.count && (parts[slot].session != nil || parts[slot].isFold)) { highlight(nil) }
	}

	/// Tells the card which item the menu highlights now, see `menu(_:willHighlight:)`. Only the view of this item
	/// takes the keys.
	func highlight(_ item: NSMenuItem?) {
		let slot = item.flatMap { items.firstIndex(of: $0) }.flatMap { slot in
			model.parts.indices.contains(slot) && (model.parts[slot].session != nil || model.parts[slot].isFold) ? slot : nil
		}
		if model.highlightedSlot != slot { model.highlightedSlot = slot }
		if model.hasHighlight != (item != nil) { model.hasHighlight = item != nil }
		for (index, cardItem) in items.enumerated() { (cardItem.view as? MenuItemKeyView)?.takesKeys = index == slot }
	}

	/// The session that `item` shows now.
	func session(of item: NSMenuItem) -> Session? {
		guard let slot = items.firstIndex(of: item), model.parts.indices.contains(slot) else { return nil }
		return model.parts[slot].session
	}

	/// Shows or hides the hidden sessions for a click on the fold row, after the row handled the click. The items of
	/// the card change then, also the item of the fold row itself.
	private func toggleFoldAfterClick() {
		let timer = Timer(timeInterval: 0, repeats: false) { [weak self] _ in
			MainActor.assumeIsolated { self?.toggleFold() }
		}
		// The `common` modes include the one the run loop uses while a menu is open.
		RunLoop.main.add(timer, forMode: .common)
	}

	/// Whether `item` shows the fold row now.
	private func isFold(_ item: NSMenuItem) -> Bool {
		guard let slot = items.firstIndex(of: item), model.parts.indices.contains(slot) else { return false }
		return model.parts[slot].isFold
	}

	/// - Parameter width: The width of the view, or `nil` for the width that the part needs. The menu is at least as
	///   wide as the view of each new item.
	private func makeItem(slot: Int, width: CGFloat?) -> NSMenuItem {
		let card = NSHostingView(rootView: card(slot: slot))
		// Measured before `sizingOptions` is empty: then the view leaves its size to the menu and measures 0.
		card.frame.size = size(ofSlot: slot, in: card)
		if let width { card.frame.size.width = width }
		card.sizingOptions = []
		let view = MenuItemKeyView(content: card)
		// The menu sets the width.
		view.autoresizingMask = [.width]
		let item = NSMenuItem()
		item.view = view
		item.isEnabled = false
		// A ⌃-click reaches the view. The menu keeps a right-click for itself, see ``SilenceMenu/watchRightButton()``.
		view.rightClick = { [weak self, weak item] _ in
			if let item { self?.silenceMenu.toggle(on: item) }
		}
		// Opens the session that the item shows at the time of the key, see ``sync()``.
		view.handle = { [weak self, weak item] event in
			guard MenuItemKeyView.chooseKeys.contains(event.keyCode) else { return false }
			if let self, let item {
				if let session = self.session(of: item) { self.open(session) } else if self.isFold(item) { self.toggleFold() }
			}
			return true
		}
		return item
	}

	/// The size that the part at `slot` needs, with a height in whole points, so that the parts touch without a gap.
	/// The view of an item cannot measure itself later, because it leaves its size to the menu. Then a second view with
	/// the same content measures it.
	private func size(ofSlot slot: Int, in view: NSHostingView<SessionCard>? = nil) -> NSSize {
		let size = (view ?? NSHostingView(rootView: card(slot: slot))).fittingSize
		return NSSize(width: size.width, height: size.height.rounded(.up))
	}

	/// Opens or closes the silence choices of the row at `slot`, for its bell. The item of the row has them as its
	/// submenu, like for a ⌃-click on the row.
	func toggleSilence(slot: Int) {
		if items.indices.contains(slot) { silenceMenu.toggle(on: items[slot]) }
	}

	private func card(slot: Int) -> SessionCard {
		SessionCard(model: model, slot: slot, setup: setup, clock: clock, open: open,
			toggleImportant: { [store] in store.toggleImportant($0.id) }, silence: { [weak self] _ in self?.toggleSilence(slot: slot) },
			toggleFold: { [weak self] in self?.toggleFoldAfterClick() }, isBoxed: isBoxed)
	}
}

