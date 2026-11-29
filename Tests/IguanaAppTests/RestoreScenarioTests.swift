import ApplicationServices
import XCTest
import IguanaCore
@testable import iguana

/// After a restart of the Mac every window comes back with a new id. For three minutes the
/// saved layouts wait for windows that look like theirs, and each takes its place as it appears.
final class RestoreScenarioTests: SavedLayoutTestCase {
    /// The lines of the log about a desktop getting windows back, oldest first.
    var restored: [String] { mac.logged("back in its saved layout") }

    /// Safari on the left, made wider by hand; Notes above Terminal on the right.
    @discardableResult
    func arrangeThree() -> (docs: CGRect, todo: CGRect, zsh: CGRect) {
        let docs = open("Safari", "Docs")
        let todo = open("Notes", "Todo")
        let zsh = open("Terminal", "zsh")
        XCTAssertEqual(mac.run("resize grow width --window \(docs.id)"), "ok")
        XCTAssertEqual(mac.run("resize grow width --window \(docs.id)"), "ok")
        XCTAssertEqual(mac.tiledInReadingOrder, [docs.id, todo.id, zsh.id])
        XCTAssertGreaterThan(docs.rect.width, 800)
        return (docs.rect, todo.rect, zsh.rect)
    }

    func testWindowsThatComeBackTakeTheirPlacesInTheSavedLayout() {
        let before = arrangeThree()
        restartMac()
        XCTAssertTrue(mac.tiles.isEmpty)
        XCTAssertEqual(mac.logged("restore:"), ["restore: the Mac has restarted; for 3 minutes, windows that come back take their places in 1 saved layout(s)"])

        // The apps reopen their windows in an order of their own, and wherever they like.
        let zsh = open("Terminal", "zsh", frame: CGRect(x: 100, y: 100, width: 500, height: 300))
        XCTAssertFrame(zsh.rect, mac.usable(), "alone so far, it has the desktop")
        XCTAssertEqual(restored, ["restore: desktop 1 has 1 window(s) back in its saved layout"])

        let todo = open("Notes", "Todo", frame: CGRect(x: 300, y: 200, width: 500, height: 300))
        XCTAssertEqual(todo.rect.minX, zsh.rect.minX, accuracy: 1, "above Terminal as before, where a new window would have opened beside it")
        XCTAssertEqual(todo.rect.maxY + 8, zsh.rect.minY, accuracy: 1)
        XCTAssertEqual(todo.rect.width, mac.usable().width, accuracy: 1, "the two share the desktop until Safari is back")

        let docs = open("Safari", "Docs", frame: CGRect(x: 600, y: 300, width: 500, height: 300))
        XCTAssertFrame(docs.rect, before.docs, "on the left, as wide as it was made")
        XCTAssertFrame(todo.rect, before.todo)
        XCTAssertFrame(zsh.rect, before.zsh)
        XCTAssertEqual(restored, [
            "restore: desktop 1 has 1 window(s) back in its saved layout",
            "restore: desktop 1 has 2 window(s) back in its saved layout",
            "restore: desktop 1 has 3 window(s) back in its saved layout, which is complete",
        ])

        // The layout is complete: the next window is a new window.
        let scan = open("Preview", "Scan")
        XCTAssertNotNil(mac.tiles[scan.id])
        XCTAssertEqual(restored.count, 3)
        XCTAssertEqual(saved?.boot, mac.bootTime, "the file is of this boot now")
        XCTAssertEqual(savedLayout().map(Set.init), [docs.id, todo.id, zsh.id, scan.id], "with the windows under their new ids")
    }

    func testAWindowThatWasNotThereBeforeGoesInAsANewWindow() {
        let before = arrangeThree()
        restartMac()

        // Things the saved layout knows nothing about are open first, one of them in the Dock.
        let hidden = open("Preview", "Receipt")
        mac.system.minimise(hidden)
        mac.settle()
        let scan = open("Preview", "Scan")
        XCTAssertFrame(scan.rect, mac.usable())
        XCTAssertEqual(restored, [])

        let docs = open("Safari", "Docs")
        XCTAssertEqual(mac.tiles.keys.sorted(), [scan.id, docs.id], "both have a tile")
        XCTAssertEqual(docs.rect.minX, before.docs.minX, accuracy: 1)

        let zsh = open("Terminal", "zsh")
        let todo = open("Notes", "Todo")
        XCTAssertEqual(mac.tiles.count, 4, "the newcomer keeps a tile among the windows that came back")
        XCTAssertEqual(mac.tiledInReadingOrder.first, docs.id, "Safari is on the left again")
        XCTAssertLessThan(todo.rect.minY, zsh.rect.minY, "and Notes is above Terminal again")
        XCTAssertEqual(restored.last, "restore: desktop 1 has 3 window(s) back in its saved layout, which is complete")

        // The window in the Dock was kept a place for when it comes out.
        mac.system.unminimise(hidden)
        mac.settle()
        XCTAssertEqual(mac.tiles.count, 5)
        XCTAssertEqual(mac.tiledInReadingOrder.first, docs.id)
    }

