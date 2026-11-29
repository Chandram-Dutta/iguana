import CoreGraphics
import Foundation

/// What is kept of a window so that it can be known again after the Mac restarts, when every
/// window comes back with a new id.
public struct WindowDescriptor: Codable, Equatable {
    public var bundleID: String?
    /// The app's name, for the log.
    public var app: String?
    public var title: String?
    /// Where the window was, in top-left coordinates.
    public var frame: CGRect

    public init(bundleID: String?, app: String?, title: String?, frame: CGRect) {
        self.bundleID = bundleID
        self.app = app
        self.title = title
        self.frame = frame
    }
}

/// Knowing windows again after a restart of the Mac.
public enum Restore {
    /// Pair windows with the saved windows they most likely are. A window only pairs with a saved
    /// window of the same app: one with the same title first, then the nearest by the centre of
    /// its frame. Each window and each saved window is used once, and ties go to the lowest ids,
    /// so the same windows always pair the same way.
    ///
    /// Returns, for each window that paired, the id of the saved window it is.
    public static func match(_ windows: [WindowID: WindowDescriptor], to saved: [WindowID: WindowDescriptor]) -> [WindowID: WindowID] {
        var result: [WindowID: WindowID] = [:]
        var used = Set<WindowID>()
        func pair(_ ws: [WindowID], _ ss: [WindowID]) {
            var pairs: [(distance: Double, window: WindowID, saved: WindowID)] = []
            for w in ws where result[w] == nil {
                for s in ss where !used.contains(s) {
                    let a = windows[w]!.frame, b = saved[s]!.frame
                    pairs.append((Double(hypot(a.midX - b.midX, a.midY - b.midY)), w, s))
                }
            }
            pairs.sort { ($0.distance, $0.window, $0.saved) < ($1.distance, $1.window, $1.saved) }
            for p in pairs where result[p.window] == nil && !used.contains(p.saved) {
                result[p.window] = p.saved
                used.insert(p.saved)
            }
        }
        for app in Set(windows.values.compactMap(\.bundleID)).sorted() {
            let ws = windows.keys.filter { windows[$0]!.bundleID == app }.sorted()
            let ss = saved.keys.filter { saved[$0]!.bundleID == app }.sorted()
            let titles = Set(ws.compactMap { windows[$0]!.title }).filter { !$0.isEmpty }
            // Two windows can have the same title; where they are tells them apart.
            for title in titles.sorted() {
                pair(ws.filter { windows[$0]!.title == title }, ss.filter { saved[$0]!.title == title })
            }
            pair(ws, ss)
        }
        return result
    }

    /// The saved layout with each saved window that paired replaced by its window, as `match`
    /// gives them. Saved windows that did not pair are left out, and the containers around them
    /// close up; directions, shares and stacks stay as they were.
    public static func tree(from layout: NodeSnapshot, matched: [WindowID: WindowID]) -> Tree {
        var window: [WindowID: WindowID] = [:]
        for (w, s) in matched { window[s] = w }
        func keep(_ s: NodeSnapshot) -> NodeSnapshot? {
            var s = s
            if let id = s.window {
                guard let w = window[id] else { return nil }
                s.window = w
                return s
            }
            s.children = s.children?.compactMap(keep)
            return s
        }
        guard layout.window == nil, let kept = keep(layout) else { return Tree() }
        return Tree(snapshot: kept)
    }

    /// Pair new windows with saved ones of the same app and title. Each saved window is taken
    /// once, by the lowest id. A window without a title pairs with nothing.
    ///
    /// Returns, for each window that paired, the index in `saved` it took.
    static func sameTitle(_ windows: [WindowID: WindowDescriptor], saved: [WindowDescriptor]) -> [WindowID: Int] {
        var result: [WindowID: Int] = [:]
        var used = Set<Int>()
        for id in windows.keys.sorted() {
            guard let w = windows[id], w.bundleID != nil, let title = w.title, !title.isEmpty,
                  let i = saved.indices.first(where: { !used.contains($0) && saved[$0].bundleID == w.bundleID && saved[$0].title == title }) else { continue }
            result[id] = i
            used.insert(i)
        }
        return result
    }

