import AppKit
import UniformTypeIdentifiers

// The interactive side of wallvid: a home screen that stays open until you quit,
// a guided setup, and pickers for the folder, the videos and the timing.

// MARK: - Entry points

/// Plain `wallvid` in a terminal.
func runHome() {
    TUI.begin()
    if !isRunning(fetchStatus()) && SavedConfig.load() == nil {
        // First time: go straight to the guided setup.
        guard runSetup(firstRun: true) == .openMenu else { return leave() }
    }
    homeLoop()
}

/// `wallvid setup`
func runSetupCommand() {
    TUI.begin()
    guard runSetup(firstRun: false) == .openMenu else { return leave() }
    homeLoop()
}

// MARK: - Home

private func homeLoop() {
    var flash: String?
    while true {
        let status = fetchStatus()
        TUI.clear()
        printBanner()
        print("  " + statusHeadline(status))
        if let s = status, isRunning(s) {
            for line in statusDetails(s) { print("    " + Style.dim(line)) }
        }
        print()
        if let message = flash {
            print("  " + message)
            print()
            flash = nil
        }

        if let s = status, isRunning(s) {
            let userPaused = s.reason == "paused by user"
            var actions: [Action] = [
                Action(userPaused ? "Resume" : "Pause") { perform(userPaused ? "resume" : "pause").message },
            ]
            if s.count > 1 { actions.append(Action("Next video") { perform("next").message }) }
            actions.append(Action("Choose videos", "pick which ones play", run: chooseVideos))
            actions.append(Action("Change folder", run: changeFolder))
            actions.append(Action("Options", "timing, Low Power Mode, start at login", run: optionsScreen))
            actions.append(Action("Stop wallpaper") { perform("stop").message })

            guard let action = chooseAction(actions, zero: MenuItem(key: "0", label: "Quit", detail: "the wallpaper keeps playing"))
            else { return leave() }
            flash = action.run()
        } else {
            let saved = SavedConfig.load()
            var quitRequested = false
            var actions: [Action] = []
            if let saved {
                actions.append(Action("Start wallpaper", displayPath(saved.path)) {
                    apply(saved.options, success: "Your wallpaper is playing again.")
                })
            }
            actions.append(Action(saved == nil ? "Set up wallpaper" : "Set up something new") {
                quitRequested = runSetup(firstRun: false) == .quit
                return nil
            })
            actions.append(Action("Help", "all commands") { showHelp(); return nil })

            guard let action = chooseAction(actions, zero: MenuItem(key: "0", label: "Quit")) else { return leave() }
            flash = action.run()
            if quitRequested { return leave() }
        }
    }
}

/// Leaves the full-screen session and prints a one-line summary in the normal terminal.
private func leave() {
    TUI.end()
    let status = fetchStatus()
    print(statusHeadline(status))
    print(Style.dim(isRunning(status)
        ? "  Type wallvid anytime to pause, skip or change it."
        : "  Type wallvid to start it."))
}

/// A numbered menu entry with what it does.
private struct Action {
    let label: String
    let detail: String?
    let run: () -> String?
    init(_ label: String, _ detail: String? = nil, run: @escaping () -> String?) {
        self.label = label
        self.detail = detail
        self.run = run
    }
}

/// Numbers the actions 1, 2, 3… and adds `zero` as 0. Returns nil when 0 (or Esc) is chosen.
private func chooseAction(_ actions: [Action], zero: MenuItem) -> Action? {
    var items = actions.enumerated().map { MenuItem(key: Character(String($0.offset + 1)), label: $0.element.label, detail: $0.element.detail) }
    items.append(zero)
    let key = choose(items, escapeKey: "0")
    guard key != "0", let n = Int(String(key)) else { return nil }
    return actions[n - 1]
}

private func showHelp() {
    TUI.clear()
    print(usage)
    print(Style.dim("  Press any key to go back"), terminator: "")
    _ = readKey()
}

// MARK: - Setup

private enum SetupResult { case openMenu, quit, cancelled }

