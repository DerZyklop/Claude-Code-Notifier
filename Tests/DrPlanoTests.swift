import Foundation
import Testing
@testable import ClaudeCodeNotifier

/// The text of a generated API file with this version. The places are those of ``schema``.
private func apiFile(version: String) -> String {
	"""
	class Consts
	{
		SCHEDULING_API_INVALID_TIME_RANGE = 462;
		WORKING_TIMES = 2;
		WORKING_TIME_TIME = 1;
		WORKING_TIME_REGULAR_PAUSE_DURATION = 3;
		WORKING_TIME_USER_ID = 2;
		WORKING_TIME_TIME_START = 1;
		WORKING_TIME_TIME_END = 2;
	}

	export class SchedulingApiService {
		protected version() : string {
			return '\(version)';
		}
		private x = 1;
	}
	"""
}

/// An answer of the API »scheduling« for the places of ``apiFile(version:)``: two working times and one that still runs.
private let answer = """
	[[], "other", [[], [[7, false], [[], 1000000, 4600000], 11, 600000], [8, [[], 5000000, 6000000], [12], null],
	[9, [[], 7000000, null], 11, 0]]]
	"""

@Suite struct DrPlanoTests {
	/// A client with fake requests. `statuses` are the answers in their order, each with ``answer`` as its body.
	private static func client(statuses: [Int], versions: [String] = ["v1"]) -> (DrPlano, Locked<[URLRequest]>, Locked<Int>) {
		let requests = Locked<[URLRequest]>([]), fetches = Locked(0)
		let client = DrPlano(email: "mé@example.com", password: "pä:ss",
			get: { request in
				let index = requests.update { $0.append(request); return $0.count - 1 }
				return (Data(answer.utf8), statuses[min(index, statuses.count - 1)])
			},
			file: { _ in apiFile(version: versions[min(fetches.update { $0 }, versions.count - 1)]) },
			fetch: { fetches.update { $0 += 1 } })
		return (client, requests, fetches)
	}

	@Test func theSchemaComesFromTheGeneratedFile() throws {
		let schema = try #require(DrPlano.Schema.parse(apiFile(version: "abc,def")))
		#expect(schema.version == "abc,def")
		#expect(schema.places["WORKING_TIMES"] == 2)
		#expect(schema.places["WORKING_TIME_TIME_END"] == 2)
		// A line of other code is no place.
		#expect(schema.places["x"] == nil)
		#expect(DrPlano.Schema.parse("class Consts {\n\tWORKING_TIMES = 3;\n}") == nil)
	}