    /// Which new windows are windows the user had floated by hand. A window takes a saved one of
    /// its app with the same title. Failing that, an app that has a single window, and had a
    /// single window when the layouts were saved, pairs those two. An app that had more is left
    /// alone: the window that is back first can as well be one that was tiled.
    /// - windows: windows seen for the first time.
    /// - appWindows: how many windows each app has now, these included, by bundle id.
    /// - savedAppWindows: how many windows of each app were saved, tiled or floating, by bundle id.
    ///
    /// Returns, for each window that floats again, the index in `saved` it took.
    public static func floating(_ windows: [WindowID: WindowDescriptor], appWindows: [String: Int], savedAppWindows: [String: Int],
                                saved: [WindowDescriptor]) -> [WindowID: Int] {
        var result = sameTitle(windows, saved: saved)
        var used = Set(result.values)
        for (app, count) in appWindows where count == 1 && savedAppWindows[app] == 1 {
            let ws = windows.keys.filter { windows[$0]!.bundleID == app && result[$0] == nil }
            let ss = saved.indices.filter { saved[$0].bundleID == app && !used.contains($0) }
            guard ws.count == 1, ss.count == 1 else { continue }
            result[ws[0]] = ss[0]
            used.insert(ss[0])
        }
        return result
    }
}

/// What a restore still waits for, as it is kept in the file of saved layouts for as long as
/// the grace period runs. Iguana can quit and start again in that time, to update itself for
/// one. The layouts it saves as it goes hold only the windows that are back, so without this
/// the places of the others would be forgotten.
public struct PendingRestore: Codable, Equatable {
    /// One desktop's saved layout, and how far it has got.
    public struct Layout: Codable, Equatable {
        /// The layout as it was before the restart of the Mac, under the ids its windows had then.
        public var layout: NodeSnapshot
        /// What each window that is not back yet was, by its id in `layout`.
        public var windows: [String: WindowDescriptor]
        /// The windows that are back, by the id each has now, and the id in `layout` it took.
        /// They keep their places when the layout is built again for a window that comes later.
        public var back: [String: WindowID]

        public init(layout: NodeSnapshot, windows: [String: WindowDescriptor], back: [String: WindowID]) {
            self.layout = layout
            self.windows = windows
            self.back = back
        }
    }

    /// When the grace period ends, in seconds since 1970. It is a time of day and not a time
    /// left, so that starting again does not make the wait any longer.
    public var until: Double
    /// The desktops whose layout still waits for windows, by tree key. A desktop the user has
    /// rearranged is not here, and so stays as the user left it.
    public var layouts: [String: Layout]
    /// The windows floated by hand that are not back yet.
    public var floating: [WindowDescriptor]
    /// The windows tiled by hand that are not back yet.
    public var tiled: [WindowDescriptor]
    /// How many windows of each app were saved before the restart, by bundle id. The windows
    /// that are back are no longer listed above, so they cannot be counted from there.
    public var apps: [String: Int]
    /// The windows that were open when this was written. Each has had its turn at floating or
    /// tiling again, and does not get another because Iguana started again.
    public var seen: [WindowID]

    public init(until: Double, layouts: [String: Layout], floating: [WindowDescriptor], tiled: [WindowDescriptor], apps: [String: Int], seen: [WindowID]) {
        self.until = until
        self.layouts = layouts
        self.floating = floating
        self.tiled = tiled
        self.apps = apps
        self.seen = seen
    }
}

/// The layouts saved before a restart of the Mac, waiting for their windows to come back.
///
/// Apps reopen their windows over the first minutes after login, each with a new id. Each time
/// more of a desktop's windows appear, the desktop is laid out in its saved shape again. This
/// stops for a desktop once all its windows are back or the user changes its layout, and for
/// every desktop when the grace period is over.
public struct RestoreSession {
    public static let gracePeriod: TimeInterval = 180

    private struct Template {
        let layout: NodeSnapshot
        /// The saved windows that are not back yet.
        var waiting: [WindowID: WindowDescriptor]
        /// The windows that have taken a place, and the saved window each one is.
        var matched: [WindowID: WindowID] = [:]
    }

    private var templates: [String: Template] = [:]
    private var floating: [WindowDescriptor] = []
    /// The windows that were tiled by hand. A rule may float them when they come back.
    private var tiled: [WindowDescriptor] = []
    /// How many windows of each app were saved, by bundle id.
    private var savedAppWindows: [String: Int] = [:]
    /// Windows an earlier run of Iguana had seen before this one went on with its restore.
    private var seen = Set<WindowID>()
    private let deadline: Date

