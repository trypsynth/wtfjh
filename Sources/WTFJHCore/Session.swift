import Foundation

/// A baseline and its runs, which can be kept in a file, because macOS doesn't keep its log for long.
public struct Session: Codable, Sendable {
	public struct Failure: Error, CustomStringConvertible {
		public let description: String
	}

	private static let currentVersion = 1

	private var version = Session.currentVersion
	public var baseline: Recording
	public var runs: [Recording]

	public init(baseline: Recording, runs: [Recording]) {
		self.baseline = baseline
		self.runs = runs
	}

	/// Writes a new file that only its owner can read, since a log says a lot about somebody.
	public func save(to path: String) throws {
		let data = try JSONEncoder().encode(self)
		let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
		guard descriptor >= 0 else { throw Failure(description: "I can't write \(path): \(String(cString: strerror(errno)))") }
		let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
		try file.write(contentsOf: data)
		try file.close()
	}

	public static func load(from path: String) throws -> Session {
		guard let data = FileManager.default.contents(atPath: path) else { throw Failure(description: "I can't read \(path)") }
		guard let session = try? JSONDecoder().decode(Session.self, from: data) else {
			throw Failure(description: "\(path) isn't a recording that wtfjh saved")
		}
		guard session.version == currentVersion else {
			throw Failure(description: "\(path) is from a different version of wtfjh")
		}
		return session
	}
}
