import AppKit

/// The sound that plays every ``AttentionBubble/holdInterval`` seconds while an important session or a Slack message
/// waits for you, see ``Kind``. The user chooses it in the setup window: a knock of the app or a sound of macOS.
@MainActor
enum HoldSound {
	/// The sound of an important session while the user has not chosen one.
	nonisolated static let defaultName = "Sosumi"

	/// What waits for you. Each kind has its own sound.
	enum Kind {
		/// An important session, see ``SessionStore/holdsRing``.
		case important
		/// A Slack message, see ``SlackReplies``.
		case slack

		var key: String {
			switch self {
			case .important: SettingsKey.holdSound
			case .slack: SettingsKey.slackSound
			}
		}

		/// The sound while the user has not chosen one.
		var defaultName: String {
			switch self {
			case .important: HoldSound.defaultName
			case .slack: "Soft Knock"
			}
		}
	}

	/// A knock on wood with a few hits. The app makes it as a WAV in memory, so it needs no sound file.
	struct Knock {
		var hits: Int
		/// The time from one hit to the next, in seconds.
		var gap: Double
		/// Multiplies each frequency of the wood: below 1 is darker.
		var pitch = 1.0
		/// The peak of the sound, from 0 to 1.
		var volume = 0.8
	}

	/// The knocks of the app, in the order of the setup window.
	static let knocks: [(name: String, knock: Knock)] = [
		("Knock", Knock(hits: 2, gap: 0.17)),
		("Triple Knock", Knock(hits: 3, gap: 0.16)),
		("Soft Knock", Knock(hits: 2, gap: 0.2, pitch: 0.8, volume: 0.35)),
	]

	static var knockNames: [String] { knocks.map(\.name) }

	/// The names of the sounds of macOS, e.g. `Sosumi`.
	static let systemNames: [String] = {
		let files = (try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/Sounds")) ?? []
		return files.map { ($0 as NSString).deletingPathExtension }.sorted()
	}()

	static var names: [String] { knockNames + systemNames }

	/// The chosen sound of an important session.
	static func current(in defaults: UserDefaults = .standard) -> String {
		current(.important, in: defaults) ?? defaultName
	}

	/// The chosen sound of `kind`, `nil` for no sound. A name that no sound has anymore gives the default of `kind`.
	static func current(_ kind: Kind, in defaults: UserDefaults = .standard) -> String? {
		guard let name = defaults.string(forKey: kind.key) else { return kind.defaultName }
		if name == off { return nil }
		return names.contains(name) ? name : kind.defaultName
	}

	/// The stored name of no sound.
	nonisolated static let off = ""

	static func store(_ name: String, in defaults: UserDefaults = .standard) {
		store(name, for: .important, in: defaults)
	}

	/// Only a changed sound is stored, like the other settings, see ``SettingsKey/set(_:to:in:)``. `nil` is no sound.
	static func store(_ name: String?, for kind: Kind, in defaults: UserDefaults = .standard) {
		if name == kind.defaultName { defaults.removeObject(forKey: kind.key) } else { defaults.set(name ?? off, forKey: kind.key) }
	}

	/// Plays the sound without a check of the settings, e.g. when the user chooses it in the setup window.
	static func play(_ name: String) {
		(sound(named: name)?.copy() as? NSSound)?.play()
	}

	private static var knockSounds: [String: NSSound] = [:]

	static func sound(named name: String) -> NSSound? {
		guard let knock = knocks.first(where: { $0.name == name })?.knock else { return NSSound(named: name) }
		if let sound = knockSounds[name] { return sound }
		let sound = NSSound(data: wav(knock))
		knockSounds[name] = sound
		return sound
	}

	/// The resonances of the wood: frequency in Hz, amplitude, and the time in seconds until a resonance falls to 37 %.
	private nonisolated static let modes: [(frequency: Double, amplitude: Double, decay: Double)] = [
		(170, 1, 0.04), (390, 0.55, 0.025), (780, 0.3, 0.014), (1500, 0.15, 0.008),
	]

	/// The knock as a mono WAV with 16 bits. Each hit is the resonances of the wood plus a short click of the knuckle.
	/// The noise of the click is the same each time, so that the knock always sounds the same.
	nonisolated static func wav(_ knock: Knock, rate: Int = 44_100) -> Data {
		let hitLength = 0.2
		let rate = Double(rate)
		var samples = [Double](repeating: 0, count: Int((Double(knock.hits - 1) * knock.gap + hitLength) * rate))
		var seed: UInt32 = 0x2545F491
		for hit in 0..<knock.hits {
			let start = Int(Double(hit) * knock.gap * rate)
			// The middle hits are a little softer, like a real knock.
			let loudness = hit == 0 || hit == knock.hits - 1 ? 1 : 0.85
			var click = 0.0
			for index in 0..<Int(hitLength * rate) where start + index < samples.count {
				let time = Double(index) / rate
				var value = modes.reduce(0) { sum, mode in
					sum + mode.amplitude * exp(-time / mode.decay) * sin(2 * .pi * mode.frequency * knock.pitch * time)
				}
				seed ^= seed << 13
				seed ^= seed >> 17
				seed ^= seed << 5
				click += 0.25 * (Double(seed) / Double(UInt32.max) * 2 - 1 - click)
				value += 0.5 * click * exp(-time / 0.003)
				samples[start + index] += loudness * min(1, time / 0.001) * value
			}
		}
		let peak = samples.map(abs).max() ?? 1
		let pcm = samples.map { Int16(($0 / peak * knock.volume * Double(Int16.max)).rounded()) }

		var data = Data()
		func append<Value: FixedWidthInteger>(_ value: Value) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
		let byteCount = UInt32(pcm.count * 2)
		data.append(contentsOf: Array("RIFF".utf8))
		append(36 + byteCount)
		data.append(contentsOf: Array("WAVEfmt ".utf8))
		append(UInt32(16))
		append(UInt16(1))
		append(UInt16(1))
		append(UInt32(rate))
		append(UInt32(rate) * 2)
		append(UInt16(2))
		append(UInt16(16))
		data.append(contentsOf: Array("data".utf8))
		append(byteCount)
		pcm.forEach { append($0) }
		return data
	}
}
