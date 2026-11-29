import ApplicationServices
import XCTest
import IguanaCore
@testable import iguana

/// Where the time of a refresh goes: the intervals the window manager times, the line a slow
/// refresh writes to the log, and what `status` says about them all.
final class RefreshTraceScenarioTests: NamedWindowsTestCase {
    private typealias Interval = FakeTracer.Interval

    /// A refresh that lists the windows of every app, as the first one and the one after a
    /// change of desktop do. Nothing that it puts off runs.
    private func refreshEverything() {
        mac.wm.allDirty = true
        mac.wm.refresh()
    }

    // MARK: The stages

    func testARefreshIsTimedStageByStage() {
        open("Safari", "Docs")
        open("Notes", "Todo")
        mac.tracer.clearRecord()
        mac.tracer.costs = ["enumerate": 3, "snapshot": 2, "layout": 1.5, "onChange": 0.5]

        refreshEverything()

        XCTAssertEqual(mac.tracer.ended, [
            Interval(name: "enumerate", kind: .refresh, note: "", milliseconds: 3),
            Interval(name: "rules", kind: .refresh, note: "", milliseconds: 0),
            Interval(name: "snapshot", kind: .refresh, note: "", milliseconds: 2),
            Interval(name: "prune", kind: .refresh, note: "", milliseconds: 0),
            Interval(name: "focus", kind: .refresh, note: "", milliseconds: 0),
            Interval(name: "layout", kind: .refresh, note: "", milliseconds: 1.5),
            Interval(name: "apply", kind: .refresh, note: "", milliseconds: 0),
            Interval(name: "stack", kind: .refresh, note: "", milliseconds: 0),
            Interval(name: "onChange", kind: .refresh, note: "", milliseconds: 0.5),
            // The whole refresh ends last, and says how much there was to do.
            Interval(name: "refresh", kind: .refresh, note: "2 apps, 2 windows", milliseconds: 7),
        ])
        XCTAssertEqual(mac.wm.refreshTimings.slowest, RefreshSample(nanoseconds: 7_000_000, stages: [
            RefreshSample.Stage(name: "enumerate", nanoseconds: 3_000_000), RefreshSample.Stage(name: "rules", nanoseconds: 0),
            RefreshSample.Stage(name: "snapshot", nanoseconds: 2_000_000), RefreshSample.Stage(name: "prune", nanoseconds: 0),
            RefreshSample.Stage(name: "focus", nanoseconds: 0), RefreshSample.Stage(name: "layout", nanoseconds: 1_500_000),
            RefreshSample.Stage(name: "apply", nanoseconds: 0), RefreshSample.Stage(name: "stack", nanoseconds: 0),
            RefreshSample.Stage(name: "onChange", nanoseconds: 500_000),
        ], apps: 2, windows: 2, ended: mac.tracer.now))
    }

    func testOnlyTheAppsThatChangedAreCounted() {
        let docs = open("Safari", "Docs")
        open("Notes", "Todo")
        mac.tracer.clearRecord()

        // Safari says that something about its windows changed.
        mac.wm.dirtyApps.insert(docs.pid)
        mac.wm.refresh()
        XCTAssertEqual(mac.tracer.ended.last, Interval(name: "refresh", kind: .refresh, note: "1 apps, 2 windows", milliseconds: 0))
        // And a refresh that nothing asked for looks at no app at all.
        mac.wm.refresh()
        XCTAssertEqual(mac.tracer.ended.last, Interval(name: "refresh", kind: .refresh, note: "0 apps, 2 windows", milliseconds: 0))
    }

    func testAPausedRefreshEndsAfterTheFocusAndStillTellsTheShell() {
        open("Safari", "Docs")
        XCTAssertEqual(mac.run("pause"), "ok: paused")
        mac.tracer.clearRecord()
        var told = 0
        mac.wm.onChange = { told += 1 }

        refreshEverything()

        XCTAssertEqual(mac.tracer.names(.refresh), ["enumerate", "rules", "snapshot", "prune", "focus", "onChange", "refresh"])
        XCTAssertEqual(mac.tracer.ended.last?.note, "1 apps, 0 windows", "no window is given a frame while tiling is paused")
        XCTAssertEqual(told, 1)
    }

    func testWhatTheShellDoesWhenToldIsItsOwnStage() {
        open("Safari", "Docs")
        mac.tracer.clearRecord()
        // The shell redraws the menu bar item, fires the hooks and moves the focus ring.
        mac.wm.onChange = { [unowned self] in mac.tracer.advance(by: 0.014) }

        mac.wm.refresh()

        XCTAssertEqual(mac.tracer.ended.first { $0.name == "onChange" }?.milliseconds, 14)
        XCTAssertEqual(mac.tracer.ended.last?.milliseconds, 14)
        XCTAssertEqual(mac.wm.refreshTimings.slowest?.biggestStage?.name, "onChange")
    }