    func testEachDesktopTakesItsOwnLayoutBackWhenItIsShown() {
        let display = mac.system.displayList[0]
        let second = mac.system.addDesktop(to: display)
        open("Safari", "Docs")
        open("Notes", "Todo")
        XCTAssertEqual(mac.run("move left"), "ok")
        mac.system.showDesktop(2)
        mac.settle()
        open("Terminal", "zsh")
        open("Mail", "Inbox")
        XCTAssertEqual(mac.run("move left"), "ok")
        mac.system.showDesktop(1)
        mac.settle()

        restartMac()
        XCTAssertEqual(mac.logged("restore:"), ["restore: the Mac has restarted; for 3 minutes, windows that come back take their places in 2 saved layout(s)"])

        // macOS reopens each window on the desktop it was on.
        let docs = open("Safari", "Docs")
        let todo = open("Notes", "Todo")
        let zsh = open("Terminal", "zsh", on: second)
        let inbox = open("Mail", "Inbox", on: second)
        XCTAssertEqual(mac.tiledInReadingOrder, [todo.id, docs.id], "Notes on the left, where it was moved")
        XCTAssertEqual(restored.last, "restore: desktop 1 has 2 window(s) back in its saved layout, which is complete")

        mac.system.showDesktop(2)
        mac.settle()
        XCTAssertEqual(mac.tiledInReadingOrder, [inbox.id, zsh.id], "the second desktop has its own layout back, Mail on the left")
        XCTAssertEqual(restored.last, "restore: desktop 2 has 2 window(s) back in its saved layout, which is complete")
    }

    func testWithNothingSavedARestartRestoresNothing() {
        restartMac()
        XCTAssertEqual(mac.logged("restore:"), [], "nothing to wait for, nothing to say")

        // A file written before windows were described has nothing to know its windows by.
        let tree = Tree()
        tree.insert(41)
        tree.insert(42, after: 41, split: .vertical)
        relaunch(finding: SavedState(boot: 1, trees: [key(): tree.snapshot], floating: [41]))
        XCTAssertEqual(mac.logged("restore:"), [])

        let first = open("Terminal", "One")
        let second = open("Terminal", "Two")
        XCTAssertEqual(mac.tiledInReadingOrder, [first.id, second.id], "side by side, as new windows open")
        XCTAssertEqual(first.rect.minY, second.rect.minY)
    }

    // MARK: Windows floated by hand

    func testAHandFloatedWindowFloatsAgainAfterARestart() {
        open("Safari", "Docs")
        open("Music", "Player")
        open("Music", "Equaliser")
        XCTAssertEqual(mac.run("float"), "ok: floating")
        restartMac()

        let place = CGRect(x: 700, y: 400, width: 420, height: 300)
        let equaliser = open("Music", "Equaliser", frame: place)
        XCTAssertEqual(equaliser.rect, place, "known by its title, and left where it opened")
        XCTAssertTrue(mac.tiles.isEmpty)

        let player = open("Music", "Player")
        let docs = open("Safari", "Docs")
        XCTAssertEqual(mac.tiles.keys.sorted(), [player.id, docs.id].sorted(), "the other window of the app is tiled as it was")
        XCTAssertEqual(equaliser.rect, place)
        XCTAssertEqual(saved?.floating, [equaliser.id], "floating by hand under its new id")
    }

    func testTheOnlyWindowOfAnAppFloatsAgainWhateverItsTitle() {
        open("Safari", "Docs")
        open("Music", "Now playing: one song")
        XCTAssertEqual(mac.run("float"), "ok: floating")
        restartMac()

        let place = CGRect(x: 700, y: 400, width: 420, height: 300)
        let player = open("Music", "Now playing: another song", frame: place)
        let docs = open("Safari", "Docs")

        XCTAssertEqual(player.rect, place)
        XCTAssertEqual(mac.tiles.keys.sorted(), [docs.id])
        XCTAssertFrame(docs.rect, mac.usable())
    }

