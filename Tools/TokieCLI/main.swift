import Foundation
import TokieCore

/// `tokie` — command-line access and local MCP server (§5.7.3).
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
                if !a.contains("="), !["--today", "--week", "--activities", "--strip-titles", "--json", "--yes", "--no-group"].contains(a) { skip = true }
                continue
            }
            out.append(a)
        }
        return out
    }

    func range() -> DayRange {
        let now = Date()
        if flag("week") { return DayRange.days(endingOn: now, count: 7) }
        if let d = option("date").flatMap(TimeFormat.parseISODay) { return DayRange.day(containing: d) }
        if let f = option("from").flatMap(TimeFormat.parseISODay) {
            let t = option("to").flatMap(TimeFormat.parseISODay) ?? now
            return DayRange(start: Calendar.current.startOfDay(for: f), end: DayRange.day(containing: t).end)
        }
        if let days = option("days").flatMap(Int.init) { return DayRange.days(endingOn: now, count: max(1, days)) }
        return DayRange.day(containing: now)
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

  status                         Tracking state, current activity and running timer
  summary [--today|--week|--date YYYY-MM-DD|--from D --to D|--days N]
                                 Totals, productivity score and time per project
  export --format csv|json|markdown [range options] [--activities] [--strip-titles] [--no-group] [-o FILE]
  start "title" [--project NAME] Start a timer (stops the running one)
  stop                           Stop the running timer
  projects                       List the project tree
  pause [MINUTES] | resume       Pause or resume automatic tracking (needs TokieHelper)
  mcp                            Run the local MCP server over stdio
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
            print("Tracking · " + [s.currentApp, s.currentTitle].compactMap { $0 }.joined(separator: " — "))
        }
    } else {
        print("TokieHelper is not running")
    }
    if let e = try? store.runningEntry() {
        print("Timer: \(e.title) \(DurationFormat.clock(Date().unix - e.startAt))")
    } else {
        print("Timer: not running")
    }
    if let r = try? ReportQueryService(store: store).report(DayRange.day(containing: Date())) {
        print("\(DurationFormat.compact(r.totalSeconds)) tracked · \(DurationFormat.compact(r.loggedSeconds)) logged · score \(r.productivityScore.map(String.init) ?? "–")")
    }

case "summary":
    let store = openStore(writable: false)
    let range = cli.range()
    guard let r = try? ReportQueryService(store: store).report(range), let tree = try? store.projectTree() else { fail("query failed") }
    if cli.flag("json") {
        let obj: [String: Any] = [
            "from": TimeFormat.isoDay(range.start), "to": TimeFormat.isoDay(range.end.addingTimeInterval(-1)),
            "tracked_min": Int(r.trackedSeconds / 60), "logged_min": Int(r.loggedSeconds / 60), "total_min": Int(r.totalSeconds / 60),
            "productivity_score": r.productivityScore as Any, "billable_amount": (r.billableAmount * 100).rounded() / 100,
            "projects": r.byProject.sorted { $0.value > $1.value }.map { ["project": tree.path($0.key), "minutes": Int($0.value / 60)] },
        ]
        let data = try! JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    } else {
        print("\(DurationFormat.compact(r.totalSeconds)) tracked · \(DurationFormat.compact(r.loggedSeconds)) logged · score \(r.productivityScore.map(String.init) ?? "–")")
        for (pid, secs) in r.byProject.sorted(by: { $0.value > $1.value }) {
            print("  " + DurationFormat.padded(secs).padding(toLength: 9, withPad: " ", startingAt: 0) + tree.displayName(pid))
        }
    }

case "export":
    let store = openStore(writable: false)
    guard let fmtName = cli.option("format", short: "f")?.lowercased(),
          let format = ExportFormat(rawValue: fmtName == "md" ? "markdown" : fmtName) else { fail("--format csv|json|markdown is required") }
    guard format.isAvailable else { fail("\(format.label) export arrives in a later release; use csv, json or markdown.") }
    let range = cli.range()
    var opts = ExportOptions()
    opts.includeActivities = cli.flag("activities")
    opts.stripTitles = cli.flag("strip-titles")
    opts.groupByProject = !cli.flag("no-group")
    guard let tree = try? store.projectTree(), let entries = try? store.entries(from: range.start, to: range.end),
          let acts = try? store.activities(from: range.start, to: range.end) else { fail("query failed") }
    let text = Exporter(tree: tree).export(format: format, range: range, entries: entries, activities: acts, options: opts)
    if let out = cli.option("output", short: "o") {
        do { try text.write(toFile: (out as NSString).expandingTildeInPath, atomically: true, encoding: .utf8) } catch { fail(error.localizedDescription) }
    } else {
        print(text, terminator: "")
    }

case "start":
    let store = openStore(writable: true)
    let title = cli.positional.first ?? "Untitled"
    var projectId: Int64?
    if let name = cli.option("project", short: "p") {
        guard let p = try? store.projectByName(name) else { fail("no project named “\(name)”") }
        projectId = p.id
    }
    do {
        let e = try store.startTimer(title: title, projectId: projectId)
        DarwinNotifier.post(.timerChanged)
        print("Started “\(e.title)”" + (projectId != nil ? " · \((try? store.projectTree())?.displayName(projectId) ?? "")" : ""))
    } catch { fail(error.localizedDescription) }

case "stop":
    let store = openStore(writable: true)
    do {
        if let e = try store.stopTimer() {
            DarwinNotifier.post(.timerChanged)
            print("Stopped “\(e.title)” · \(DurationFormat.compact(e.endAt - e.startAt))")
        } else {
            print("No timer is running")
        }
    } catch { fail(error.localizedDescription) }

case "projects":
    let store = openStore(writable: false)
    guard let tree = try? store.projectTree() else { fail("query failed") }
    for (p, depth) in tree.flattened() {
        let extras = [p.isBillable ? "billable" + (p.hourlyRate.map { " $\(Int($0))/h" } ?? "") : nil,
                      p.isArchived ? "archived" : nil, "rating \(String(format: "%.2f", p.productivityScore))"].compactMap { $0 }
        print(String(repeating: "  ", count: depth) + "\(p.title)  [\(extras.joined(separator: ", "))]  id=\(p.id ?? 0)")
    }

case "pause", "resume":
    var args: [String: String] = [:]
    if command == "pause", let m = cli.positional.first { args["minutes"] = m }
    do {
        _ = try ControlSocketClient().call(command, args, as: Empty.self)
        print(command == "pause" ? "Tracking paused" + (args["minutes"].map { " for \($0) min" } ?? "") : "Tracking resumed")
    } catch { fail(error.localizedDescription) }

case "mcp":
    MCPServer(store: openStore(writable: true)).run()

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