private func runSetup(firstRun: Bool) -> SetupResult {
    let previous = currentOptions()
    var step = 0
    func title(_ text: String) -> String { step += 1; return "Setup · Step \(step): \(text)" }

    if firstRun {
        TUI.clear()
        printBanner()
        print("  " + Style.bold("Welcome!") + " Let's turn your videos into your desktop wallpaper.")
        print("  It takes about 30 seconds.")
        print()
        print(Style.dim("    Press Enter to start, or 0 to quit"), terminator: "")
        // No Escape here: stray escape codes (e.g. from a paste) must not quit before setup starts.
        guard waitForKey(["0", "q"], enterKey: "\n") == "\n" else { return .quit }
    }

    // Folder
    guard let path = pickFolder(title: title("your videos"), current: previous?.path) else { return .cancelled }
    var options = PlayOptions(path: path, interval: previous?.interval ?? 0,
                              allowLowPower: previous?.allowLowPower ?? false)
    let available = loadVideos(from: path, includeDuplicates: false)

    // Which videos
    var chosenCount = available.count
    if available.count > 1 {
        switch pickVideos(title: title("choose videos"), path: path, current: nil) {
        case .cancelled: return .cancelled
        case .all: options.files = nil
        case .some(let names): options.files = names; chosenCount = names.count
        }
    }

    // Timing
    if chosenCount > 1 {
        guard let interval = askTiming(title: title("timing"), current: options.interval) else { return .cancelled }
        options.interval = interval
    } else {
        options.interval = 0
    }

    // Low Power Mode: only worth asking about when it's on right now.
    if ProcessInfo.processInfo.isLowPowerModeEnabled {
        TUI.clear()
        header(title("Low Power Mode"))
        print("  Your Mac is in Low Power Mode right now. To save battery,")
        print("  wallvid normally pauses the wallpaper in Low Power Mode.")
        print()
        let key = choose([
            MenuItem(key: "1", label: "Play anyway"),
            MenuItem(key: "2", label: "Pause to save battery", detail: "recommended on battery"),
            MenuItem(key: "0", label: "Cancel setup"),
        ], escapeKey: "0")
        if key == "0" { return .cancelled }
        options.allowLowPower = key == "1"
    }

    // Login
    TUI.clear()
    header(title("start with your Mac"))
    print("  Should the wallpaper start by itself every time you log in?")
    print()
    let loginKey = choose([
        MenuItem(key: "1", label: "Yes, start automatically"),
        MenuItem(key: "2", label: "No, I'll start it myself"),
        MenuItem(key: "0", label: "Cancel setup"),
    ], escapeKey: "0")
    if loginKey == "0" { return .cancelled }

    // Start
    TUI.clear()
    printBanner()
    print("  Starting your wallpaper…")
    let status: AgentStatus?
    do {
        status = try applyOptions(options)
        try setLogin(loginKey == "1")
    } catch {
        print()
        print("  " + Style.red("✗ ") + "\(error)")
        print()
        print(Style.dim("    Press any key to go back"), terminator: "")
        _ = readKey()
        return .cancelled
    }

    TUI.clear()
    printBanner()
    print("  " + Style.green("✓") + " " + Style.bold("All set! Your wallpaper is playing."))
    print()
    let name = status?.current.map(displayName) ?? "your video"
    let count = status?.count ?? chosenCount
    print("    " + Style.green("▶") + "  \(name)" + Style.dim(count > 1 ? "  ·  \(count) videos, \(switchingText(options.interval))" : ""))
    print("    " + Style.cyan("⌂") + "  from \(displayPath(path))")
    if loginKey == "1" { print("    " + Style.cyan("↻") + "  starts automatically when you log in") }
    if options.allowLowPower { print("    " + Style.cyan("⚡") + "  keeps playing in Low Power Mode") }
    print()
    print("  Type " + Style.bold("wallvid") + " anytime to pause, skip or change it.")
    print("  You can close this window; the wallpaper keeps playing.")
    print()
    print(Style.dim("    Press Enter for the menu, or 0 to quit"), terminator: "")
    return waitForKey(["0", "q"], enterKey: "\n") == "\n" ? .openMenu : .quit
}

