import AppKit
import SwiftUI

/// One GET request to the Sentry API: the count and the first issues of one filter of the issue list, with the auth
/// token of the user. The filter is the URL of the issue list in the browser.
struct Sentry {
	static let tokenVariable = "SENTRY_AUTH_TOKEN"
	/// The URL of the issue list with the filter, e.g. `https://my-org.sentry.io/issues/?project=1&query=is%3Aunresolved`.
	static let urlVariable = "SENTRY_ISSUES_URL"
	/// The variables of the login shell that ``init(environment:get:)`` reads.
	static let variables = [tokenVariable, urlVariable]

	/// `login` with the URL of the tab »Sentry« of the setup window. The URL of the tab wins over ``urlVariable``.
	static func environment(_ login: [String: String], setting: String?) -> [String: String] {
		guard let setting = setting?.trimmingCharacters(in: .whitespacesAndNewlines), !setting.isEmpty else { return login }
		return login.merging([urlVariable: setting]) { $1 }
	}
	/// The parameters of the page that are the filter. The others are for the page only, e.g. `referrer`.
	static let filterParameters: Set<String> = ["query", "project", "environment", "statsPeriod", "start", "end", "utc"]
	/// The order of the issues: the most events in the period of the filter first.
	static let sort = URLQueryItem(name: "sort", value: "freq")
	/// The most issues that the card lists.
	static let shownIssues = 5
	/// The most feedback of users that the card lists, above the issues.
	static let shownFeedback = 3
	/// The filter of the feedback: each feedback of a user that is not resolved.
	static let feedbackQuery = "issue.category:feedback is:unresolved"
	/// The parameters of the page that also are the filter of the feedback.
	static let feedbackParameters: Set<String> = ["project", "environment"]
	/// The order of the feedback: the newest first.
	static let feedbackSort = URLQueryItem(name: "sort", value: "new")

	/// The answer to a request: the body, the HTTP status, and the headers `X-Hits` and `X-Max-Hits`.
	struct Answer {
		var data = Data()
		var status: Int
		var hits: String?
		var maxHits: String?
	}

	struct Count: Equatable {
		var issues: Int
		/// Sentry stops the count at its limit, so the filter can have more issues.
		var isCut = false

		/// For example »12 issues«, »1 issue« or »1000+ issues«.
		var text: String {
			"\(issues)\(isCut ? "+" : "") \(issues == 1 && !isCut ? "issue" : "issues")"
		}
	}

	struct Issue: Equatable, Identifiable {
		var id: String
		/// For example `FRONTEND-1A`.
		var shortID = ""
		var title: String
		/// The page of the issue.
		var url: URL
		/// How bad the issue is, see ``Level``.
		var level = Level.other
		/// The count of the events in the period of the filter.
		var events: Int?
		/// The count of the users with an event in the period of the filter.
		var users: Int?
		/// The time of the newest event, as Sentry gives it. Empty without it.
		var lastSeen = ""
		/// The issue is a feedback of a user. Its title is the message of the user.
		var isFeedback = false

		/// The name of the level, or »Feedback«.
		var kindName: String {
			isFeedback ? "Feedback" : level.name
		}
	}

	/// The level of an issue, for the color of its dot. The cases are in the order of their urgency, the most urgent
	/// one first.
	enum Level: Hashable, CaseIterable {
		/// `error` or `fatal` in Sentry.
		case error
		case warning
		case info
		/// For example `debug`.
		case other

		/// The most urgent level of `issues`, for the dot of the menu bar, see ``StatusMenu``. `nil` without issues.
		static func mostUrgent(of issues: [Issue]) -> Level? {
			allCases.first { level in issues.contains { $0.level == level } }
		}

		/// The color of ``color`` for the icon of the menu bar.
		var iconColor: NSColor {
			switch self {
			case .error: .systemRed
			case .warning: .systemYellow
			case .info: .systemBlue
			case .other: .systemGray
			}
		}

		init(_ name: String?) {
			switch name {
			case "error", "fatal": self = .error
			case "warning": self = .warning
			case "info": self = .info
			default: self = .other
			}
		}

