import Foundation
import Testing
@testable import ClaudeCodeNotifier

@Suite struct KeychainTests {
	/// A keychain whose `security` answers with `result`, and the commands that it got.
	private static func keychain(_ result: Report.CommandResult = .init(status: 0, output: "", error: "")) -> (Keychain, Locked<[Report.Command]>) {
		let commands = Locked<[Report.Command]>([])
		return (Keychain { command in
			commands.update { $0.append(command) }
			return result
		}, commands)
	}

	@Test func theSecretIsReadInBothFormsOfSecurity() {
		#expect(Keychain.secret(in: "keychain: \"login\"\npassword: \"plain secret\"\n") == "plain secret")
		// »pä"s\w €x«, as `security` prints it.
		#expect(Keychain.secret(in: #"password: 0x70C3A422735C7720E282AC78  "p\303\244"s\134w \342\202\254x""#) == #"pä"s\w €x"#)
		#expect(Keychain.secret(in: #"password: "a\134b""#) == #"a\b"#)
		#expect(Keychain.secret(in: "password: ") == nil)
		#expect(Keychain.secret(in: "no item") == nil)
	}

	@Test func aReadAsksForTheItemOfTheAccount() async {
		let (keychain, commands) = Self.keychain(.init(status: 0, output: "", error: "password: \"secret\"\n"))
		#expect(await keychain.read(service: "Service", account: "me@example.com") == "secret")
		let command = commands.update { $0[0] }
		#expect(command.executable == "/usr/bin/security")
		#expect(command.arguments == ["find-generic-password", "-s", "Service", "-a", "me@example.com", "-g"])
	}

	@Test func aMissingItemGivesNoSecret() async {
		let (keychain, _) = Self.keychain(.init(status: Keychain.notFound, output: "", error: "The specified item could not be found."))
		#expect(await keychain.read(service: "Service") == nil)
	}

	@Test func theCommandForTheUserAsksForTheSecret() {
		#expect(Keychain.addCommand(service: "My Service", account: "o'neil@example.com")
			== #"security add-generic-password -U -T /usr/bin/security -s 'My Service' -a 'o'\''neil@example.com' -w"#)
	}
}
