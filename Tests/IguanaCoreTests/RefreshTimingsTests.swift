import XCTest
@testable import IguanaCore

/// The numbers `status` gives about the refresh and the line a slow one writes to the log.
final class RefreshTimingsTests: XCTestCase {
    /// A refresh of so many milliseconds, ending at `at` seconds.
    private func sample(_ ms: Double, stages: [(String, Double)] = [], apps: Int = 1, windows: Int = 2, at seconds: Double = 0) -> RefreshSample {
        RefreshSample(nanoseconds: UInt64(ms * 1_000_000),
                      stages: stages.map { RefreshSample.Stage(name: $0.0, nanoseconds: UInt64($0.1 * 1_000_000)) },
                      apps: apps, windows: windows, ended: UInt64(seconds * 1_000_000_000))
    }

    // MARK: status

    func testThereIsNothingToSayBeforeTheFirstRefresh() {
        let timings = RefreshTimings()
        XCTAssertEqual(timings.count, 0)
        XCTAssertNil(timings.summary)
        XCTAssertNil(timings.slowest)
        XCTAssertNil(timings.duration(under: 0.5))
    }

    func testOneRefreshIsItsOwnMedianAndItsOwnSlowest() throws {
        var timings = RefreshTimings()
        XCTAssertNil(timings.record(sample(6.25, stages: [("enumerate", 4), ("layout", 2.25)])))
        let summary = try XCTUnwrap(timings.summary)
        XCTAssertEqual(summary, Report.RefreshTiming(count: 1, medianMs: 6.25, p95Ms: 6.25, slowestMs: 6.25, slowestStage: "enumerate", stages: [
            Report.StageTotal(name: "enumerate", totalMs: 4), Report.StageTotal(name: "layout", totalMs: 2.25),
        ]))
    }

    func testTheMedianAndThe95thPercentileAreWithinATenth() throws {
        var timings = RefreshTimings()
        // 1 ms to 100 ms, each once, in an order that is not sorted.
        for ms in stride(from: 1, through: 100, by: 2) { _ = timings.record(sample(Double(ms), at: Double(ms) * 100)) }
        for ms in stride(from: 100, through: 2, by: -2) { _ = timings.record(sample(Double(ms), at: Double(ms) * 100)) }
        let summary = try XCTUnwrap(timings.summary)
        XCTAssertEqual(summary.count, 100)
        // What is said is the top of a step: never less than the truth, and at most a tenth more.
        XCTAssertGreaterThanOrEqual(summary.medianMs, 50)
        XCTAssertLessThanOrEqual(summary.medianMs, 55)
        XCTAssertGreaterThanOrEqual(summary.p95Ms, 95)
        XCTAssertLessThanOrEqual(summary.p95Ms, 100, "never more than the slowest took")
        XCTAssertEqual(summary.slowestMs, 100)
        XCTAssertLessThan(summary.medianMs, summary.p95Ms)
    }

    func testTheNumbersCoverEveryRefreshSinceTheStartInTheSameMemory() throws {
        var timings = RefreshTimings()
        let size = MemoryLayout.size(ofValue: timings)
        _ = timings.record(sample(40))
        for _ in 0..<100_000 { _ = timings.record(sample(2)) }
        let summary = try XCTUnwrap(timings.summary)
        XCTAssertEqual(summary.count, 100_001)
        XCTAssertEqual(summary.medianMs, 2, accuracy: 0.2)
        XCTAssertEqual(summary.p95Ms, 2, accuracy: 0.2)
        XCTAssertEqual(summary.slowestMs, 40, "the one slow refresh is not forgotten, however long ago it was")
        XCTAssertEqual(MemoryLayout.size(ofValue: timings), size)
    }

    func testDurationsBeyondEitherEndOfTheStepsAreStillCounted() throws {
        var timings = RefreshTimings()
        _ = timings.record(sample(0))
        _ = timings.record(sample(0.001))
        XCTAssertEqual(try XCTUnwrap(timings.summary).medianMs, 0)
        XCTAssertEqual(try XCTUnwrap(timings.summary).p95Ms, 0, "a thousandth of a millisecond rounds to none")
        // An hour, which is longer than the last step: it is said as what it was.
        _ = timings.record(sample(3_600_000))
        XCTAssertEqual(try XCTUnwrap(timings.summary).p95Ms, 3_600_000)
        XCTAssertEqual(try XCTUnwrap(timings.summary).slowestMs, 3_600_000)
    }

    func testTheSlowestRefreshNamesItsBiggestStage() throws {
        var timings = RefreshTimings()
        _ = timings.record(sample(10, stages: [("enumerate", 7), ("snapshot", 3)]))
        _ = timings.record(sample(30, stages: [("enumerate", 4), ("snapshot", 6), ("onChange", 20)]))
        _ = timings.record(sample(12, stages: [("enumerate", 12)]))
        XCTAssertEqual(try XCTUnwrap(timings.summary).slowestStage, "onChange")
        XCTAssertEqual(timings.slowest?.nanoseconds, 30_000_000)

        // Two stages that took as long: the one that ran first. No stages: none to name.
        XCTAssertEqual(sample(4, stages: [("rules", 2), ("focus", 2), ("prune", 1)]).biggestStage?.name, "rules")
        XCTAssertNil(sample(4).biggestStage)
        var bare = RefreshTimings()
        _ = bare.record(sample(4))
        XCTAssertEqual(try XCTUnwrap(bare.summary), Report.RefreshTiming(count: 1, medianMs: 4, p95Ms: 4, slowestMs: 4, slowestStage: nil, stages: []))
    }