		/// Red for an error, yellow for a warning, blue for an info, else gray.
		var color: Color {
			switch self {
			case .error: Tint.bad
			case .warning: Tint.caution
			case .info: Tint.info
			case .other: .secondary
			}
		}

		var name: String {
			switch self {
			case .error: "Error"
			case .warning: "Warning"
			case .info: "Info"
			case .other: "Other"
			}
		}
	}

	/// The count of all issues of the filter, and the first ``shownIssues`` of them in the order of ``sort``. Also the
	/// newest ``shownFeedback`` feedback of users, see ``feedbackQuery``.
	struct List: Equatable {
		var count: Count
		var issues: [Issue] = []
		var feedback: [Issue] = []
		/// The count of all feedback of users that is not resolved.
		var feedbackCount = 0

		/// The rows of the card from the top: the feedback, then the issues.
		var rows: [Issue] {
			feedback + issues
		}

		/// For example »12 issues · 0 feedback«.
		var text: String {
			"\(count.text) · \(feedbackCount) feedback"
		}
	}

	enum Failure: Error, CustomStringConvertible {
		case noFilter, noToken, badURL, status(Int), noCount

		var description: String {
			switch self {
			case .noFilter: "No issue list is set. Open »Setup …« in the menu, then enter the URL in the tab »Sentry«."
			case .noToken: "\(Sentry.tokenVariable) is not set in the login shell."
			case .badURL: "The URL of the issue list is no URL of a Sentry issue list."
			case .status(401): "HTTP 401: \(Sentry.tokenVariable) is wrong or expired."
			case .status(403): "HTTP 403: \(Sentry.tokenVariable) needs the scope event:read."
			case .status(let code): "HTTP \(code)."
			case .noCount: "Sentry gave no count."
			}
		}
	}

	/// The page of the issue list, for the browser.
	let page: URL
	/// The request for the count.
	let api: URL
	/// The request for the feedback of users.
	let feedbackAPI: URL
	let token: String
	let get: (URLRequest) async throws -> Answer

