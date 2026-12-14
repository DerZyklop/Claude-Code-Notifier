import Foundation

/// GET requests to the backend of Dr. Plano, with the login of the user. Only ``WorkGoal`` uses them: it reads the
/// working times of the user, and the ledger of the work rules.
///
/// The backend answers with nested arrays, and each value has a fixed place in its array. A request must name the
/// exact version of its API. The version and the places change with each change of the API. So the app has none of
/// them in its code: it reads them from the generated API file of the frontend on the branch `master`, which is
/// production, see ``Schema``.
struct DrPlano {
	static let backend = "https://backend.dr-plano.com"
	/// The service of the password in the keychain. The account is the email.
	static let keychainService = "Claude Code Pulse – Dr. Plano"
	/// The email of the login, in the defaults. The password is in the keychain, see ``Keychain``.
	static let emailKey = "drPlanoEmail"
	/// The HTTP status of the backend for a request with another API version than its own.
	static let versionMismatch = 434

	/// One API of the backend.
	struct Api: Equatable {
		var path: String
		/// The generated file of the frontend with the version and the places of this API, from the root of the repository.
		var file: String

		static let scheduling = Api(path: "scheduling",
			file: "scheduler.frontend.ng2/src/shared/api/scheduling-api/scheduling-api.service.ag.ts")
		static let authenticated = Api(path: "authenticated",
			file: "scheduler.frontend.ng2/src/shared/api/authenticated-api/authenticated-api.service.ag.ts")
	}

	/// The version of an API and the places of its values, from its generated file.
	struct Schema: Equatable {
		var version: String
		/// For example `3` for `WORKING_TIMES`.
		var places: [String: Int]

		/// From the text of a `.ag.ts` file: the value of `version()`, and each line `NAME = 1;`.
		static func parse(_ text: String) -> Schema? {
			guard let regex = try? NSRegularExpression(pattern: #"version\(\) : string \{\s*return '([^']+)'"#),
				let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
				let range = Range(match.range(at: 1), in: text) else { return nil }
			let version = String(text[range])
			var places: [String: Int] = [:]
			for line in text.split(separator: "\n") {
				let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ")
				guard parts.count == 3, parts[1] == "=", parts[2].hasSuffix(";"), let place = Int(parts[2].dropLast()),
					parts[0].allSatisfy({ $0.isUppercase || $0.isNumber || $0 == "_" }) else { continue }
				places[String(parts[0])] = place
			}
			return Schema(version: version, places: places)
		}
	}

	/// One working time of the page »Auswertung«.
	struct WorkingTime: Equatable, Codable {
		var start: Date
		var end: Date
		/// The pause of the user. Dr. Plano does not pay it.
		var pause: TimeInterval
		var userID: Int

		/// The paid time, as on the page »Auswertung«.
		var duration: TimeInterval { max(0, end.timeIntervalSince(start) - pause) }
	}

	/// One period of a work rule with a ledger for one user, as in the work rule tracker. The ledger is the sum of
	/// `actual - threshold` of all periods up to this one, with the adjustments of Dr. Plano.
	struct Evaluation: Equatable, Codable {
		var ruleID: Int
		var ruleName: String
		var start: Date
		var end: Date
		/// The target of the user for this period, in the unit of the rule.
		var threshold: Double
		var actual: Double
		/// The ledger at the end of this period.
		var ledger: Double
		/// The ledger at the end of the period before, or `nil` for the first period.
		var previous: Double?
		var userID: Int
	}

	/// The answer to ``report(in:evaluation:)``.
	struct Answer: Equatable {
		var workingTimes: [WorkingTime]
		var evaluations: [Evaluation]
	}

	enum Failure: Error, CustomStringConvertible, Equatable {
		case noSchema(String), versionMismatch, status(Int), format(String)

		var description: String {
			switch self {
			case .noSchema(let file): "The API version of Dr. Plano is not readable: `git show origin/master:\(file)` in the project folder gives no version."
			case .versionMismatch: "Dr. Plano has a newer API version than the branch master of the project folder."
			case .status(401): "Dr. Plano answered with HTTP 401: the email or the password is wrong."
			case .status(let code): "Dr. Plano answered with HTTP \(code)."
			case .format(let name): "The answer of Dr. Plano has no »\(name)«."
			}
		}
	}