    func testNothingIsTimedBeforeThePermissionIsGranted() {
        open("Safari", "Docs")
        let counted = mac.wm.refreshTimings.count
        mac.tracer.clearRecord()
        mac.system.isTrusted = false

        mac.wm.refresh()

        XCTAssertEqual(mac.tracer.ended, [], "there was no refresh")
        XCTAssertEqual(mac.wm.refreshTimings.count, counted)
    }

    func testEveryRefreshIsCountedOnce() {
        let counted = mac.wm.refreshTimings.count
        mac.tracer.clearRecord()
        for _ in 0..<7 { mac.wm.refresh() }
        XCTAssertEqual(mac.wm.refreshTimings.count, counted + 7)
        XCTAssertEqual(mac.tracer.names(.refresh).filter { $0 == "refresh" }.count, 7)
    }

    // MARK: The log

    func testASlowRefreshWritesOneLineToTheLog() {
        open("Safari", "Docs")
        open("Notes", "Todo")
        open("Terminal", "zsh")
        XCTAssertEqual(mac.logged("slow refresh"), [], "nothing was slow so far")
        mac.tracer.costs = ["enumerate": 51, "snapshot": 12, "layout": 7, "onChange": 14]

        refreshEverything()

        XCTAssertEqual(mac.logged("slow refresh"), ["slow refresh: 84 ms (enumerate 51, onChange 14, snapshot 12; 3 apps, 3 windows)"])
    }

    func testARefreshThatIsFastEnoughWritesNothing() {
        open("Safari", "Docs")
        mac.tracer.costs = ["enumerate": 30, "snapshot": 12, "layout": 7.9]
        refreshEverything()
        XCTAssertEqual(mac.wm.refreshTimings.slowest?.nanoseconds, 49_900_000)
        XCTAssertEqual(mac.logged("slow refresh"), [])
    }

    func testAStrugglingMacGetsOneLineInFiveSeconds() {
        open("Safari", "Docs")
        mac.tracer.costs = ["enumerate": 60]
        refreshEverything()
        XCTAssertEqual(mac.logged("slow refresh"), ["slow refresh: 60 ms (enumerate 60; 1 app, 1 window)"])

        // Every refresh of the next four seconds is slow.
        for _ in 0..<20 {
            mac.tracer.advance(by: 0.14)
            refreshEverything()
        }
        XCTAssertEqual(mac.logged("slow refresh").count, 1)
        // One that is not slow in between is not one that was left out.
        mac.tracer.costs = [:]
        refreshEverything()

        mac.tracer.advance(by: 1)
        mac.tracer.costs = ["snapshot": 75]
        refreshEverything()
        XCTAssertEqual(mac.logged("slow refresh").last, "slow refresh: 75 ms (snapshot 75; 1 app, 1 window); 20 more since the last line")
        XCTAssertEqual(mac.logged("slow refresh").count, 2)
    }

    func testNoTitleOfAWindowIsWrittenOrTraced() {
        open("Notes", "Dear diary")
        mac.tracer.costs = ["enumerate": 80]
        refreshEverything()
        XCTAssertEqual(mac.run("focus-app Notes"), "ok")
        XCTAssertEqual(mac.run("float"), "ok: floating")

        XCTAssertEqual(mac.logged("slow refresh").count, 1)
        for line in mac.logged("slow refresh") { XCTAssertFalse(line.contains("diary") || line.contains("Notes"), line) }
        for interval in mac.tracer.ended {
            XCTAssertFalse((interval.name + interval.note).contains("diary") || (interval.name + interval.note).contains("Notes"), "\(interval)")
        }
    }

    // MARK: status

    func testStatusSaysHowLongTheRefreshesHaveTaken() throws {
        open("Safari", "Docs")
        let before = mac.wm.refreshTimings.count
        mac.tracer.costs = ["enumerate": 4, "layout": 2]
        for _ in 0..<40 { refreshEverything() }
        mac.tracer.costs = ["enumerate": 4, "layout": 2, "onChange": 206]
        refreshEverything()
        mac.tracer.costs = [:]

        // Durations are counted in steps, and 6 ms falls in the one that ends at 6.09 ms.
        let count = before + 41
        let lines = mac.run("status").components(separatedBy: "\n")
        XCTAssertEqual(lines[2], "windows: 1 tiled on screen, 1 known, 1 apps watched")
        XCTAssertEqual(lines[3], "refresh: \(count) so far; median 6.1 ms, 95% under 6.1 ms, slowest 212 ms (onChange)")

        let text = mac.wm.jsonReport(.status, shortcuts: Report.Shortcuts(active: 0, warnings: []), tourShowing: false, lastShortcut: nil)
        let status = try JSONDecoder().decode(Report.Status.self, from: Data(text.utf8))
        XCTAssertEqual(status.refreshTiming, Report.RefreshTiming(count: count, medianMs: 6.09, p95Ms: 6.09, slowestMs: 212, slowestStage: "onChange", stages: [
            Report.StageTotal(name: "onChange", totalMs: 206), Report.StageTotal(name: "enumerate", totalMs: 164),
            Report.StageTotal(name: "layout", totalMs: 82), Report.StageTotal(name: "rules", totalMs: 0),
            Report.StageTotal(name: "snapshot", totalMs: 0), Report.StageTotal(name: "prune", totalMs: 0),
            Report.StageTotal(name: "focus", totalMs: 0), Report.StageTotal(name: "apply", totalMs: 0),
            Report.StageTotal(name: "stack", totalMs: 0),
        ]))
        XCTAssertEqual(mac.wm.refreshTimings.count, count, "asking is not a refresh")
    }

