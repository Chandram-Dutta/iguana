import Foundation

/// How long one refresh of the window manager took, stage by stage.
public struct RefreshSample: Equatable {
    public struct Stage: Equatable {
        public var name: String
        public var nanoseconds: UInt64

        public init(name: String, nanoseconds: UInt64) {
            self.name = name
            self.nanoseconds = nanoseconds
        }
    }

    /// The whole refresh. A little more than its stages together, for what lies between them.
    public var nanoseconds: UInt64
    /// In the order they ran.
    public var stages: [Stage]
    /// The apps whose windows were listed.
    public var apps: Int
    /// The windows that were given a frame.
    public var windows: Int
    /// When it ended, in nanoseconds on the clock that timed it.
    public var ended: UInt64

    public init(nanoseconds: UInt64, stages: [Stage], apps: Int, windows: Int, ended: UInt64) {
        self.nanoseconds = nanoseconds
        self.stages = stages
        self.apps = apps
        self.windows = windows
        self.ended = ended
    }

    /// The stage that took the longest: the earlier one when two took as long.
    public var biggestStage: Stage? {
        stages.reduce(nil) { best, stage in best.map { stage.nanoseconds > $0.nanoseconds ? stage : $0 } ?? stage }
    }
}

/// How long the refreshes have taken since Iguana started, and the line for the log when one
/// was slow.
///
/// It is there so that nobody has to guess where the time goes. It keeps the same few
/// kilobytes however long Iguana runs: a count for each of a fixed row of durations, a total
/// for each stage, and the slowest refresh.
public struct RefreshTimings {
    /// A refresh that takes this long is worth a line in the log.
    ///
    /// A refresh holds the main thread, and a shortcut waits behind it. The display draws a
    /// frame every 17 ms. At 50 ms a key press answers three frames late, which is about
    /// where the delay begins to be felt, and a refresh on a healthy Mac stays well under it.
    public static let slow: UInt64 = 50_000_000
    /// At most one line in this long, so that a Mac that is struggling does not fill the log:
    /// a day of nothing but slow refreshes is under two megabytes.
    public static let quiet: UInt64 = 5_000_000_000

    // Durations are counted in steps, each about a tenth longer than the one before (eight to
    // a doubling), from a hundredth of a millisecond to nearly three minutes.
    private static let floor = 10_000.0
    private static let stepsPerDoubling = 8.0
    private static let steps = 1 + 8 * 24

    private var counts = [Int](repeating: 0, count: RefreshTimings.steps)
    public private(set) var count = 0
    public private(set) var slowest: RefreshSample?
    /// Every stage seen, and all the time it has taken.
    private var stageTotals: [RefreshSample.Stage] = []

    /// When the last line was written, on the clock of the samples.
    private var lastLine: UInt64?
    /// The slow refreshes since then that got no line.
    private var leftOut = 0

    public init() {}

    /// Count a refresh. The answer is a line for the log when it was slow and the log has been
    /// quiet for long enough.
    public mutating func record(_ sample: RefreshSample) -> String? {
        count += 1
        counts[Self.step(of: sample.nanoseconds)] += 1
        if slowest.map({ sample.nanoseconds > $0.nanoseconds }) ?? true { slowest = sample }
        for stage in sample.stages {
            if let known = stageTotals.firstIndex(where: { $0.name == stage.name }) {
                stageTotals[known].nanoseconds += stage.nanoseconds
            } else {
                stageTotals.append(stage)
            }
        }

        guard sample.nanoseconds >= Self.slow else { return nil }
        if let lastLine, sample.ended < lastLine + Self.quiet {
            leftOut += 1
            return nil
        }
        defer {
            lastLine = sample.ended
            leftOut = 0
        }
        return Self.slowLine(sample, leftOut: leftOut)
    }

    // MARK: The line in the log

