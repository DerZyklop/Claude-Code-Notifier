import SwiftUI

/// The tab »Sentry« of the setup window: the URL of the issue list for the Sentry card, see
/// ``Sentry/environment(_:setting:)``. The card updates a moment after a change of the URL, and the tab shows the result.
struct SentrySetupView: View {
	@EnvironmentObject private var settings: SettingsStore
	@ObservedObject private var issues = SentryIssues.shared

	/// The wait after the last change of the URL, so that the app does not send a request for each key.
	private static let pause: Duration = .seconds(1)

	var body: some View {
		let url = settings.text(SettingsKey.sentryIssuesURL)
		Form {
			Section {
				TextField("Issue List", text: url, prompt: Text("https://my-org.sentry.io/issues/?project=1&query=is%3Aunresolved"))
				CheckRow(status: status, title: title, detail: detail)
			} footer: {
				Text("Open the issue list in Sentry, set your filter, then copy the URL of the browser. If the field is empty, the app uses \(Sentry.urlVariable) of the login shell. The token stays in the keychain or in \(Sentry.tokenVariable), see the README.")
					.font(Typo.small)
					.foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
		}
		.formStyle(.grouped)
		.frame(width: 600, height: 640)
		.task(id: url.wrappedValue) {
			guard (try? await Task.sleep(for: Self.pause)) != nil else { return }
			await issues.refresh()
		}
	}

	private var status: CheckStatus {
		switch issues.state {
		case .loading: .waiting
		case .list: .ok
		case .failure: .failed
		}
	}

	private var title: String {
		switch issues.state {
		case .loading: "Reads the issues from Sentry …"
		case .list(let list): list.count.text
		case .failure: "The Sentry card has no issues"
		}
	}

	private var detail: String {
		switch issues.state {
		case .loading: ""
		case .list: "The Sentry card of the menu shows this issue list."
		case .failure(let reason): reason
		}
	}
}
