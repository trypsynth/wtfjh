import Foundation
import WTFJHCore

/// The release workflow checks that this matches the tag.
let version = "0.1.0"

let usage = """
	wtfjh: what the fuck just happened?

	Reads your Mac's log while you do something, throws out everything it logs anyway, and tells you what's left.

	usage:
	  wtfjh [options]                  Do something yourself, and press Return around it.
	  wtfjh [options] -- COMMAND ...   Run a command, such as: wtfjh -- open -a Calculator
	  wtfjh [options] --at TIME        Look at something that already happened, such as: --at 06:31:04
	  wtfjh [options] --load FILE      Look at a recording that --save kept.

	options:
	  -r, --runs N          How many times to do it. Only what happens every time is kept. Default: 3.
	  -b, --baseline SECS   How long to listen to your Mac doing nothing first. Default: 10, or 30 with --at.
	  -w, --wait SECS       How long to keep listening after a command starts, or after --at. Default: 5.
	  -n, --lines N         The most events to show. Default: 25.
	  -a, --all             Show every unusual event.
	      --save FILE       Keep the recording in a new file, to look at again later.
	      --unlike FILE     Leave out whatever also happened in this saved recording. Can be repeated.
	      --about WORD      Prefer processes with this word in their names. Can be repeated.
	      --ignore PROCESS  Leave a process out. Can be repeated.
	      --only PROCESS    Show only this process. Can be repeated.
	      --raw             Keep the long identifiers in messages.
	      --version         Show the version.
	  -h, --help            Show this help.
	"""

func say(_ text: String) {
	FileHandle.standardError.write(Data((text + "\n").utf8))
}

func fail(_ text: String) -> Never {
	say("wtfjh: \(text)")
	exit(1)
}

var runs = 3
var baselineLength: Double?
var wait = 5.0
var limit: Int? = 25
var about: [String] = []
var ignoring: Set<String> = []
var times: [String] = []
var command: [String] = []
var savePath: String?
var loadPath: String?
var unlikePaths: [String] = []
var only: Set<String> = []
var raw = false

var arguments = Array(CommandLine.arguments.dropFirst())
while !arguments.isEmpty {
	let option = arguments.removeFirst()
	func value() -> String {
		guard !arguments.isEmpty else { fail("\(option) needs a value") }
		return arguments.removeFirst()
	}
	func seconds() -> Double {
		guard let number = Double(value()), number > 0, number <= 3600 else { fail("\(option) needs a number of seconds, up to 3600") }
		return number
	}
	func whole() -> Int {
		guard let number = Int(value()), number > 0 else { fail("\(option) needs a whole number above 0") }
		return number
	}
	switch option {
	case "-r", "--runs": runs = whole()
	case "-b", "--baseline": baselineLength = seconds()
	case "-w", "--wait": wait = seconds()
	case "-n", "--lines": limit = whole()
	case "-a", "--all": limit = nil
	case "--unlike": unlikePaths.append(value())
	case "--only": only.insert(value())
	case "--raw": raw = true
	case "--about": about.append(value())
	case "--ignore": ignoring.insert(value())
	case "--save": savePath = value()
	case "--load": loadPath = value()
	case "--at": times.append(value())
	case "--version":
		print("wtfjh \(version)")
		exit(0)
	case "-h", "--help":
		print(usage)
		exit(0)
	case "--":
		guard !arguments.isEmpty else { fail("there's no command after --") }
		command = arguments
		arguments = []
	default: fail("I don't know what \(option) is. Try --help.")
	}
}
if !times.isEmpty && !command.isEmpty { fail("--at and a command don't go together") }
if loadPath != nil && !(times.isEmpty && command.isEmpty && savePath == nil) { fail("--load only goes with options about what to show") }
if let savePath, FileManager.default.fileExists(atPath: savePath) { fail("\(savePath) already exists") }

func parseTime(_ text: String) -> Date {
	let formatter = DateFormatter()
	formatter.locale = Locale(identifier: "en_US_POSIX")
	let day = text.contains("-") ? text : {
		formatter.dateFormat = "yyyy-MM-dd "
		return formatter.string(from: Date()) + text
	}()
	for format in ["yyyy-MM-dd HH:mm:ss.SSS", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"] {
		formatter.dateFormat = format
		if let date = formatter.date(from: day) { return date }
	}
	fail("I can't read the time \(text). Try 06:31:04, or \"2026-12-26 06:31:04\".")
}

func waitForReturn() {
	guard readLine() != nil else { fail("stopped") }
}

/// Runs the command, and leaves it running if it's still going when time's up.
func run(_ command: [String], for wait: Double) async throws {
	let process = Process()
	process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
	process.arguments = command
	process.standardOutput = FileHandle.standardError
	try process.run()
	try await Task.sleep(for: .seconds(wait))
	if !process.isRunning && process.terminationStatus != 0 {
		fail("\(command[0]) failed with status \(process.terminationStatus)")
	}
}

/// Records everything the options ask for.
@MainActor func record() async throws -> Session {
	var spans: [(start: Date, end: Date)] = []
	let idle: (start: Date, end: Date)
	if !times.isEmpty {
		let starts = times.map(parseTime)
		spans = starts.map { ($0, $0.addingTimeInterval(wait)) }
		idle = (starts[0].addingTimeInterval(-(baselineLength ?? 30)), starts[0])
	} else {
		let length = baselineLength ?? 10
		say("Listening to your Mac do nothing for \(Int(length.rounded(.up))) seconds. Hands off.")
		let start = Date()
		try await Task.sleep(for: .seconds(length))
		idle = (start, Date())
		for turn in 1...runs {
			if command.isEmpty {
				say(turn == 1 ? "Press Return, do the thing, then come back and press Return again." : "Now the same again, \(turn) of \(runs). Return, do it, Return.")
				waitForReturn()
				let start = Date()
				waitForReturn()
				spans.append((start, Date()))
			} else {
				say("Running it, \(turn) of \(runs).")
				let start = Date()
				try await run(command, for: wait)
				spans.append((start, Date()))
			}
		}
		// The last few lines take a moment to reach the log.
		try await Task.sleep(for: .seconds(1))
	}
	var recordings = try await LogStore.recordings([idle] + spans)
	let baseline = recordings.removeFirst()
	if recordings.allSatisfy(\.entries.isEmpty) { fail("the log has nothing from then") }
	return Session(baseline: baseline, runs: recordings)
}

do {
	// Read these first, so that a wrong name doesn't waste a recording.
	let unlike = try unlikePaths.map(Session.load)
	let session: Session
	if let loadPath {
		session = try Session.load(from: loadPath)
	} else {
		session = try await record()
	}
	print(Report.text(Analysis(baseline: session.baseline, runs: session.runs, about: about, ignoring: ignoring, only: only, unlike: unlike), limit: limit, raw: raw))
	// Save last, so that a file that can't be written doesn't lose the report.
	if let savePath {
		try session.save(to: savePath)
		say("Saved to \(savePath). It has raw log text in it, so look through it before you share it.")
	}
} catch {
	fail("\(error)")
}