    /// `slow refresh: 84 ms (enumerate 51, onChange 14, snapshot 12; 3 apps, 9 windows)`: the
    /// three stages that took the most, the biggest first, in whole milliseconds. A stage that
    /// took under half a millisecond is not worth naming. No title of a window is in it.
    static func slowLine(_ sample: RefreshSample, leftOut: Int) -> String {
        let biggest = biggestFirst(sample.stages).prefix(3)
            .map { (name: $0.name, ms: Int((Double($0.nanoseconds) / 1_000_000).rounded())) }
            .filter { $0.ms > 0 }
        var parts = biggest.isEmpty ? [] : [biggest.map { "\($0.name) \($0.ms)" }.joined(separator: ", ")]
        parts.append("\(sample.apps) app\(sample.apps == 1 ? "" : "s"), \(sample.windows) window\(sample.windows == 1 ? "" : "s")")
        let total = Int((Double(sample.nanoseconds) / 1_000_000).rounded())
        let more = leftOut > 0 ? "; \(leftOut) more since the last line" : ""
        return "slow refresh: \(total) ms (\(parts.joined(separator: "; ")))\(more)"
    }

    /// Stages that took as long stay in the order they ran.
    private static func biggestFirst(_ stages: [RefreshSample.Stage]) -> [RefreshSample.Stage] {
        stages.enumerated().sorted { ($1.element.nanoseconds, $0.offset) < ($0.element.nanoseconds, $1.offset) }.map(\.element)
    }

    // MARK: The numbers for `status`

    private static func step(of nanoseconds: UInt64) -> Int {
        let value = Double(nanoseconds)
        guard value >= floor else { return 0 }
        return min(steps - 1, 1 + Int(log2(value / floor) * stepsPerDoubling))
    }

    /// The longest duration a step counts. The last step counts everything longer still.
    private static func top(ofStep step: Int) -> Double {
        step == steps - 1 ? .infinity : floor * pow(2, Double(step) / stepsPerDoubling)
    }

    /// The duration that this share of the refreshes stayed under, in nanoseconds. It is the
    /// top of a step, so it can say up to a tenth more than was the case, and never more than
    /// the slowest refresh took.
    func duration(under share: Double) -> Double? {
        guard let slowest else { return nil }
        let rank = max(1, Int((share * Double(count)).rounded(.up)))
        var seen = 0
        let step = counts.firstIndex { counted in
            seen += counted
            return seen >= rank
        } ?? Self.steps - 1
        return min(Self.top(ofStep: step), Double(slowest.nanoseconds))
    }

    /// What `status` says. Nil until there has been a refresh.
    public var summary: Report.RefreshTiming? {
        guard let slowest, let median = duration(under: 0.5), let most = duration(under: 0.95) else { return nil }
        // Hundredths of a millisecond are as fine as the steps are.
        func ms(_ nanoseconds: Double) -> Double { (nanoseconds / 10_000).rounded() / 100 }
        let stages = Self.biggestFirst(stageTotals).map { Report.StageTotal(name: $0.name, totalMs: ms(Double($0.nanoseconds))) }
        return Report.RefreshTiming(count: count, medianMs: ms(median), p95Ms: ms(most), slowestMs: ms(Double(slowest.nanoseconds)),
                                    slowestStage: slowest.biggestStage?.name, stages: stages)
    }
}

extension Report.RefreshTiming {
    /// The line of `status`:
    /// `refresh: 1,204 so far; median 6.2 ms, 95% under 19 ms, slowest 212 ms (enumerate)`.
    public var line: String {
        let stage = slowestStage.map { " (\($0))" } ?? ""
        return "refresh: \(Self.grouped(count)) so far; median \(Self.ms(medianMs)), 95% under \(Self.ms(p95Ms)), slowest \(Self.ms(slowestMs))\(stage)"
    }

    /// Under ten milliseconds a tenth still tells two refreshes apart. Above, it is noise.
    static func ms(_ value: Double) -> String {
        let tenths = (value * 10).rounded()
        return tenths < 100 ? String(format: "%.1f ms", tenths / 10) : "\(Int(value.rounded())) ms"
    }

    /// With a comma between the thousands, whatever the Mac's region: the log and a script
    /// read the same text everywhere.
    static func grouped(_ number: Int) -> String {
        var digits = String(number)
        var groups: [String] = []
        while digits.count > 3 {
            groups.insert(String(digits.suffix(3)), at: 0)
            digits.removeLast(3)
        }
        return ([digits] + groups).joined(separator: ",")
    }
}
