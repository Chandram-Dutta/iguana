import XCTest
import IguanaCore
@testable import iguana

/// The saved state's format, in memory only: the real state file is never read or written here.
final class SavedStateTests: XCTestCase {
    typealias SavedState = WindowManager.SavedState

    func testAFileFromBeforeWindowsWereDescribedStillLoads() throws {
        let old = """
        {"boot":1700000000,"trees":{"space-1|display-1":{"orientation":"horizontal","weight":1,"children":[
          {"window":41,"weight":1},{"orientation":"vertical","weight":1,"stacked":true,"children":[{"window":42,"weight":1},{"window":43,"weight":1}]}]}},
         "floating":[44],"minSizes":{"41":[600,400]}}
        """
        let saved = try JSONDecoder().decode(SavedState.self, from: Data(old.utf8))
        XCTAssertEqual(saved.boot, 1_700_000_000)
        XCTAssertEqual(saved.floating, [44])
        XCTAssertEqual(saved.minSizes?["41"], [600, 400])
        XCTAssertNil(saved.windows)
        XCTAssertNil(saved.tiled)
        XCTAssertEqual(saved.trees["space-1|display-1"].map { Tree(snapshot: $0).windows }, [41, 42, 43])

        // Older still: no minimum sizes either.
        let older = try JSONDecoder().decode(SavedState.self, from: Data(#"{"boot":1,"trees":{},"floating":[]}"#.utf8))
        XCTAssertNil(older.minSizes)
        XCTAssertNil(older.windows)
        XCTAssertNil(older.tiled)

        // After a restart of the Mac such a file has nothing to know its windows by.
        let session = RestoreSession(trees: saved.trees, floating: saved.floating, windows: [:], from: Date())
        XCTAssertEqual(session.waiting, [])
    }

    /// The file as Iguana 0.3.0 wrote it and reads it: windows are described, and nothing says
    /// which of them were tiled by hand.
    private struct Released: Codable {
        var boot: Double
        var trees: [String: NodeSnapshot]
        var floating: [CGWindowID]
        var minSizes: [String: [Double]]?
        var windows: [String: WindowDescriptor]?
    }

    func testAFileFromBeforeWindowsTiledByHandWereKeptStillLoads() throws {
        let released = """
        {"boot":1700000000,"trees":{"space-1|display-1":{"orientation":"horizontal","weight":1,"children":[{"window":41,"weight":1},{"window":42,"weight":1}]}},
         "floating":[44],"minSizes":{"41":[600,400]},
         "windows":{"41":{"bundleID":"com.apple.Safari","app":"Safari","title":"Docs","frame":[[8,33],[708,859]]},
                    "42":{"bundleID":"com.apple.Notes","app":"Notes","frame":[[724,33],[708,859]]},
                    "44":{"bundleID":"com.apple.Music","app":"Music","title":"Music","frame":[[200,200],[400,300]]}}}
        """
        let saved = try JSONDecoder().decode(SavedState.self, from: Data(released.utf8))
        XCTAssertEqual(saved.boot, 1_700_000_000)
        XCTAssertEqual(saved.floating, [44])
        XCTAssertNil(saved.tiled, "no window is taken to have been tiled by hand")
        XCTAssertEqual(saved.minSizes, ["41": [600, 400]])
        XCTAssertEqual(saved.windows?["42"], WindowDescriptor(bundleID: "com.apple.Notes", app: "Notes", title: nil, frame: CGRect(x: 724, y: 33, width: 708, height: 859)))
        XCTAssertEqual(saved.trees["space-1|display-1"].map { Tree(snapshot: $0).windows }, [41, 42])

        // After a restart of the Mac it restores what it always did.
        var session = RestoreSession(trees: saved.trees, floating: saved.floating, tiled: saved.tiled ?? [],
                                     windows: Dictionary(uniqueKeysWithValues: (saved.windows ?? [:]).map { (CGWindowID($0.key)!, $0.value) }), from: Date())
        XCTAssertEqual(session.waiting, ["space-1|display-1"])
        XCTAssertFalse(session.mayTile("com.apple.Notes", at: Date()))
        XCTAssertEqual(session.refloat([7: WindowDescriptor(bundleID: "com.apple.Music", app: "Music", title: "Music", frame: .zero)],
                                       appWindows: ["com.apple.Music": 1], at: Date()), [7])
    }

    func testAFileWithWindowsTiledByHandCanStillBeReadByTheReleasedIguana() throws {
        let tree = Tree()
        tree.insert(41)
        tree.insert(42, after: 41, split: .vertical)
        let safari = WindowDescriptor(bundleID: "com.apple.Safari", app: "Safari", title: "Docs", frame: CGRect(x: 0, y: 38, width: 720, height: 862))
        let sums = WindowDescriptor(bundleID: "com.apple.calculator", app: "Calculator", title: "Sums", frame: CGRect(x: 720, y: 38, width: 720, height: 431))
        let state = SavedState(boot: 1_700_000_000, trees: ["space-1|display-1": tree.snapshot], floating: [44], tiled: [42],
                               minSizes: ["41": [600, 400]], windows: ["41": safari, "42": sums])
        let data = try JSONEncoder().encode(state)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"tiled\":[42]"), "a list of window ids, like the floating ones")
        XCTAssertEqual(try JSONDecoder().decode(SavedState.self, from: data).tiled, [42])

        // Everything else is where it was, and a key that is not known is passed over.
        let old = try JSONDecoder().decode(Released.self, from: data)
        XCTAssertEqual(old.boot, state.boot)
        XCTAssertEqual(old.trees, state.trees)
        XCTAssertEqual(old.floating, [44])
        XCTAssertEqual(old.minSizes, ["41": [600, 400]])
        XCTAssertEqual(old.windows, state.windows)

        // After a restart of the Mac, the window tiled by hand is known by its title.
        var session = RestoreSession(trees: state.trees, floating: state.floating, tiled: state.tiled ?? [], windows: [41: safari, 42: sums], from: Date())
        XCTAssertTrue(session.mayTile("com.apple.calculator", at: Date()))
        XCTAssertEqual(session.retile([7: WindowDescriptor(bundleID: "com.apple.calculator", app: "Calculator", title: "Sums", frame: .zero)], at: Date()), [7])
    }

