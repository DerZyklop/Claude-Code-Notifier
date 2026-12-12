import SwiftUI

/// The usage limits of the Claude accounts, below the card of the Slack response time, see ``SlackResponseCard``. The
/// card shows only the account that VS Code uses, and a hint with the count of the other accounts, see ``short(_:)``.
/// The full list is then a card without a header in a submenu, see ``AccountUsageList`` and ``FlyoutCard``. Each row
/// has the same lines with and without data, so that the height of the card does not change while the data loads.
struct AccountUsageCard: View {
	@ObservedObject var store: AccountUsageStore
	@ObservedObject var clock: MenuClock
	@ObservedObject var model = AccountUsageCardModel()
	/// Opens the accounts tab of the setup window.
	var openSetup: () -> Void = {}
	/// Opens ``usageURL``. A click on a row of the card calls it.
	var openUsage: () -> Void = {}
	/// The card is the narrow box of ``StatsPair``: its header has only the title and the update button, and a row has
	/// no mark of VS Code.
	var isCompact = false

	/// The usage page of the settings of claude.ai. It shows the account that the browser is logged in to.
	static let usageURL = URL(string: "https://claude.ai/new#settings/usage")!

	var body: some View {
		let rest = Self.rest(store.entries)
		VStack(spacing: 0) {
			header
			AccountUsageRows(entries: Self.short(store.entries), now: clock.now, isCompact: isCompact)
				.contentShape(Rectangle())
				.onTapGesture(perform: openUsage)
			if rest > 0 { MoreHint(count: rest, isHighlighted: model.isMoreHighlighted) }
		}
		.menuCard(inPair: isCompact)
	}

	private var header: some View {
		HStack(spacing: 4) {
			Text("Usage").cardTitle()
				.menuTooltip(isCompact ? store.entries.compactMap(\.updated).min().map { "Updated \(SessionCard.elapsed(from: $0, to: clock.now)) ago" } ?? "" : "")
			Spacer(minLength: isCompact ? 4 : 16)
			if store.isLoading {
				ProgressView().controlSize(.mini)
			} else if !isCompact, let updated = store.entries.compactMap(\.updated).min() {
				Text("Updated \(SessionCard.elapsed(from: updated, to: clock.now)) ago")
					.monospacedDigit()
					.foregroundStyle(.secondary)
			}
			Button {
				store.refreshAll()
			} label: {
				Image(systemName: "arrow.clockwise")
			}
			.buttonStyle(.plain)
			.foregroundStyle(.secondary)
			.disabled(store.isLoading)
			.help("Update now. Each update uses a prompt of one token per account.")
			if !isCompact {
				Button("Accounts …", action: openSetup)
					.buttonStyle(.link)
					.help("Add an account or log in to one")
			}
		}
		.lineLimit(1)
		// As high as the header of the card next to it in ``StatsPair``.
		.frame(height: isCompact ? SlackResponseCard.headerHeight : nil)
		.cardHeader()
	}

	/// The account of VS Code first, then the others by their reset time, the soonest first. An account without a reset
	/// time comes last. Accounts with the same reset time keep their order.
	static func sorted(_ entries: [AccountUsageEntry]) -> [AccountUsageEntry] {
		entries.enumerated().sorted { first, second in
			let (a, b) = (first.element, second.element)
			if a.isSessionAccount != b.isSessionAccount { return a.isSessionAccount }
			switch (a.usage?.resetsAt, b.usage?.resetsAt) {
			case let (x?, y?) where x != y: return x < y
			case (_?, nil): return true
			case (nil, _?): return false
			default: return first.offset < second.offset
			}
		}.map(\.element)
	}

	/// The accounts of the short card, in the order of ``sorted(_:)``: only the accounts that VS Code uses. Without such
	/// an account, the card shows all accounts.
	static func short(_ entries: [AccountUsageEntry]) -> [AccountUsageEntry] {
		let sorted = sorted(entries)
		let session = sorted.filter(\.isSessionAccount)
		return session.isEmpty ? sorted : session
	}

	/// The count of the accounts that the short card does not show.
	static func rest(_ entries: [AccountUsageEntry]) -> Int {
		entries.count - short(entries).count
	}

	/// The name, then the plan and the extra usage, for example »Plan: Ultra (Max 20x)« and »Extra usage: off«. The
	/// tooltip leaves out a line without data.
	static func nameTooltip(_ entry: AccountUsageEntry) -> String {
		var lines = [entry.name]
		if let plan = entry.plan {
			if let name = plan.name { lines.append("Plan: " + name + (plan.tier.map { " (\($0))" } ?? "")) }
			if let extra = plan.hasExtraUsageEnabled { lines.append("Extra usage: " + (extra ? "on" : "off")) }
		}
		return lines.joined(separator: "\n")
	}

	/// For example »Reset in 8d«.
	static func resetText(_ reset: Date, now: Date) -> String {
		"Reset in \(SessionCard.elapsed(from: now, to: reset, largestUnitOnly: true))"
	}
}

/// Whether the menu highlights the item of the usage card. Then the hint of the card has the text color, see ``MoreHint``.
@MainActor
final class AccountUsageCardModel: ObservableObject {
	@Published var isMoreHighlighted = false
}

/// All accounts in the order of ``AccountUsageCard/sorted(_:)``, in the flyout of the usage card: a card without a
/// header.
struct AccountUsageList: View {
	@ObservedObject var store: AccountUsageStore
	@ObservedObject var clock: MenuClock

