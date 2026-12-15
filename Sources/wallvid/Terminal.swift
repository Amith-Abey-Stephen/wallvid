import Foundation

// Small terminal toolkit: colours, the banner, single-key input and a tiny line editor.
// No dependencies; only termios and ANSI escape codes.

// MARK: - Style

enum Style {
    static let enabled: Bool = {
        let env = ProcessInfo.processInfo.environment
        return isatty(STDOUT_FILENO) != 0 && env["NO_COLOR"] == nil && env["TERM"] != "dumb"
    }()

    private static func wrap(_ s: String, _ code: String) -> String {
        enabled ? "\u{1B}[\(code)m\(s)\u{1B}[0m" : s
    }
    static func bold(_ s: String) -> String { wrap(s, "1") }
    static func dim(_ s: String) -> String { wrap(s, "2") }
    static func green(_ s: String) -> String { wrap(s, "32") }
    static func yellow(_ s: String) -> String { wrap(s, "33") }
    static func red(_ s: String) -> String { wrap(s, "31") }
    static func cyan(_ s: String) -> String { wrap(s, "36") }
    /// A key cap, e.g. ` p ` in inverse video, or `[p]` without colour.
    static func key(_ k: String) -> String { enabled ? wrap(" \(k) ", "1;7") : "[\(k)]" }
}

func terminalHeight() -> Int {
    var size = winsize()
    if ioctl(STDOUT_FILENO, TIOCGWINSZ, &size) == 0, size.ws_row > 0 { return Int(size.ws_row) }
    return 24
}

func terminalWidth() -> Int {
    var size = winsize()
    if ioctl(STDOUT_FILENO, TIOCGWINSZ, &size) == 0, size.ws_col > 0 { return Int(size.ws_col) }
    return 80
}

/// Pads to a visible width (ignores ANSI codes in `s`, so pass plain text).
func pad(_ s: String, _ width: Int) -> String {
    s.count >= width ? s : s + String(repeating: " ", count: width - s.count)
}

// MARK: - Banner

private let bannerGlyphs: [[String]] = [
    ["██╗    ██╗", "██║    ██║", "██║ █╗ ██║", "██║███╗██║", "╚███╔███╔╝", " ╚══╝╚══╝ "], // W
    [" █████╗ ", "██╔══██╗", "███████║", "██╔══██║", "██║  ██║", "╚═╝  ╚═╝"],             // A
    ["██╗     ", "██║     ", "██║     ", "██║     ", "███████╗", "╚══════╝"],             // L
    ["██╗     ", "██║     ", "██║     ", "██║     ", "███████╗", "╚══════╝"],             // L
    ["██╗   ██╗", "██║   ██║", "██║   ██║", "╚██╗ ██╔╝", " ╚████╔╝ ", "  ╚═══╝  "],       // V
    ["██╗", "██║", "██║", "██║", "██║", "╚═╝"],                                          // I
    ["██████╗ ", "██╔══██╗", "██║  ██║", "██║  ██║", "██████╔╝", "╚═════╝ "],             // D
]

func printBanner(compact: Bool = false) {
    print()
    let rows = (0..<6).map { row in bannerGlyphs.map { $0[row] }.joined(separator: " ") }
    if !compact && terminalWidth() >= rows[0].count + 4 {
        for row in rows { print("  " + Style.cyan(row)) }
    } else {
        print("  " + Style.bold(Style.cyan("wallvid")))
    }
    print("  " + Style.dim("video wallpaper for your Mac · v\(version)"))
    print()
}

// MARK: - Interactive session (alternate screen + raw keys)

private var savedTermios = termios()
private var sessionActive = false

enum TUI {
    /// Switches to a full-screen session; the user's terminal is restored on exit, Ctrl+C or `fail`.
    static func begin() {
        guard !sessionActive else { return }
        tcgetattr(STDIN_FILENO, &savedTermios)
        var raw = savedTermios
        raw.c_lflag &= ~tcflag_t(ICANON | ECHO)
        withUnsafeMutablePointer(to: &raw.c_cc) {
            $0.withMemoryRebound(to: cc_t.self, capacity: Int(NCCS)) {
                $0[Int(VMIN)] = 1
                $0[Int(VTIME)] = 0
            }
        }
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw)
        sessionActive = true
        print("\u{1B}[?1049h", terminator: "") // alternate screen
        fflush(stdout)

