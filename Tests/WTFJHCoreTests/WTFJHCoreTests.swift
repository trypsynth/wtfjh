import Foundation
import Testing
@testable import WTFJHCore

private let zero = Date(timeIntervalSince1970: 1_800_000_000)

private func entry(_ offset: Double, _ process: String, _ message: String, format: String? = nil, pid: Int = 10, subsystem: String = "") -> Entry {
	Entry(time: zero.addingTimeInterval(offset), process: process, pid: pid, subsystem: subsystem, format: format ?? message, message: message)
}

private func recording(_ entries: [Entry], duration: Double = 5) -> Recording {
	Recording(start: zero, duration: duration, entries: entries)
}

private func launch(pid: Int, ran: Int) -> [Entry] {
	let job = "gui/501/application.com.example.toaster.\(pid)99 [\(pid)]"
	return [
		entry(1, "launchd", "Successfully spawned Toaster[\(pid)] because launch job demand", format: "%s", pid: 1, subsystem: job),
		entry(1.05, "launchd", "exited due to exit(0), ran for \(ran)ms", format: "%s", pid: 1, subsystem: job),
	]
}

@Test func dropsWhatHappensAtIdle() {
	let hum = entry(1, "airportd", "Scanning channel 6", format: "Scanning channel %d")
	let analysis = Analysis(baseline: recording([entry(2, "airportd", "Scanning channel 11", format: "Scanning channel %d")]),
		runs: [recording([hum, entry(2, "Toaster", "Toast is ready")])])
	#expect(analysis.events.map(\.entry.message) == ["Toast is ready"])
	#expect(analysis.logged == 2)
	#expect(analysis.kept == 1)
}

@Test func keepsOnlyWhatHappensInEveryRun() {
	let first = recording([entry(1, "Toaster", "Toast is ready"), entry(2, "apsd", "Wi-Fi went bad")])
	let second = recording([entry(3, "Toaster", "Toast is ready")])
	let analysis = Analysis(baseline: recording([]), runs: [first, second])
	#expect(analysis.events.map(\.entry.message) == ["Toast is ready"])
}

@Test func keepsASuddenFlood() {
	let usual = recording([entry(0, "Siri", "Is Siri available?")], duration: 5)
	let flood = recording((0..<100).map { entry(Double($0) / 100, "Siri", "Is Siri available?") })
	#expect(Analysis(baseline: usual, runs: [flood]).events.first?.count == 100)
	#expect(Analysis(baseline: usual, runs: [usual]).events.isEmpty)
}

@Test func matchesLaunchesWithDifferentProcessIDs() {
	let analysis = Analysis(baseline: recording([]), runs: [recording(launch(pid: 100, ran: 53)), recording(launch(pid: 200, ran: 61))])
	let text = Report.text(analysis, limit: 25)
	#expect(text.hasPrefix("Toaster opened. Nothing else did anything unusual.\n\n0 ms: Toaster[100] started\n50 ms: Toaster[100] quit after 53 ms\n"))
}

@Test func ignoresProcesses() {
	let run = recording([entry(1, "VoiceOver", "Speaking a line"), entry(1, "log", "log run noninteractively")])
	#expect(Analysis(baseline: recording([]), runs: [run], ignoring: ["voiceover"]).events.isEmpty)
}

@Test func genericFormats() {
	#expect(Text.isGeneric("%{public}s: %@"))
	#expect(Text.isGeneric("%-10.3lld %{public, location:_CLClientEvent}@ ok"))
	#expect(!Text.isGeneric("Routing invocation through %@"))
	// A generic format tells nothing apart, so the text has to.
	#expect(entry(0, "a", "Opened window 1", format: "%s").key == entry(0, "a", "Opened window 2", format: "%s").key)
	#expect(entry(0, "a", "Opened window 1", format: "%s").key != entry(0, "a", "Closed window 1", format: "%s").key)
}

@Test func numbersCompareEqual() {
	#expect(Text.withoutNumbers("job 0x1f at 5C3A-49, café") == "job # at #-#, café")
}

@Test func tidiesMessages() {
	#expect(Text.tidy("-[Siri open:with:] Opening\n  Siri") == "Opening Siri")
	#expect(Text.tidy("__20-[Siri open]_block_invoke_2 154 bytes") == "154 bytes")
	#expect(Text.tidy("154 bytes") == "154 bytes")
	#expect(Text.tidy("-[Siri open]") == "-[Siri open]")
	#expect(Text.tidy(String(repeating: "a", count: 200), limit: 5) == "aaaaa…")
}

@Test func parsesNDJSON() throws {
	let lines = """
		{"eventType":"logEvent","timestamp":"2026-12-26 06:31:04.007618-0700","processImagePath":"/sbin/launchd","processID":1,"subsystem":null,"category":"","messageType":"Default","formatString":"%s","eventMessage":"hello"}
		{"eventType":"activityCreateEvent","timestamp":"2026-12-26 06:31:04.007618-0700","eventMessage":"an activity"}
		not json
		{"count":2,"finished":1}
		"""
	let entries = LogStore.parse(Data(lines.utf8))
	let only = try #require(entries.first)
	#expect(entries.count == 1)
	#expect(only.process == "launchd")
	#expect(abs(only.time.timeIntervalSince1970 - 1_798_291_864.007618) < 0.00001)
}

