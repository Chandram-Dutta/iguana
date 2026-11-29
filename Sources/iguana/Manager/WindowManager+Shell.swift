import AppKit
import ApplicationServices
import IguanaCore

extension WindowManager {
    var tiledWindowCount: Int { lastFrames.count }

    /// The layout of the desktop being shown, for the settings window's miniature.
    func desktopPreview() -> (layout: NodeSnapshot, visible: Set<CGWindowID>, owners: [CGWindowID: pid_t], focused: CGWindowID?, screen: CGSize, usable: CGRect, display: DisplayInfo)? {
        guard let display = activeDisplay ?? displays.first, display.isDesktop, let tree = trees[display.treeKey] else { return nil }
        let visible = lastVisible.intersection(tree.windows)
        guard visible.count >= 2 else { return nil }
        var owners: [CGWindowID: pid_t] = [:]
        for id in visible { if let w = windows[id] { owners[id] = w.pid } }
        let usable = display.visibleFrame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        return (tree.snapshot, visible, owners, focusedWindow.flatMap { visible.contains($0) ? $0 : nil } ?? tree.focused, display.frame.size, usable, display)
    }

    /// One desktop as the menu bar shows it: its number, its layout and the windows in it.
    struct Desk {
        let number: Int
        /// The desktop the user is on.
        let isActive: Bool
        let layout: NodeSnapshot
        /// The windows to draw: those on screen for a desktop being shown, and for any other
        /// those that will be on screen when the user goes there, as far as that is known.
        let windows: Set<CGWindowID>
        let focused: CGWindowID?
        let screen: CGSize
        let usable: CGRect
        let display: DisplayInfo
    }

    /// What the last layout found of the desktops it laid out. A desktop that is not being
    /// shown has nothing on screen to look at, and a window keeps its place in a layout while
    /// it is in the Dock, so a picture of such a desktop is drawn from what is kept here.
    struct DesktopMemory {
        /// The layouts the last layout was of, one for each desktop that was being shown.
        /// `lastVisible` speaks for these and for no other: the displays are read again
        /// between two layouts, by every command, and may show another desktop by then.
        var laidOut = Set<String>()
        /// Windows that had a place in a layout and were not on screen when that layout was
        /// last on screen, though their app was not hidden: in the Dock, on another Space, in
        /// another stage, or a tab behind another in a layout an older Iguana saved. A window
        /// leaves when it is seen on screen in a layout again.
        var away = Set<CGWindowID>()
    }

    /// Remember what the layout that has just been made found. `lastVisible` calls this when
    /// it is set, which only `refresh` does, after it has read the displays and laid them out.
    func noteLayout() {
        desktopMemory.laidOut = Set(displays.filter(\.isDesktop).map(\.treeKey))
        for key in desktopMemory.laidOut {
            for id in trees[key]?.windows ?? [] {
                if lastVisible.contains(id) {
                    desktopMemory.away.remove(id)
                } else if windows[id].flatMap({ apps[$0.pid] })?.app.isHidden != true {
                    // The windows of a hidden app are all off screen, so nothing is learned
                    // about this one: what was known of it before the app was hidden stands.
                    desktopMemory.away.insert(id)
                }
            }
        }
        desktopMemory.away.formIntersection(lastExisting)
    }

    /// Whether a window that has a place in the layout of `desktop` will be on screen when the
    /// user goes there. Nothing is asked of its app: this runs each time the menu bar is drawn.
    private func waits(_ id: CGWindowID, on desktop: Desktop, pid: pid_t?) -> Bool {
        guard !desktopMemory.away.contains(id), pid.flatMap({ apps[$0] })?.app.isHidden != true else { return false }
        // It may have been taken to another desktop, or have gone fullscreen, since it was seen
        // here. The window server knows; when it does not say, the window is taken to be here.
        let spaces = system.spaces(of: id)
        return spaces.isEmpty || spaces.contains(desktop.id)
    }

    /// Every desktop in Mission Control order, and which app each of their windows belongs to.
    func desks() -> (desks: [Desk], owners: [CGWindowID: pid_t]) {
        // Nothing while the window manager has seen no display, as before tiling starts.
        guard !displays.isEmpty else { return ([], [:]) }
        // The displays as they are now. `displays` is what the last look saw, and the Space
        // changes a moment before the window manager looks again: the menu bar is drawn in
        // that moment too, and has to say where the user is.
        let shown = system.displays()
        guard !shown.isEmpty else { return ([], [:]) }
        // Windows on other desktops are not on screen, but the system still lists them.
        let owners = system.windowOwners()
        let active = activeDisplay.flatMap { a in shown.first { $0.uuid == a.uuid } } ?? shown[0]
        let list = system.desktops().map { desktop -> Desk in
            let display = shown.first { $0.uuid == desktop.displayID || $0.managedID == desktop.displayID } ?? shown[0]
            let key = "\(desktop.key)|\(display.uuid)"
            let tree = trees[key]
            let showing = display.spaceKey == desktop.key
            let living = Set(tree?.windows ?? []).filter { owners[$0] != nil }
            // What is on screen is known only of a desktop the last layout was of. One that has
            // just come on screen is drawn as it was left until it has been laid out.
            let drawn = showing && desktopMemory.laidOut.contains(key)
                ? living.intersection(lastVisible)
                : living.filter { waits($0, on: desktop, pid: owners[$0]) }
            let isActive = showing && display.uuid == active.uuid
            let focused = isActive ? (focusedWindow.flatMap { drawn.contains($0) ? $0 : nil } ?? tree?.focused) : tree?.focused
            return Desk(number: desktop.number, isActive: isActive, layout: tree?.snapshot ?? Tree().snapshot, windows: drawn,
                        focused: focused, screen: display.frame.size,
                        usable: display.visibleFrame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY), display: display)
        }
        return (list, owners.filter { id, _ in list.contains { $0.windows.contains(id) } })
    }

    /// Short text for the menu bar.
    var menuBarTitle: String {
        guard let d = activeDisplay ?? displays.first, let i = d.spaceIndex else { return "" }
        return "\(d.desktopOffset + i)"
    }

    // MARK: Facts for the JSON reports and the hooks

    /// What Reports.swift and Hooks.swift read. They only look: nothing outside this file
    /// changes a window or a layout.
    struct Facts {
        let windows: [CGWindowID: WindowState]
        let apps: [pid_t: AppState]
        let trees: [String: Tree]
        /// The windows that have a tile on screen right now.
        let tiled: Set<CGWindowID>
        let visible: Set<CGWindowID>
        let activeDisplay: DisplayInfo?
        /// Every window the system has, on any Space: on screen, minimised or hidden.
        let existing: Set<CGWindowID>
        /// The window that fills its desktop, by tree.
        let zoomed: [String: CGWindowID]
    }

    /// `fresh` looks at the displays and the focus again first, as running a command does.
    func facts(fresh: Bool = false) -> Facts {
        if fresh {
            lookAtDisplays()
            if started, system.isTrusted { updateFocus(system.snapshot()) }
        }
        return Facts(windows: windows, apps: apps, trees: trees, tiled: Set(lastFrames.keys), visible: lastVisible,
                     activeDisplay: activeDisplay, existing: lastExisting, zoomed: zoomed)
    }

    /// Where Iguana is sending a window right now, and whether it glides there or is placed
    /// at once. Nil for a window Iguana is not moving. The focus ring reads this.
    func motion(of id: CGWindowID) -> (to: CGRect, gliding: Bool)? {
        mover.destination(of: id).map { ($0, mover.isGliding(id)) }
    }
}