	var body: some View {
		AccountUsageRows(entries: AccountUsageCard.sorted(store.entries), now: clock.now)
			.menuCard()
	}
}

/// One row for each account of `entries`, with a line between two rows.
struct AccountUsageRows: View {
	let entries: [AccountUsageEntry]
	let now: Date
	/// For a narrow card: a row has no mark of VS Code, and its reset time is short, e.g. »8d«.
	var isCompact = false

	var body: some View {
		VStack(spacing: 0) {
			ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
				if index > 0 { Divider().padding(.horizontal, 6) }
				row(entry)
			}
		}
	}

	/// The name and the reset time, then one ``UsagePipe``. Without data, the pipe stays empty and the name line names
	/// the reason.
	private func row(_ entry: AccountUsageEntry) -> some View {
		VStack(alignment: .leading, spacing: 4) {
			HStack(spacing: 4) {
				Text(entry.shortName)
					.lineLimit(1)
					.truncationMode(.middle)
					.menuTooltip(AccountUsageCard.nameTooltip(entry))
				if entry.isSessionAccount, !isCompact {
					Text("VS Code")
						.font(.system(size: NSFont.smallSystemFontSize - 1, weight: .medium))
						.foregroundStyle(.secondary)
						.padding(.horizontal, 4)
						.background(Capsule().fill(Color.primary.opacity(0.1)))
						.menuTooltip("Claude Code in VS Code uses this account. Change it with /login in VS Code.")
				}
				Spacer(minLength: isCompact ? 4 : 8)
				Group {
					status(entry)
					if let reset = entry.usage?.resetsAt {
						Text(isCompact ? SessionCard.elapsed(from: now, to: reset, largestUnitOnly: true) : AccountUsageCard.resetText(reset, now: now))
							.monospacedDigit()
							.foregroundStyle(.secondary)
							.menuTooltip("Resets \(reset.formatted(.dateTime.weekday(.wide).hour().minute()))", alignment: .trailing)
					}
				}
				.font(.system(size: NSFont.smallSystemFontSize))
				.lineLimit(1)
			}
			UsagePipe(usage: entry.usage, now: now)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(.horizontal, 6)
		.padding(.vertical, 4)
	}

	@ViewBuilder
	private func status(_ entry: AccountUsageEntry) -> some View {
		if let failure = entry.failure {
			FailureLabel(text: entry.usage == nil ? failure : "Old data", full: failure, alignment: .trailing)
		} else if entry.usage == nil {
			Text("Loading …").foregroundStyle(.secondary)
		}
	}
}

/// One rounded pipe for both weekly limits: the week fills the upper 2/3, Fable the lower 1/3, each from the left.
/// From 80 % on, a part is red. On hover, one tooltip shows both percentages. The hover area covers the full pipe, and
/// also the free space above and below it.
struct UsagePipe: View {
	let usage: AccountUsage?
	let now: Date

	/// Bootstrap 4 info, its darker hover color, and Bootstrap danger.
	static let weekColor = Color(red: 0x17 / 255, green: 0xa2 / 255, blue: 0xb8 / 255)
	static let fableColor = Color(red: 0x11 / 255, green: 0x7a / 255, blue: 0x8b / 255)
	static let fullColor = Color(red: 0xdc / 255, green: 0x35 / 255, blue: 0x45 / 255)
	/// The free space above and below the pipe in the row, see ``AccountUsageRows``.
	static let hoverMargin: CGFloat = 4
	/// The week gets 2/3 of the height, Fable 1/3.
	static let weekHeight: CGFloat = 12
	static let fableHeight: CGFloat = 6

	var body: some View {
		VStack(spacing: 0) {
			part(usage?.sevenDay, color: Self.weekColor)
				.frame(height: Self.weekHeight)
			part(usage?.fable, color: Self.fableColor)
				.frame(height: Self.fableHeight)
		}
		.background(Color.primary.opacity(0.12))
		.clipShape(Capsule())
		.overlay {
			Rectangle()
				.fill(Color.clear)
				.contentShape(Rectangle())
				.menuTooltip(Self.tooltip(usage, now: now))
				.padding(.vertical, -Self.hoverMargin)
		}
	}

	private func part(_ window: AccountUsage.Window?, color: Color) -> some View {
		GeometryReader { geometry in
			Rectangle()
				.fill(window?.isNearLimit == true ? Self.fullColor : color)
				.frame(width: geometry.size.width * min(max((window?.percent ?? 0) / 100, 0), 1))
		}
	}

	/// For example »Week: 25 %« and »Fable: 6 %« in two lines.
	static func tooltip(_ usage: AccountUsage?, now: Date) -> String {
		guard let usage else { return "No data yet" }
		return [tooltip("Week", usage.sevenDay, hasData: true, reset: usage.resetsAt, now: now),
			tooltip("Fable", usage.fable, hasData: true, reset: usage.resetsAt, now: now)].joined(separator: "\n")
	}

	/// For example »Week: 25 %«. A reset time that differs from `reset`, the time on the name line, is added.
	static func tooltip(_ title: String, _ window: AccountUsage.Window?, hasData: Bool, reset: Date?, now: Date) -> String {
		guard let window else { return hasData ? "No \(title) limit" : "\(title): no data yet" }
		var text = "\(title): \(Int(window.percent.rounded())) %"
		if let own = window.resetsAt, own != reset {
			text += ", reset in \(SessionCard.elapsed(from: now, to: own, largestUnitOnly: true))"
		}
		return text
	}
}
