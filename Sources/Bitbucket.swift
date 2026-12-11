import Foundation

/// Requests to the Bitbucket API of one repository, with the API token of the user. Only the ⌛ signs in the titles of
/// the pull requests of the user need a PUT request.
struct Bitbucket {
	static let emailVariable = "BITBUCKET_API_EMAIL"
	static let tokenVariable = "BITBUCKET_API_TOKEN"
	static let host = "api.bitbucket.org"

	/// `workspace/repo`.
	let repository: String
	let authorization: String
	let get: (URLRequest) async throws -> (Data, Int)

	enum Failure: Error, CustomStringConvertible {
		case noBitbucketRemote, noCredentials, status(Int), rejected(Int, String), noAccountID

		var description: String {
			switch self {
			case .noBitbucketRemote: "The remote »origin« is not on Bitbucket."
			case .noCredentials: "\(Bitbucket.emailVariable) or \(Bitbucket.tokenVariable) is not set in the login shell."
			case .status(let code): "Bitbucket answered with HTTP \(code)."
			case .rejected(let code, let reason): "Bitbucket answered with HTTP \(code): \(reason)"
			case .noAccountID: "Bitbucket gave no account ID for the user of the token."
			}
		}
	}

	/// - Parameters:
	///   - remote: The URL of the git remote.
	///   - environment: The variables of the login shell with the credentials.
	init(remote: String, environment: [String: String], get: @escaping (URLRequest) async throws -> (Data, Int)) throws {
		guard let repository = Self.repository(remote: remote) else { throw Failure.noBitbucketRemote }
		guard let email = environment[Self.emailVariable], let token = environment[Self.tokenVariable] else { throw Failure.noCredentials }
		self.repository = repository
		authorization = "Basic " + Data("\(email):\(token)".utf8).base64EncodedString()
		self.get = get
	}

	/// The values of all pages of a list, at most `maxPages` pages.
	/// - Parameters:
	///   - path: The path below the repository, e.g. `/pullrequests`.
	///   - fields: The fields of each value. Without `next` in the fields, Bitbucket leaves out the link to the next page.
	func values(_ path: String, query: [String: String], fields: [String], maxPages: Int = 10) async throws -> [[String: Any]] {
		var components = URLComponents(string: "https://\(Self.host)/2.0/repositories/\(repository)\(path)")!
		var query = query
		query["fields"] = (["next"] + fields.map { "values." + $0 }).joined(separator: ",")
		components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
		// A `+` in a query value, e.g. in a time zone, must not reach the server as a space.
		components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
		var url = components.url
		var values: [[String: Any]] = []
		for _ in 0..<maxPages {
			guard let page = url else { break }
			var request = URLRequest(url: page)
			request.setValue(authorization, forHTTPHeaderField: "Authorization")
			let (data, status) = try await withRetry(request)
			guard status == 200 else { throw Failure.status(status) }
			let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
			values += json?["values"] as? [[String: Any]] ?? []
			// The credentials go only to Bitbucket.
			url = (json?["next"] as? String).flatMap(URL.init).flatMap { $0.host == Self.host ? $0 : nil }
		}
		return values
	}

	/// The Atlassian account ID of the user of the token. A mention in a comment names the user with it: `@{<account ID>}`.
	func accountID() async throws -> String {
		var request = URLRequest(url: URL(string: "https://\(Self.host)/2.0/user?fields=account_id")!)
		request.setValue(authorization, forHTTPHeaderField: "Authorization")
		let (data, status) = try await withRetry(request)
		guard status == 200 else { throw Failure.status(status) }
		guard let id = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["account_id"] as? String, !id.isEmpty
		else { throw Failure.noAccountID }
		return id
	}

	/// The object at `path` below the repository, e.g. `/pullrequests/12`.
	func object(_ path: String) async throws -> [String: Any] {
		try await send(URLRequest(url: url(path)))
	}

	/// Changes the object at `path` below the repository, and returns the changed object.
	func put(_ path: String, body: [String: Any]) async throws -> [String: Any] {
		var request = URLRequest(url: url(path))
		request.httpMethod = "PUT"
		request.setValue("application/json", forHTTPHeaderField: "Content-Type")
		request.httpBody = try JSONSerialization.data(withJSONObject: body)
		return try await send(request)
	}

	private func url(_ path: String) -> URL { URL(string: "https://\(Self.host)/2.0/repositories/\(repository)\(path)")! }