@Test func saysWhenNothingStoodOut() {
	#expect(Report.text(Analysis(baseline: recording([]), runs: [recording([])]), limit: 25).hasPrefix("Nothing stood out."))
}

@Test func ranksStartupBoilerplateLast() {
	let run = recording([entry(1, "Toaster", "LaunchServices database schema version: 1"), entry(2, "Toaster", "The toast is on fire")])
	#expect(Analysis(baseline: recording([]), runs: [run]).highlights(1).map(\.entry.message) == ["The toast is on fire"])
}

@Test func ranksWanderingProcessesLast() {
	func run(start: Double, stray: Double) -> Recording {
		recording([entry(start, "Toaster", "Somebody pushed the lever"), entry(start + 0.1, "Heater", "The coils are warming up"),
			entry(start + 0.2, "Bell", "Ding, the toast is ready"), entry(stray, "locationd", "Launch request opened")])
	}
	// The second run starts a second late, which isn't the same as wandering.
	let analysis = Analysis(baseline: recording([]), runs: [run(start: 1, stray: 1.1), run(start: 2, stray: 4)])
	#expect(analysis.events.count == 4)
	#expect(!analysis.highlights(3).contains { $0.entry.process == "locationd" })
}

@Test func trustsAProcessThatWasOnlySlowOnce() {
	func run(ready: Double) -> Recording {
		recording([entry(1, "Toaster", "Somebody pushed the lever"), entry(1.1, "Toaster", "The coils are warming up"),
			entry(ready, "Toaster", "State changed from bread to toast")])
	}
	let analysis = Analysis(baseline: recording([]), runs: [run(ready: 1.2), run(ready: 3)])
	#expect(analysis.highlights(1).map(\.entry.message) == ["State changed from bread to toast"])
}

@Test func savesAndLoads() throws {
	let path = NSTemporaryDirectory() + "wtfjh-\(UUID().uuidString).json"
	defer { try? FileManager.default.removeItem(atPath: path) }
	let session = Session(baseline: recording([]), runs: [recording(launch(pid: 100, ran: 53))])
	try session.save(to: path)
	let loaded = try Session.load(from: path)
	#expect(Report.text(Analysis(baseline: loaded.baseline, runs: loaded.runs), limit: 25)
		== Report.text(Analysis(baseline: session.baseline, runs: session.runs), limit: 25))
	#expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
	// Never over the top of something else.
	#expect(throws: Session.Failure.self) { try session.save(to: path) }
}

@Test func refusesOtherFiles() {
	#expect(throws: Session.Failure.self) { try Session.load(from: "/etc/hosts") }
	#expect(throws: Session.Failure.self) { try Session.load(from: "/nonexistent") }
}

@Test func leavesOutWhatAnotherRecordingHas() {
	func open(_ name: String, extra: [Entry]) -> Recording {
		recording([
			entry(1, "launchd", "Successfully spawned \(name)[70] because launch job demand", format: "%s", pid: 1, subsystem: "gui/501/application.com.example.\(name).1 [70]"),
			entry(1.1, name, "Session activated"),
			entry(1.2, "Dock", "Inserting tile"),
			entry(1.2, "sharedfilelistd", "get list com.example.\(name)", format: "%s"),
		] + extra)
	}
	let other = Session(baseline: recording([]), runs: [open("Kettle", extra: [])])
	let analysis = Analysis(baseline: recording([]), runs: [open("Toaster", extra: [entry(1.3, "Toaster", "The coils are warming up")])], unlike: [other])
	#expect(analysis.events.map(\.entry.message) == ["The coils are warming up"])
}

@Test func mergesProcessesThatSayTheSameThing() {
	let run = recording(["Finder", "Toaster", "Kettle"].enumerated().map {
		entry(1 + Double($0.offset) / 100, $0.element, "received request 76\($0.offset)", format: "received request %d")
	} + [entry(3, "Bell", "received request 9", format: "received request %d")])
	let text = Report.text(Analysis(baseline: recording([]), runs: [run]), limit: nil)
	#expect(text.contains("\n0 ms: Finder, Toaster, and Kettle: received request 760\n2.00 s: Bell: received request 9\n"))
}

@Test func showsOnlyWhatItsAskedFor() {
	let run = recording([entry(1, "Toaster", "Toast is ready"), entry(2, "Kettle", "Water is ready")])
	#expect(Analysis(baseline: recording([]), runs: [run], only: ["toaster"]).events.map(\.entry.process) == ["Toaster"])
}

@Test func shortensIdentifiers() {
	let message = "Window 12 <0x600007a7edfd900> for 5C3A4906-A821-4C1A-9D2F-459300000000 at 3766686322818"
	#expect(Text.tidy(message) == "Window 12 <…> for … at …")
	#expect(Text.tidy(message, raw: true) == message)
	#expect(Text.tidy("app.toaster.1152921500311904500.1152921500311904505(501)") == "app.toaster.….…(501)")
}

@Test func onlyCountsNetworkChatter() {
	let chatter = (0..<60).map { entry(1 + Double($0) / 100, "Toaster", "Handshake incomplete", subsystem: "com.apple.network") }
	let text = Report.text(Analysis(baseline: recording([]), runs: [recording(chatter + [entry(3, "Toaster", "Toast is ready")])]), limit: 1)
	#expect(!text.contains("Said the most"))
	#expect(text.contains("Left out of that: 60 lines about network connections, from Toaster."))
}
