import AppKit
import Testing
@testable import ClaudeCodeNotifier

@MainActor
struct HoldSoundTests {
	@Test func defaultIsSosumiAndIsNotStored() {
		let defaults = MemoryDefaults()
		#expect(HoldSound.current(in: defaults) == "Sosumi")
		HoldSound.store("Knock", in: defaults)
		#expect(HoldSound.current(in: defaults) == "Knock")
		HoldSound.store("Sosumi", in: defaults)
		#expect(defaults.object(forKey: SettingsKey.holdSound) == nil)
	}

	@Test func slackSoundIsSoftKnockUntilChosenAndHasItsOwnSetting() {
		let defaults = MemoryDefaults()
		#expect(HoldSound.current(.slack, in: defaults) == "Soft Knock")
		HoldSound.store("Glass", for: .slack, in: defaults)
		#expect(HoldSound.current(.slack, in: defaults) == "Glass")
		#expect(HoldSound.current(in: defaults) == "Sosumi")
		HoldSound.store("Soft Knock", for: .slack, in: defaults)
		#expect(defaults.dictionaryRepresentation().isEmpty)
		defaults.set("Gone", forKey: SettingsKey.slackSound)
		#expect(HoldSound.current(.slack, in: defaults) == "Soft Knock")
	}

	@Test func slackSoundStaysOffAfterTheUserTurnsItOff() {
		let defaults = MemoryDefaults()
		HoldSound.store(nil, for: .slack, in: defaults)
		#expect(HoldSound.current(.slack, in: defaults) == nil)
	}

	@Test func unknownNameGivesDefault() {
		let defaults = MemoryDefaults()
		defaults.set("Gone", forKey: SettingsKey.holdSound)
		#expect(HoldSound.current(in: defaults) == "Sosumi")
	}

	@Test func listHasKnocksFirstAndTheSoundsOfMacOS() {
		#expect(HoldSound.names.prefix(3) == ["Knock", "Triple Knock", "Soft Knock"])
		#expect(HoldSound.systemNames.contains("Sosumi"))
	}

	@Test func everyKnockIsAPlayableSound() {
		for name in HoldSound.knockNames {
			let sound = HoldSound.sound(named: name)
			#expect(sound != nil)
			#expect((sound?.duration ?? 0) > 0.2)
		}
	}

	@Test func knockIsTheSameEachTimeAndStaysBelowItsVolume() {
		let knock = HoldSound.Knock(hits: 2, gap: 0.17, volume: 0.5)
		let data = HoldSound.wav(knock)
		#expect(data == HoldSound.wav(knock))
		#expect(data.prefix(4) == Data("RIFF".utf8))
		let peak = stride(from: 44, to: data.count, by: 2).map { abs(Int(Int16(data[$0]) | Int16(data[$0 + 1]) << 8)) }.max()
		#expect(peak == Int((0.5 * Double(Int16.max)).rounded()))
	}
}