	/// - Parameter environment: The filter and the token, see ``environment(_:setting:)``.
	init(environment: [String: String], get: @escaping (URLRequest) async throws -> Answer) throws {
		guard let text = environment[Self.urlVariable] else { throw Failure.noFilter }
		guard let page = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), let api = Self.api(of: page),
			let feedbackAPI = Self.feedbackAPI(of: page) else { throw Failure.badURL }
		guard let token = environment[Self.tokenVariable] else { throw Failure.noToken }
		self.page = Self.sorted(page)
		self.api = api
		self.feedbackAPI = feedbackAPI
		self.token = token
		self.get = get
	}

	/// `page` in the order of ``sort``, so that the browser lists the issues like the card.
	static func sorted(_ page: URL) -> URL {
		guard var components = URLComponents(url: page, resolvingAgainstBaseURL: false) else { return page }
		components.queryItems = (components.queryItems ?? []).filter { $0.name != sort.name } + [sort]
		components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
		return components.url ?? page
	}

	/// The request for the issues of the filter of `page`, see ``request(of:items:)``.
	static func api(of page: URL) -> URL? {
		// The count is in a header, so the body needs only the issues that the card lists.
		request(of: page) { $0.filter { filterParameters.contains($0.name) } + [sort, URLQueryItem(name: "limit", value: "\(shownIssues)")] }
	}

	/// The request for the newest feedback of users in the projects and the environments of `page`, see
	/// ``request(of:items:)``. The query and the period of `page` do not count for the feedback.
	static func feedbackAPI(of page: URL) -> URL? {
		request(of: page) {
			$0.filter { feedbackParameters.contains($0.name) }
				+ [URLQueryItem(name: "query", value: feedbackQuery), feedbackSort, URLQueryItem(name: "limit", value: "\(shownFeedback)")]
		}
	}

	/// A request to the issues of the organization of `page`, on the host of `page`. The organization is in the path,
	/// e.g. `/organizations/my-org/issues/`, else it is the subdomain of `sentry.io`. `nil` for a page without an
	/// organization or without HTTPS.
	/// - Parameter items: The query items of the request, from the query items of `page`.
	static func request(of page: URL, items: ([URLQueryItem]) -> [URLQueryItem]) -> URL? {
		guard let components = URLComponents(url: page, resolvingAgainstBaseURL: false), components.scheme == "https",
			let host = components.host else { return nil }
		let path = page.pathComponents
		let inPath = path.firstIndex(of: "organizations").flatMap { path.indices.contains($0 + 1) ? path[$0 + 1] : nil }
		let inHost = host.hasSuffix(".sentry.io") ? String(host.dropLast(".sentry.io".count)) : nil
		// The organization becomes a part of the path, so that it may have only these characters.
		guard let organization = inPath ?? inHost, organization.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil else { return nil }
		var api = URLComponents()
		api.scheme = "https"
		api.host = host
		api.port = components.port
		api.path = "/api/0/organizations/\(organization)/issues/"
		api.queryItems = items(components.queryItems ?? [])
		// A `+` in a query value must not reach the server as a space.
		api.percentEncodedQuery = api.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
		return api.url
	}

	/// The answer to a GET request to `url` with the token. Another status than 200 is a failure.
	private func answer(to url: URL) async throws -> Answer {
		var request = URLRequest(url: url)
		// The token goes in the header, never in the URL.
		request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
		let answer: Answer
		do {
			answer = try await get(request)
		} catch is URLError {
			// A second try covers a short network error, e.g. right after the Mac woke up.
			answer = try await get(request)
		}
		guard answer.status == 200 else { throw Failure.status(answer.status) }
		return answer
	}

	/// The count of the issues of the filter, from the header `X-Hits`, and the first issues, from the body. Without
	/// the header and without an empty list in the body, the answer is a failure. A second request gets the feedback.
	func issues() async throws -> List {
		let answer = try await answer(to: api)
		let body = try? JSONSerialization.jsonObject(with: answer.data) as? [[String: Any]]
		// Sentry sends no `X-Hits` for a filter without issues. Then an empty list in the body is the count 0.
		guard let hits = answer.hits.flatMap({ Int($0) }) ?? (body?.isEmpty == true ? 0 : nil) else { throw Failure.noCount }
		let found = body ?? []
		let feedback = try await feedback()
		return List(count: Count(issues: hits, isCut: answer.maxHits.flatMap { Int($0) }.map { hits >= $0 } ?? false),
			issues: found.prefix(Self.shownIssues).compactMap { issue($0) }, feedback: feedback.shown, feedbackCount: feedback.count)
	}

	/// The newest feedback of users that is not resolved, at most ``shownFeedback``, and the count of all of them, from
	/// the header `X-Hits`. Without the header, the count is the count of the feedback in the body.
	func feedback() async throws -> (shown: [Issue], count: Int) {
		let answer = try await answer(to: feedbackAPI)
		let body = (try? JSONSerialization.jsonObject(with: answer.data) as? [[String: Any]]) ?? []
		let shown = body.prefix(Self.shownFeedback).compactMap { issue($0, isFeedback: true) }
		return (shown, answer.hits.flatMap { Int($0) } ?? shown.count)
	}

	/// One issue of the answer, or `nil` without an ID. The link is the page of the issue on the host of the filter:
	/// a link in the answer does not decide where a click goes.
	/// - Parameter isFeedback: The title then is the message of the user, and the row has no counts.
	func issue(_ json: [String: Any], isFeedback: Bool = false) -> Issue? {
		guard let id = json["id"] as? String, id.range(of: "^[0-9]+$", options: .regularExpression) != nil,
			var link = URLComponents(url: api, resolvingAgainstBaseURL: false) else { return nil }
		link.path = "/issues/\(id)/"
		link.query = nil
		guard let url = link.url else { return nil }
		let message = isFeedback ? ((json["metadata"] as? [String: Any])?["message"] as? String).map(Self.oneLine) : nil
		let title = [message, json["title"] as? String].compactMap { $0 }.first { !$0.isEmpty } ?? json["shortId"] as? String ?? id
		return Issue(id: id, shortID: json["shortId"] as? String ?? "", title: title, url: url, level: Level(json["level"] as? String),
			events: isFeedback ? nil : Self.number(json["count"]), users: isFeedback ? nil : Self.number(json["userCount"]),
			lastSeen: json["lastSeen"] as? String ?? "", isFeedback: isFeedback)
	}

	/// `text` in one line, without space at its ends.
	static func oneLine(_ text: String) -> String {
		text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
	}

	/// A count of the answer. Sentry gives the count of the events as a text.
	static func number(_ value: Any?) -> Int? {
		(value as? Int) ?? (value as? String).flatMap { Int($0) }
	}

	/// A request over the network. A redirect to another host does not get the token, see ``SameHostRedirect``.
	static func live(_ request: URLRequest) async throws -> Answer {
		let (data, response) = try await URLSession.shared.data(for: request, delegate: SameHostRedirect())
		let http = response as? HTTPURLResponse
		return Answer(data: data, status: http?.statusCode ?? 0, hits: http?.value(forHTTPHeaderField: "X-Hits"),
			maxHits: http?.value(forHTTPHeaderField: "X-Max-Hits"))
	}
}