    func testAHandFloatedWindowIsKnownByTheTitleItHadWhenTheMacWentDown() {
        open("Safari", "Docs")
        let player = open("Safari", "Radio: one song")
        XCTAssertEqual(mac.run("float"), "ok: floating")
        // The title changes while the window floats, long before the restart.
        player.title = "Radio: another song"
        mac.system.click(player)
        mac.settle()
        restartMac()

        // Safari reopens both windows at once.
        let safari = mac.system.launch("Safari")
        let docs = mac.system.open(safari, title: "Docs")
        let radio = mac.system.open(safari, title: "Radio: another song", frame: CGRect(x: 700, y: 400, width: 420, height: 300))
        mac.settle()

        XCTAssertNotNil(mac.tiles[docs.id])
        XCTAssertNil(mac.tiles[radio.id], "the window that floated is the one with this title")
    }

    func testTheTiledWindowOfAnAppIsNotTakenForItsFloatingOne() {
        open("Safari", "Docs")
        open("Music", "Player")
        open("Music", "Equaliser")
        XCTAssertEqual(mac.run("float"), "ok: floating")
        restartMac()

        // This time the window that was tiled is the first of the two to come back.
        let place = CGRect(x: 700, y: 400, width: 420, height: 300)
        let player = open("Music", "Player")
        let equaliser = open("Music", "Equaliser", frame: place)

        XCTAssertNotNil(mac.tiles[player.id], "the window that was tiled is tiled")
        XCTAssertNil(mac.tiles[equaliser.id], "and the one that floated floats")
        XCTAssertEqual(equaliser.rect, place)
        XCTAssertEqual(saved?.floating, [equaliser.id])
    }

    func testAFloatingWindowWithANewTitleIsNotKnownAgainWhenItsAppHadMoreWindows() {
        open("Safari", "Docs")
        open("Music", "Player")
        open("Music", "Now playing: one song")
        XCTAssertEqual(mac.run("float"), "ok: floating")
        restartMac()

        // The app's only window so far, under a title that was not saved. With two windows
        // saved it could be either of them, so it is not floated on a guess.
        let playing = open("Music", "Now playing: another song")
        XCTAssertNotNil(mac.tiles[playing.id])
        XCTAssertEqual(saved?.floating, [])
    }

    func testAWindowARuleFloatsIsNotTakenForTheFloatingOne() {
        replaceScenario(Scenario(config: "[[rule]]\napp = \"Music\"\ntitle = \"Mini\"\nfloat = true\n"))
        let docs = open("Safari", "Docs")
        open("Music", "Mini")
        open("Music", "Now playing: one song")
        XCTAssertEqual(mac.run("float"), "ok: floating")
        XCTAssertEqual(mac.tiles.keys.sorted(), [docs.id])
        restartMac()

        // The window the rule floats was not saved: the rule is all that floats it. It comes
        // back first and alone, and leaves the saved window to the one that was floated by hand.
        let mini = open("Music", "Mini")
        XCTAssertEqual(saved?.floating, [], "floating by its rule, not by hand")
        let place = CGRect(x: 700, y: 400, width: 420, height: 300)
        let player = open("Music", "Now playing: another song", frame: place)
        XCTAssertEqual(saved?.floating, [player.id], "the only window of the app that no rule floats, as when it was saved")
        XCTAssertEqual(player.rect, place)
        XCTAssertTrue(mac.tiles.isEmpty)
        XCTAssertNil(mac.tiles[mini.id])
    }

    func testTheFloatingWindowIsKnownAmongWindowsARuleFloats() {
        replaceScenario(Scenario(config: "[[rule]]\napp = \"Music\"\ntitle = \"Mini\"\nfloat = true\n"))
        open("Safari", "Docs")
        open("Music", "Mini")
        open("Music", "Now playing: one song")
        XCTAssertEqual(mac.run("float"), "ok: floating")
        restartMac()

        // Music reopens both windows at once. Only one of them is a window that was saved.
        let music = mac.system.launch("Music")
        mac.system.open(music, title: "Mini")
        let player = mac.system.open(music, title: "Now playing: another song")
        mac.settle()
        XCTAssertEqual(saved?.floating, [player.id])
        XCTAssertTrue(mac.tiles.isEmpty)
    }

    // MARK: Windows tiled by hand

    func testAWindowTiledByHandAgainstARuleIsTiledAgainAfterARestart() {
        replaceScenario(Scenario(config: "[[rule]]\napp = \"Calculator\"\nfloat = true\n"))
        open("Calculator", "Sums")
        XCTAssertEqual(mac.run("float"), "ok: tiled")
        open("Safari", "Docs")
        open("Calculator", "Tape")
        XCTAssertEqual(mac.tiles.count, 2, "the rule floats the calculator's other window")
        let before = mac.tiles.values.map(\.minX).sorted()
        restartMac()

        // The window the rule alone decides for comes back first. It is not the one that was tiled.
        let tape = open("Calculator", "Tape")
        XCTAssertTrue(mac.tiles.isEmpty)
        let docs = open("Safari", "Docs")
        let sums = open("Calculator", "Sums")
        XCTAssertEqual(mac.tiledInReadingOrder, [sums.id, docs.id], "known by its title, tiled again, and on the left as it was")
        XCTAssertEqual(mac.tiles.values.map(\.minX).sorted(), before)
        XCTAssertNil(mac.tiles[tape.id])
        XCTAssertEqual(saved?.tiled, [sums.id], "tiled by hand under its new id")
        XCTAssertEqual(restored.last, "restore: desktop 1 has 2 window(s) back in its saved layout, which is complete")
    }

