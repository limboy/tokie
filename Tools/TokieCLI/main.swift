import Foundation
import TokieCore

/// `tokie` — command-line access (§5.7.3).
struct CLI {
    var args: [String]

    func flag(_ name: String) -> Bool { args.contains("--\(name)") }

    func option(_ name: String, short: String? = nil) -> String? {
        for (i, a) in args.enumerated() {
            if a == "--\(name)" || (short != nil && a == "-\(short!)"), i + 1 < args.count { return args[i + 1] }
            if a.hasPrefix("--\(name)=") { return String(a.dropFirst(name.count + 3)) }
        }
        return nil
    }

    var positional: [String] {
        var out: [String] = []
        var skip = false
        for a in args.dropFirst() {
            if skip { skip = false; continue }
            if a.hasPrefix("-") {
                if !a.contains("="), !["--today", "--week", "--activities", "--strip-titles", "--json", "--yes"].contains(a) { skip = true }
                continue
            }
            out.append(a)
        }
        return out
    }

    func range() -> DayRange {
        let now = Date()
        if flag("week") { return DayRange.days(endingOn: now, count: 7) }
        if let d = day("date") { return DayRange.day(containing: d) }
        if let f = day("from") {
            let t = day("to") ?? now
            guard f <= t else { fail("--from must not be later than --to") }
            return DayRange(start: Calendar.current.startOfDay(for: f), end: DayRange.day(containing: t).end)
        }
        if given("to") { fail("--to needs --from") }
        if given("days") {
            guard let days = option("days").flatMap(Int.init), (1...36500).contains(days) else { fail("--days needs a whole number of days, such as --days 14") }
            return DayRange.days(endingOn: now, count: days)
        }
        return DayRange.day(containing: now)
    }

    private func given(_ name: String) -> Bool { args.contains { $0 == "--\(name)" || $0.hasPrefix("--\(name)=") } }

    /// A date option, or nil when it wasn't given. A malformed date stops the command: quietly reporting on
    /// today instead would look like a real answer.
    private func day(_ name: String) -> Date? {
        guard given(name) else { return nil }
        guard let d = option(name).flatMap(TimeFormat.parseISODay) else { fail("--\(name) needs a date like 2026-12-08") }
        return d
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("tokie: \(message)\n".utf8))
    exit(1)
}

func openStore(writable: Bool) -> TokieStore {
    do {
        let db = try DatabaseManager(role: .cli(writable: writable))
        if writable && db.isReadOnly { fail("the database schema is newer than this tokie build; update Tokie.") }
        return TokieStore(db)
    } catch {
        fail("could not open the Tokie database: \(error.localizedDescription)")
    }
}

let usage = """
usage: tokie <command> [options]

  status                         Tracking state, current activity and today's totals
  summary [--today|--week|--date YYYY-MM-DD|--from D --to D|--days N] [--json]
                                 Time tracked, by app and by website
  export --format csv|json|markdown [range options] [--activities] [--strip-titles] [-o FILE]
  pause [MINUTES] | resume       Pause or resume automatic tracking (needs TokieHelper)
  install-cli                    Link this binary to ~/.local/bin/tokie
  demo-seed                      Load the sample workday (for trying Tokie out)
"""

let cli = CLI(args: Array(CommandLine.arguments.dropFirst()))
let command = cli.args.first ?? "help"