/// The count and the first issues of the Sentry filter, for its card in the menu, see ``SentryCard``. The menu updates
/// them when it opens. Without a filter or ``Sentry/tokenVariable``, the card names what is missing.
/// A silent issue stays in the card and does not count for the dot of the menu bar, see ``silence(_:for:)``.
@MainActor
final class SentryIssues: ObservableObject {
	static let shared = SentryIssues(client: {
		let setting = UserDefaults.standard.string(forKey: SettingsKey.sentryIssuesURL)
		return try Sentry(environment: Sentry.environment(await Report.didi.loginEnvironment(Sentry.variables), setting: setting), get: Sentry.live)
	})
	/// The menu updates the count when it opens and the count is older than this.
	static let maxAge: TimeInterval = 60
	/// The app updates the issues this often, so that the dot of the menu bar stays current.
	static let interval: TimeInterval = 5 * 60

	/// The most urgent level of the issues of the card that are not silent, `nil` without such issues or without a list.
	var mostUrgent: Sentry.Level? {
		if case .list(let list) = state { Sentry.Level.mostUrgent(of: list.rows.filter { silenceEnd(of: $0) == nil }) } else { nil }
	}

	private var timer: Timer?

	/// Updates the issues now and every ``interval``.
	func start() {
		refreshIfStale()
		timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
			Task { @MainActor in await self?.refresh() }
		}
	}

	enum State: Equatable {
		/// The first update runs.
		case loading
		case list(Sentry.List)
		case failure(String)
	}

	@Published private(set) var state = State.loading
	/// The page of the issue list, for a click on the card.
	@Published private(set) var page: URL?
	private(set) var updated: Date?

	private let client: () async throws -> Sentry
	private let defaults: UserDefaults
	private let now: () -> Date
	@Published private(set) var isRefreshing = false

	init(client: @escaping () async throws -> Sentry, defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
		self.client = client
		self.defaults = defaults
		self.now = now
		silences = SilenceStorage.load(SettingsKey.sentrySilences, from: defaults, at: now())
		for id in silences.keys { endSilenceInTime(id) }
	}

	/// The silent issues, by their ID, see ``silence(_:for:)``. The mark of a silence is the time of the newest event
	/// of its issue. They stay when the app restarts.
	@Published private(set) var silences: [String: Silence<String>] = [:] {
		didSet { SilenceStorage.store(silences, as: SettingsKey.sentrySilences, in: defaults) }
	}

	/// Silences the issue for `duration` seconds: it is gray in the card and does not count for the dot of the menu
	/// bar. A new silence replaces the old one. With an infinite `duration`, a new event of the issue ends the silence.
	/// A new event does not end a silence with a time.
	func silence(_ issue: Sentry.Issue, for duration: TimeInterval) {
		silences[issue.id] = Silence(mark: issue.lastSeen, for: duration, from: now())
		endSilenceInTime(issue.id)
	}

	/// Ends the silence of the issue, see ``silence(_:for:)``.
	func unsilence(_ issue: Sentry.Issue) {
		silences[issue.id] = nil
	}

	/// The end of the silence of the issue, or `nil` when it is not silent.
	func silenceEnd(of issue: Sentry.Issue) -> Date? {
		guard let silence = silences[issue.id], Self.holds(silence, for: issue), silence.end > now() else { return nil }
		return silence.end
	}

	/// Whether the silence still holds for the issue: it has a time, or the issue has no event newer than the mark.
	private static func holds(_ silence: Silence<String>, for issue: Sentry.Issue) -> Bool {
		silence.end != .distantFuture || silence.mark == issue.lastSeen
	}

	/// What the row of the issue silences: this issue only.
	func silenceTarget(for issue: Sentry.Issue) -> SilenceTarget {
		SilenceTarget(kind: .sentry, end: silenceEnd(of: issue), silence: { [weak self] in self?.silence(issue, for: $0) },
			unsilence: { [weak self] in self?.unsilence(issue) })
	}

	/// Ends the silence of the issue at its end, while no new silence replaces it.
	private func endSilenceInTime(_ id: String) {
		guard let silence = silences[id] else { return }
		let end = silence.end
		silence.atEnd(from: now()) { [weak self] in
			guard let self, self.silences[id]?.end == end else { return }
			self.silences[id] = nil
		}
	}

	func refreshIfStale() {
		guard updated.map({ now().timeIntervalSince($0) > Self.maxAge }) ?? true else { return }
		Task { await refresh() }
	}

	/// Reads the filter and the token again each time, for a new value in the setup window or the login shell.
	func refresh() async {
		guard !isRefreshing else { return }
		isRefreshing = true
		defer { isRefreshing = false }
		let new: State
		do {
			let sentry = try await client()
			page = sentry.page
			new = .list(try await sentry.issues())
		} catch {
			// Without a filter, the card has no page to open.
			if case Sentry.Failure.noFilter = error { page = nil }
			new = .failure((error as? Sentry.Failure)?.description ?? error.localizedDescription)
		}
		if state != new { state = new }
		if case .list(let list) = new {
			// A silence without a time ends with a new event of its issue.
			let ongoing = silences.filter { id, silence in list.rows.first { $0.id == id }.map { Self.holds(silence, for: $0) } ?? true }
			if ongoing.count != silences.count { silences = ongoing }
		}
		updated = now()
	}
}