private func header(_ title: String) {
    print()
    print("  " + Style.bold(Style.cyan("wallvid")) + Style.dim("  ›  ") + Style.bold(title))
    print("  " + Style.dim(String(repeating: "─", count: min(60, terminalWidth() - 4))))
    print()
}

// MARK: - Menu actions (wallpaper running)

private func chooseVideos() -> String? {
    guard let options = currentOptions() else { return nil }
    if loadVideos(from: options.path, includeDuplicates: options.includeDuplicates).count < 2 {
        return "There's only one video here. Use " + Style.bold("Change folder") + " to pick a different one."
    }
    switch pickVideos(title: "Choose videos", path: options.path, current: options.files) {
    case .cancelled: return nil
    case .all:
        var updated = options
        updated.files = nil
        return apply(updated, success: "Playing all videos in the folder.")
    case .some(let names):
        var updated = options
        updated.files = names
        return apply(updated, success: "Playing \(names.count) chosen video\(names.count == 1 ? "" : "s").")
    }
}

private func changeFolder() -> String? {
    let options = currentOptions()
    guard let path = pickFolder(title: "Change folder", current: options?.path) else { return nil }
    var updated = options ?? PlayOptions(path: path)
    updated.path = path
    updated.files = nil
    let count = loadVideos(from: path, includeDuplicates: updated.includeDuplicates).count
    return apply(updated, success: "Now playing \(count) video\(count == 1 ? "" : "s") from \(displayPath(path)).")
}

private func optionsScreen() -> String? {
    var note: String?
    while true {
        guard var options = currentOptions() else { return nil }
        TUI.clear()
        header("Options")
        if let message = note {
            print("  " + message)
            print()
            note = nil
        }
        let key = choose([
            MenuItem(key: "1", label: "Change videos", detail: options.interval > 0
                ? "every \(humanDuration(options.interval))" : "when each video ends"),
            MenuItem(key: "2", label: "In Low Power Mode", detail: options.allowLowPower ? "keep playing" : "pause to save battery"),
            MenuItem(key: "3", label: "Start at login", detail: LoginItem.isEnabled ? "on" : "off"),
            MenuItem(key: "0", label: "Back"),
        ], escapeKey: "0")

        switch key {
        case "1":
            if let interval = askTiming(title: "Options › Timing", current: options.interval) {
                options.interval = interval
                note = apply(options, success: "Videos now " + switchingText(interval).replacingOccurrences(of: "changes", with: "change") + ".")
            }
        case "2":
            options.allowLowPower.toggle()
            note = apply(options, success: options.allowLowPower
                ? "It now keeps playing in Low Power Mode."
                : "It now pauses in Low Power Mode to save battery.")
        case "3":
            let turnOn = !LoginItem.isEnabled
            do {
                try setLogin(turnOn)
                note = Style.green("✓ ") + (turnOn ? "It will start automatically when you log in." : "It won't start at login anymore.")
            } catch {
                note = Style.red("✗ ") + "\(error)"
            }
        default:
            return nil
        }
    }
}

/// Applies options and returns a ✓/✗ line for the screen.
private func apply(_ options: PlayOptions, success: String) -> String {
    do {
        _ = try applyOptions(options)
        return Style.green("✓ ") + success
    } catch {
        return Style.red("✗ ") + "\(error)"
    }
}

/// What's playing now (from the agent), falling back to the saved settings.
private func currentOptions() -> PlayOptions? {
    let saved = SavedConfig.load()
    guard let s = fetchStatus(), isRunning(s), let source = s.source else { return saved?.options }
    return PlayOptions(path: source, interval: s.interval, includeDuplicates: s.includeDuplicates,
                       allowLowPower: s.allowLowPower, files: saved?.path == source ? saved?.files : nil)
}

// MARK: - Folder picker

