import AppKit

/// The row of a report in the menu. Its title names the state of the report. A click on the row opens the file of the
/// report. Its submenu has normal items, one below the other: update or stop, open, stats for a kind with a stats file,
/// and the reason of a failure. A click on an item closes the menu. The owner of the menu calls ``refresh(now:)`` when the report changes and every second while
/// the menu is open, so the row and the items follow the report.
@MainActor
final class ReportMenu: NSObject {
	/// Marks a report file that you did not open yet.
	static let unreadDot = "●"
	static let stopTitle = "Stop It!"

	let report: Report
	let item: NSMenuItem
	private let updateItem = NSMenuItem(title: "", action: #selector(ReportMenu.updateReport), keyEquivalent: "")
	private let openItem = NSMenuItem(title: "", action: #selector(ReportMenu.openReport), keyEquivalent: "")
	/// Only for a kind with a stats file.
	private let statsItem: NSMenuItem?
	/// The reason of a failure, gray. A click does nothing.
	private let reasonItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

	init(report: Report) {
		self.report = report
		item = NSMenuItem(title: report.kind.title, action: nil, keyEquivalent: "")
		statsItem = report.kind.statsFileName == nil ? nil : NSMenuItem(title: "Stats", action: #selector(ReportMenu.openStats), keyEquivalent: "")
		super.init()
		let submenu = NSMenu()
		// The items follow the report, see ``refresh(now:)``.
		submenu.autoenablesItems = false
		reasonItem.isEnabled = false
		for item in [updateItem, openItem, statsItem, reasonItem].compactMap({ $0 }) {
			item.target = self
			submenu.addItem(item)
		}
		item.submenu = submenu
		// The submenu gives the row its own action. So the row gets the action after the submenu.
		item.target = self
		item.action = #selector(ReportMenu.openReport)
		refresh(now: Date())
	}

	/// Makes the row and the items of the submenu match the report. Each value changes only when it differs, so that
	/// the open menu does not draw without a reason.
	func refresh(now: Date) {
		let failure = report.failure
		let title = Self.title(report.kind.title, isRunning: report.isRunning, started: report.runStarted, hasFailure: failure != nil,
			isUnread: report.isUnread, now: now)
		Self.set(title, on: item)
		if item.toolTip != failure { item.toolTip = failure }
		let updateTitle = Self.updateTitle(isRunning: report.isRunning, hasFailure: failure != nil)
		if updateItem.title != updateTitle { updateItem.title = updateTitle }
		Self.set(report.isUnread ? "Open \(Self.unreadDot)" : "Open", on: openItem)
		let canOpen = Self.exists(report.fileURL)
		if openItem.isEnabled != canOpen { openItem.isEnabled = canOpen }
		let canOpenStats = Self.exists(report.statsFileURL)
		if let statsItem, statsItem.isEnabled != canOpenStats { statsItem.isEnabled = canOpenStats }
		let reason = failure?.cut(to: 80) ?? ""
		if reasonItem.title != reason { reasonItem.title = reason }
		if reasonItem.toolTip != failure { reasonItem.toolTip = failure }
		if reasonItem.isHidden != (failure == nil) { reasonItem.isHidden = failure == nil }
	}

	/// Gives `item` the title, with a purple ``unreadDot``, see ``coloredTitle(_:)``.
	private static func set(_ title: String, on item: NSMenuItem) {
		if item.title != title { item.title = title }
		let colored = coloredTitle(title)
		if item.attributedTitle != colored { item.attributedTitle = colored }
	}

	private static func exists(_ file: URL?) -> Bool {
		file.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
	}

	/// The title of the row of a report: `title`, then the state of the report, then ``unreadDot`` for a file that
	/// you did not open yet. A running report shows the time since `started`, e.g. »DiDi – updating … 3m«. Else a
	/// failure shows »failed«.
	static func title(_ title: String, isRunning: Bool, started: Date?, hasFailure: Bool, isUnread: Bool, now: Date) -> String {
		var text = title
		if isRunning {
			text += " – updating …"
			if let started { text += " " + SessionCard.elapsed(from: started, to: now, largestUnitOnly: true) }
		} else if hasFailure {
			text += " – failed"
		}
		return isUnread ? "\(text) \(unreadDot)" : text
	}

	/// The title of the first item of the submenu. It names what a click does: it stops a running report, and it
	/// starts a run else.
	static func updateTitle(isRunning: Bool, hasFailure: Bool) -> String {
		isRunning ? stopTitle : hasFailure ? "Try Again" : "Update Now"
	}

	/// `title` in the font of the menu, with ``unreadDot`` at its end in the color of a report. `nil` for a title
	/// without the dot.
	static func coloredTitle(_ title: String) -> NSAttributedString? {
		guard title.hasSuffix(unreadDot) else { return nil }
		let text = NSMutableAttributedString(string: title, attributes: [.font: NSFont.menuFont(ofSize: 0)])
		let length = (unreadDot as NSString).length
		text.addAttribute(.foregroundColor, value: Spinner.reportColor, range: NSRange(location: text.length - length, length: length))
		return text
	}

	// MARK: - Actions

	@objc private func updateReport() {
		if report.isRunning {
			report.stop()
		} else {
			Task { await report.update() }
		}
	}

	/// Opens the file and removes the mark of a new file. Does nothing without a file.
	@objc private func openReport() {
		guard Self.exists(report.fileURL) else { return }
		report.openFile()
	}

	@objc private func openStats() {
		report.openStats()
	}
}