/// The card of the Sentry issues, between the Slack card and the session card: a header with the count of the issues
/// of the filter, e.g. »12 issues«, and one ``SentryRow`` for each of the ``Sentry/shownIssues`` issues with the most
/// events. Above them, one row for each new feedback of a user, see ``Sentry/feedbackQuery``. The card is a stack of menu items, one for each ``Part``, so that the arrow keys reach each issue, like in
/// ``SlackCard``. A click on a row or Return opens its issue in the browser. A click on another place of the card
/// opens the issue list. With more issues, the last line names the count of the others. A silent issue is pale and
/// shows a bell with the time until its silence ends, see ``SentryIssues/silence(_:for:)``. The card hides the
/// silent issues. A fold row names their count, e.g. »2 silent ⌄«, and a click on it shows them at their places, see
/// ``FoldHint``.
enum SentryCard {
	/// One menu item of the card.
	struct Part: Equatable {
		enum Content: Equatable {
			case header
			case row(Sentry.Issue)
			/// A gray text in place of the rows.
			case text(String)
			/// The reason why the last update of Sentry failed.
			case failure(String)
			/// The last line of a card that does not show all issues, see ``SentryCard/moreText(of:)``.
			case more(String)
			/// The fold row: the count of the silent issues that the card hides.
			case fold(Int)
		}

		var content: Content
		/// A line above the part, between two rows.
		var hasDivider = false
		/// The last part has the bottom edge of the card.
		var isLast = false

		var isRow: Bool {
			if case .row = content { true } else { false }
		}

		var isFold: Bool {
			if case .fold = content { true } else { false }
		}
	}