    /// Nothing to restore.
    public init() {
        deadline = .distantPast
    }

    /// - trees: the saved layout of each desktop, by tree key.
    /// - floating: the windows that were floated by hand.
    /// - tiled: the windows that were tiled by hand.
    /// - windows: what each saved window was.
    /// - pending: what the restore before this one still waited for, when the Mac restarted
    ///   again before it was over.
    /// - start: when tiling starts; the grace period runs from here.
    public init(trees: [String: NodeSnapshot], floating: [WindowID], tiled: [WindowID] = [], windows: [WindowID: WindowDescriptor],
                pending: PendingRestore? = nil, from start: Date) {
        for (key, layout) in trees {
            var leaves: [WindowID: WindowDescriptor] = [:]
            for id in Tree(snapshot: layout).windows { if let d = windows[id], d.bundleID != nil { leaves[id] = d } }
            if !leaves.isEmpty { templates[key] = Template(layout: layout, waiting: leaves) }
        }
        self.floating = floating.compactMap { windows[$0] }.filter { $0.bundleID != nil }
        self.tiled = tiled.compactMap { windows[$0] }.filter { $0.bundleID != nil }
        for app in windows.values.compactMap(\.bundleID) { savedAppWindows[app, default: 0] += 1 }
        deadline = start.addingTimeInterval(Self.gracePeriod)
        guard let pending else { return }
        // The layout that was saved for such a desktop holds only the windows that were back.
        // The layout it was on its way to is waited for in its place, whole: by the windows that
        // had come back as they were last seen, and by the others as they were before.
        for (key, kept) in pending.layouts {
            var leaves = Self.byID(kept.windows).filter { $0.value.bundleID != nil }
            let there = Set(trees[key].map { Tree(snapshot: $0).windows } ?? [])
            for (now, saved) in Self.byID(kept.back) where there.contains(now) {
                if let d = windows[now], d.bundleID != nil { leaves[saved] = d }
            }
            if !leaves.isEmpty { templates[key] = Template(layout: kept.layout, waiting: leaves) }
        }
        self.floating += pending.floating.filter { $0.bundleID != nil }
        self.tiled += pending.tiled.filter { $0.bundleID != nil }
        // A window tiled by hand that is in a layout too is counted twice. An app is only ever
        // asked whether it had a single window, and one that had only this window has no
        // window floated by hand to guess at.
        let late = pending.layouts.values.flatMap(\.windows.values) + pending.floating + pending.tiled
        for app in late.compactMap(\.bundleID) { savedAppWindows[app, default: 0] += 1 }
    }

    /// Go on with the restore an earlier run of Iguana was in the middle of, on the same boot.
    /// The grace period still ends when it would have, and never later than one whole period
    /// from now, whatever has happened to the clock.
    public init(resuming pending: PendingRestore, at now: Date) {
        for (key, kept) in pending.layouts {
            let waiting = Self.byID(kept.windows).filter { $0.value.bundleID != nil }
            if !waiting.isEmpty { templates[key] = Template(layout: kept.layout, waiting: waiting, matched: Self.byID(kept.back)) }
        }
        floating = pending.floating
        tiled = pending.tiled
        savedAppWindows = pending.apps
        seen = Set(pending.seen)
        deadline = min(Date(timeIntervalSince1970: pending.until), now.addingTimeInterval(Self.gracePeriod))
    }

    /// A dictionary in the file has text for keys. An entry whose key is not a window id is dropped.
    private static func byID<Value>(_ kept: [String: Value]) -> [WindowID: Value] {
        var result: [WindowID: Value] = [:]
        for (key, value) in kept { if let id = WindowID(key) { result[id] = value } }
        return result
    }

    /// What is still waited for, to keep in the file of saved layouts. Nil once nothing is.
    /// - windows: every window Iguana knows of now.
    public mutating func pending(at now: Date, seen windows: Set<WindowID>) -> PendingRestore? {
        expire(at: now)
        guard !templates.isEmpty || !floating.isEmpty || !tiled.isEmpty else { return nil }
        func text<Value>(_ d: [WindowID: Value]) -> [String: Value] { Dictionary(uniqueKeysWithValues: d.map { ("\($0.key)", $0.value) }) }
        return PendingRestore(until: deadline.timeIntervalSince1970,
                              layouts: templates.mapValues { PendingRestore.Layout(layout: $0.layout, windows: text($0.waiting), back: text($0.matched)) },
                              floating: floating, tiled: tiled, apps: savedAppWindows, seen: seen.union(windows).sorted())
    }

