import Foundation

/// The ⌛ signs at the start of the Bitbucket title of each pull request of the user that waits for a reviewer. Each full
/// workday after the last change of the user adds one sign. Only a change or a comment of the user starts the count
/// again. A comment or a change of a reviewer, a rename of the app, a change of only the description and a merge of the
/// target branch, e.g. of `dev`, do not.
extension MorningOverview {
	/// The time in which a reviewer must react: 24 hours of Monday to Friday.
	static let reactionTime: TimeInterval = 24 * 60 * 60
	/// The ID of the notification for a rename that failed.
	static let waitMarksNotificationID = "morning-overview-wait-marks"

	/// The title without the ⌛ signs at its start, and without the spaces after them.
	static func withoutWaitMarks(_ title: String) -> String {
		title.replacingOccurrences(of: "^(\(staleMark)\u{FE0F}?\\s*)+", with: "", options: .regularExpression)
	}

	/// `title` with `count` ⌛ signs and a space at its start, in place of its old signs.
	static func withWaitMarks(_ count: Int, title: String) -> String {
		let title = withoutWaitMarks(title)
		return count > 0 ? String(repeating: staleMark, count: count) + " " + title : title
	}

	/// The start of ``waitNote``. A first line of a description with this start is a note of the app.
	static let waitNoteStart = "\(staleMark) in the title:"
	/// The first line of the description of a pull request with ⌛ signs. It tells the reviewers what the signs mean.
	static let waitNote = "\(waitNoteStart) the PR gets one \(staleMark) for each 24 h (on workdays) that it waits for a reviewer."

	/// The description without the ``waitNote`` in its first line, and without the empty lines after it.
	static func withoutWaitNote(_ description: String) -> String {
		guard description.hasPrefix(waitNoteStart) else { return description }
		return String(description.drop { $0 != "\n" && $0 != "\r" }.drop { $0.isNewline })
	}

	/// `description` with the ``waitNote`` as its first line if `count` is above 0, else without it.
	static func withWaitNote(_ count: Int, description: String) -> String {
		let description = withoutWaitNote(description)
		guard count > 0 else { return description }
		return description.isEmpty ? waitNote : waitNote + "\n\n" + description
	}

	/// The number of full workdays from `start` to `now`. A workday has 24 hours of Monday to Friday in `calendar`, so the
	/// hours of Saturday and Sunday do not count.
	static func workdays(from start: Date, to now: Date, calendar: Calendar) -> Int {
		var seconds: TimeInterval = 0
		var day = calendar.startOfDay(for: start)
		while day < now, let next = calendar.date(byAdding: .day, value: 1, to: day) {
			// 1 is Sunday and 7 is Saturday, as in ``Report/Schedule/weekdays``.
			if ![1, 7].contains(calendar.component(.weekday, from: day)) {
				seconds += max(0, min(next, now).timeIntervalSince(max(day, start)))
			}
			day = next
		}
		return Int(seconds / reactionTime)
	}

	/// The pull request of the user waits for a reviewer: it has a reviewer, it is no draft, and the next step is not for the user.
	static func waitsForReviewer(_ pullRequest: [String: Any], me: String) -> Bool {
		Bitbucket.isAuthor(of: pullRequest, me: me) && pullRequest["draft"] as? Bool != true
			&& pullRequest["isMyTurn"] as? Bool == false && !reviewers(of: pullRequest).isEmpty
	}

	/// The display names of the reviewers of the pull request.
	private static func reviewers(of pullRequest: [String: Any]) -> Set<String> {
		Set((pullRequest["participants"] as? [[String: Any]] ?? []).filter { $0["role"] as? String == "REVIEWER" }
			.compactMap { ($0["user"] as? [String: Any])?["display_name"] as? String })
	}

	/// The key of the time of the newest change of the user in a pull request, see ``lastOwnChange(_:bitbucket:me:)``.
	static let ownChangeKey = "myLastChange"

	/// The start of the wait for a reviewer: the last change of the user, or the newest comment of the user. The last
	/// change that counts (see ``withCountedChanges(_:last:bitbucket:me:)``) can be of a reviewer, and the newest change
	/// of the user can be a merge of the target branch. So the older of the two is the last change of the user. A comment
	/// counts on its own, because a merge of the target branch keeps the old `updated_on`.
	static func waitStart(of pullRequest: [String: Any], me: String) -> Date? {
		let comments = (pullRequest["newestComments"] as? [[String: Any]] ?? [])
			.filter { ($0["user"] as? [String: Any])?["display_name"] as? String == me }
			.compactMap { Bitbucket.date($0["created_on"] as? String) }
		let change = [pullRequest["updated_on"], pullRequest[ownChangeKey]].compactMap { Bitbucket.date($0 as? String) }.min()
		return ([change].compactMap { $0 } + comments).max()
	}