    func testEachStageIsTotalledOverEveryRefreshTheBiggestFirst() throws {
        var timings = RefreshTimings()
        // A paused refresh has fewer stages than one that tiles.
        _ = timings.record(sample(3, stages: [("enumerate", 1), ("focus", 1.5), ("onChange", 0.5)]))
        _ = timings.record(sample(9, stages: [("enumerate", 2.25), ("focus", 1.5), ("layout", 3), ("onChange", 2.5)]))
        XCTAssertEqual(try XCTUnwrap(timings.summary).stages, [
            Report.StageTotal(name: "enumerate", totalMs: 3.25), Report.StageTotal(name: "focus", totalMs: 3),
            // As long as each other: in the order they were first seen.
            Report.StageTotal(name: "onChange", totalMs: 3), Report.StageTotal(name: "layout", totalMs: 3),
        ])
    }

    func testTheStatusLine() {
        let timing = Report.RefreshTiming(count: 1204, medianMs: 6.24, p95Ms: 18.7, slowestMs: 212.3, slowestStage: "enumerate", stages: [])
        XCTAssertEqual(timing.line, "refresh: 1,204 so far; median 6.2 ms, 95% under 19 ms, slowest 212 ms (enumerate)")
        let first = Report.RefreshTiming(count: 1, medianMs: 0.44, p95Ms: 9.96, slowestMs: 9.94, slowestStage: nil, stages: [])
        XCTAssertEqual(first.line, "refresh: 1 so far; median 0.4 ms, 95% under 10 ms, slowest 9.9 ms")
    }

    func testCountsAreGroupedInThousands() {
        XCTAssertEqual([0, 7, 999, 1000, 12_345, 123_456, 1_234_567].map(Report.RefreshTiming.grouped),
                       ["0", "7", "999", "1,000", "12,345", "123,456", "1,234,567"])
    }

    // MARK: The log

    func testARefreshUnderTheThresholdWritesNothing() {
        var timings = RefreshTimings()
        XCTAssertEqual(RefreshTimings.slow, 50_000_000)
        XCTAssertNil(timings.record(sample(49.9)))
        XCTAssertNotNil(timings.record(sample(50)), "at the threshold it is slow")
    }

    func testTheLineNamesTheThreeBiggestStagesTheBiggestFirst() {
        var timings = RefreshTimings()
        let slow = sample(84.4, stages: [("enumerate", 51.2), ("rules", 0.3), ("snapshot", 12), ("prune", 1), ("focus", 2), ("layout", 3),
                                         ("apply", 0.4), ("stack", 0.1), ("onChange", 14.4)], apps: 3, windows: 9)
        XCTAssertEqual(timings.record(slow), "slow refresh: 84 ms (enumerate 51, onChange 14, snapshot 12; 3 apps, 9 windows)")
    }

    func testTheLineLeavesOutWhatIsNotWorthNaming() {
        // A stage of under half a millisecond says nothing about where 60 ms went.
        XCTAssertEqual(RefreshTimings.slowLine(sample(60, stages: [("enumerate", 59.6), ("rules", 0.3), ("focus", 0.1)], apps: 1, windows: 1), leftOut: 0),
                       "slow refresh: 60 ms (enumerate 60; 1 app, 1 window)")
        // Time that went between the stages, or a refresh that was given none.
        XCTAssertEqual(RefreshTimings.slowLine(sample(70, apps: 0, windows: 0), leftOut: 0), "slow refresh: 70 ms (0 apps, 0 windows)")
    }

    func testOneLineInFiveSecondsAndTheNextSaysHowManyWereLeftOut() {
        var timings = RefreshTimings()
        XCTAssertEqual(RefreshTimings.quiet, 5_000_000_000)
        XCTAssertEqual(timings.record(sample(60, stages: [("enumerate", 60)], at: 100)), "slow refresh: 60 ms (enumerate 60; 1 app, 2 windows)")
        // A burst: thirty slow refreshes in the next second.
        for n in 1...30 { XCTAssertNil(timings.record(sample(70, at: 100 + Double(n) / 30))) }
        // One that was not slow is not one that was left out.
        XCTAssertNil(timings.record(sample(3, at: 102)))
        XCTAssertNil(timings.record(sample(80, at: 104.9)), "not five seconds yet")
        XCTAssertEqual(timings.record(sample(90, stages: [("snapshot", 90)], at: 105)),
                       "slow refresh: 90 ms (snapshot 90; 1 app, 2 windows); 31 more since the last line")
        // The count starts again with each line.
        XCTAssertNil(timings.record(sample(55, at: 106)))
        XCTAssertEqual(timings.record(sample(55, at: 111)), "slow refresh: 55 ms (1 app, 2 windows); 1 more since the last line")
        XCTAssertEqual(timings.record(sample(55, at: 116)), "slow refresh: 55 ms (1 app, 2 windows)")
        XCTAssertEqual(timings.count, 37, "every one of them is counted for status")
    }
}