    func testAWindowTiledByHandIsNotKnownAgainByAnotherTitle() {
        replaceScenario(Scenario(config: "[[rule]]\napp = \"Calculator\"\nfloat = true\n"))
        open("Calculator", "Sums")
        XCTAssertEqual(mac.run("float"), "ok: tiled")
        restartMac()

        // The calculator's only window, as before, but the rule floats others that were not
        // saved: without its title there is no telling that this is the one.
        let tape = open("Calculator", "Tape")
        XCTAssertNil(mac.tiles[tape.id], "left to the rule")
        XCTAssertEqual(saved?.tiled, [])
    }

    // MARK: The user takes over

    func testMovingAWindowStopsTheRestoreForItsDesktop() {
        let before = arrangeThree()
        restartMac()
        let zsh = open("Terminal", "zsh")
        let todo = open("Notes", "Todo")
        XCTAssertLessThan(todo.rect.minY, zsh.rect.minY, "Notes above Terminal, as saved")

        // The user arranges the desktop another way. What they did stands.
        XCTAssertEqual(mac.run("move down"), "ok")
        XCTAssertLessThan(zsh.rect.minY, todo.rect.minY)

        let docs = open("Safari", "Docs")
        XCTAssertEqual(restored.count, 2, "nothing more is restored here")
        XCTAssertNotEqual(docs.rect.minX, before.docs.minX, "Safari opens as a new window, beside the focused one, not on the left")
        XCTAssertEqual(docs.rect.minY, todo.rect.minY, accuracy: 1)
        XCTAssertLessThan(zsh.rect.minY, todo.rect.minY, "and the user's order is kept")
    }

    func testFloatingAWindowStopsTheRestoreForItsDesktop() {
        arrangeThree()
        restartMac()
        let zsh = open("Terminal", "zsh")
        XCTAssertEqual(mac.run("float"), "ok: floating")

        let todo = open("Notes", "Todo")
        let docs = open("Safari", "Docs")
        XCTAssertNil(mac.tiles[zsh.id])
        XCTAssertEqual(mac.tiledInReadingOrder, [todo.id, docs.id], "side by side in the order they opened, not Safari on the left")
        XCTAssertEqual(todo.rect.width, docs.rect.width, accuracy: 1, "and at even shares")
        XCTAssertEqual(restored.count, 1)
    }

    func testDroppingAWindowOnAnotherStopsTheRestoreForItsDesktop() {
        let before = arrangeThree()
        restartMac()
        let zsh = open("Terminal", "zsh")
        let todo = open("Notes", "Todo")
        XCTAssertLessThan(todo.rect.minY, zsh.rect.minY)

        // Terminal is dragged by its title bar onto the middle of Notes, and let go: they trade places.
        mac.system.drag(zsh, to: CGPoint(x: 8, y: 200))
        mac.settle()
        mac.system.releaseMouse()
        mac.settle()
        XCTAssertLessThan(zsh.rect.minY, todo.rect.minY, "Terminal is above Notes now")

        let docs = open("Safari", "Docs")
        XCTAssertEqual(restored.count, 2, "nothing more is restored here")
        XCTAssertNotEqual(docs.rect.minX, before.docs.minX, "Safari opens as a new window")
        XCTAssertLessThan(zsh.rect.minY, todo.rect.minY, "and what the user did stands")
    }

    func testNothingIsRestoredWhileAWindowIsBeingDragged() {
        arrangeThree()
        restartMac()
        let zsh = open("Terminal", "zsh")

        // The user has hold of Terminal when Notes comes back.
        mac.system.drag(zsh, to: CGPoint(x: -400, y: 60))
        mac.settle()
        let todo = open("Notes", "Todo")
        XCTAssertEqual(restored.count, 1, "the saved layout does not take the desktop over under the user's hand")
        XCTAssertEqual(todo.rect.minX, 724, accuracy: 1, "Notes has opened beside Terminal's tile, as any new window does")
        XCTAssertEqual(zsh.rect.origin, CGPoint(x: -400, y: 60), "and the window in the hand was left alone")

        // Let go over its own tile: nothing was rearranged by hand, so the restore goes on.
        mac.system.releaseMouse()
        mac.settle()
        XCTAssertEqual(restored.last, "restore: desktop 1 has 2 window(s) back in its saved layout")
        XCTAssertEqual(todo.rect.minX, zsh.rect.minX, accuracy: 1)
        XCTAssertLessThan(todo.rect.minY, zsh.rect.minY, "Notes above Terminal, as saved")
    }