	let email: String
	let password: String
	let get: (URLRequest) async throws -> (Data, Int)
	/// The text of a file of the repository on production, or `nil` when it cannot be read.
	let file: (String) async -> String?
	/// Gets the newest state of production, for a request that the backend refused with ``versionMismatch``.
	let fetch: () async -> Void

	/// The ID of the user of the login.
	func userID() async throws -> Int {
		let (root, _) = try await root(of: .authenticated, query: [:])
		// The first value of an array is its meta data: the ID, or an array that starts with the ID.
		guard let id = Self.id(root.first) else { throw Failure.format("id") }
		return id
	}

	/// The working times of all users that the login can see and that the backend has for `interval`.
	func workingTimes(in interval: DateInterval) async throws -> [WorkingTime] {
		try await report(in: interval).workingTimes
	}

	/// The working times of `interval`, and the periods of the work rules with a ledger that touch `evaluation`. Both
	/// are for all users that the login can see. One request gives both.
	func report(in interval: DateInterval, evaluation: DateInterval? = nil) async throws -> Answer {
		var query = ["data": "reporting", "start": Self.milliseconds(interval.start), "end": Self.milliseconds(interval.end)]
		if let evaluation {
			// Without »unlinked«, the backend takes the period of the work rules from the other parameters.
			query["workRuleEvaluationTimeUnlinked"] = "true"
			query["workRuleEvaluationStart"] = Self.milliseconds(evaluation.start)
			query["workRuleEvaluationEnd"] = Self.milliseconds(evaluation.end)
		}
		let (root, schema) = try await root(of: .scheduling, query: query)
		return Answer(workingTimes: try Self.workingTimes(in: root, schema), evaluations: Self.evaluations(in: root, schema))
	}

	/// The periods with a ledger value in the answer of the API »scheduling«. Empty when the answer or the schema has
	/// no work rules: the ledger is an extra, so this is no failure.
	static func evaluations(in root: [Any], _ schema: Schema) -> [Evaluation] {
		let rule = "WORK_MODEL_WORK_RULE_", scope = rule + "CHECK_SCOPE_EVALUATION_", user = scope + "USER_EVALUATION_"
		let names = ["WORK_MODELS", "WORK_MODEL_WORK_RULES", rule + "NAME", rule + "CHECK_SCOPE_EVALUATIONS", scope + "START", scope + "END",
			scope + "USER_EVALUATIONS", user + "USER_ID", user + "THRESHOLD", user + "ACTUAL_VALUE", user + "LEDGER_VALUE",
			user + "PREV_LEDGER_VALUE"]
		let places = names.compactMap { schema.places[$0] }
		guard places.count == names.count else { return [] }
		func value(_ item: Any, _ name: Int) -> Any? {
			guard let item = item as? [Any], item.indices.contains(places[name]) else { return nil }
			return item[places[name]]
		}
		// The first value of each array is its meta data.
		func items(_ item: Any, _ name: Int) -> [Any] { Array((value(item, name) as? [Any])?.dropFirst() ?? []) }
		func date(_ value: Any?) -> Date? { (value as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } }
		var result: [Evaluation] = []
		for model in items(root, 0) {
			for rule in items(model, 1) {
				guard let ruleID = id((rule as? [Any])?.first) else { continue }
				for scope in items(rule, 3) {
					guard let start = date(value(scope, 4)), let end = date(value(scope, 5)) else { continue }
					for evaluation in items(scope, 6) {
						guard let userID = id(value(evaluation, 7)), let threshold = value(evaluation, 8) as? Double,
							let actual = value(evaluation, 9) as? Double, let ledger = value(evaluation, 10) as? Double else { continue }
						result.append(Evaluation(ruleID: ruleID, ruleName: value(rule, 2) as? String ?? "", start: start, end: end,
							threshold: threshold, actual: actual, ledger: ledger, previous: value(evaluation, 11) as? Double, userID: userID))
					}
				}
			}
		}
		return result
	}

