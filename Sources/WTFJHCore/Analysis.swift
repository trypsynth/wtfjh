import Foundation

/// A stretch of log.
public struct Recording: Codable, Sendable {
	public var start: Date
	public var duration: TimeInterval
	public var entries: [Entry]

	public init(start: Date, duration: TimeInterval, entries: [Entry]) {
		self.start = start
		self.duration = duration
		self.entries = entries
	}
}

/// What's left of the first run once everything that also happens at idle, or only happened once, is gone.
public struct Analysis: Sendable {
	public struct Event: Sendable {
		public var entry: Entry
		public var offset: TimeInterval
		public var count: Int
		public var last: TimeInterval
		public var score: Int

		/// What it says, without the numbers, for telling when several processes say the same thing.
		/// launchd says the same thing about everything, so there it includes which job it's about.
		var text: String {
			let text = Text.withoutNumbers(Text.tidy(entry.message))
			return entry.process == "launchd" ? text + Text.withoutNumbers(entry.subsystem) : text
		}
	}

	public var events: [Event]
	public var logged: Int
	public var kept: Int
	public var runs: Int

	public init(baseline: Recording, runs: [Recording], about: [String] = [], ignoring: Set<String> = [], only: Set<String> = [], unlike: [Session] = []) {
		let ignored = Set(ignoring.map { $0.lowercased() }).union(["log", "wtfjh"])
		func counts(_ recording: Recording) -> [String: Int] {
			recording.entries.reduce(into: [:]) { $0[$1.key, default: 0] += 1 }
		}
		let wanted = Set(only.map { $0.lowercased() })
		let idle = counts(baseline)
		let others = runs.dropFirst().map(counts)
		let firsts = runs.map { run in
			run.entries.reduce(into: [String: TimeInterval]()) { times, entry in
				let key = entry.key
				if times[key] == nil { times[key] = entry.time.timeIntervalSince(run.start) }
			}
		}
		self.runs = runs.count
		guard let first = runs.first else {
			(events, logged, kept) = ([], 0, 0)
			return
		}
		var found: [String: Event] = [:]
		for entry in first.entries where !ignored.contains(entry.process.lowercased())
			&& (wanted.isEmpty || wanted.contains(entry.process.lowercased())) {
			let key = entry.key
			let offset = entry.time.timeIntervalSince(first.start)
			if found[key] == nil {
				found[key] = Event(entry: entry, offset: offset, count: 0, last: offset, score: 0)
			}
			found[key]!.count += 1
			found[key]!.last = offset
		}
		let scale = baseline.duration > 0 ? first.duration / baseline.duration : 1
		let apps = Launchd.identities(first.entries)
		let elsewhere = unlike.flatMap(\.runs).reduce(into: Set<String>()) { keys, run in
			let apps = Launchd.identities(run.entries)
			for entry in run.entries { keys.insert(entry.key(apps: apps)) }
		}
		let unusual = found.filter { key, event in
			if !elsewhere.isEmpty && elsewhere.contains(event.entry.key(apps: apps)) { return false }
			guard others.allSatisfy({ $0[key] != nil }) else { return false }
			guard let usual = idle[key] else { return true }
			// Something that happens anyway only counts if it's suddenly happening a lot more.
			return event.count >= 20 && Double(event.count) > 10 * max(1, Double(usual) * scale)
		}
		let kept = unusual.values
		// A slow run makes real events late too, so only doubt a process when most of what it said wandered.
		let wandering = Self.wandering(Array(unusual.keys), in: firsts)
		var steadiness: [String: Int] = [:]
		for (key, event) in unusual { steadiness[event.entry.process, default: 0] += wandering.contains(key) ? -1 : 1 }
		let words = Score.words(about).union(Score.launchedApps(kept.map(\.entry)))
		logged = first.entries.count
		self.kept = kept.reduce(0) { $0 + $1.count }
		events = unusual.map { key, event in
			var event = event
			event.score = Score.score(event.entry, words: words) - (wandering.contains(key) && steadiness[event.entry.process, default: 0] < 0 ? 6 : 0)
			return event
		}.sorted { $0.offset < $1.offset }
	}

	/// The messages that came at a different moment in each run, which might make them a coincidence.
	/// Runs don't all start the same distance from the action, so this lines them up by their typical difference first.
	static func wandering(_ keys: [String], in runs: [[String: TimeInterval]]) -> Set<String> {
		guard let first = runs.first, runs.count > 1, !keys.isEmpty else { return [] }
		var result: Set<String> = []
		for run in runs.dropFirst() {
			let differences = keys.compactMap { key in run[key].flatMap { time in first[key].map { time - $0 } } }.sorted()
			guard !differences.isEmpty else { continue }
			let shift = differences[differences.count / 2]
			for key in keys {
				guard let time = run[key], let original = first[key] else { continue }
				if abs(time - original - shift) > 0.3 { result.insert(key) }
			}
		}
		return result
	}

	/// The most telling events, in the order they happened. Each pick makes its neighbors from the same process
	/// less interesting, so that one busy moment doesn't fill the list.
	public func highlights(_ limit: Int) -> [Event] {
		var seen: Set<String> = []
		var left = events.filter { seen.insert($0.text).inserted }
		var picked: [Event] = []
		while picked.count < limit, let best = left.indices.max(by: { (left[$0].score, -left[$0].offset) < (left[$1].score, -left[$1].offset) }) {
			let event = left.remove(at: best)
			picked.append(event)
			for index in left.indices where left[index].entry.process == event.entry.process {
				left[index].score -= abs(left[index].offset - event.offset) < 0.05 ? 2 : 1
			}
		}
		return picked.sorted { $0.offset < $1.offset }
	}
}

