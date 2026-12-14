import Foundation

/// Secrets in the login keychain of macOS, as generic passwords. The app only reads them. The user adds each item
/// with `security` in the Terminal, see ``addCommand(service:account:)``. The app talks to the keychain through
/// `/usr/bin/security`, not through the Security framework: each build of the app has a new ad-hoc signature, so the
/// keychain would ask for the password of the Mac after each build. `security` is always the same program, and each
/// item trusts it.
struct Keychain {
	static let executable = "/usr/bin/security"
	static let live = Keychain(run: Report.execute)

	var run: (Report.Command) async -> Report.CommandResult

	/// The secret of the item, or `nil` without the item or with an empty secret.
	/// - Parameter account: Without it, the first item of the service.
	func read(service: String, account: String? = nil) async -> String? {
		var arguments = ["find-generic-password", "-s", service]
		if let account { arguments += ["-a", account] }
		// With `-g`, the secret has a form that also holds for other characters than ASCII, see ``secret(in:)``.
		let result = await run(command(arguments + ["-g"]))
		guard result.status == 0, let secret = Self.secret(in: result.error), !secret.isEmpty else { return nil }
		return secret
	}

	/// The service of the item for a token that the app else reads from a variable of the login shell, e.g.
	/// `Claude Code Pulse – SLACK_USER_TOKEN`.
	static func service(for variable: String) -> String {
		"Claude Code Pulse – \(variable)"
	}

	/// The exit status of `security` for an item that is not there.
	static let notFound: Int32 = 44

	private func command(_ arguments: [String]) -> Report.Command {
		Report.Command(executable: Self.executable, arguments: arguments, directory: URL(fileURLWithPath: "/"), timeout: 10)
	}

	/// The command that adds an item, for the user to run in the Terminal. `security` then asks for the secret, so
	/// the app never sees it. `-T` lets `security` read the item later without a question.
	static func addCommand(service: String, account: String) -> String {
		"security add-generic-password -U -T \(executable) -s \(shellQuoted(service)) -a \(shellQuoted(account)) -w"
	}

	private static func shellQuoted(_ text: String) -> String {
		"'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
	}

	/// The secret in the output of `security find-generic-password -g`. Its line is `password: "secret"`, or
	/// `password: 0x<hexadecimal>  "<text with octal escapes>"` for a secret with other characters than printable ASCII.
	static func secret(in output: String) -> String? {
		guard let line = output.split(separator: "\n").first(where: { $0.hasPrefix("password: ") }) else { return nil }
		let value = line.dropFirst("password: ".count)
		if value.hasPrefix("0x") {
			let hex = Array(value.dropFirst(2).prefix { $0.isHexDigit })
			guard hex.count.isMultiple(of: 2) else { return nil }
			let bytes = stride(from: 0, to: hex.count, by: 2).compactMap { UInt8(String(hex[$0...$0 + 1]), radix: 16) }
			return String(decoding: bytes, as: UTF8.self)
		}
		guard value.count >= 2, value.first == "\"", value.last == "\"" else { return nil }
		return unescaped(String(value.dropFirst().dropLast()))
	}

	/// The text with each octal escape, e.g. `\134`, as its byte.
	private static func unescaped(_ text: String) -> String {
		let source = Array(text.utf8)
		var bytes: [UInt8] = []
		var index = 0
		while index < source.count {
			if source[index] == UInt8(ascii: "\\"), index + 3 < source.count,
				let byte = UInt8(String(decoding: source[index + 1...index + 3], as: UTF8.self), radix: 8) {
				bytes.append(byte)
				index += 4
			} else {
				bytes.append(source[index])
				index += 1
			}
		}
		return String(decoding: bytes, as: UTF8.self)
	}
}