	/// The object in the answer to `request`.
	private func send(_ request: URLRequest) async throws -> [String: Any] {
		var request = request
		request.setValue(authorization, forHTTPHeaderField: "Authorization")
		let (data, status) = try await withRetry(request)
		let object = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
		guard status == 200 else { throw Self.reason(in: object).map { Failure.rejected(status, $0) } ?? Failure.status(status) }
		return object
	}

	/// The reason in an error answer of Bitbucket: its message, and the fields that Bitbucket names, e.g. `reviewers`.
	static func reason(in answer: [String: Any]) -> String? {
		guard let error = answer["error"] as? [String: Any], let message = error["message"] as? String else { return nil }
		let fields = (error["fields"] as? [String: Any] ?? [:]).sorted { $0.key < $1.key }.map { field in
			"\(field.key): " + ((field.value as? [Any])?.map { "\($0)" }.joined(separator: ", ") ?? "\(field.value)")
		}
		return ([message] + fields).joined(separator: " ")
	}

	/// A second try covers a short network error, e.g. a stale connection after the Mac woke up. A PUT request sends the
	/// same values again, so a second try does no harm.
	private func withRetry(_ request: URLRequest) async throws -> (Data, Int) {
		do {
			return try await get(request)
		} catch is URLError {
			return try await get(request)
		}
	}

	/// A task or comment with its text cut to 300 characters.
	static func shortened(_ item: [String: Any]) -> [String: Any] {
		var item = item
		if var content = item["content"] as? [String: Any], let raw = content["raw"] as? String {
			content["raw"] = raw.cut(to: 300)
			item["content"] = content
		}
		return item
	}

	/// The time of a date of Bitbucket, e.g. `2026-11-23T14:47:07.044527+00:00`.
	static func date(_ text: String?) -> Date? {
		// `ISO8601DateFormatter` cannot read the 6 digits of the fraction of a second.
		(text?.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)).flatMap { ISO8601DateFormatter().date(from: $0) }
	}

	/// `date` as a time in a `q` filter, e.g. `2026-11-23T00:00:00+00:00`.
	static func queryTime(_ date: Date) -> String {
		let time = DateFormatter()
		time.locale = Locale(identifier: "en_US_POSIX")
		time.timeZone = TimeZone(identifier: "UTC")
		time.dateFormat = "yyyy-MM-dd'T'HH:mm:ssxxx"
		return time.string(from: date)
	}

	/// The text of the HTML of a comment in one line: without the tags, and with the characters of the entities. The end
	/// of a line or of a block is a space. A tag in a line leaves no space, e.g. the tag of a link before a comma.
	static func plainText(html: String) -> String {
		var text = html.replacingOccurrences(of: "<br[^>]*>|</(p|li|div|h[1-6]|pre|blockquote|tr|td|th)>", with: " ", options: .regularExpression)
			.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
		let entity = try! NSRegularExpression(pattern: "&#(x[0-9a-fA-F]+|[0-9]+);")
		for match in entity.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
			guard let range = Range(match.range, in: text), let number = Range(match.range(at: 1), in: text) else { continue }
			let digits = text[number]
			let code = digits.hasPrefix("x") ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
			text.replaceSubrange(range, with: code.flatMap(UnicodeScalar.init).map { String(Character($0)) } ?? " ")
		}
		// `&amp;` comes last, so that `&amp;lt;` stays `&lt;`.
		for (name, character) in [("lt", "<"), ("gt", ">"), ("quot", "\""), ("apos", "'"), ("nbsp", " "), ("amp", "&")] {
			text = text.replacingOccurrences(of: "&\(name);", with: character)
		}
		// Bitbucket puts a character without a width next to an image.
		return text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
			.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{200B}\u{200C}\u{200D}\u{FEFF}")))
	}

	/// The user wrote the pull request. Bitbucket shows the git user name as the display name.
	static func isAuthor(of pullRequest: [String: Any], me: String) -> Bool {
		(pullRequest["author"] as? [String: Any])?["display_name"] as? String == me
	}

	/// `workspace/repo` from an SSH or HTTPS remote URL on Bitbucket, or `nil` for another host.
	static func repository(remote: String) -> String? {
		let remote = remote.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let range = remote.range(of: "bitbucket.org[:/]", options: .regularExpression) else { return nil }
		var path = String(remote[range.upperBound...])
		if path.hasSuffix(".git") { path.removeLast(4) }
		return path.split(separator: "/").count == 2 ? path : nil
	}
}

extension String {
	/// The text cut to `limit` characters.
	func cut(to limit: Int) -> String {
		count > limit ? prefix(limit) + "…" : self
	}
}