	@Test func theWorkingTimesAreReadAtThePlacesOfTheSchema() async throws {
		let (client, requests, _) = Self.client(statuses: [200])
		let interval = DateInterval(start: Date(timeIntervalSince1970: 1000), end: Date(timeIntervalSince1970: 9000))
		let times = try await client.workingTimes(in: interval)
		// The working time without an end is left out. A missing pause is no pause.
		#expect(times == [
			.init(start: Date(timeIntervalSince1970: 1000), end: Date(timeIntervalSince1970: 4600), pause: 600, userID: 11),
			.init(start: Date(timeIntervalSince1970: 5000), end: Date(timeIntervalSince1970: 6000), pause: 0, userID: 12),
		])
		#expect(times[0].duration == 3000)

		let request = try #require(requests.update { $0.first })
		#expect(request.url?.absoluteString == "https://backend.dr-plano.com/scheduling?data=reporting&end=9000000&start=1000000&v=v1")
		// The login is UTF-8, and only in the header.
		#expect(request.value(forHTTPHeaderField: "Authorization") == "Basic " + Data("mé@example.com:pä:ss".utf8).base64EncodedString())
	}

	@Test func aNewApiVersionGetsOneMoreTryWithTheNewestFile() async throws {
		let (client, requests, fetches) = Self.client(statuses: [434, 200], versions: ["v1", "v2"])
		#expect(try await client.workingTimes(in: DateInterval(start: .distantPast, duration: 1)).count == 2)
		#expect(fetches.update { $0 } == 1)
		#expect(requests.update { $0.map { $0.url?.query?.contains("v=v2") } } == [false, true])
	}

	@Test func aSecondVersionMismatchIsAFailure() async {
		let (client, requests, _) = Self.client(statuses: [434])
		await #expect(throws: DrPlano.Failure.versionMismatch) { _ = try await client.workingTimes(in: DateInterval(start: .distantPast, duration: 1)) }
		#expect(requests.update { $0.count } == 2)
	}

	@Test func aWrongLoginNamesTheReason() async {
		let (client, _, _) = Self.client(statuses: [401])
		await #expect(throws: DrPlano.Failure.status(401)) { _ = try await client.userID() }
		#expect("\(DrPlano.Failure.status(401))".contains("the email or the password is wrong"))
	}

	@Test func aFileWithoutAVersionIsAFailure() async {
		let client = DrPlano(email: "a", password: "b", get: { _ in (Data(), 200) }, file: { _ in nil }, fetch: {})
		await #expect(throws: DrPlano.Failure.noSchema(DrPlano.Api.authenticated.file)) { _ = try await client.userID() }
	}

	@Test func theUserIDIsTheMetaDataOfTheRoot() async throws {
		#expect(DrPlano.id(42) == 42)
		#expect(DrPlano.id([42, true]) == 42)
		#expect(DrPlano.id("42") == nil)
		#expect(DrPlano.id(nil) == nil)
		let client = DrPlano(email: "a", password: "b", get: { _ in (Data("[[42, false], \"de\"]".utf8), 200) },
			file: { _ in apiFile(version: "v1") }, fetch: {})
		#expect(try await client.userID() == 42)
	}

	@Test func theLedgerIsReadFromTheWorkRules() async throws {
		let rule = "WORK_MODEL_WORK_RULE_", scope = rule + "CHECK_SCOPE_EVALUATION_", user = scope + "USER_EVALUATION_"
		let places = ["WORKING_TIMES": 1, "WORKING_TIME_TIME": 1, "WORKING_TIME_TIME_START": 1, "WORKING_TIME_TIME_END": 2,
			"WORKING_TIME_REGULAR_PAUSE_DURATION": 2, "WORKING_TIME_USER_ID": 3, "WORK_MODELS": 2, "WORK_MODEL_WORK_RULES": 1, rule + "NAME": 1,
			rule + "CHECK_SCOPE_EVALUATIONS": 2, scope + "START": 1, scope + "END": 2, scope + "USER_EVALUATIONS": 3, user + "USER_ID": 1,
			user + "THRESHOLD": 2, user + "ACTUAL_VALUE": 3, user + "LEDGER_VALUE": 4, user + "PREV_LEDGER_VALUE": 5]
		let file = "class Consts {\n" + places.map { "\t\($0.key) = \($0.value);\n" }.joined() + "}\nprotected version() : string {\n\treturn 'v1';\n}"
		// One rule with two periods. The second evaluation of the first period has no ledger, so it is left out.
		let body = """
			[[], [[]], [[], [[5], [[], [[70], "Weekly hours", [[],
			[[1], 1000000, 2000000, [[], [[2], 11, 30, 32.5, 2.5, null], [[3], 12, 30, 20, null, null]]],
			[[4], 2000000, 3000000, [[], [[5], 11, 30, 28, 0.5, 2.5]]]]]]]]]
			"""
		let requests = Locked<[URLRequest]>([])
		let client = DrPlano(email: "a", password: "b", get: { request in
			requests.update { $0.append(request) }
			return (Data(body.utf8), 200)
		}, file: { _ in file }, fetch: {})
		let answer = try await client.report(in: DateInterval(start: Date(timeIntervalSince1970: 1000), end: Date(timeIntervalSince1970: 9000)),
			evaluation: DateInterval(start: Date(timeIntervalSince1970: 500), end: Date(timeIntervalSince1970: 9000)))
		#expect(answer.workingTimes.isEmpty)
		#expect(answer.evaluations == [
			.init(ruleID: 70, ruleName: "Weekly hours", start: Date(timeIntervalSince1970: 1000), end: Date(timeIntervalSince1970: 2000),
				threshold: 30, actual: 32.5, ledger: 2.5, previous: nil, userID: 11),
			.init(ruleID: 70, ruleName: "Weekly hours", start: Date(timeIntervalSince1970: 2000), end: Date(timeIntervalSince1970: 3000),
				threshold: 30, actual: 28, ledger: 0.5, previous: 2.5, userID: 11),
		])
		#expect(requests.update { $0.first?.url?.query } == "data=reporting&end=9000000&start=1000000&v=v1&workRuleEvaluationEnd=9000000"
			+ "&workRuleEvaluationStart=500000&workRuleEvaluationTimeUnlinked=true")
		// A schema without the work rules gives no ledger, and no failure.
		#expect(DrPlano.evaluations(in: [[], [[]]], DrPlano.Schema.parse(apiFile(version: "v1"))!).isEmpty)
	}

	@Test func anAnswerWithoutTheListIsAFailure() {
		let schema = DrPlano.Schema.parse(apiFile(version: "v1"))!
		#expect(throws: DrPlano.Failure.format("WORKING_TIMES")) { _ = try DrPlano.workingTimes(in: [[]], schema) }
		#expect(throws: DrPlano.Failure.format("WORKING_TIME_USER_ID")) {
			_ = try DrPlano.workingTimes(in: [[], 1, [[]]], DrPlano.Schema(version: "v1", places: schema.places.filter { $0.key != "WORKING_TIME_USER_ID" }))
		}
	}
}
