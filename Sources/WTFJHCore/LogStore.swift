import Foundation

/// Reads the unified log with Apple's `log` command.
public enum LogStore {
	public struct Failure: Error, CustomStringConvertible {
		public let description: String
	}

	private struct Line: Decodable {
		let timestamp: String?
		let eventType: String?
		let messageType: String?
		let processImagePath: String?
		let processID: Int?
		let subsystem: String?
		let category: String?
		let formatString: String?
		let eventMessage: String?
	}

	/// Everything logged between two times, oldest first.
	public static func entries(from start: Date, to end: Date) throws -> [Entry] {
		let process = Process()
		process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
		// `log` takes whole seconds, so ask for a little more and trim it.
		process.arguments = [
			"show", "--info", "--debug", "--style", "ndjson",
			"--start", "@\(Int(start.timeIntervalSince1970))",
			"--end", "@\(Int(end.timeIntervalSince1970) + 1)",
		]
		let output = Pipe()
		process.standardOutput = output
		process.standardError = FileHandle.standardError
		try process.run()
		let data = output.fileHandleForReading.readDataToEndOfFile()
		process.waitUntilExit()
		guard process.terminationStatus == 0 else {
			throw Failure(description: "log show failed with status \(process.terminationStatus). Reading the log needs an administrator account.")
		}
		return parse(data).filter { $0.time >= start && $0.time <= end }
	}

	/// Reads several recordings at once.
	public static func recordings(_ spans: [(start: Date, end: Date)]) async throws -> [Recording] {
		try await withThrowingTaskGroup(of: (Int, Recording).self) { group in
			var results: [Int: Recording] = [:]
			for (index, span) in spans.enumerated() {
				// Four copies of `log` at a time is plenty.
				if index >= 4, let (done, recording) = try await group.next() { results[done] = recording }
				group.addTask {
					let entries = try entries(from: span.start, to: span.end)
					return (index, Recording(start: span.start, duration: span.end.timeIntervalSince(span.start), entries: entries))
				}
			}
			for try await (index, recording) in group { results[index] = recording }
			return spans.indices.compactMap { results[$0] }
		}
	}

	/// Parses the output of `log show --style ndjson`.
	public static func parse(_ data: Data) -> [Entry] {
		let decoder = JSONDecoder()
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "yyyy-MM-dd HH:mm:ssZ"
		var seconds: [String: Date] = [:]
		var entries: [Entry] = []
		for raw in data.split(separator: UInt8(ascii: "\n")) {
			guard let line = try? decoder.decode(Line.self, from: raw), line.eventType == "logEvent",
				let stamp = line.timestamp, let message = line.eventMessage, !message.isEmpty,
				stamp.utf8.count == 31, let fraction = Double("0" + stamp.dropFirst(19).prefix(7)) else { continue }
			// DateFormatter only keeps milliseconds, and it's slow, so it does each second once.
			let whole = String(stamp.prefix(19) + stamp.suffix(5))
			guard let second = seconds[whole] ?? formatter.date(from: whole) else { continue }
			seconds[whole] = second
			let path = line.processImagePath ?? ""
			entries.append(Entry(
				time: second.addingTimeInterval(fraction),
				process: path.isEmpty ? "unknown" : (path as NSString).lastPathComponent,
				pid: line.processID ?? 0,
				subsystem: line.subsystem ?? "",
				category: line.category ?? "",
				level: line.messageType ?? "Default",
				format: line.formatString ?? "",
				message: message
			))
		}
		return entries.sorted { $0.time < $1.time }
	}
}