	/// The parts of the card from the top: the header, then a text, the failure, or one row for each issue that is
	/// not silent, the fold row with the count of the silent issues, and the line with the count of the others. A card
	/// with only silent issues has the text ``noIssues``.
	/// - Parameter isExpanded: The silent issues then have their rows too, each at its place.
	static func parts(of state: SentryIssues.State, isExpanded: Bool = false, isSilent: (Sentry.Issue) -> Bool = { _ in false }) -> [Part] {
		var parts = [Part(content: .header)]
		switch state {
		case .loading:
			parts.append(Part(content: .text("Loading …")))
		case .failure(let reason):
			parts.append(Part(content: .failure(reason)))
		case .list(let list):
			let silent = list.rows.filter(isSilent).count
			let shown = isExpanded ? list.rows : list.rows.filter { !isSilent($0) }
			if shown.isEmpty { parts.append(Part(content: .text(noIssues))) }
			for (index, issue) in shown.enumerated() { parts.append(Part(content: .row(issue), hasDivider: index > 0)) }
			if silent > 0 { parts.append(Part(content: .fold(silent))) }
			if let more = moreText(of: list) { parts.append(Part(content: .more(more))) }
		}
		parts[parts.count - 1].isLast = true
		return parts
	}

	/// The parts of the card for a search: the header and one row for each issue of `list` whose ID or title fits
	/// `query`, also a silent one. The card has no fold row then.
	static func found(_ list: Sentry.List, query: String) -> [Part] {
		let found = list.rows.filter { MenuSearch.matches(query, in: [$0.shortID, $0.title]) }
		var parts = [Part(content: .header)]
		if found.isEmpty { parts.append(Part(content: .text(MenuSearch.noMatch))) }
		for (index, issue) in found.enumerated() { parts.append(Part(content: .row(issue), hasDivider: index > 0)) }
		parts[parts.count - 1].isLast = true
		return parts
	}

	/// The text of a card without issues, or with only silent issues.
	static let noIssues = inboxEmptyText

	/// The text of the fold row, e.g. »2 silent«. A chevron follows it, see ``FoldHint``.
	static func foldText(_ count: Int) -> String {
		"\(count) silent"
	}

	/// The ID and the full title, e.g. »FRONTEND-1A: TypeError: x is undefined«.
	static func tooltip(of issue: Sentry.Issue) -> String {
		issue.shortID.isEmpty ? issue.title : "\(issue.shortID): \(issue.title)"
	}

	/// For example »1.2k events« or »1 event«.
	static func eventsText(_ count: Int) -> String {
		"\(short(count)) \(count == 1 ? "event" : "events")"
	}

	/// For example »3 users« or »1 user«.
	static func usersText(_ count: Int) -> String {
		"\(short(count)) \(count == 1 ? "user" : "users")"
	}

	/// A count in a few characters, e.g. »950«, »1.2k«, »35k« or »2.4M«.
	static func short(_ count: Int) -> String {
		for (unit, size) in [("M", 1_000_000.0), ("k", 1000.0)] where Double(count) >= size {
			let value = Double(count) / size
			let text = value >= 10 ? String(Int(value)) : String(format: "%.1f", (value * 10).rounded(.down) / 10)
			return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + unit
		}
		return String(count)
	}

	/// The last line of a card that does not show all issues, e.g. »7 more in Sentry«, else `nil`. A chevron follows it, see ``MoreHint``.
	static func moreText(of list: Sentry.List) -> String? {
		let rest = list.count.issues - list.issues.count
		guard rest > 0, !list.issues.isEmpty else { return nil }
		return "\(rest)\(list.count.isCut ? "+" : "") more in Sentry"
	}
}

/// One part of the Sentry card. Alone in a menu item, it fills the item.
struct SentryCardPart: View {
	let part: SentryCard.Part
	/// The first part has the top edge of the card.
	let isFirst: Bool
	@ObservedObject var issues: SentryIssues
	@ObservedObject var clock: MenuClock
	/// The button of a row that the keys press, see ``MenuButtonsItem``.
	let focus: MenuButtonFocus
	/// Whether the card shows its silent issues. The fold row follows it.
	let fold: FoldState
	/// Opens the issue list, or the page of one issue.
	var open: (URL) -> Void = { _ in }
	/// Opens or closes the silence choices of the issue, for the bell of its row.
	var silence: (Sentry.Issue) -> Void = { _ in }
	/// Shows or hides the silent issues, for the fold row.
	var toggleFold: () -> Void = {}

	var body: some View {
		VStack(spacing: 0) {
			if part.hasDivider { Divider().padding(.horizontal, Space.s) }
			content
		}
		.cardPart(isFirst: isFirst, isLast: part.isLast)
		// The menu highlights the full item, so the full item of a row takes the click, except its bell.
		.contentShape(Rectangle())
		.onTapGesture {
			if case .row(let issue) = part.content {
				open(issue.url)
			} else if part.isFold {
				toggleFold()
			} else if let page = issues.page {
				open(page)
			}
		}
	}