	/// The working times in the answer of the API »scheduling«. A working time without an end, e.g. of a time stamp
	/// that runs, is left out.
	static func workingTimes(in root: [Any], _ schema: Schema) throws -> [WorkingTime] {
		func place(_ name: String) throws -> Int {
			guard let place = schema.places[name] else { throw Failure.format(name) }
			return place
		}
		let list = try place("WORKING_TIMES"), time = try place("WORKING_TIME_TIME"), start = try place("WORKING_TIME_TIME_START"),
			end = try place("WORKING_TIME_TIME_END"), pause = try place("WORKING_TIME_REGULAR_PAUSE_DURATION"),
			user = try place("WORKING_TIME_USER_ID")
		guard root.indices.contains(list), let items = root[list] as? [Any] else { throw Failure.format("WORKING_TIMES") }
		// The first value of each array is its meta data.
		return items.dropFirst().compactMap { item in
			guard let item = item as? [Any], item.indices.contains(max(time, pause, user)), let times = item[time] as? [Any],
				times.indices.contains(max(start, end)), let startTime = times[start] as? Double, let endTime = times[end] as? Double,
				let userID = id(item[user]) else { return nil }
			return WorkingTime(start: Date(timeIntervalSince1970: startTime / 1000), end: Date(timeIntervalSince1970: endTime / 1000),
				pause: (item[pause] as? Double ?? 0) / 1000, userID: userID)
		}
	}

	/// An ID of the backend: a number, or an array that starts with the number.
	static func id(_ value: Any?) -> Int? {
		if let list = value as? [Any] { return id(list.first) }
		return (value as? NSNumber)?.intValue
	}

	private static func milliseconds(_ date: Date) -> String {
		String(Int64((date.timeIntervalSince1970 * 1000).rounded()))
	}

	/// The answer of an API with the schema of the request. After ``versionMismatch``, one more try with the newest
	/// schema.
	private func root(of api: Api, query: [String: String]) async throws -> ([Any], Schema) {
		for isRetry in [false, true] {
			guard let schema = await file(api.file).flatMap(Schema.parse) else { throw Failure.noSchema(api.file) }
			var components = URLComponents(string: "\(Self.backend)/\(api.path)")!
			components.queryItems = (query.merging(["v": schema.version]) { $1 }).sorted { $0.key < $1.key }
				.map { URLQueryItem(name: $0.key, value: $0.value) }
			var request = URLRequest(url: components.url!)
			// The login goes in the header, never in the URL. The backend reads it as UTF-8.
			request.setValue("Basic " + Data("\(email):\(password)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
			request.timeoutInterval = 60
			let (data, status) = try await get(request)
			if status == Self.versionMismatch, !isRetry {
				await fetch()
				continue
			}
			guard status != Self.versionMismatch else { throw Failure.versionMismatch }
			guard status == 200 else { throw Failure.status(status) }
			guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { throw Failure.format("root") }
			return (root, schema)
		}
		throw Failure.versionMismatch
	}
}

extension DrPlano {
	/// The client for the email of the setup window, or `nil` without an email or without its password in the keychain.
	/// It reads the API files with git from the project folder of the reports.
	static func live(defaults: UserDefaults = .standard, keychain: Keychain = .live) async -> DrPlano? {
		guard let email = defaults.string(forKey: emailKey), !email.isEmpty,
			let password = await keychain.read(service: keychainService, account: email) else { return nil }
		let folder = Report.System.live.folder
		func git(_ arguments: [String], timeout: TimeInterval) async -> Report.CommandResult {
			await Report.execute(Report.Command(executable: "/usr/bin/git", arguments: ["-C", folder.path] + arguments, directory: folder,
				timeout: timeout))
		}
		return DrPlano(email: email, password: password, get: Report.System.live.get,
			file: { path in
				let result = await git(["show", "origin/master:\(path)"], timeout: 30)
				return result.status == 0 ? result.output : nil
			},
			fetch: { _ = await git(["fetch", "origin", "master"], timeout: 60) })
	}
}
