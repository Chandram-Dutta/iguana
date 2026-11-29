import Foundation
import IguanaCore
import os

/// What an interval is part of. Each kind has a category of its own in Instruments, so that a
/// command and a stage of the refresh with the same name (`focus`) stay apart.
enum TraceKind: String {
    /// A refresh, and each of its stages.
    case refresh
    /// A command, named by the word it is written with.
    case command
}

/// An interval that is open: what `Tracer.begin` hands out and `Tracer.end` takes back.
struct TraceInterval {
    let name: StaticString
    let kind: TraceKind
    /// When it began, in nanoseconds on the tracer's clock.
    let start: UInt64
    /// What Instruments pairs the end with. A stopwatch that is not the Mac's has none.
    fileprivate let signpost: OSSignpostIntervalState?

    init(name: StaticString, kind: TraceKind, start: UInt64) {
        self.init(name: name, kind: kind, start: start, signpost: nil)
    }

    fileprivate init(name: StaticString, kind: TraceKind, start: UInt64, signpost: OSSignpostIntervalState?) {
        self.name = name
        self.kind = kind
        self.start = start
        self.signpost = signpost
    }
}

/// The window manager's stopwatch.
///
/// Where a refresh spends its time is a question for Instruments, which is not always
/// attached, and for the log and `status`, which always are. Going through this the same
/// intervals reach all three, and a test can make a stage take as long as it likes.
protocol Tracer: AnyObject {
    func begin(_ name: StaticString, _ kind: TraceKind) -> TraceInterval
    /// The answer is how long the interval was open, in nanoseconds. `note` is shown beside
    /// the interval in Instruments, so it must hold nothing private, such as the title of a
    /// window.
    @discardableResult
    func end(_ interval: TraceInterval, _ note: String) -> UInt64
}

extension Tracer {
    @discardableResult
    func end(_ interval: TraceInterval) -> UInt64 { end(interval, "") }
}

/// Signposts for Instruments, and a clock that only runs forwards and stops while the Mac
/// sleeps, so that a refresh the lid closed on does not count as a slow one.
///
/// The signposts are written whether or not Instruments is recording: only then can it be
/// attached to an Iguana that is already running, with nothing to set up. An interval costs
/// under a microsecond, and a refresh is ten of them.
final class SignpostTracer: Tracer {
    static let subsystem = UpdateInstall.bundleIdentifier

    private let refresh = OSSignposter(subsystem: subsystem, category: TraceKind.refresh.rawValue)
    private let command = OSSignposter(subsystem: subsystem, category: TraceKind.command.rawValue)
    private let clock: () -> UInt64

    /// - Parameter clock: nanoseconds since some moment in the past.
    init(clock: @escaping () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }) {
        self.clock = clock
    }

    private func signposter(_ kind: TraceKind) -> OSSignposter {
        switch kind {
        case .refresh: return refresh
        case .command: return command
        }
    }

    func begin(_ name: StaticString, _ kind: TraceKind) -> TraceInterval {
        let signposter = signposter(kind)
        let signpost = signposter.beginInterval(name, id: signposter.makeSignpostID())
        // The clock is read inside the signposts, so that what they cost is not counted.
        return TraceInterval(name: name, kind: kind, start: clock(), signpost: signpost)
    }

    func end(_ interval: TraceInterval, _ note: String) -> UInt64 {
        let now = clock()
        if let signpost = interval.signpost {
            if note.isEmpty {
                signposter(interval.kind).endInterval(interval.name, signpost)
            } else {
                signposter(interval.kind).endInterval(interval.name, signpost, "\(note, privacy: .public)")
            }
        }
        // A clock a test supplies may stand still, and must not run backwards into a huge number.
        return now > interval.start ? now - interval.start : 0
    }
}

/// One refresh, timed stage by stage.
///
/// `stage` marks where a stage begins, and the stage before it ends there. That keeps
/// `refresh()` the list of steps it is, with one line more for each stage, whichever way the
/// refresh leaves.
final class RefreshTrace {
    private let tracer: Tracer
    private let whole: TraceInterval
    private var open: TraceInterval?
    private var stages: [RefreshSample.Stage] = []
    /// The apps whose windows are listed in this refresh.
    var apps = 0
    /// The windows this refresh gives a frame.
    var windows = 0

    init(_ tracer: Tracer) {
        self.tracer = tracer
        stages.reserveCapacity(9)
        whole = tracer.begin("refresh", .refresh)
    }

    func stage(_ name: StaticString) {
        endStage()
        open = tracer.begin(name, .refresh)
    }

    private func endStage() {
        guard let stage = open else { return }
        open = nil
        stages.append(RefreshSample.Stage(name: "\(stage.name)", nanoseconds: tracer.end(stage)))
    }

    /// The refresh is over. Call once.
    func end() -> RefreshSample {
        endStage()
        let total = tracer.end(whole, "\(apps) apps, \(windows) windows")
        return RefreshSample(nanoseconds: total, stages: stages, apps: apps, windows: windows, ended: whole.start + total)
    }
}
