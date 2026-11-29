extension Command {
    /// The word the command is written with, and nothing of what follows it.
    ///
    /// It names the command where its time is measured. What follows the word can be the name
    /// of an app or of a mode, which is the user's business and not a trace's. It is a
    /// `StaticString` because that is what a signpost is named with.
    public var name: StaticString {
        switch self {
        case .focus, .focusWindow, .focusRecent: return "focus"
        case .move: return "move"
        case .join: return "join"
        case .resize: return "resize"
        case .flip: return "flip"
        case .stack: return "stack"
        case .balance: return "balance"
        case .split: return "split"
        case .arrange: return "arrange"
        case .float: return "float"
        case .place: return "place"
        case .zoom: return "zoom"
        case .close: return "close"
        case .undo: return "undo"
        case .redo: return "redo"
        case .focusApp: return "focus-app"
        case .switcher: return "switcher"
        case .space: return "space"
        case .moveToSpace: return "move-to-space"
        case .focusDisplay: return "focus-display"
        case .moveToDisplay: return "move-to-display"
        case .pause: return "pause"
        case .reload: return "reload"
        case .applyRules: return "apply-rules"
        case .listWindows: return "list-windows"
        case .listSpaces: return "list-spaces"
        case .tree: return "tree"
        case .status: return "status"
        case .settings: return "settings"
        case .tour: return "tour"
        case .update: return "update"
        case .mode: return "mode"
        // The commands of a chain are each named as they run.
        case .sequence: return "chain"
        case .subscribe: return "subscribe"
        case .quit: return "quit"
        }
    }
}
