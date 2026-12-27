import Foundation

/// One line of the unified log.
public struct Entry: Codable, Sendable {
	public var time: Date
	public var process: String
	public var pid: Int
	public var subsystem: String
	public var category: String
	public var level: String
	public var format: String
	public var message: String

	public init(time: Date, process: String, pid: Int, subsystem: String = "", category: String = "", level: String = "Default", format: String, message: String) {
		self.time = time
		self.process = process
		self.pid = pid
		self.subsystem = subsystem
		self.category = category
		self.level = level
		self.format = format
		self.message = message
	}

	/// Whether this is about the workings of a network connection. One connection can log hundreds of these.
	var isNetworking: Bool {
		["com.apple.network", "com.apple.CFNetwork", "com.apple.networkextension"].contains(subsystem)
	}

	/// Identifies "the same message", whatever numbers were in it. The format string does most of the work.
	/// Some programs log everything through "%s", so when a format says nothing itself, the text goes in too.
	/// launchd puts the job and its process ID in the subsystem.
	public var key: String { key(apps: []) }

	/// The same, but with these names and bundle IDs of apps taken out, longest first, so that one app doing something matches another doing it.
	func key(apps: [String]) -> String {
		let launchd = process == "launchd"
		let name = apps.contains(process) ? "\u{1F}app" : process
		var key = "\(name)\u{1F}\(launchd ? (apps.isEmpty ? Text.withoutNumbers(subsystem) : "") : subsystem)\u{1F}\(category)\u{1F}\(format)"
		if launchd || Text.isGeneric(format) {
			key += "\u{1F}" + Text.withoutNumbers(apps.reduce(message) { $0.replacingOccurrences(of: $1, with: "app") })
		}
		return key
	}
}

enum Text {
	/// Whether a format string is nearly all placeholders, such as "%{public}s: %@".
	static func isGeneric(_ format: String) -> Bool {
		var letters = 0
		var bytes = format.utf8.makeIterator()
		var next = bytes.next()
		while let byte = next {
			next = bytes.next()
			if byte == UInt8(ascii: "%") {
				if next == UInt8(ascii: "{") {
					while let inside = next, inside != UInt8(ascii: "}") { next = bytes.next() }
					next = bytes.next()
				}
				// Skip flags, width, and length, then the conversion itself.
				while let part = next, "-+ #0123456789.*hlqztjL".utf8.contains(part) { next = bytes.next() }
				next = bytes.next()
			} else if isLetter(byte) {
				letters += 1
				if letters == 8 { return false }
			}
		}
		return true
	}

	/// Replaces every word with a digit in it, such as a UUID, an address, or a count, with "#",
	/// so that two runs of the same thing compare equal.
	static func withoutNumbers(_ text: String) -> String {
		var result: [UInt8] = []
		var word: [UInt8] = []
		var hasDigit = false
		func flush() {
			if hasDigit { result.append(UInt8(ascii: "#")) } else { result += word }
			word.removeAll(keepingCapacity: true)
			hasDigit = false
		}
		for byte in text.utf8 {
			let digit = byte >= 48 && byte <= 57
			if digit || isLetter(byte) || byte >= 128 {
				word.append(byte)
				hasDigit = hasDigit || digit
			} else {
				flush()
				result.append(byte)
			}
		}
		flush()
		return String(decoding: result, as: UTF8.self)
	}

	private static func isLetter(_ byte: UInt8) -> Bool {
		(byte | 32) >= 97 && (byte | 32) <= 122
	}

	/// Shortens the identifiers that mean nothing to a person and take forever to listen to.
	static func withoutIdentifiers(_ text: String) -> String {
		// Regexes are slow, and most messages have nothing this long in them.
		guard text.utf8.contains(where: { $0 >= 48 && $0 <= 57 }) else { return text }
		return text.replacing(/[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}/, with: "…")
			.replacing(/\b0x[0-9A-Fa-f]{5,}/.wordBoundaryKind(.simple), with: "…")
			.replacing(/\b[0-9]{9,}\b/.wordBoundaryKind(.simple), with: "…")
	}

	/// Tidies a message for one line of output.
	static func tidy(_ message: String, limit: Int = 160, raw: Bool = false) -> String {
		var text = (raw ? message : withoutIdentifiers(message)).replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
		if let method = text.prefixMatch(of: /(_*\d*[-+]\[[^\]]+\])?(\w*_block_invoke(_\d+)?)?:?\s*/), method.range.upperBound < text.endIndex {
			text.removeSubrange(method.range)
		}
		return text.count > limit ? text.prefix(limit).trimmingCharacters(in: .whitespaces) + "…" : text
	}
}