    // MARK: A restore that Iguana quit in the middle of

    /// The file as Iguana 0.4.0 wrote it and reads it: the windows tiled by hand are kept, and
    /// nothing says what a restore after a restart of the Mac still waits for.
    private struct Released040: Codable {
        var boot: Double
        var trees: [String: NodeSnapshot]
        var floating: [CGWindowID]
        var tiled: [CGWindowID]?
        var minSizes: [String: [Double]]?
        var windows: [String: WindowDescriptor]?
    }

    /// The file a minute after a restart of the Mac. Terminal (41 before, 7 now) is back and has
    /// the desktop; Safari is still to come, to its left, and so is a floating window of Music.
    private let unfinished = """
        {"boot":1700003600,"trees":{"space-1|display-1":{"orientation":"horizontal","weight":1,"children":[{"window":7,"weight":1}]}},
         "floating":[],"tiled":[],"minSizes":{},
         "windows":{"7":{"bundleID":"com.apple.Terminal","app":"Terminal","title":"zsh","frame":[[8,33],[1424,859]]}},
         "pending":{"until":1700003840,
                    "layouts":{"space-1|display-1":{
                        "layout":{"orientation":"horizontal","weight":1,"children":[{"window":40,"weight":1.5},{"window":41,"weight":0.5}]},
                        "windows":{"40":{"bundleID":"com.apple.Safari","app":"Safari","title":"Docs","frame":[[8,33],[1064,859]]}},
                        "back":{"7":41}}},
                    "floating":[{"bundleID":"com.apple.Music","app":"Music","title":"Music","frame":[[200,200],[400,300]]}],
                    "tiled":[],
                    "apps":{"com.apple.Safari":1,"com.apple.Terminal":1,"com.apple.Music":1},
                    "seen":[7]}}
        """