    func testStatusSaysNothingAboutRefreshesBeforeThereHasBeenOne() throws {
        replaceScenario(Scenario(start: false))
        XCTAssertFalse(mac.run("status").contains("refresh:"))
        let text = mac.wm.jsonReport(.status, shortcuts: Report.Shortcuts(active: 0, warnings: []), tourShowing: false, lastShortcut: nil)
        XCTAssertFalse(text.contains("refreshTiming"), "the key is left out, so the document is the one scripts already read")
        XCTAssertNil(try JSONDecoder().decode(Report.Status.self, from: Data(text.utf8)).refreshTiming)
    }

    // MARK: Commands

    func testEachCommandIsAnIntervalNamedByItsFirstWord() {
        open("Safari", "Docs")
        open("Notes", "Todo")
        mac.tracer.clearRecord()

        XCTAssertEqual(mac.run("focus left"), "ok")
        XCTAssertEqual(mac.run("focus-app Notes"), "ok")
        XCTAssertEqual(mac.run("status").components(separatedBy: "\n").count, 6)
        XCTAssertTrue(mac.run("resize sideways").hasPrefix("error: resize:"), "not a command, so not run")

        XCTAssertEqual(mac.tracer.names(.command), ["focus", "focus-app", "status"])
        XCTAssertEqual(mac.tracer.ended.filter { $0.kind == .command }.map(\.note), ["", "", ""], "what follows the word is not traced")
    }

    func testAReportAsJSONIsTimedLikeAnyCommand() {
        open("Safari", "Docs")
        mac.tracer.clearRecord()
        mac.tracer.costs = ["list-windows": 2]
        for command in [Command.listWindows, .tree, .status, .pause] {
            _ = mac.wm.jsonReport(command, shortcuts: Report.Shortcuts(active: 0, warnings: []), tourShowing: false, lastShortcut: nil)
        }
        XCTAssertEqual(mac.tracer.ended, [
            Interval(name: "list-windows", kind: .command, note: "", milliseconds: 2),
            Interval(name: "tree", kind: .command, note: "", milliseconds: 0),
            Interval(name: "status", kind: .command, note: "", milliseconds: 0),
            // Not a report, and so an error. It was asked all the same.
            Interval(name: "pause", kind: .command, note: "", milliseconds: 0),
        ])
    }

    func testACommandThatLaysOutAgainHasItsRefreshInside() {
        open("Safari", "Docs")
        open("Notes", "Todo")
        mac.tracer.clearRecord()
        mac.tracer.costs = ["layout": 3, "move": 1]

        XCTAssertEqual(mac.run("move left", settle: false), "ok")

        let names = mac.tracer.ended.map(\.name)
        XCTAssertEqual(names.last, "move")
        XCTAssertEqual(names.filter { $0 == "refresh" }.count, 1)
        XCTAssertEqual(mac.tracer.ended.last, Interval(name: "move", kind: .command, note: "", milliseconds: 4), "the command took its refresh and 1 ms more")
    }

    func testAChainIsTimedAsAWholeAndCommandByCommand() {
        open("Safari", "Docs")
        open("Notes", "Todo")
        mac.tracer.clearRecord()
        mac.tracer.costs = ["focus": 1, "move": 2]

        XCTAssertEqual(mac.run("focus left; move right", settle: false), "ok")

        XCTAssertEqual(mac.tracer.names(.command), ["focus", "move", "chain"])
        XCTAssertEqual(mac.tracer.ended.last?.milliseconds, 4, "the chain is as long as its commands: the focus stage of the refresh in `move` costs 1 ms too")
    }

    func testACommandIsTimedHoweverItEnds() {
        mac.tracer.clearRecord()
        XCTAssertEqual(mac.run("float"), "error: no focused window")
        mac.system.isTrusted = false
        XCTAssertTrue(mac.run("focus left").hasPrefix("error: Iguana needs Accessibility permission"))
        XCTAssertTrue(mac.run("status").contains("waiting for Accessibility permission"))
        XCTAssertEqual(mac.tracer.names(.command), ["float", "focus", "status"])
    }
}
