import ApplicationServices
import XCTest
import IguanaCore
@testable import iguana

/// The desktops as the menu bar item draws them: which windows each one is drawn with, on a
/// Mac with one display and three desktops. A desktop must never be drawn with a tile for a
/// window that the user would not find there.
final class MenuBarScenarioTests: SavedLayoutTestCase {
    override func makeScenario() -> Scenario {
        let scenario = Scenario(display: false)
        scenario.system.addDisplay(desktops: 3)
        scenario.settle()
        return scenario
    }

    private var display: FakeDisplay { mac.system.displayList[0] }

    /// The windows each desktop is drawn with, in the order of the desktops.
    private var drawn: [[CGWindowID]] { mac.wm.desks().desks.map { $0.windows.sorted() } }

    private func go(_ desktop: Int) {
        mac.system.showDesktop(desktop)
        mac.settle()
    }

    // MARK: A desktop that is not being shown

    func testAMinimisedWindowIsNotDrawnOnADesktopThatIsNotBeingShown() {
        let docs = open("Safari", "Docs")
        let todo = open("Notes", "Todo")
        mac.system.minimise(todo)
        mac.settle()
        XCTAssertEqual(drawn, [[docs.id], [], []])

        go(2)
        XCTAssertEqual(drawn, [[docs.id], [], []], "it was in the Dock when the desktop was left, and is there still")
        XCTAssertEqual(Tree(snapshot: mac.wm.desks().desks[0].layout).windows, [docs.id, todo.id], "though it keeps its place in the layout")
        XCTAssertEqual(mac.wm.desks().owners.keys.sorted(), [docs.id], "and no icon is asked for it")

        // Back out of the Dock, which shows its desktop again.
        go(1)
        mac.system.unminimise(todo)
        mac.settle()
        go(3)
        XCTAssertEqual(drawn, [[docs.id, todo.id], [], []])
    }

    func testTheWindowsOfAHiddenAppAreNotDrawnUntilTheAppIsShownAgain() {
        let docs = open("Safari", "Docs")
        let player = open("Music", "Player")
        mac.system.hide(player.app)
        mac.settle()
        go(2)
        XCTAssertEqual(drawn, [[docs.id], [], []], "the app is hidden: its window is not there to be found")

        // The app is shown again from another desktop. Its window is back where it was.
        mac.system.unhide(player.app)
        mac.settle()
        XCTAssertEqual(drawn, [[docs.id, player.id], [], []])

        // Hidden while its desktop is not being shown.
        mac.system.hide(docs.app)
        mac.settle()
        XCTAssertEqual(drawn, [[player.id], [], []])
    }

    func testAWindowOfAHiddenAppThatWasMinimisedStaysOutWhenTheAppIsShown() {
        let docs = open("Safari", "Docs")
        let player = open("Music", "Player")
        mac.system.minimise(player)
        mac.settle()
        mac.system.hide(player.app)
        mac.settle()
        go(2)
        mac.system.unhide(player.app)
        mac.settle()
        XCTAssertEqual(drawn, [[docs.id], [], []], "showing the app does not take its window out of the Dock")
    }

    func testAWindowTakenToAnotherDesktopInMissionControlIsNotDrawnWhereItWas() {
        let docs = open("Safari", "Docs")
        let todo = open("Notes", "Todo")
        // Dragged onto desktop 3 in Mission Control. Iguana is not told, and its layout of
        // desktop 1 keeps the window's place until the window is seen somewhere else.
        mac.system.put(todo, on: display.spaces[2])
        go(2)
        XCTAssertEqual(Tree(snapshot: mac.wm.desks().desks[0].layout).windows, [docs.id, todo.id])
        XCTAssertEqual(drawn, [[docs.id], [], []], "the window server says it is not on desktop 1 any more")

        go(3)
        XCTAssertEqual(drawn, [[docs.id], [], [todo.id]])
    }

    func testAWindowThatWentFullscreenIsNotDrawnOnTheDesktopItCameFrom() {
        let docs = open("Safari", "Docs")
        let film = open("TV", "Film")
        XCTAssertEqual(drawn, [[docs.id, film.id], [], []])

        let space = mac.system.addFullscreenSpace(to: display)
        mac.system.put(film, on: space)
        film.fullscreen = true
        film.rect = display.frame
        mac.system.show(space, on: display)
        mac.settle()
        XCTAssertEqual(mac.wm.desks().desks.map(\.isActive), [false, false, false], "a fullscreen Space is not a desktop")
        XCTAssertEqual(drawn, [[docs.id], [], []], "the film is on a Space of its own")
    }

    func testATabThatAnOlderIguanaGaveATileOfItsOwnIsNotDrawn() {
        // 0.3.0 gave every native tab a tile. Its saved layout still has two for one window.
        let page = open("Safari", "Docs")
        let tab = mac.system.open(page.app, title: "News", frame: page.rect)
        page.offScreen = true
        mac.settle()
        let tree = Tree()
        tree.insert(page.id)
        tree.insert(tab.id, after: page.id, split: .horizontal)
        relaunch(finding: SavedState(boot: mac.bootTime, trees: [key(): tree.snapshot], floating: []))
        XCTAssertEqual(drawn, [[tab.id], [], []])
        XCTAssertFrame(tab.rect, mac.usable(), "one window on screen, which has the desktop to itself")

        go(2)
        XCTAssertEqual(Tree(snapshot: mac.wm.desks().desks[0].layout).windows, [page.id, tab.id], "the layout still has a place for each tab")
        XCTAssertEqual(drawn, [[tab.id], [], []], "and the desktop is drawn as it was left: one window")
    }

