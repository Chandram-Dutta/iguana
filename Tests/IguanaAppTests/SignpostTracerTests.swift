import XCTest
import IguanaCore
@testable import iguana

/// The stopwatch the real Iguana uses. Its signposts go to the system's log, where only
/// Instruments reads them, so a test can write them: it looks at the times that come back.
final class SignpostTracerTests: XCTestCase {
    func testAnIntervalIsAsLongAsTheClockSays() {
        var now: UInt64 = 5_000
        let tracer = SignpostTracer(clock: { now })

        let layout = tracer.begin("layout", .refresh)
        XCTAssertEqual("\(layout.name)", "layout")
        XCTAssertEqual(layout.kind, .refresh)
        XCTAssertEqual(layout.start, 5_000)
        now += 1_500_000
        XCTAssertEqual(tracer.end(layout), 1_500_000)

        // An interval inside another, and one with a note.
        let command = tracer.begin("move", .command)
        now += 200
        let inner = tracer.begin("refresh", .refresh)
        now += 300
        XCTAssertEqual(tracer.end(inner, "2 apps, 3 windows"), 300)
        XCTAssertEqual(tracer.end(command), 500)
    }

    func testAClockThatStandsStillOrRunsBackwardsGivesNoTime() {
        var now: UInt64 = 9_000
        let tracer = SignpostTracer(clock: { now })
        let still = tracer.begin("focus", .refresh)
        XCTAssertEqual(tracer.end(still), 0)
        let backwards = tracer.begin("focus", .refresh)
        now = 100
        XCTAssertEqual(tracer.end(backwards), 0, "not the 18 quintillion that 100 minus 9000 is without a sign")
    }

    func testTheRealClockRunsForwards() {
        let tracer = SignpostTracer()
        let first = tracer.begin("status", .command)
        let second = tracer.begin("status", .command)
        XCTAssertGreaterThanOrEqual(second.start, first.start)
        // Under a minute, which is to say in nanoseconds and from a clock that is running.
        XCTAssertLessThan(tracer.end(second), 60_000_000_000)
        XCTAssertLessThan(tracer.end(first), 60_000_000_000)
        XCTAssertEqual(SignpostTracer.subsystem, "xyz.onlychan.iguana", "the subsystem to look for in Instruments, as the docs say")
        XCTAssertEqual([TraceKind.refresh.rawValue, TraceKind.command.rawValue], ["refresh", "command"], "and its two categories")
    }

    func testARefreshTraceAddsUpItsStages() {
        var now: UInt64 = 1_000
        let tracer = SignpostTracer(clock: { now })

        let trace = RefreshTrace(tracer)
        now += 10
        trace.stage("enumerate")
        trace.apps = 3
        now += 4_000
        trace.stage("snapshot")
        now += 2_000
        trace.stage("layout")
        trace.windows = 9
        now += 500
        let sample = trace.end()

        XCTAssertEqual(sample, RefreshSample(nanoseconds: 6_510, stages: [
            RefreshSample.Stage(name: "enumerate", nanoseconds: 4_000), RefreshSample.Stage(name: "snapshot", nanoseconds: 2_000),
            RefreshSample.Stage(name: "layout", nanoseconds: 500),
        ], apps: 3, windows: 9, ended: 7_510))

        // A refresh that ended before its first stage.
        let empty = RefreshTrace(tracer).end()
        XCTAssertEqual(empty, RefreshSample(nanoseconds: 0, stages: [], apps: 0, windows: 0, ended: 7_510))
    }

    /// A window manager made without a stopwatch gets the real one, which is how the app makes it.
    func testTheWindowManagerTimesItselfWithSignpostsUnlessToldOtherwise() {
        XCTAssertTrue(WindowManager().tracer is SignpostTracer)
    }
}