switch command {
case "status":
    let store = openStore(writable: false)
    let client = ControlSocketClient(timeout: 2)
    if let s = try? client.status() {
        if s.paused {
            print("Paused" + (s.pausedUntil.map { " until \(TimeFormat.clock(Date(unix: $0)))" } ?? ""))
        } else if s.idle {
            print("Idle")
        } else {
            print((["Tracking"] + [[s.currentApp, s.currentTitle].compactMap { $0 }.joined(separator: " — ")].filter { !$0.isEmpty })
                .joined(separator: " · "))
        }
    } else {
        print("TokieHelper is not running")
    }
    if let r = try? store.usage(DayRange.day(containing: Date())) {
        let top = r.apps.prefix(3).map { "\($0.key.label) \(DurationFormat.compact($0.seconds))" }
        print("\(DurationFormat.compact(r.trackedSeconds)) tracked today" + (top.isEmpty ? "" : " · " + top.joined(separator: ", ")))
    }

case "summary":
    let store = openStore(writable: false)
    let range = cli.range()
    guard let r = try? store.usage(range) else { fail("query failed") }
    if cli.flag("json") {
        func rows(_ stats: [UsageStat]) -> [[String: Any]] { stats.map { ["name": $0.key.label, "minutes": Int(($0.seconds / 60).rounded())] } }
        let obj: [String: Any] = [
            "from": TimeFormat.isoDay(range.start), "to": TimeFormat.isoDay(range.end.addingTimeInterval(-1)),
            "tracked_min": Int((r.trackedSeconds / 60).rounded()), "apps": rows(r.apps), "sites": rows(r.sites),
        ]
        let data = try! JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    } else {
        print("\(DurationFormat.compact(r.trackedSeconds)) tracked · \(TimeFormat.isoDay(range.start)) to \(TimeFormat.isoDay(range.end.addingTimeInterval(-1)))")
        func section(_ title: String, _ stats: [UsageStat]) {
            guard !stats.isEmpty else { return }
            print("\n\(title)")
            for s in stats.prefix(15) {
                print("  " + DurationFormat.padded(s.seconds).padding(toLength: 9, withPad: " ", startingAt: 0) + s.key.label)
            }
        }
        section("Apps", r.apps)
        section("Websites", r.sites)
    }

case "export":
    let store = openStore(writable: false)
    guard let fmtName = cli.option("format", short: "f")?.lowercased(),
          let format = ExportFormat(rawValue: fmtName == "md" ? "markdown" : fmtName) else { fail("--format csv|json|markdown is required") }
    let range = cli.range()
    var opts = ExportOptions()
    opts.includeActivities = cli.flag("activities")
    opts.stripTitles = cli.flag("strip-titles")
    guard let acts = try? store.activities(from: range.start, to: range.end) else { fail("query failed") }
    let report = UsageReport.compute(range: range, activities: acts)
    let text = Exporter.export(format: format, report: report, activities: acts, options: opts)
    if let out = cli.option("output", short: "o") {
        do { try text.write(toFile: (out as NSString).expandingTildeInPath, atomically: true, encoding: .utf8) } catch { fail(error.localizedDescription) }
    } else {
        print(text, terminator: "")
    }

case "pause", "resume":
    var args: [String: String] = [:]
    // Not `positional`: "-5" would be taken for a flag, and the pause would become open-ended.
    if command == "pause", let m = cli.args.dropFirst().first {
        guard let minutes = Double(m), minutes.isFinite, minutes > 0 else { fail("pause takes a number of minutes, such as `tokie pause 30`") }
        args["minutes"] = m
    }
    do {
        _ = try ControlSocketClient().call(command, args, as: Empty.self)
        print(command == "pause" ? "Tracking paused" + (args["minutes"].map { " for \($0) min" } ?? "") : "Tracking resumed")
    } catch { fail(error.localizedDescription) }

case "install-cli":
    let target = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".local/bin/tokie")
    let me = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    do {
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: me)
        print("Linked \(target.path) → \(me.path)")
        if !(ProcessInfo.processInfo.environment["PATH"] ?? "").contains("/.local/bin") {
            print("Add ~/.local/bin to your PATH to run `tokie` from anywhere.")
        }
    } catch { fail(error.localizedDescription) }

case "demo-seed":
    let store = openStore(writable: true)
    do {
        try SampleData.seedDemoWeek(store)
        print("Loaded the sample workday and the previous six days.")
    } catch { fail(error.localizedDescription) }

case "help", "-h", "--help":
    print(usage)

default:
    FileHandle.standardError.write(Data((usage + "\n").utf8))
    exit(2)
}