    /// How long windows that come back are still known, in seconds. Nothing when nothing is waited for.
    public mutating func timeLeft(at now: Date) -> TimeInterval {
        expire(at: now)
        return templates.isEmpty && floating.isEmpty && tiled.isEmpty ? 0 : deadline.timeIntervalSince(now)
    }

    /// The desktops whose layout is still waiting for windows.
    public var waiting: Set<String> { Set(templates.keys) }

    /// Everything is forgotten once the grace period is over.
    private mutating func expire(at now: Date) {
        guard now > deadline else { return }
        templates.removeAll()
        floating.removeAll()
        tiled.removeAll()
    }

    /// The apps whose windows can still take a place on this desktop, so that only their
    /// windows need looking at.
    public mutating func apps(waitingOn key: String, at now: Date) -> Set<String> {
        expire(at: now)
        guard let t = templates[key] else { return [] }
        return Set(t.waiting.values.compactMap(\.bundleID))
    }

    /// Look at a desktop that is being shown. When one of its windows takes a place in the
    /// desktop's saved layout, the layout is built again with every window that has taken one
    /// and is still there, and returned; otherwise nil.
    /// - windows: the windows on screen on the desktop, as they are now.
    /// - kept: the windows in the desktop's layout now. A window that took a place and is in
    ///   neither has closed or gone to another desktop, and leaves a gap.
    public mutating func rebuild(_ key: String, windows: [WindowID: WindowDescriptor], kept: Set<WindowID>, at now: Date) -> Tree? {
        expire(at: now)
        guard var t = templates[key] else { return nil }
        let elsewhere = Set(templates.values.flatMap(\.matched.keys))
        let new = Restore.match(windows.filter { !elsewhere.contains($0.key) }, to: t.waiting)
        guard !new.isEmpty else { return nil }
        t.matched.merge(new) { old, _ in old }
        for saved in new.values { t.waiting[saved] = nil }
        templates[key] = t.waiting.isEmpty ? nil : t
        return Restore.tree(from: t.layout, matched: t.matched.filter { windows[$0.key] != nil || kept.contains($0.key) })
    }

    /// The user changed this desktop's layout. What they did stands, and the saved layout no
    /// longer takes the desktop over.
    public mutating func stop(_ key: String) {
        templates[key] = nil
    }

    /// Whether a window of this app may be one the user had floated by hand.
    public mutating func mayFloat(_ bundleID: String, at now: Date) -> Bool {
        expire(at: now)
        return floating.contains { $0.bundleID == bundleID }
    }

    /// Windows seen for the first time, and how many windows each app has now. Returns the
    /// windows that were floated by hand before the restart, so that they float again.
    public mutating func refloat(_ windows: [WindowID: WindowDescriptor], appWindows: [String: Int], at now: Date) -> [WindowID] {
        expire(at: now)
        let taken = Restore.floating(windows.filter { !seen.contains($0.key) }, appWindows: appWindows, savedAppWindows: savedAppWindows, saved: floating)
        let used = Set(taken.values)
        floating = floating.indices.filter { !used.contains($0) }.map { floating[$0] }
        return taken.keys.sorted()
    }

    /// Whether a window of this app may be one the user had tiled by hand.
    public mutating func mayTile(_ bundleID: String, at now: Date) -> Bool {
        expire(at: now)
        return tiled.contains { $0.bundleID == bundleID }
    }

    /// Windows seen for the first time that a rule floats. Returns the ones that were tiled by
    /// hand before the restart, so that they are tiled again. These are known by their title
    /// alone: the other windows the rule floats were not saved, so there is no telling how
    /// many windows the app had.
    public mutating func retile(_ windows: [WindowID: WindowDescriptor], at now: Date) -> [WindowID] {
        expire(at: now)
        let taken = Restore.sameTitle(windows.filter { !seen.contains($0.key) }, saved: tiled)
        let used = Set(taken.values)
        tiled = tiled.indices.filter { !used.contains($0) }.map { tiled[$0] }
        return taken.keys.sorted()
    }
}
