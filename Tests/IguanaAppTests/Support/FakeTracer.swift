import Foundation
@testable import iguana

/// A stopwatch whose clock moves only when a test says so.
///
/// On the made-up Mac nothing takes any time, so every refresh takes none and what `status`
/// says about them is the same on every run. A test that wants a slow stage names what it
/// costs in `costs`, and reads back in `ended` what the window manager timed.
final class FakeTracer: Tracer {
    struct Interval: Equatable {
        let name: String
        let kind: TraceKind
        let note: String
        let milliseconds: Double
    }

    /// How long each interval takes, by name, in milliseconds, on top of what happens inside
    /// it. One that is not named takes no time.
    var costs: [String: Double] = [:]
    /// Nanoseconds since this Mac started.
    private(set) var now: UInt64 = 1_000_000_000
    /// Every interval that has ended, in the order they ended.
    private(set) var ended: [Interval] = []

    /// Let time pass between two refreshes.
    func advance(by seconds: Double) {
        now += UInt64(seconds * 1_000_000_000)
    }

    func begin(_ name: StaticString, _ kind: TraceKind) -> TraceInterval {
        TraceInterval(name: name, kind: kind, start: now)
    }

    func end(_ interval: TraceInterval, _ note: String) -> UInt64 {
        let name = "\(interval.name)"
        now += UInt64((costs[name] ?? 0) * 1_000_000)
        let elapsed = now - interval.start
        ended.append(Interval(name: name, kind: interval.kind, note: note, milliseconds: Double(elapsed) / 1_000_000))
        return elapsed
    }

    /// The names of the intervals of one kind that have ended, oldest first.
    func names(_ kind: TraceKind) -> [String] {
        ended.filter { $0.kind == kind }.map(\.name)
    }

    /// Forget the record, to look only at what a later step times.
    func clearRecord() {
        ended.removeAll()
    }
}