    // MARK: Iguana starts again while windows are still coming back

    /// The lines of the log about a restore that is taken up again.
    var resumed: [String] { mac.logged("Iguana has started again") }

    /// Iguana quits, and saves as it goes. Nothing looks after the windows until `mac.relaunch()`.
    func quitIguana() {
        mac.save()
        mac.wm.started = false
    }

    func testWindowsStillTakeTheirPlacesWhenIguanaStartsAgainInTheGracePeriod() throws {
        replaceScenario(Scenario(config: "[[rule]]\napp = \"Calculator\"\nfloat = true\n"))
        arrangeThree()
        let sums = open("Calculator", "Sums")
        XCTAssertEqual(mac.run("float"), "ok: tiled")
        open("Music", "Player")
        open("Music", "Equaliser")
        XCTAssertEqual(mac.run("float"), "ok: floating")
        let before = mac.tiles
        let was = (docs: before.values.min { $0.minX < $1.minX }!, sums: before[sums.id]!)
        XCTAssertEqual(before.count, 5)
        restartMac()

        // Terminal and the player are back when Iguana quits and starts again: it has updated itself.
        let zsh = open("Terminal", "zsh")
        let player = open("Music", "Player")
        mac.scheduler.advance(by: 20)
        let left = try XCTUnwrap(saved?.pending).until - mac.scheduler.now.timeIntervalSince1970
        mac.relaunch()
        XCTAssertEqual(mac.tiles.keys.sorted(), [zsh.id, player.id].sorted(), "the windows that were back are where they were")
        XCTAssertEqual(resumed, ["restore: Iguana has started again while windows were still coming back; for \(Int(left.rounded(.up))) more second(s), they take their places in 1 saved layout(s)"])
        XCTAssertLessThan(left, RestoreSession.gracePeriod - 20)
        XCTAssertGreaterThan(left, RestoreSession.gracePeriod - 30)

        // The others come back afterwards, and are known all the same.
        let place = CGRect(x: 700, y: 400, width: 420, height: 300)
        let equaliser = open("Music", "Equaliser", frame: place)
        XCTAssertNil(mac.tiles[equaliser.id], "the window floated by hand floats again")
        XCTAssertEqual(equaliser.rect, place)
        let todo = open("Notes", "Todo")
        XCTAssertEqual(todo.rect.minX, zsh.rect.minX, accuracy: 1, "Notes above Terminal, as saved")
        XCTAssertEqual(todo.rect.maxY + 8, zsh.rect.minY, accuracy: 1)
        let tape = open("Calculator", "Tape")
        let again = open("Calculator", "Sums")
        XCTAssertNil(mac.tiles[tape.id], "the rule floats the calculator")
        XCTAssertNotNil(mac.tiles[again.id], "but not the window that was tiled by hand")
        XCTAssertNotNil(saved?.pending, "Safari is still waited for")
        let docs = open("Safari", "Docs")
        XCTAssertFrame(docs.rect, was.docs, "on the left, as wide as it was made")
        XCTAssertFrame(again.rect, was.sums)
        XCTAssertEqual(Set(before.values.map { "\($0)" }), Set(mac.tiles.values.map { "\($0)" }), "every tile is where it was before the restart")
        XCTAssertEqual(restored.last, "restore: desktop 1 has 5 window(s) back in its saved layout, which is complete")
        XCTAssertEqual(saved?.floating, [equaliser.id])
        XCTAssertEqual(saved?.tiled, [again.id])
        XCTAssertNil(saved?.pending, "nothing is waited for any more")
    }

