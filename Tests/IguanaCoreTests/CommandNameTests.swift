import XCTest
@testable import IguanaCore

/// The name a command is timed under: the word it is written with.
final class CommandNameTests: XCTestCase {
    func testEveryCommandIsNamedByItsFirstWord() throws {
        let lines = [
            "focus left", "focus recent", "focus --window 7", "move up", "join right", "resize grow width", "flip", "stack", "balance",
            "split auto", "arrange grid", "float", "place center", "zoom", "close", "undo", "redo", "focus-app Safari", "switcher",
            "space 2", "move-to-space next --stay", "focus-display next", "move-to-display 2", "pause", "reload", "apply-rules",
            "list-windows", "list-spaces", "tree", "status", "settings", "tour", "update", "mode resize", "subscribe focus-changed", "quit",
        ]
        for line in lines {
            let command = try Command.parseRequest(line).command
            XCTAssertEqual("\(command.name)", String(line.prefix { $0 != " " }), line)
        }
        // Every command the usage text lists is in the list above. The line for chains begins
        // with a word that is not a command.
        let named = Set(lines.map { String($0.prefix { $0 != " " }) })
        for usage in Command.usage.split(separator: "\n") where !usage.hasPrefix("COMMAND;") {
            let grammar = usage.components(separatedBy: "  ")[0]
            let words = grammar.contains(" | ") ? grammar.components(separatedBy: " | ") : [grammar]
            for word in words.map({ String($0.prefix { $0 != " " }) }) { XCTAssertTrue(named.contains(word), "'\(word)' has no line above") }
        }
    }

    func testTheNameSaysNothingOfWhatFollowsIt() throws {
        // The name of an app or a mode is the user's business.
        XCTAssertEqual("\(try Command.parse("focus-app Secret Diary").name)", "focus-app")
        XCTAssertEqual("\(try Command.parse("mode banking").name)", "mode")
        // A chain is timed as a whole, and each of its commands under its own name.
        XCTAssertEqual("\(try Command.parse("focus left; move right").name)", "chain")
    }
}
