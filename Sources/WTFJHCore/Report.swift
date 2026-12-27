import Foundation

/// Writes an analysis as plain text, one event per line, for reading by ear as much as by eye.
public enum Report {
	public static func text(_ analysis: Analysis, limit: Int?, raw: Bool = false) -> String {
		guard !analysis.events.isEmpty else {
			return "Nothing stood out. Your Mac logged \(count(analysis.logged, "line")), and all of it was the usual."
		}
		let shown = merge(limit.map(analysis.highlights) ?? analysis.events, from: analysis.events)
		let names = launchedNames(analysis.events)
		var pids: [String: Set<Int>] = [:]
		for event in analysis.events { pids[event.entry.process, default: []].insert(event.entry.pid) }
		// Times count from the first event worth showing, not from whenever recording happened to start.
		let zero = shown.first?.event.offset ?? 0
		var lines = [summary(analysis), ""]
		lines += shown.map { event, others in
			let ambiguous = pids[event.entry.process, default: []].count > 1
			let who = !others.isEmpty ? list([event.entry.process] + others)
				: ambiguous ? "\(event.entry.process)[\(event.entry.pid)]" : event.entry.process
			var line = "\(time(event.offset - zero)): \(describe(event.entry, who: who, names: names, raw: raw))"
			if event.count > 1 && others.isEmpty { line += " (\(number(event.count)) times)" }
			return line
		}
		let chatty = analysis.events.filter { $0.count >= 50 && !$0.entry.isNetworking }.sorted { $0.count > $1.count }.prefix(5)
		if !chatty.isEmpty {
			lines += ["", "Said the most:"]
			lines += chatty.map { "\(number($0.count)) times, \($0.entry.process): \(Text.tidy($0.entry.message, raw: raw))" }
		}
		let networking = analysis.events.filter(\.entry.isNetworking).reduce(into: [String: Int]()) { $0[$1.entry.process, default: 0] += $1.count }
			.filter { $0.value >= 50 }.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
		if !networking.isEmpty {
			let total = networking.reduce(0) { $0 + $1.value }
			lines += ["", "Left out of that: \(count(total, "line")) about network connections, from \(list(networking.map(\.key)))."]
		}
		lines += ["", "\(count(analysis.logged, "line")) logged, \(number(analysis.kept)) of them unusual, \(count(shown.count, "event")) shown."]
		return lines.joined(separator: "\n")
	}

	/// One line on who was involved, so that you can tell whether the rest is worth listening to.
	private static func summary(_ analysis: Analysis) -> String {
		var busiest: [String: Int] = [:]
		for event in analysis.events where event.entry.process != "launchd" { busiest[event.entry.process, default: 0] += 1 }
		let top = busiest.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(5).map(\.key)
		let apps = Launchd.apps(analysis.events.map(\.entry)).sorted()
		let opened = apps.isEmpty ? "" : "\(list(apps)) opened. "
		guard !top.isEmpty else { return opened + "Nothing else did anything unusual." }
		let busy = busiest.count > top.count ? ", mostly \(list(top))" : ": \(list(top))"
		return "\(opened)\(count(busiest.count, "process", "processes")) did something unusual\(busy)."
	}

	/// Puts processes that said the same thing at about the same time on one line.
	private static func merge(_ shown: [Analysis.Event], from all: [Analysis.Event]) -> [(event: Analysis.Event, others: [String])] {
		let same = Dictionary(grouping: all.indices, by: { all[$0].text })
		var used: Set<String> = []
		return shown.compactMap { event in
			let text = event.text
			guard !used.contains("\(event.entry.process)\u{1F}\(text)") || event.entry.process == "launchd" else { return nil }
			guard event.entry.process != "launchd" else { return (event, []) }
			var others: [String] = []
			for other in same[text, default: []].map({ all[$0] })
			where other.entry.process != event.entry.process && abs(other.offset - event.offset) < 0.25 && !others.contains(other.entry.process) {
				others.append(other.entry.process)
				used.insert("\(other.entry.process)\u{1F}\(text)")
			}
			return (event, others)
		}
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

	private static func describe(_ entry: Entry, who: String, names: [String: String], raw: Bool) -> String {
		if entry.process == "launchd" {
			switch Launchd.read(entry) {
			case .started(let name): return "\(name) started"
			case .quit(let label, let after):
				let pid = String(label[label.lastIndex(of: "[")!...])
				return "\(names[pid] ?? label) quit after \(time(Double(after) / 1000))"
			case nil: break
			}
		}
		return "\(who): \(Text.tidy(entry.message, raw: raw))"
	}

	static func time(_ seconds: TimeInterval) -> String {
		let milliseconds = Int((seconds * 1000).rounded())
		return abs(milliseconds) < 1000 ? "\(milliseconds) ms" : String(format: "%.2f s", seconds)
	}

	static func number(_ value: Int) -> String {
		value.formatted(.number.locale(Locale(identifier: "en_US")))
	}

	private static func list(_ names: [String]) -> String {
		switch names.count {
		case 0...2: names.joined(separator: " and ")
		case 3...6: names.dropLast().joined(separator: ", ") + ", and " + names.last!
		default: names.prefix(5).joined(separator: ", ") + ", and \(number(names.count - 5)) more"
		}
	}

	private static func count(_ value: Int, _ noun: String, _ plural: String? = nil) -> String {
		"\(number(value)) \(value == 1 ? noun : plural ?? noun + "s")"
	}
}