    func testTheFileSaysWhatIsStillWaitedForAndNoLongerThanThat() throws {
        func text() throws -> String { try String(contentsOf: mac.stateURL, encoding: .utf8) }
        arrangeThree()
        let player = open("Music", "Player")
        XCTAssertEqual(mac.run("float"), "ok: floating")
        let old = try XCTUnwrap(saved)
        XCTAssertFalse(try text().contains("pending"), "no restart of the Mac, nothing waited for")
        let down = mac.scheduler.now
        restartMac()

        let zsh = open("Terminal", "zsh")
        let pending = try XCTUnwrap(saved?.pending)
        XCTAssertEqual(pending.until, down.addingTimeInterval(RestoreSession.gracePeriod).timeIntervalSince1970, "three minutes from when tiling started")
        let layout = try XCTUnwrap(pending.layouts[key()])
        XCTAssertEqual(pending.layouts.count, 1)
        XCTAssertEqual(layout.layout, old.trees[key()], "the layout from before the restart")
        XCTAssertEqual(layout.windows.values.compactMap(\.app).sorted(), ["Notes", "Safari"], "what the windows that are not back were")
        XCTAssertEqual(layout.windows, old.windows?.filter { layout.windows[$0.key] != nil })
        XCTAssertEqual(layout.back.keys.sorted(), ["\(zsh.id)"], "and the place Terminal took")
        XCTAssertEqual(layout.back["\(zsh.id)"].flatMap { old.windows?["\($0)"]?.app }, "Terminal")
        XCTAssertEqual(pending.floating, [old.windows?["\(player.id)"]], "the window floated by hand is waited for too")
        XCTAssertEqual(pending.tiled, [])
        XCTAssertEqual(pending.apps, ["com.example.safari": 1, "com.example.notes": 1, "com.example.terminal": 1, "com.example.music": 1])
        XCTAssertEqual(pending.seen, [zsh.id])
        XCTAssertEqual(savedLayout(), [zsh.id], "beside the layout as it is now")

        // With everything back the file is as it always was.
        open("Notes", "Todo")
        open("Safari", "Docs")
        XCTAssertNotNil(saved?.pending, "the layout is whole, and Music is still to come")
        open("Music", "Player")
        XCTAssertNil(saved?.pending)
        XCTAssertFalse(try text().contains("pending"))
        mac.relaunch()
        XCTAssertEqual(resumed, [], "and Iguana starts again as on any other day")
    }

    func testIguanaCanStartAgainMoreThanOnceInTheGracePeriod() {
        let before = arrangeThree()
        open("Music", "Player")
        XCTAssertEqual(mac.run("float"), "ok: floating")
        restartMac()

        let zsh = open("Terminal", "zsh")
        mac.relaunch()
        let todo = open("Notes", "Todo")
        XCTAssertLessThan(todo.rect.minY, zsh.rect.minY, "Notes above Terminal, as saved")
        mac.relaunch()
        XCTAssertEqual(resumed.count, 2)

        let docs = open("Safari", "Docs", frame: CGRect(x: 600, y: 300, width: 500, height: 300))
        XCTAssertFrame(docs.rect, before.docs)
        XCTAssertFrame(todo.rect, before.todo)
        XCTAssertFrame(zsh.rect, before.zsh)
        let place = CGRect(x: 700, y: 400, width: 420, height: 300)
        let player = open("Music", "Another song", frame: place)
        XCTAssertEqual(player.rect, place, "the only window of an app that had one floats again")
        XCTAssertEqual(mac.tiles.count, 3)
        XCTAssertNil(saved?.pending)
    }

    func testAWindowThatComesBackWhileIguanaIsNotRunningTakesItsPlaceToo() {
        let before = arrangeThree()
        open("Music", "Player")
        XCTAssertEqual(mac.run("float"), "ok: floating")
        restartMac()
        let zsh = open("Terminal", "zsh")

        // The new Iguana takes a while to start. Notes and Music do not wait for it.
        quitIguana()
        let place = CGRect(x: 700, y: 400, width: 420, height: 300)
        let todo = open("Notes", "Todo", frame: CGRect(x: 300, y: 200, width: 500, height: 300))
        let player = open("Music", "Player", frame: place)
        mac.scheduler.advance(by: 30)
        XCTAssertEqual(todo.rect, CGRect(x: 300, y: 200, width: 500, height: 300), "nothing tiles in the meantime")
        mac.relaunch()

        XCTAssertEqual(todo.rect.minX, zsh.rect.minX, accuracy: 1, "Notes above Terminal, as saved")
        XCTAssertLessThan(todo.rect.minY, zsh.rect.minY)
        XCTAssertEqual(player.rect, place)
        XCTAssertEqual(saved?.floating, [player.id])
        let docs = open("Safari", "Docs")
        XCTAssertFrame(docs.rect, before.docs)
        XCTAssertFrame(todo.rect, before.todo)
        XCTAssertFrame(zsh.rect, before.zsh)
    }