	/// The most pages of the activity of a pull request that the app reads. 50 entries come on each page.
	static let activityPages = 2

	/// The time of the newest change of the user in the activity of the pull request, e.g. a push or a new reviewer. A
	/// change of only the ⌛ signs in the title is a rename of the app, so it does not count. A change of only the
	/// description does not count either. Without such a change in the pages, or without an answer of Bitbucket, the
	/// result is `nil`.
	static func lastOwnChange(_ id: Int, bitbucket: Bitbucket, me: String) async -> String? {
		let updates = (try? await bitbucket.values("/pullrequests/\(id)/activity", query: ["pagelen": "50"],
			fields: ["update.date", "update.author.display_name", "update.changes"], maxPages: activityPages)) ?? []
		return updates.compactMap { $0["update"] as? [String: Any] }
			.filter { update in
				let changes = update["changes"] as? [String: Any]
				let title = changes?["title"] as? [String: Any]
				let isRename = (title?["old"] as? String).map(withoutWaitMarks) == (title?["new"] as? String).map(withoutWaitMarks) && title != nil
				let isDescriptionOnly = changes?.keys.sorted() == ["description"]
				return (update["author"] as? [String: Any])?["display_name"] as? String == me && !isRename && !isDescriptionOnly
			}
			.compactMap { update in (update["date"] as? String).flatMap { text in Bitbucket.date(text).map { (text, $0) } } }
			.max { $0.1 < $1.1 }?.0
	}

	/// The number of ⌛ signs of a pull request: the full workdays since ``waitStart(of:me:)``, if it waits for a reviewer.
	static func waitDays(of pullRequest: [String: Any], me: String, now: Date, calendar: Calendar) -> Int {
		guard waitsForReviewer(pullRequest, me: me), let start = waitStart(of: pullRequest, me: me) else { return 0 }
		return workdays(from: start, to: now, calendar: calendar)
	}

	// MARK: - Changes that count

	/// The facts of a pull request of the user at the end of the last run.
	struct LastChange: Codable, Equatable {
		/// The `updated_on` that Bitbucket gave, after the rename of the run if there was one.
		var updated: String
		/// The `updated_on` of the last change that counts.
		var counted: String
		/// The newest commit.
		var head: String
	}

	/// The file with the ``LastChange`` of each open pull request of the user.
	@MainActor
	private static func lastChangesFile(_ report: Report) -> URL { report.supportFolder.appendingPathComponent("pull-request-changes.json") }

	/// The ``LastChange`` of each pull request of the user, by the ID as text.
	@MainActor
	static func lastChanges(_ report: Report) -> [String: LastChange] {
		(try? Data(contentsOf: lastChangesFile(report))).flatMap { try? JSONDecoder().decode([String: LastChange].self, from: $0) } ?? [:]
	}

	/// Saves `changes` at once, because the titles on Bitbucket changed, also if the run fails later.
	@MainActor
	static func saveLastChanges(_ changes: [String: LastChange], _ report: Report) {
		let encoder = JSONEncoder()
		encoder.outputFormatting = .sortedKeys
		guard let data = try? encoder.encode(changes) else { return }
		try? FileManager.default.createDirectory(at: report.supportFolder, withIntermediateDirectories: true)
		try? data.write(to: lastChangesFile(report), options: .atomic)
	}

	/// The result of ``withCountedChanges(_:last:bitbucket:me:)`` and ``withWaitMarks(_:changes:bitbucket:me:now:calendar:)``.
	struct CountedChanges {
		var pullRequests: [[String: Any]]
		/// The ``LastChange`` of each open pull request of the user, for the next run.
		var changes: [String: LastChange]
		/// The reasons of the renames that failed.
		var failures: [String] = []
	}

	/// The pull requests with the `updated_on` of the last change that counts, for each pull request of the user. Bitbucket
	/// also changes `updated_on` for a rename of the app and for a merge of the target branch, so the app compares it with
	/// the facts of the last run. If `updated_on` is the same, nothing changed after the rename. If the new commits are
	/// only merges of the target branch, the merge is the change. In both cases, the old time stays. So these changes do
	/// not start the count of ``waitDays(of:me:now:calendar:)`` again, and ``isStale(_:now:)`` does not count them either.
	static func withCountedChanges(_ pullRequests: [[String: Any]], last: [String: LastChange], bitbucket: Bitbucket,
		me: String) async -> CountedChanges {
		var result = CountedChanges(pullRequests: pullRequests, changes: [:])
		for index in pullRequests.indices {
			let pullRequest = pullRequests[index]
			guard Bitbucket.isAuthor(of: pullRequest, me: me), let id = pullRequest["id"] as? Int,
				let updated = pullRequest["updated_on"] as? String, let head = heads(of: [pullRequest]).values.first else { continue }
			var counted = updated
			if let last = last[String(id)] {
				if Bitbucket.date(updated) == Bitbucket.date(last.updated) {
					counted = last.counted
				} else if head != last.head, await hasOnlyMerges(id, after: last.head, bitbucket) {
					counted = last.counted
				}
			}
			result.pullRequests[index]["updated_on"] = counted
			result.changes[String(id)] = LastChange(updated: updated, counted: counted, head: head)
		}
		return result
	}