        atexit { TUI.end() }
        for sig in [SIGINT, SIGTERM, SIGHUP] {
            signal(sig) { _ in
                TUI.end()
                _exit(130)
            }
        }
    }

    static func end() {
        guard sessionActive else { return }
        sessionActive = false
        print("\u{1B}[?25h\u{1B}[?1049l", terminator: "") // show cursor, leave alternate screen
        fflush(stdout)
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &savedTermios)
    }

    static func clear() {
        print("\u{1B}[2J\u{1B}[H", terminator: "")
        fflush(stdout)
    }
}

// MARK: - Keys

enum Key: Equatable {
    case char(Character)
    case enter, escape, backspace, eof, up, down, ignored
}

private func readByte() -> UInt8? {
    var byte: UInt8 = 0
    while true {
        let n = read(STDIN_FILENO, &byte, 1)
        if n == 1 { return byte }
        if n < 0 && errno == EINTR { continue }
        return nil
    }
}

/// A byte that is already waiting (within `ms`), without blocking longer.
private func pendingByte(ms: Int32) -> UInt8? {
    var fds = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
    guard poll(&fds, 1, ms) > 0 else { return nil }
    return readByte()
}

func readKey() -> Key {
    fflush(stdout)
    guard let b = readByte() else { return .eof }
    switch b {
    case 0x0A, 0x0D: return .enter
    case 0x04: return .eof
    case 0x7F, 0x08: return .backspace
    case 0x1B:
        // A lone Escape, an arrow key (ESC [ A / ESC O A), or another key sequence (ignored).
        guard let next = pendingByte(ms: 30) else { return .escape }
        var sequence = [next]
        while let more = pendingByte(ms: 5) { sequence.append(more) }
        if sequence.count == 2, next == 0x5B || next == 0x4F {
            if sequence[1] == 0x41 { return .up }
            if sequence[1] == 0x42 { return .down }
        }
        return .ignored
    case 0x20...0x7E:
        return .char(Character(UnicodeScalar(b)))
    case 0xC0...0xF7:
        // UTF-8 (e.g. accented folder names pasted or dragged in).
        let extra = b >= 0xF0 ? 3 : b >= 0xE0 ? 2 : 1
        var bytes = [b]
        for _ in 0..<extra { if let next = pendingByte(ms: 50) { bytes.append(next) } }
        if let s = String(bytes: bytes, encoding: .utf8), let ch = s.first { return .char(ch) }
        return .ignored
    default:
        return .ignored
    }
}

/// Waits for one of `allowed` keys (case-insensitive). Escape maps to `escapeKey` if given.
func waitForKey(_ allowed: Set<Character>, escapeKey: Character? = nil, enterKey: Character? = nil) -> Character {
    while true {
        switch readKey() {
        case .char(let c):
            let lower = Character(c.lowercased())
            if allowed.contains(lower) { return lower }
        case .escape:
            if let escapeKey { return escapeKey }
        case .enter:
            if let enterKey { return enterKey }
        case .eof:
            exit(0)
        default:
            break
        }
    }
}

/// A one-line text field. Returns nil when the user presses Escape.
/// `initial` lets a dragged-in path start from the key that triggered it.
func readText(_ prompt: String, initial: String = "") -> String? {
    print(prompt, terminator: "")
    var text = initial
    print(text, terminator: "")
    while true {
        switch readKey() {
        case .char(let c):
            text.append(c)
            print(String(c), terminator: "")
        case .backspace:
            if !text.isEmpty {
                text.removeLast()
                print("\u{8} \u{8}", terminator: "")
            }
        case .enter:
            print()
            return text
        case .escape:
            print()
            return nil
        case .eof:
            exit(0)
        case .up, .down, .ignored:
            break
        }
    }
}

// MARK: - Menus

struct MenuItem {
    let key: Character
    let label: String
    var detail: String? = nil
}

func printMenu(_ items: [MenuItem], indent: String = "    ") {
    let width = (items.map(\.label.count).max() ?? 0) + 3
    for item in items {
        var line = indent + Style.key(String(item.key)) + "  " + pad(item.label, width)
        if let detail = item.detail { line += Style.dim(detail) }
        print(line)
    }
}

/// Prints a menu and waits for one of its keys.
func choose(_ items: [MenuItem], escapeKey: Character? = nil, enterKey: Character? = nil) -> Character {
    printMenu(items)
    print()
    print(Style.dim("    Press a number"), terminator: "")
    let key = waitForKey(Set(items.map(\.key)), escapeKey: escapeKey, enterKey: enterKey)
    print()
    return key
}