    func testStartingIguanaAgainDoesNotMakeTheGracePeriodLonger() {
        arrangeThree()
        open("Music", "Player")
        XCTAssertEqual(mac.run("float"), "ok: floating")
        let down = mac.scheduler.now
        restartMac()
        let zsh = open("Terminal", "zsh")

        // Iguana starts again two minutes in. A window still takes its place a little later.
        mac.scheduler.advance(by: 120)
        mac.relaunch()
        mac.scheduler.advance(by: 40)
        let todo = open("Notes", "Todo")
        XCTAssertLessThan(todo.rect.minY, zsh.rect.minY, "Notes above Terminal, as saved")
        XCTAssertLessThan(mac.scheduler.now.timeIntervalSince(down), RestoreSession.gracePeriod)
        XCTAssertEqual(restored.count, 2)

        // Three minutes after the Mac restarted it is over, though Iguana has run for one.
        mac.scheduler.advance(by: 20)
        XCTAssertGreaterThan(mac.scheduler.now.timeIntervalSince(down), RestoreSession.gracePeriod)
        let docs = open("Safari", "Docs")
        let player = open("Music", "Player")
        XCTAssertEqual(restored.count, 2, "nothing more is restored")
        XCTAssertGreaterThan(docs.rect.minX, zsh.rect.minX, "Safari is a new window, not on the left")
        XCTAssertNotNil(mac.tiles[player.id], "and the window that floated is tiled like any new window")
        XCTAssertNil(saved?.pending, "the file no longer says what was waited for")

        // Starting again now restores nothing and moves nothing.
        let tiles = mac.tiles
        mac.relaunch()
        XCTAssertEqual(mac.tiles, tiles)
        XCTAssertEqual(resumed.count, 1)
    }

    func testIguanaStartedAfterTheGracePeriodRestoresNothing() {
        arrangeThree()
        open("Music", "Player")
        XCTAssertEqual(mac.run("float"), "ok: floating")
        restartMac()
        let zsh = open("Terminal", "zsh")

        // Iguana quits in the grace period and is not started again until it is long over.
        quitIguana()
        XCTAssertNotNil(saved?.pending, "the file still says what was waited for")
        mac.scheduler.advance(by: 600)
        mac.relaunch()
        XCTAssertEqual(resumed, [], "too late: nothing is taken up again")
        XCTAssertEqual(mac.tiles.keys.sorted(), [zsh.id])

        let todo = open("Notes", "Todo")
        let player = open("Music", "Player")
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(todo.rect.minY, zsh.rect.minY, accuracy: 1, "Notes opens beside Terminal, not above it")
        XCTAssertNotNil(mac.tiles[player.id])
        XCTAssertNil(saved?.pending, "and the file is rid of it")
    }

    func testADesktopTheUserRearrangedStaysAsItIsWhenIguanaStartsAgain() {
        let display = mac.system.displayList[0]
        let second = mac.system.addDesktop(to: display)
        let before = arrangeThree()
        mac.system.showDesktop(2)
        mac.settle()
        open("Preview", "Scan")
        open("Mail", "Inbox")
        XCTAssertEqual(mac.run("move left"), "ok")
        mac.system.showDesktop(1)
        mac.settle()
        restartMac()

        let zsh = open("Terminal", "zsh")
        let todo = open("Notes", "Todo")
        let scan = open("Preview", "Scan", on: second)
        XCTAssertLessThan(todo.rect.minY, zsh.rect.minY, "Notes above Terminal, as saved")

        // The user puts Terminal on top, and then Iguana starts again.
        XCTAssertEqual(mac.run("move down"), "ok")
        XCTAssertEqual(saved?.pending?.layouts.keys.sorted(), [key(second)], "only the other desktop is still waited for")
        mac.relaunch()
        XCTAssertLessThan(zsh.rect.minY, todo.rect.minY, "what the user did is kept")

        let docs = open("Safari", "Docs")
        XCTAssertEqual(restored.count, 2, "nothing more is restored here")
        XCTAssertNotEqual(docs.rect.minX, before.docs.minX, "Safari opens as a new window, not on the left")
        XCTAssertLessThan(zsh.rect.minY, todo.rect.minY, "and the user's order stands")

        // The desktop that was left alone still takes its layout back.
        let inbox = open("Mail", "Inbox", on: second)
        mac.system.showDesktop(2)
        mac.settle()
        XCTAssertEqual(mac.tiledInReadingOrder, [inbox.id, scan.id], "Mail on the left, where it was moved")
        XCTAssertEqual(restored.last, "restore: desktop 2 has 2 window(s) back in its saved layout, which is complete")
    }