private func pickFolder(title: String, current: String?) -> String? {
    var message: String?
    while true {
        TUI.clear()
        header(title)
        print("  Where are your videos?")
        print()

        var items = [MenuItem(key: "1", label: "Browse in Finder…", detail: "opens a window to pick a folder")]
        var shortcuts: [Character: String] = [:]
        for (name, path) in folderSuggestions(current: current) {
            let count = loadVideos(from: path, includeDuplicates: false).count
            guard count > 0, items.count < 8 else { continue }
            let key = Character(String(items.count + 1))
            shortcuts[key] = path
            items.append(MenuItem(key: key, label: name, detail: "\(displayPath(path))  ·  \(count) video\(count == 1 ? "" : "s")"))
        }
        let typeKey = Character(String(items.count + 1))
        items.append(MenuItem(key: typeKey, label: "Type or paste a path"))
        items.append(MenuItem(key: "0", label: "Back"))
        printMenu(items)
        print()
        print(Style.dim("  Tip: you can also drag a folder from Finder into this window."))
        print(Style.dim("  To copy a folder's path: right-click it in Finder, hold the Option (⌥) key,"))
        print(Style.dim("  and choose “Copy … as Pathname”. Then press \(typeKey) and paste it."))
        if let message {
            print()
            print("  " + message)
        }
        print()
        print(Style.dim("    Press a number"), terminator: "")

        var raw: String?
        switch readKey() {
        case .char(let c) where "/~'\"".contains(c):
            // A path being dragged in or pasted.
            print("\n")
            raw = readText("  Path: ", initial: String(c))
        case .char(let c):
            let key = Character(c.lowercased())
            if key == "0" { return nil }
            if key == "1" {
                print("\n\n  Opening a Finder window…")
                raw = browseInFinder(startAt: current)
                if raw == nil { message = Style.dim("No folder picked."); continue }
            } else if key == typeKey {
                print("\n")
                raw = readText("  Path (Esc to go back): ")
            } else if let path = shortcuts[key] {
                raw = path
            }
        case .escape:
            return nil
        case .eof:
            exit(0)
        default:
            break
        }

        guard let input = raw?.trimmingCharacters(in: .whitespaces), !input.isEmpty else { continue }
        let path = absolutePath(cleanPath(input))
        if loadVideos(from: path, includeDuplicates: false).isEmpty {
            message = Style.red("✗ ") + "No videos found in \(displayPath(path)). wallvid plays .mp4, .mov and .m4v files."
            continue
        }
        return path
    }
}

private func folderSuggestions(current: String?) -> [(String, String)] {
    let home = NSHomeDirectory() as NSString
    var list: [(String, String)] = []
    if let current { list.append(("Current folder", current)) }
    for name in ["Movies", "Downloads", "Desktop", "Documents"] {
        let path = home.appendingPathComponent(name)
        if path != current { list.append((name, path)) }
    }
    return list
}

/// The standard macOS open dialog, shown from the terminal.
private func browseInFinder(startAt: String?) -> String? {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let terminalApp = NSWorkspace.shared.frontmostApplication

    let panel = NSOpenPanel()
    panel.title = "Choose your videos"
    panel.message = "Pick a folder of videos (or a single video) for your wallpaper."
    panel.prompt = "Use for Wallpaper"
    panel.canChooseDirectories = true
    panel.canChooseFiles = true
    panel.allowsMultipleSelection = false
    panel.allowedContentTypes = [.movie]
    if let startAt {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: startAt, isDirectory: &isDir)
        panel.directoryURL = URL(fileURLWithPath: isDir.boolValue ? startAt : (startAt as NSString).deletingLastPathComponent)
    }
    app.activate(ignoringOtherApps: true)
    let response = panel.runModal()
    terminalApp?.activate()
    return response == .OK ? panel.url?.path : nil
}

/// A path typed or dragged in from Finder: strips quotes and backslash escapes.
private func cleanPath(_ raw: String) -> String {
    let path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if path.count >= 2, let first = path.first, let last = path.last,
       (first == "'" && last == "'") || (first == "\"" && last == "\"") {
        return String(path.dropFirst().dropLast())
    }
    var unescaped = ""
    var escaping = false
    for ch in path {
        if escaping { unescaped.append(ch); escaping = false }
        else if ch == "\\" { escaping = true }
        else { unescaped.append(ch) }
    }
    return unescaped
}

// MARK: - Video picker

private enum VideoPick { case all, some([String]), cancelled }