	/// Each commit of the pull request after `head` is a merge of the target branch, see ``newCommits(after:in:)``. Without
	/// `head` in the commits, e.g. after a rebase, or without an answer of Bitbucket, the commits count as a change.
	private static func hasOnlyMerges(_ id: Int, after head: String, _ bitbucket: Bitbucket) async -> Bool {
		guard let commits = try? await bitbucket.values("/pullrequests/\(id)/commits", query: ["pagelen": "100"],
			fields: ["hash", "parents.hash"], maxPages: commitPages),
			commits.contains(where: { ($0["hash"] as? String)?.hasPrefix(head) == true }) else { return false }
		return newCommits(after: head, in: commits).isEmpty
	}

	// MARK: - Renames

	/// Gives each pull request of the user ``waitDays(of:me:now:calendar:)`` ⌛ signs at the start of its title on Bitbucket.
	/// A pull request that does not wait loses its signs. Only the pull requests with details count, because only they have `isMyTurn`.
	/// A pull request that waits gets the time of ``lastOwnChange(_:bitbucket:me:)``.
	/// - Parameter changes: The result of ``withCountedChanges(_:last:bitbucket:me:)``, with the pull requests after more steps.
	/// - Returns: The pull requests with their titles without ⌛ signs, and the changes with the `updated_on` of each rename.
	static func withWaitMarks(_ changes: CountedChanges, bitbucket: Bitbucket, me: String, now: Date, calendar: Calendar) async -> CountedChanges {
		var result = changes
		for index in changes.pullRequests.indices {
			let pullRequest = changes.pullRequests[index]
			guard let id = pullRequest["id"] as? Int, let title = pullRequest["title"] as? String else { continue }
			result.pullRequests[index]["title"] = withoutWaitMarks(title)
			guard Bitbucket.isAuthor(of: pullRequest, me: me), pullRequest["isMyTurn"] != nil else { continue }
			if waitsForReviewer(pullRequest, me: me), let change = await lastOwnChange(id, bitbucket: bitbucket, me: me) {
				result.pullRequests[index][ownChangeKey] = change
			}
			let count = waitDays(of: result.pullRequests[index], me: me, now: now, calendar: calendar)
			guard withWaitMarks(count, title: title) != title else { continue }
			do {
				if let updated = try await rename(id, to: count, bitbucket: bitbucket) { result.changes[String(id)]?.updated = updated }
			} catch {
				result.failures.append("#\(id): \(error)")
			}
		}
		return result
	}

	/// Sets `count` ⌛ signs at the start of the title of the pull request. Bitbucket removes each reviewer that a change
	/// leaves out, so the change sends the reviewers again, with the description. The description gets the ``waitNote``
	/// with the signs and loses it without them.
	/// - Returns: The `updated_on` of the renamed pull request, or `nil` if the title is right already.
	private static func rename(_ id: Int, to count: Int, bitbucket: Bitbucket) async throws -> String? {
		let current = try await bitbucket.object("/pullrequests/\(id)")
		guard let title = current["title"] as? String, withWaitMarks(count, title: title) != title else { return nil }
		let reviewers = current["reviewers"] as? [[String: Any]]
		let uuids = reviewers?.compactMap { $0["uuid"] as? String } ?? []
		guard let reviewers, uuids.count == reviewers.count else { throw RenameFailure.noReviewers }
		var body: [String: Any] = ["title": withWaitMarks(count, title: title), "reviewers": uuids.map { ["uuid": $0] }]
		let description = current["description"] as? String
		if description != nil || count > 0 { body["description"] = withWaitNote(count, description: description ?? "") }
		if let close = current["close_source_branch"] as? Bool { body["close_source_branch"] = close }
		return try await bitbucket.put("/pullrequests/\(id)", body: body)["updated_on"] as? String
	}

	enum RenameFailure: Error, CustomStringConvertible {
		case noReviewers

		var description: String { "Bitbucket gave no reviewers, so a new title could remove them." }
	}
}