    func testAWindowThatWasBackAlreadyDoesNotFloatBecauseIguanaStartedAgain() {
        open("Safari", "Docs")
        open("Music", "Player")
        open("Music", "Radio: one song")
        XCTAssertEqual(mac.run("float"), "ok: floating")
        restartMac()

        // Music is back with a window that is not known by its title, so it is tiled. Then
        // it takes the title of the window that floated.
        let player = open("Music", "Player")
        let other = open("Music", "Loading…")
        XCTAssertEqual(mac.tiles.count, 2)
        other.title = "Radio: one song"
        mac.relaunch()
        XCTAssertEqual(mac.tiles.keys.sorted(), [player.id, other.id], "it stays as it was: to the last Iguana it was a tiled window")
        XCTAssertEqual(saved?.floating, [])

        // The window that is new to both still floats.
        let place = CGRect(x: 700, y: 400, width: 420, height: 300)
        let radio = open("Music", "Radio: one song", frame: place)
        XCTAssertEqual(radio.rect, place)
        XCTAssertEqual(saved?.floating, [radio.id])
    }

    func testAFileThatDoesNotSayWhatIsWaitedForRestoresNothingOnTheSameBoot() throws {
        arrangeThree()
        restartMac()
        let zsh = open("Terminal", "zsh")

        // The file as Iguana 0.4.0 leaves it in the grace period: the layouts as they are, and no more.
        var file = try XCTUnwrap(saved)
        XCTAssertNotNil(file.pending)
        file.pending = nil
        relaunch(finding: file)
        XCTAssertEqual(resumed, [])
        XCTAssertEqual(mac.tiles.keys.sorted(), [zsh.id], "the layout in the file is used as it is")
        let todo = open("Notes", "Todo")
        XCTAssertEqual(todo.rect.minY, zsh.rect.minY, accuracy: 1, "Notes opens beside Terminal, as a new window")
        XCTAssertEqual(restored.count, 1)
        XCTAssertNil(saved?.pending)
    }

    // MARK: The Mac restarts again while windows are still coming back

    func testASecondRestartOfTheMacStillBringsTheWholeLayoutBack() {
        let before = arrangeThree()
        open("Music", "Player")
        XCTAssertEqual(mac.run("float"), "ok: floating")
        restartMac()

        // Terminal is back, and a window that was not there before, when the Mac goes down again.
        open("Terminal", "zsh")
        open("Preview", "Scan")
        XCTAssertEqual(mac.tiles.count, 2)
        restartMac()
        XCTAssertEqual(mac.logged("the Mac has restarted").count, 2)
        XCTAssertEqual(resumed, [], "a new restore, with three minutes of its own")

        let docs = open("Safari", "Docs", frame: CGRect(x: 600, y: 300, width: 500, height: 300))
        let zsh = open("Terminal", "zsh", frame: CGRect(x: 100, y: 100, width: 500, height: 300))
        let todo = open("Notes", "Todo", frame: CGRect(x: 300, y: 200, width: 500, height: 300))
        XCTAssertFrame(docs.rect, before.docs, "on the left, as wide as it was made before the first restart")
        XCTAssertFrame(todo.rect, before.todo)
        XCTAssertFrame(zsh.rect, before.zsh)
        XCTAssertEqual(restored.last, "restore: desktop 1 has 3 window(s) back in its saved layout, which is complete")

        // The window that floated never came back in between, and is still known.
        let place = CGRect(x: 700, y: 400, width: 420, height: 300)
        let player = open("Music", "Player", frame: place)
        XCTAssertEqual(player.rect, place)
        XCTAssertEqual(saved?.floating, [player.id])

        // The window that was new after the first restart is a new window again.
        let scan = open("Preview", "Scan")
        XCTAssertNotNil(mac.tiles[scan.id])
        XCTAssertEqual(mac.tiles.count, 4)
        XCTAssertNil(saved?.pending)
    }

    // MARK: The grace period

    func testWindowsThatComeBackAfterTheGracePeriodAreNewWindows() {
        arrangeThree()
        let player = open("Music", "Player")
        XCTAssertEqual(mac.run("float"), "ok: floating")
        XCTAssertNil(mac.tiles[player.id])
        restartMac()

        // Two and a half minutes on, a window still takes its place.
        mac.scheduler.advance(by: 150)
        let zsh = open("Terminal", "zsh")
        XCTAssertEqual(restored, ["restore: desktop 1 has 1 window(s) back in its saved layout"])

        // Past three minutes the saved layouts are forgotten.
        mac.scheduler.advance(by: RestoreSession.gracePeriod - 150)
        let todo = open("Notes", "Todo")
        let docs = open("Safari", "Docs")
        let music = open("Music", "Player")
        XCTAssertEqual(restored.count, 1, "nothing more is restored")
        XCTAssertEqual(todo.rect.minY, zsh.rect.minY, accuracy: 1, "Notes opens beside Terminal, not above it")
        XCTAssertGreaterThan(docs.rect.minX, zsh.rect.maxX, "Safari is on the right, not on the left")
        XCTAssertNotNil(mac.tiles[music.id], "and the window that floated is tiled like any new window")
    }
}