    func testAFileFromBeforeAnUnfinishedRestoreWasKeptStillLoads() throws {
        let released = """
        {"boot":1700000000,"trees":{"space-1|display-1":{"orientation":"horizontal","weight":1,"children":[{"window":41,"weight":1},{"window":42,"weight":1}]}},
         "floating":[44],"tiled":[42],"minSizes":{"41":[600,400]},
         "windows":{"41":{"bundleID":"com.apple.Safari","app":"Safari","title":"Docs","frame":[[8,33],[708,859]]},
                    "42":{"bundleID":"com.apple.calculator","app":"Calculator","title":"Sums","frame":[[724,33],[708,859]]},
                    "44":{"bundleID":"com.apple.Music","app":"Music","title":"Music","frame":[[200,200],[400,300]]}}}
        """
        let saved = try JSONDecoder().decode(SavedState.self, from: Data(released.utf8))
        XCTAssertNil(saved.pending, "nothing is taken to be waited for")
        XCTAssertEqual(saved.boot, 1_700_000_000)
        XCTAssertEqual(saved.floating, [44])
        XCTAssertEqual(saved.tiled, [42])
        XCTAssertEqual(saved.minSizes, ["41": [600, 400]])
        XCTAssertEqual(saved.windows?.count, 3)
        XCTAssertEqual(saved.trees["space-1|display-1"].map { Tree(snapshot: $0).windows }, [41, 42])

        // The same goes for every older file.
        let older = try JSONDecoder().decode(SavedState.self, from: Data(#"{"boot":1,"trees":{},"floating":[]}"#.utf8))
        XCTAssertNil(older.pending)

        // A file without one is written without one.
        let again = String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
        XCTAssertFalse(again.contains("pending"))
    }

    func testAFileWithAnUnfinishedRestoreLoads() throws {
        let saved = try JSONDecoder().decode(SavedState.self, from: Data(unfinished.utf8))
        let pending = try XCTUnwrap(saved.pending)
        XCTAssertEqual(pending.until, 1_700_003_840)
        XCTAssertEqual(pending.layouts.keys.sorted(), ["space-1|display-1"])
        let layout = try XCTUnwrap(pending.layouts["space-1|display-1"])
        XCTAssertEqual(Tree(snapshot: layout.layout).windows, [40, 41], "under the ids from before the restart")
        XCTAssertEqual(layout.windows, ["40": WindowDescriptor(bundleID: "com.apple.Safari", app: "Safari", title: "Docs", frame: CGRect(x: 8, y: 33, width: 1064, height: 859))])
        XCTAssertEqual(layout.back, ["7": 41])
        XCTAssertEqual(pending.floating.map(\.app), ["Music"])
        XCTAssertEqual(pending.tiled, [])
        XCTAssertEqual(pending.apps, ["com.apple.Safari": 1, "com.apple.Terminal": 1, "com.apple.Music": 1])
        XCTAssertEqual(pending.seen, [7])

        // It is written as it was read.
        let back = try JSONDecoder().decode(SavedState.self, from: try JSONEncoder().encode(saved))
        XCTAssertEqual(back.pending, pending)
        XCTAssertEqual(back.trees, saved.trees)

        // Iguana starts again two minutes before the end, and Safari takes its place on the left.
        let now = Date(timeIntervalSince1970: 1_700_003_720)
        var session = RestoreSession(resuming: pending, at: now)
        XCTAssertEqual(session.waiting, ["space-1|display-1"])
        XCTAssertEqual(session.timeLeft(at: now), 120)
        let safari = WindowDescriptor(bundleID: "com.apple.Safari", app: "Safari", title: "Docs", frame: .zero)
        let rebuilt = session.rebuild("space-1|display-1", windows: [9: safari], kept: [7], at: now)
        XCTAssertEqual(rebuilt?.windows, [9, 7])
        XCTAssertEqual(rebuilt?.root.children.map(\.weight), [1.5, 0.5])
        XCTAssertEqual(session.refloat([10: WindowDescriptor(bundleID: "com.apple.Music", app: "Music", title: "Music", frame: .zero)],
                                       appWindows: ["com.apple.Music": 1], at: now), [10])
        XCTAssertNil(session.pending(at: now, seen: [7, 9, 10]))
    }

    func testAFileWithAnUnfinishedRestoreCanStillBeReadByTheReleasedIguanas() throws {
        let data = Data(unfinished.utf8)
        let state = try JSONDecoder().decode(SavedState.self, from: data)
        // As this Iguana writes it, too.
        let written = try JSONEncoder().encode(state)
        XCTAssertTrue(String(decoding: written, as: UTF8.self).contains("\"pending\":{"), "one key more, beside the others")

        for file in [data, written] {
            // Iguana 0.3.0 passes over the key it does not know, and `tiled` with it.
            let first = try JSONDecoder().decode(Released.self, from: file)
            XCTAssertEqual(first.boot, state.boot)
            XCTAssertEqual(first.trees, state.trees)
            XCTAssertEqual(first.floating, [])
            XCTAssertEqual(first.minSizes, [:])
            XCTAssertEqual(first.windows, state.windows)

            // So does Iguana 0.4.0. Both go by the layouts as they are, as they always did.
            let second = try JSONDecoder().decode(Released040.self, from: file)
            XCTAssertEqual(second.boot, state.boot)
            XCTAssertEqual(second.trees, state.trees)
            XCTAssertEqual(second.floating, [])
            XCTAssertEqual(second.tiled, [])
            XCTAssertEqual(second.minSizes, [:])
            XCTAssertEqual(second.windows, state.windows)
        }
    }

    func testWindowDescriptionsGoThereAndBack() throws {
        let tree = Tree()
        tree.insert(41)
        tree.insert(42, after: 41, split: .vertical)
        let safari = WindowDescriptor(bundleID: "com.apple.Safari", app: "Safari", title: "Docs — Iguana", frame: CGRect(x: 0, y: 38, width: 720, height: 862))
        let notes = WindowDescriptor(bundleID: "com.apple.Notes", app: "Notes", title: nil, frame: CGRect(x: 720, y: 38, width: 720, height: 431))
        let floating = WindowDescriptor(bundleID: "com.apple.Music", app: "Music", title: "Music", frame: CGRect(x: 200, y: 200, width: 400, height: 300))
        let state = SavedState(boot: 1_700_000_000, trees: ["space-1|display-1": tree.snapshot], floating: [44],
                               minSizes: ["41": [600, 400]], windows: ["41": safari, "42": notes, "44": floating])
        let data = try JSONEncoder().encode(state)
        let back = try JSONDecoder().decode(SavedState.self, from: data)
        XCTAssertEqual(back.boot, state.boot)
        XCTAssertEqual(back.trees, state.trees)
        XCTAssertEqual(back.floating, [44])
        XCTAssertEqual(back.minSizes?["41"], [600, 400])
        XCTAssertEqual(back.windows, state.windows)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"title\":null"), "a window without a title has no title written")

        // After a restart of the Mac, the layout waits for windows like these.
        var session = RestoreSession(trees: back.trees, floating: back.floating,
                                     windows: Dictionary(uniqueKeysWithValues: (back.windows ?? [:]).map { (CGWindowID($0.key)!, $0.value) }), from: Date())
        XCTAssertEqual(session.waiting, ["space-1|display-1"])
        XCTAssertTrue(session.mayFloat("com.apple.Music", at: Date()))
        let rebuilt = session.rebuild("space-1|display-1", windows: [7: safari, 8: notes], kept: [], at: Date())
        XCTAssertEqual(rebuilt?.windows, [7, 8])
        XCTAssertEqual(rebuilt?.root.orientation, tree.root.orientation)
    }
}
