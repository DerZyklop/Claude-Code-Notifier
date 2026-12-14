import AppKit
import SwiftUI

/// The tab »Work Goal« of the setup window: the email for Dr. Plano, see ``WorkGoalStore``. The app never asks for
/// the password. The user adds it to the keychain in the Terminal, with the command that the tab shows, and the app
/// reads it from there, see ``Keychain``.
struct WorkGoalView: View {
	@ObservedObject private var store = WorkGoalStore.shared
	@State private var email = WorkGoalStore.shared.email
	@State private var isSaving = false

	var body: some View {
		Form {
			Section {
				TextField("Email", text: $email, prompt: Text("Your email in Dr. Plano")).onSubmit(save)
			} header: {
				Text("1. Your Email in Dr. Plano")
			}
			Section {
				HStack(alignment: .top) {
					Text(command)
						.font(.system(size: NSFont.smallSystemFontSize, design: .monospaced))
						.textSelection(.enabled)
						.fixedSize(horizontal: false, vertical: true)
					Spacer()
					Button("Copy") {
						NSPasteboard.general.clearContents()
						NSPasteboard.general.setString(command, forType: .string)
					}
					.disabled(trimmedEmail.isEmpty)
				}
			} header: {
				Text("2. Add the Password to the Keychain")
			} footer: {
				footer("Run this command in the Terminal. macOS then asks for your password of Dr. Plano and stores it in "
					+ "your login keychain. This app never sees what you type. It only reads the item later.")
			}
			Section {
				HStack {
					Button("Save and Test", action: save).disabled(isSaving || trimmedEmail.isEmpty)
					if store.hasLogin {
						Button("Remove") {
							store.removeLogin()
							email = ""
						}
					}
					Spacer()
					status
				}
			} header: {
				Text("3. Test")
			} footer: {
				footer("The first line of the menu shows your work of the last 7 days, with \(WorkGoal.hours(WorkGoal.goal)) as the goal. "
					+ "The app reads your working times from Dr. Plano once per hour. »Remove« leaves the item of the keychain.")
			}
		}
		.formStyle(.grouped)
		.frame(width: 600, height: 640)
	}

	private var trimmedEmail: String {
		email.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	private var command: String {
		Keychain.addCommand(service: DrPlano.keychainService, account: trimmedEmail.isEmpty ? "your email" : trimmedEmail)
	}

	private func footer(_ text: String) -> some View {
		Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
	}

	private func save() {
		guard !isSaving, !trimmedEmail.isEmpty else { return }
		isSaving = true
		Task {
			await store.saveLogin(email: trimmedEmail)
			isSaving = false
		}
	}

	@ViewBuilder
	private var status: some View {
		if isSaving || store.isRefreshing {
			Text("Asks Dr. Plano …").foregroundStyle(.secondary)
		} else if let failure = store.failure {
			FailureLabel(text: failure, wraps: true)
		} else if let workingTimes = store.workingTimes {
			let seconds = workingTimes.reduce(0) { $0 + $1.duration }
			Label("\(WorkGoal.hours(seconds)) in Dr. Plano for the last 7 days", systemImage: "checkmark").foregroundStyle(.secondary)
		}
	}
}
