import Foundation

enum Terminal {
    static func say(_ s: String = "") { FileHandle.standardOutput.write(Data((s + "\n").utf8)) }
    static func fail(_ s: String) { FileHandle.standardError.write(Data(("loud: " + s + "\n").utf8)) }

    static func colorEnabled(disabled: Bool) -> Bool {
        if disabled { return false }
        let env = ProcessInfo.processInfo.environment
        if let force = env["CLICOLOR_FORCE"], force != "0", !force.isEmpty { return true }
        if env["NO_COLOR"] != nil || env["TERM"] == "dumb" { return false }
        return isatty(1) == 1
    }
}

enum Level: Int, Comparable {
    case good, info, warning, bad
    static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
}

/// Text styling that disappears when colour is off.
struct Style {
    let on: Bool
    func wrap(_ s: String, _ code: String) -> String { on ? "\u{1B}[\(code)m\(s)\u{1B}[0m" : s }
    func bold(_ s: String) -> String { wrap(s, "1") }
    func dim(_ s: String) -> String { wrap(s, "2") }
    func green(_ s: String) -> String { wrap(s, "32") }
    func yellow(_ s: String) -> String { wrap(s, "33") }
    func red(_ s: String) -> String { wrap(s, "31") }

    func mark(_ level: Level) -> String {
        switch level {
        case .good: green("✓")
        case .info: dim("·")
        case .warning: yellow("!")
        case .bad: red("✗")
        }
    }

    func tint(_ s: String, _ level: Level) -> String {
        switch level {
        case .good: green(s)
        case .info: s
        case .warning: yellow(s)
        case .bad: red(s)
        }
    }
}

extension String {
    /// Exactly `width` characters, cut short with an ellipsis if need be.
    func padded(_ width: Int) -> String {
        if count > width { return String(prefix(max(0, width - 1))) + "…" }
        return self + String(repeating: " ", count: width - count)
    }

    /// Right-aligned in `width` characters.
    func right(_ width: Int) -> String {
        count >= width ? self : String(repeating: " ", count: width - count) + self
    }
}
