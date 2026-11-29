import XCTest
import IguanaCore
@testable import iguana

/// What the stopwatch itself costs: the same refresh of the same made-up Mac, once with the
/// signposts and the clock of the real Iguana and once with a stopwatch that does nothing.
///
/// A time is never asserted here, since a busy Mac would fail it. `swift test` checks that
/// timing changes nothing but the time. To see the numbers:
///
///     IGUANA_MEASURE=1 swift test --filter TraceOverheadTests
final class TraceOverheadTests: XCTestCase {
    /// Times nothing, writes nothing.
    private final class NoTracer: Tracer {
        func begin(_ name: StaticString, _ kind: TraceKind) -> TraceInterval { TraceInterval(name: name, kind: kind, start: 0) }
        func end(_ interval: TraceInterval, _ note: String) -> UInt64 { 0 }
    }

    /// A made-up Mac with four apps of three windows each, and a window manager that tiles them.
    private final class Mac {
        let scheduler = FakeScheduler()
        let system: FakeWindowSystem
        let wm: WindowManager
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("iguana-overhead-\(UUID().uuidString)")

        init(tracer: Tracer) {
            system = FakeWindowSystem(scheduler: scheduler)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            system.addDisplay()
            let folder = folder
            wm = WindowManager(system: system, mover: ImmediateMover(scheduler: scheduler), scheduler: scheduler,
                               store: StateStore(url: folder.appendingPathComponent("state.json"), bootTime: { 1_700_000_000 }),
                               configURL: { folder.appendingPathComponent("iguana.toml") }, tracer: tracer)
            wm.reloadConfig()
            wm.start()
            for name in ["Safari", "Notes", "Terminal", "Mail"] {
                let app = system.launch(name)
                for n in 1...3 {
                    system.open(app, title: "\(name) \(n)")
                    scheduler.runUntilIdle()
                }
            }
        }

        /// - Parameter everything: list the windows of every app first, as after a change of
        ///   desktop. Otherwise no app is listed, as when a window only moved.
        func refresh(everything: Bool) {
            wm.allDirty = everything
            wm.refresh()
        }

        deinit { try? FileManager.default.removeItem(at: folder) }
    }

    private func nanoseconds(per count: Int, _ body: () -> Void) -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<count { body() }
        return Double(DispatchTime.now().uptimeNanoseconds - start) / Double(count)
    }

    private func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

    func testTimingARefreshChangesNothingButTheTime() {
        let traced = Mac(tracer: SignpostTracer())
        let plain = Mac(tracer: NoTracer())
        let measuring = ProcessInfo.processInfo.environment["IGUANA_MEASURE"] != nil
        let rounds = measuring ? 11 : 2
        let each = measuring ? 1_000 : 20

        for everything in [true, false] {
            var withTracing: [Double] = []
            var without: [Double] = []
            // Turn about, so that whatever else the Mac is doing falls on both alike.
            for _ in 0..<rounds {
                withTracing.append(nanoseconds(per: each) { traced.refresh(everything: everything) })
                without.append(nanoseconds(per: each) { plain.refresh(everything: everything) })
            }
            if measuring {
                let (a, b) = (median(withTracing) / 1000, median(without) / 1000)
                print(String(format: "refresh of 12 windows, %@: %.1f µs with tracing, %.1f µs without, %.1f µs more",
                             everything ? "every app listed" : "no app listed", a, b, a - b))
            }
        }

        XCTAssertEqual(traced.wm.tileFrames, plain.wm.tileFrames, "the same windows in the same tiles")
        XCTAssertEqual(traced.wm.tileFrames.count, 12)
        XCTAssertEqual(traced.wm.refreshTimings.count, plain.wm.refreshTimings.count, "and as many refreshes, each counted once")
        XCTAssertEqual(plain.wm.refreshTimings.summary?.slowestMs, 0, "a stopwatch that does nothing measures nothing")

        if measuring {
            // The bookkeeping alone: the nine stages of a refresh on a stopwatch that does
            // nothing, added to the numbers `status` gives.
            let none = NoTracer()
            var timings = RefreshTimings()
            let bookkeeping = median((0..<rounds).map { _ in
                nanoseconds(per: each * 10) {
                    let trace = RefreshTrace(none)
                    for name: StaticString in ["enumerate", "rules", "snapshot", "prune", "focus", "layout", "apply", "stack", "onChange"] {
                        trace.stage(name)
                    }
                    _ = timings.record(trace.end())
                }
            })
            let real = SignpostTracer()
            let interval = median((0..<rounds).map { _ in nanoseconds(per: each * 10) { real.end(real.begin("layout", .refresh)) } })
            print(String(format: "bookkeeping of one refresh: %.2f µs; one interval of the real stopwatch: %.2f µs", bookkeeping / 1000, interval / 1000))
        }
    }
}