private func pickVideos(title: String, path: String, current: [String]?) -> VideoPick {
    let names = loadVideos(from: path, includeDuplicates: false).map(\.lastPathComponent)
    var on = Set(current ?? names).intersection(names)
    if on.isEmpty { on = Set(names) }
    let typed = names.count > 9 // more than 9: type numbers instead of single keys
    var message: String?

    func toggle(_ name: String) {
        if on.contains(name) { on.remove(name) } else { on.insert(name) }
    }

    while true {
        TUI.clear()
        header(title)
        print("  Choose which videos play. " + Style.dim("(\(on.count) of \(names.count) on)"))
        print()
        for (i, name) in names.enumerated() {
            let box = on.contains(name) ? Style.green("[✓]") : Style.dim("[ ]")
            let number = pad("\(i + 1)", String(names.count).count)
            print("    \(box)  \(Style.bold(number))  \(displayName(name))")
        }
        print()
        if typed {
            print(Style.dim("    t  type numbers to turn videos on/off (e.g. 2 5 7)"))
        } else {
            print(Style.dim("    1–\(names.count)  turn a video on/off"))
        }
        print(Style.dim("    a  all on     Enter  done     Esc  back"))
        if let message {
            print()
            print("  " + message)
        }
        print()
        print(Style.dim("    Press a key"), terminator: "")
        message = nil

        switch readKey() {
        case .enter:
            if on.isEmpty { message = Style.red("✗ ") + "Choose at least one video."; continue }
            if on.count == names.count { return .all }
            return .some(names.filter { on.contains($0) })
        case .escape:
            return .cancelled
        case .eof:
            exit(0)
        case .char(let c):
            if c == "a" || c == "A" {
                on = Set(names)
            } else if !typed, let n = Int(String(c)), (1...names.count).contains(n) {
                toggle(names[n - 1])
            } else if typed, c == "t" || c == "T" {
                print("\n")
                for part in (readText("  Numbers: ") ?? "").split(whereSeparator: { $0 == " " || $0 == "," }) {
                    if let n = Int(part), (1...names.count).contains(n) { toggle(names[n - 1]) }
                }
            }
        default:
            break
        }
    }
}

// MARK: - Timing

private func askTiming(title: String, current: TimeInterval) -> TimeInterval? {
    var message: String?
    let presets: [(Character, String, TimeInterval)] = [
        ("1", "When each video ends", 0),
        ("2", "Every 5 minutes", 300),
        ("3", "Every 15 minutes", 900),
        ("4", "Every hour", 3600),
        ("5", "Every day", 86400),
    ]
    while true {
        TUI.clear()
        header(title)
        print("  How often should the video change?")
        print()
        if let message {
            print("  " + message)
            print()
        }
        var items = presets.map { MenuItem(key: $0.0, label: $0.1, detail: $0.2 == current ? "current" : nil) }
        let isCustom = !presets.contains { $0.2 == current }
        items.append(MenuItem(key: "6", label: "Custom…", detail: isCustom
            ? "current: every \(humanDuration(current))" : "for example 30s, 10m or 2h"))
        items.append(MenuItem(key: "0", label: "Back"))
        let key = choose(items, escapeKey: "0")
        if key == "0" { return nil }
        if let preset = presets.first(where: { $0.0 == key }) { return preset.2 }

        print()
        guard let text = readText("  Change every (30s, 10m, 2h; a plain number means minutes): ") else { continue }
        if let seconds = parseDuration(text) { return seconds }
        message = Style.red("✗ ") + "“\(text)” isn't a time wallvid understands. Try 30s, 10m or 2h."
    }
}

/// "30s", "10m", "2h", or a plain number of minutes.
private func parseDuration(_ text: String) -> TimeInterval? {
    let t = text.lowercased().replacingOccurrences(of: " ", with: "")
    let units: [(String, Double)] = [("hours", 3600), ("hour", 3600), ("h", 3600),
                                     ("min", 60), ("m", 60), ("sec", 1), ("s", 1)]
    for (suffix, factor) in units where t.hasSuffix(suffix) {
        guard let n = Double(t.dropLast(suffix.count)), n > 0 else { return nil }
        return max(5, n * factor)
    }
    guard let minutes = Double(t), minutes > 0 else { return nil }
    return minutes * 60
}