	@ViewBuilder
	private var content: some View {
		switch part.content {
		case .header:
			SentryCardHeader(issues: issues, clock: clock)
		case .row(let issue):
			SentryRow(issue: issue, silenceEnd: issues.silenceEnd(of: issue), now: clock.now, focus: focus, silence: { silence(issue) })
		case .text(let text):
			DoneText(text: text).cardText()
		case .failure(let reason):
			FailureLabel(text: reason).cardFailure()
		case .more(let text):
			MoreHint(text: text)
		case .fold(let count):
			FoldRow(text: SentryCard.foldText(count), fold: fold, focus: focus)
		}
	}
}

/// The header of the Sentry card: the title and the count of the issues, then the update button.
struct SentryCardHeader: View {
	@ObservedObject var issues: SentryIssues
	@ObservedObject var clock: MenuClock

	var body: some View {
		HStack(spacing: Space.xs) {
			Text("Sentry").cardTitle()
			if case .list(let list) = issues.state { Text(list.text).cardRowValue() }
			Spacer(minLength: 16)
			RefreshButton(isLoading: issues.isRefreshing, updated: issues.updated, now: clock.now) {
				Task { await issues.refresh() }
			}
		}
		.cardHeader()
	}
}

/// One issue in the Sentry card: a dot in the color of its level, or a speech bubble for a feedback of a user, its title, then its events and its users, each in a column of its own. The pointer highlights the row like the
/// row of a session, see ``SwiftUICore/View/cardRow(isHighlighted:)``. A silent issue is gray. On hover, a bell takes
/// the place of the dot and opens the silence choices of the issue, see ``SilenceIcon``.
struct SentryRow: View {
	static let openID = "open"

	let issue: Sentry.Issue
	/// The end of the silence of the issue, or `nil` when it is not silent.
	var silenceEnd: Date?
	var now = Date()
	/// The button that the keys press, see ``MenuButtonsItem``. The row itself is the button »open«.
	@ObservedObject var focus: MenuButtonFocus
	/// Opens or closes the silence choices of the issue, for the bell.
	var silence: () -> Void = {}
	@State private var isHovered = false

	var body: some View {
		HStack(spacing: Space.s) {
			SilenceIcon(kind: .sentry, end: silenceEnd, isButton: isHovered, size: 13, tooltip: issue.kindName, toggle: silence) {
				Group {
					if issue.isFeedback {
						Image(systemName: "bubble.left.fill").font(.system(size: 8)).foregroundStyle(issue.level.color)
					} else {
						Circle().fill(issue.level.color).frame(width: 6, height: 6)
					}
				}
				.silentLook(silenceEnd != nil)
			}
			Text(issue.title)
				.cardRowTitle()
				.silentLook(silenceEnd != nil)
				.menuTooltip(SentryCard.tooltip(of: issue))
			Spacer(minLength: 0)
			HStack(spacing: Space.s) {
				column(issue.events.map(SentryCard.eventsText), widest: SentryCard.eventsText(Self.widestCount))
				column(issue.users.map(SentryCard.usersText), widest: SentryCard.usersText(Self.widestCount))
			}
			.cardRowValue()
			.menuTooltip("In the period of the filter", alignment: .trailing)
			SilenceBell(kind: .sentry, end: silenceEnd, now: now, isButton: isHovered, toggle: silence)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.cardRow(isHighlighted: isHovered || focus.buttonID == Self.openID)
		.onHover { isHovered = $0 }
	}

	/// A count whose short text is as wide as a count can get, e.g. »999k«.
	static let widestCount = 999_000

	/// One count, at the right edge of a column that is as wide as `widest`. So the counts of all rows line up, also
	/// for a row without the count.
	private func column(_ text: String?, widest: String) -> some View {
		Text(widest)
			.lineLimit(1)
			.fixedSize()
			.hidden()
			.overlay(alignment: .trailing) {
				if let text { Text(text).lineLimit(1).fixedSize() }
			}
	}
}