    func testAWindowThatClosedOnADesktopThatIsNotBeingShownIsNotDrawn() {
        let docs = open("Safari", "Docs")
        let todo = open("Notes", "Todo")
        go(2)
        XCTAssertEqual(drawn, [[docs.id, todo.id], [], []])
        mac.system.close(todo)
        XCTAssertEqual(drawn, [[docs.id], [], []], "even before the window manager has looked")
    }

    // MARK: The moment the desktop changes

    func testTheDesktopArrivedOnIsDrawnBeforeTheWindowManagerHasLooked() {
        let docs = open("Safari", "Docs")
        let todo = open("Notes", "Todo")
        go(2)
        let zsh = open("Terminal", "zsh")
        go(1)
        XCTAssertEqual(drawn, [[docs.id, todo.id], [zsh.id], []])
        XCTAssertEqual(mac.wm.desks().desks.map(\.isActive), [true, false, false])

        // The Space changes. The window manager looks in a moment; the menu bar is drawn now.
        mac.system.showDesktop(2)
        XCTAssertEqual(mac.wm.desks().desks.map(\.isActive), [false, true, false], "the desktop in use is the one on screen")
        XCTAssertEqual(drawn, [[docs.id, todo.id], [zsh.id], []], "drawn as it was left, until it has been looked at")
        XCTAssertEqual(mac.wm.desks().desks[1].focused, zsh.id)

        mac.settle()
        XCTAssertEqual(mac.wm.desks().desks.map(\.isActive), [false, true, false])
        XCTAssertEqual(drawn, [[docs.id, todo.id], [zsh.id], []])
    }

    func testACommandBetweenTheChangeOfDesktopAndTheNextLookLeavesThePictureRight() {
        let docs = open("Safari", "Docs")
        let todo = open("Notes", "Todo")
        mac.system.minimise(todo)
        mac.settle()
        go(2)
        let zsh = open("Terminal", "zsh")
        go(1)

        // A status bar asks how things are just after the Space changed: the displays are read
        // again, and what was on screen is still what desktop 1 had.
        mac.system.showDesktop(2)
        XCTAssertTrue(mac.run("status", settle: false).hasPrefix("Iguana"))
        XCTAssertEqual(mac.wm.displays[0].spaceIndex, 2)
        XCTAssertEqual(drawn, [[docs.id], [zsh.id], []], "desktop 2 is not drawn empty, nor desktop 1 with the window in the Dock")
        _ = mac.wm.facts(fresh: true)
        XCTAssertEqual(drawn, [[docs.id], [zsh.id], []])
        mac.settle()
        XCTAssertEqual(drawn, [[docs.id], [zsh.id], []])
    }

    func testWhilePausedADesktopArrivedOnIsDrawnAsItWasLeft() {
        let docs = open("Safari", "Docs")
        go(2)
        let zsh = open("Terminal", "zsh")
        mac.run("pause")
        go(1)
        XCTAssertEqual(drawn, [[docs.id], [zsh.id], []], "nothing is laid out while paused, and nothing is forgotten")
    }

    func testADisplayThatWasUnpluggedIsNotDrawnBeforeTheWindowManagerHasLooked() {
        let studio = addStudio()
        open("Terminal", "zsh", frame: onStudio)
        XCTAssertEqual(mac.wm.desks().desks.map(\.isActive), [false, false, false, true, false], "the desktop with the focused window on it")

        mac.system.removeDisplay(studio)
        XCTAssertEqual(mac.wm.desks().desks.map(\.isActive), [true, false, false], "the display that is left has the desktop in use")
        mac.system.removeDisplay(display)
        XCTAssertTrue(mac.wm.desks().desks.isEmpty)
        mac.settle()
        XCTAssertTrue(mac.wm.desks().desks.isEmpty)
    }

    // MARK: What is on screen

    func testAZoomedWindowIsDrawnInItsTileBesideTheWindowsItCovers() {
        // On screen there is one window to see. The picture is of the layout, which has two.
        let docs = open("Safari", "Docs")
        let todo = open("Notes", "Todo")
        XCTAssertEqual(mac.run("zoom"), "ok")
        XCTAssertFrame(todo.rect, mac.usable())
        XCTAssertEqual(drawn, [[docs.id, todo.id], [], []])
    }

    func testADesktopBeingShownIsDrawnWithWhatTheLastLookSaw() {
        let docs = open("Safari", "Docs")
        let todo = open("Notes", "Todo")
        let zsh = open("Terminal", "zsh")
        mac.system.hide(zsh.app)
        mac.system.minimise(todo)
        mac.settle()
        XCTAssertEqual(drawn, [[docs.id], [], []])
        XCTAssertEqual(mac.tiles.keys.sorted(), [docs.id], "the picture has a tile for every tile on screen, and no other")
    }
}
