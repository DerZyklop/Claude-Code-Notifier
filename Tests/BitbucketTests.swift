import Foundation
import Testing
@testable import ClaudeCodeNotifier

@Suite struct BitbucketTests {
	private static let environment = [Bitbucket.emailVariable: "me@example.com", Bitbucket.tokenVariable: "token"]

	@Test(arguments: [
		("git@bitbucket.org:drplanoteam/drplano.git\n", "drplanoteam/drplano"),
		("https://nils@bitbucket.org/ws/repo.git", "ws/repo"),
		("https://bitbucket.org/ws/repo", "ws/repo"),
		("git@github.com:me/app.git", nil),
		("", nil),
	] as [(String, String?)])
	func repositoryFromTheRemote(remote: String, repository: String?) {
		#expect(Bitbucket.repository(remote: remote) == repository)
	}

	@Test func needsTheRemoteAndTheCredentials() {
		let get: (URLRequest) async throws -> (Data, Int) = { _ in (Data(), 200) }
		#expect(throws: Bitbucket.Failure.self) { try Bitbucket(remote: "git@github.com:me/app.git", environment: Self.environment, get: get) }
		#expect(throws: Bitbucket.Failure.self) {
			try Bitbucket(remote: "git@bitbucket.org:ws/repo.git", environment: [Bitbucket.emailVariable: "me@example.com"], get: get)
		}
	}

	@Test func valuesFollowTheNextPagesOnBitbucketOnly() async throws {
		let requests = Locked<[URL]>([])
		let bitbucket = try Bitbucket(remote: "git@bitbucket.org:ws/repo.git", environment: Self.environment) { request in
			let count = requests.update { $0.append(request.url!); return $0.count }
			let next: String? = switch count {
			case 1: "https://api.bitbucket.org/2.0/repositories/ws/repo/pullrequests?page=2"
			case 2: "https://evil.example.com/steal?page=3"
			default: nil
			}
			return (bitbucketPage([["id": count]], next: next), 200)
		}
		let values = try await bitbucket.values("/pullrequests", query: ["q": "state=\"MERGED\""], fields: ["id", "title"])
		#expect(values.map { $0["id"] as? Int } == [1, 2])
		let urls = requests.update { $0 }
		#expect(urls.map(\.host) == ["api.bitbucket.org", "api.bitbucket.org"])
		let query = URLComponents(url: urls[0], resolvingAgainstBaseURL: false)?.queryItems ?? []
		#expect(query.first { $0.name == "fields" }?.value == "next,values.id,values.title")
		#expect(query.first { $0.name == "q" }?.value == "state=\"MERGED\"")
		#expect(urls[1].query == "page=2")
	}

	@Test func valuesStopAfterMaxPages() async throws {
		let count = Locked(0)
		let bitbucket = try Bitbucket(remote: "git@bitbucket.org:ws/repo.git", environment: Self.environment) { _ in
			count.update { $0 += 1 }
			return (bitbucketPage([["id": 1]], next: "https://api.bitbucket.org/2.0/next"), 200)
		}
		#expect(try await bitbucket.values("/x", query: [:], fields: ["id"], maxPages: 3).count == 3)
		#expect(count.update { $0 } == 3)
	}

	@Test func otherStatusThrows() async throws {
		let bitbucket = try Bitbucket(remote: "git@bitbucket.org:ws/repo.git", environment: Self.environment) { _ in (Data(), 403) }
		await #expect(throws: Bitbucket.Failure.self) { try await bitbucket.values("/x", query: [:], fields: []) }
	}

	@Test func accountIDComesFromTheUserOfTheToken() async throws {
		let requests = Locked<[URLRequest]>([])
		let bitbucket = try Bitbucket(remote: "git@bitbucket.org:ws/repo.git", environment: Self.environment) { request in
			requests.update { $0.append(request) }
			return (Data(#"{"account_id": "557058:me"}"#.utf8), 200)
		}
		#expect(try await bitbucket.accountID() == "557058:me")
		let request = try #require(requests.update { $0 }.first)
		#expect(request.url?.absoluteString == "https://api.bitbucket.org/2.0/user?fields=account_id")
		#expect(request.value(forHTTPHeaderField: "Authorization") == "Basic " + Data("me@example.com:token".utf8).base64EncodedString())
	}

	@Test(arguments: [(#"{"account_id": "557058:me"}"#, 403), ("{}", 200), (#"{"account_id": ""}"#, 200), ("no JSON", 200)])
	func accountIDThrowsWithoutAnID(body: String, status: Int) async throws {
		let bitbucket = try Bitbucket(remote: "git@bitbucket.org:ws/repo.git", environment: Self.environment) { _ in (Data(body.utf8), status) }
		await #expect(throws: Bitbucket.Failure.self) { try await bitbucket.accountID() }
	}

	@Test func datesHaveAFractionOfASecondOrNone() {
		let time = Date(timeIntervalSince1970: 1_793_084_400)
		#expect(Bitbucket.date("2026-10-27T07:00:00.123456+00:00") == time)
		#expect(Bitbucket.date("2026-10-27T08:00:00+01:00") == time)
		#expect(Bitbucket.date("soon") == nil)
		#expect(Bitbucket.date(nil) == nil)
		#expect(Bitbucket.queryTime(time) == "2026-10-27T07:00:00+00:00")
	}

	@Test(arguments: [
		("<p>One<br>two</p>\n<ul>\n<li>three</li>\n</ul>", "One two three"),
		("<p>a &lt;b&gt; &amp; &quot;c&quot; &#39;d&#x27; e&nbsp;f</p>", "a <b> & \"c\" 'd' e f"),
		// An entity of the author stays text.
		("<code>&amp;lt;</code> &amp;#60;", "&lt; &#60;"),
		("<p><img alt=\"\" src=\"https://x.io/a.png\"></p>", ""),
		// A tag in a line leaves no space.
		("<p>See <a href=\"https://x.io\">#12</a>: (<code>a.b</code>)</p>\n<p>End \u{200C}</p>", "See #12: (a.b) End"),
		("<table><tr><td>a</td><td>b</td></tr></table><h2>c</h2>d", "a b c d"),
		("", ""),
	])
	func plainTextHasNoTagsAndNoEntities(html: String, text: String) {
		#expect(Bitbucket.plainText(html: html) == text)
	}

	@Test func theReasonOfARefusedRequestNamesTheFields() {
		let answer: [String: Any] = ["type": "error", "error": ["message": "Bad request", "fields": ["reviewers": ["Rui is not a valid reviewer"]]]]
		#expect(Bitbucket.reason(in: answer) == "Bad request reviewers: Rui is not a valid reviewer")
		#expect(Bitbucket.reason(in: ["updated_on": "x"]) == nil)
		#expect(Bitbucket.Failure.rejected(400, "Bad request").description == "Bitbucket answered with HTTP 400: Bad request")
	}

	@Test func cutAddsAnEllipsis() {
		#expect("abcdef".cut(to: 3) == "abc…")
		#expect("abc".cut(to: 3) == "abc")
	}
}
