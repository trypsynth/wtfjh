import Foundation

/// Writes an analysis as plain text, one event per line, for reading by ear as much as by eye.
public enum Report {
	public static func text(_ analysis: Analysis, limit: Int?) -> String {
		guard !analysis.events.isEmpty else {
			return "Nothing stood out. Your Mac logged \(count(analysis.logged, "line")), and all of it was the usual."
		}
		let shown = limit.map(analysis.highlights) ?? analysis.events
		let names = launchedNames(analysis.events)
		var pids: [String: Set<Int>] = [:]
		for event in analysis.events { pids[event.entry.process, default: []].insert(event.entry.pid) }
		// Times count from the first event worth showing, not from whenever recording happened to start.
		let zero = shown.first?.offset ?? 0
		var lines = shown.map { event in
			let ambiguous = pids[event.entry.process, default: []].count > 1
			let who = ambiguous ? "\(event.entry.process)[\(event.entry.pid)]" : event.entry.process
			var line = "\(time(event.offset - zero)): \(describe(event.entry, who: who, names: names))"
			if event.count > 1 { line += " (\(number(event.count)) times)" }
			return line
		}
		let chatty = analysis.events.filter { $0.count >= 50 }.sorted { $0.count > $1.count }.prefix(5)
		if !chatty.isEmpty {
			lines += ["", "Said the most:"]
			lines += chatty.map { "\(number($0.count)) times, \($0.entry.process): \(Text.tidy($0.entry.message))" }
		}
		lines += ["", "\(count(analysis.logged, "line")) logged, \(number(analysis.kept)) of them unusual, \(number(shown.count)) shown."]
		return lines.joined(separator: "\n")
	}

	/// The names of the processes that launchd started, by process ID, for when it only gives a job label later.
	private static func launchedNames(_ events: [Analysis.Event]) -> [String: String] {
		events.reduce(into: [:]) { names, event in
			if event.entry.process == "launchd", case .started(let name) = Launchd.read(event.entry),
				let bracket = name.lastIndex(of: "[") {
				names[String(name[bracket...])] = name
			}
		}
	}

	private static func describe(_ entry: Entry, who: String, names: [String: String]) -> String {
		if entry.process == "launchd" {
			switch Launchd.read(entry) {
			case .started(let name): return "\(name) started"
			case .quit(let label, let after):
				let pid = String(label[label.lastIndex(of: "[")!...])
				return "\(names[pid] ?? label) quit after \(time(Double(after) / 1000))"
			case nil: break
			}
		}
		return "\(who): \(Text.tidy(entry.message))"
	}

	static func time(_ seconds: TimeInterval) -> String {
		let milliseconds = Int((seconds * 1000).rounded())
		return abs(milliseconds) < 1000 ? "\(milliseconds) ms" : String(format: "%.2f s", seconds)
	}

	static func number(_ value: Int) -> String {
		value.formatted(.number.locale(Locale(identifier: "en_US")))
	}

	private static func count(_ value: Int, _ noun: String) -> String {
		"\(number(value)) \(noun)\(value == 1 ? "" : "s")"
	}
}