/// Guesses how much a message says about what happened.
enum Score {
	private static let plumbing = [
		"com.apple.network", "com.apple.CFNetwork", "com.apple.xpc", "com.apple.runningboard", "com.apple.coreaudio",
		"com.apple.BackBoard", "com.apple.CoreAnalytics", "com.apple.defaults", "com.apple.TCC", "com.apple.securityd",
		"com.apple.bluetooth", "com.apple.WiFiManager", "com.apple.CFBundle", "com.apple.libsqlite3", "com.apple.SkyLight",
		"com.apple.duetactivityscheduler", "com.apple.mDNSResponder", "com.apple.containermanager", "com.apple.trustd",
	]

	/// Something going from one state to another.
	private static var changes: Regex<AnyRegexOutput> { try! Regex("(?i)\\bfrom:? ?\\S+[;,]? to\\b|state (changed|changing)|transition(ed|ing)|bec[ao]me") }
	private static var actions: Regex<AnyRegexOutput> { try! Regex("(?i)activat|launch|open|invo[kc]|request|began|begin|present|dismiss|play|routing") }

	/// What nearly every program causes just by starting, which says nothing about what this one did.
	private static let boilerplate = [
		"LaunchServices database schema version", "_scserver_", "RPC: getpwuid", "com.apple.application-identifier",
		"Launch notification is NOT for the Finder", "AutomaticTerminationAndLog", "Candidate plugin count",
		"Mapped requested session", "com.apple.pboard.create", "using compatibility definitions", "AppSandbox request",
		"activating connection", "invalidated", "Update was a no-op", "registering for distributed notification",
		"registering self", "launcherAuditToken", "Requesting designatedRequirements", "Display changed: from 1 -> 1",
	]

	static func words(_ names: [String]) -> Set<String> {
		Set(names.flatMap { $0.lowercased().split { !$0.isLetter } }.map(String.init).filter { $0.count > 2 })
	}

	/// The names of apps that launchd started for the user, which are probably what this is all about.
	static func launchedApps(_ entries: [Entry]) -> Set<String> {
		words(Array(Launchd.apps(entries)))
	}

	static func score(_ entry: Entry, words: Set<String>) -> Int {
		var score = 0
		if entry.process == "launchd" {
			switch Launchd.read(entry) {
			case .started: score += entry.subsystem.contains("/application.") ? 9 : 4
			case .quit: score += entry.subsystem.contains("/application.") ? 8 : 1
			case nil: score -= 5
			}
		}
		if !words.isDisjoint(with: Self.words([entry.process])) { score += 6 }
		if plumbing.contains(where: { entry.subsystem.hasPrefix($0) }) || entry.process == "kernel" { score -= 5 }
		let text = Text.tidy(entry.message, limit: 400)
		if boilerplate.contains(where: { entry.message.contains($0) }) { score -= 8 }
		if text.contains(changes) { score += 4 }
		if text.contains(actions) { score += 2 }
		// macOS fails at things all day long, so an error isn't worth more than anything else.
		score -= min(3, text.ranges(of: "<private>").count)
		if text.contains("0x") || text.contains("(null)") { score -= 1 }
		if text.hasPrefix("-[") || text.hasPrefix("+[") { score -= 2 }
		if text.unicodeScalars.contains(where: { $0.properties.generalCategory == .privateUse }) { score -= 3 }
		if text.count > 200 { score -= 1 }
		if text.filter(\.isLetter).count < 12 { score -= 3 }
		return score
	}
}

enum Launchd {
	enum Event: Equatable {
		case started(String)
		case quit(String, after: Int)
	}

	/// The apps that launchd started, as opposed to all the services it starts all day.
	static func apps(_ entries: [Entry]) -> Set<String> {
		Set(entries.compactMap { entry in
			guard entry.process == "launchd", entry.subsystem.contains("/application."),
				let match = entry.message.firstMatch(of: /Successfully spawned (.+?)\[/) else { return nil }
			return String(match.1)
		})
	}

	/// Those apps' names and bundle IDs, longest first, since a name is often part of its bundle ID.
	static func identities(_ entries: [Entry]) -> [String] {
		let bundles = entries.compactMap { entry -> String? in
			guard entry.process == "launchd", entry.message.contains("Successfully spawned") else { return nil }
			return entry.subsystem.firstMatch(of: /\/application\.(.+?)\.\d+/).map { String($0.1) }
		}
		return apps(entries).union(bundles).sorted { ($1.count, $0) < ($0.count, $1) }
	}

	/// Reads launchd's two useful messages: that it started something, and that something quit.
	/// The second one doesn't say what, but the subsystem has the job's label and process ID.
	static func read(_ entry: Entry) -> Event? {
		if let match = entry.message.firstMatch(of: /Successfully spawned (.+?\[\d+\])/) { return .started(String(match.1)) }
		if let match = entry.message.firstMatch(of: /exited due to .*ran for (\d+)ms/),
			let job = entry.subsystem.firstMatch(of: /([^\/\s]+) \[(\d+)\]/) {
			return .quit("\(job.1)[\(job.2)]", after: Int(match.1) ?? 0)
		}
		return nil
	}
}
