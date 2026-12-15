import AppKit
import UniformTypeIdentifiers

// The interactive side of wallvid: a home screen that stays open until you quit,
// a guided setup, and pickers for the folder, the videos and the timing.

// MARK: - Entry points

/// Plain `wallvid` in a terminal.
func runHome() {
    TUI.begin()
    if !isRunning(fetchStatus()) && SavedConfig.load() == nil {
        // First time: straight into the guided setup, then back to the normal terminal.
        return finishSetup(runSetup(firstRun: true))
    }
    homeLoop()
}

/// `wallvid setup`
func runSetupCommand() {
    TUI.begin()
    finishSetup(runSetup(firstRun: false))
}

/// Ends a stand-alone setup: leaves the full screen and prints the result where it stays visible.
private func finishSetup(_ result: SetupResult) {
    guard case .done(let summary) = result else { return leave() }
    TUI.end()
    printBanner()
    for line in summary { print(line) }
    print()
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
            actions.append(Action("Help", "commands and tips") { showHelp(); return nil })

            guard let action = chooseAction(actions, zero: MenuItem(key: "0", label: "Quit", detail: "the wallpaper keeps playing"))
            else { return leave() }
            flash = action.run()
        } else {
            let saved = SavedConfig.load()
            var actions: [Action] = []
            if let saved {
                actions.append(Action("Start wallpaper", displayPath(saved.path)) {
                    apply(saved.options, success: "Your wallpaper is playing again.")
                })
            }
            actions.append(Action(saved == nil ? "Set up wallpaper" : "Set up something new") {
                if case .done(let summary) = runSetup(firstRun: false) {
                    TUI.clear()
                    printBanner()
                    for line in summary { print(line) }
                    print()
                    print(Style.dim("    Press any key to go back to the menu"), terminator: "")
                    _ = readKey()
                }
                return nil
            })
            actions.append(Action("Help", "commands and tips") { showHelp(); return nil })

            guard let action = chooseAction(actions, zero: MenuItem(key: "0", label: "Quit")) else { return leave() }
            flash = action.run()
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
    header("Help")
    print(quickHelp(inMenu: true))
    print()
    print(Style.dim("    Press any key to go back"), terminator: "")
    _ = readKey()
}

// MARK: - Setup

private enum SetupResult { case done([String]), cancelled }

private func runSetup(firstRun: Bool) -> SetupResult {
    let previous = currentOptions()
    var step = 0
    func title(_ text: String) -> String { step += 1; return "Setup · Step \(step): \(text)" }

    // Folder (the first screen also says hello)
    guard let path = pickFolder(title: title("your videos"), current: previous?.path,
                                welcome: firstRun, backLabel: firstRun ? "Quit" : "Cancel setup") else { return .cancelled }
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

    let name = status?.current.map(displayName) ?? "your video"
    let count = status?.count ?? chosenCount
    var summary = [
        "  " + Style.green("✓") + " " + Style.bold("All set! Your wallpaper is playing."),
        "",
        "    " + Style.green("▶") + "  \(name)" + Style.dim(count > 1 ? "  ·  \(count) videos, \(switchingText(options.interval))" : ""),
        "    " + Style.cyan("⌂") + "  from \(displayPath(path))",
    ]
    if loginKey == "1" { summary.append("    " + Style.cyan("↻") + "  starts automatically when you log in") }
    if options.allowLowPower { summary.append("    " + Style.cyan("⚡") + "  keeps playing in Low Power Mode") }
    summary += [
        "",
        "  " + Style.dim(String(repeating: "─", count: min(60, terminalWidth() - 4))),
        "  You can close this window; the wallpaper keeps playing.",
        "  Type " + Style.bold(Style.cyan("wallvid")) + " anytime to pause, skip or change it.",
    ]
    return .done(summary)
}

/// A boxed title bar:  ╭───╮ │ wallvid › Title │ ╰───╯
private func header(_ title: String) {
    let inner = max(20, min(62, terminalWidth() - 6))
    let plain = "  wallvid  ›  " + title
    let gap = String(repeating: " ", count: max(1, inner - plain.count))
    print()
    print("  " + Style.dim("╭" + String(repeating: "─", count: inner) + "╮"))
    print("  " + Style.dim("│") + "  " + Style.bold(Style.cyan("wallvid")) + Style.dim("  ›  ") + Style.bold(title) + gap + Style.dim("│"))
    print("  " + Style.dim("╰" + String(repeating: "─", count: inner) + "╯"))
    print()
}

/// A dim divider line, optionally with a label:  ── Tip ──────
private func divider(_ label: String? = nil) {
    let width = max(20, min(64, terminalWidth() - 4))
    guard let label else { print("  " + Style.dim(String(repeating: "─", count: width))); return }
    print("  " + Style.dim("── ") + Style.bold(label) + Style.dim(" " + String(repeating: "─", count: max(2, width - label.count - 4))))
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

private func pickFolder(title: String, current: String?, welcome: Bool = false, backLabel: String = "Back") -> String? {
    var message: String?
    while true {
        TUI.clear()
        if welcome {
            printBanner(compact: terminalHeight() < 36)
            print("  " + Style.bold("Welcome!") + " Let's turn your videos into your desktop wallpaper.")
            print("  " + Style.dim("A few quick questions and you're done."))
        }
        header(title)
        print("  " + Style.bold("Which folder has your videos?"))
        print("  " + Style.dim("wallvid plays the .mp4, .mov and .m4v videos inside it."))
        print()

        var items = [MenuItem(key: "1", label: "Choose a folder…", detail: "opens a Finder window")]
        var shortcuts: [Character: String] = [:]
        for (name, path) in folderSuggestions(current: current) {
            let count = loadVideos(from: path, includeDuplicates: false).count
            guard count > 0, items.count < 8 else { continue }
            let key = Character(String(items.count + 1))
            shortcuts[key] = path
            items.append(MenuItem(key: key, label: name == "Current folder" ? "Keep current folder" : "Use \(name)", detail: "\(count) video\(count == 1 ? "" : "s") in \(displayPath(path))"))
        }
        let typeKey = Character(String(items.count + 1))
        items.append(MenuItem(key: typeKey, label: "Paste a folder path"))
        items.append(MenuItem(key: "0", label: backLabel))
        printMenu(items)
        print()
        divider("Tip")
        print("  Drag a folder from Finder into this window to use it.")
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
                print("\n\n  Opening a Finder window… pick your folder there.")
                raw = browseInFinder(startAt: current)
                if raw == nil { message = Style.yellow("No folder chosen.") + " Pick an option below, or try again."; continue }
            } else if key == typeKey {
                print("\n")
                print(Style.dim("  Paste the path and press return (esc to go back)."))
                print(Style.dim("  To copy one: right-click a folder in Finder, hold ⌥ Option, choose “Copy … as Pathname”."))
                print()
                raw = readText("  Folder: ")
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
    let picked = response == .OK ? panel.url?.path : nil
    panel.orderOut(nil)

    // Hand the keyboard back to the terminal. Without this wallvid stays the active app while it
    // waits for keys: the cursor spins and key presses never reach the terminal.
    app.setActivationPolicy(.prohibited)
    if let terminalApp {
        app.yieldActivation(to: terminalApp)
        terminalApp.activate()
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.25)) // let the switch happen
    tcflush(STDIN_FILENO, TCIFLUSH) // drop anything typed while the window was open
    return picked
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
    var cursor = 0

    func toggle(_ name: String) {
        if on.contains(name) { on.remove(name) } else { on.insert(name) }
    }

    while true {
        TUI.clear()
        header(title)
        print("  " + Style.bold("Which videos should play?") + Style.dim("   \(on.count) of \(names.count) on"))
        print()
        for (i, name) in names.enumerated() {
            let selected = i == cursor
            let box = on.contains(name) ? Style.green("[✓]") : Style.dim("[ ]")
            let number = pad("\(i + 1)", String(names.count).count)
            let label = selected ? Style.bold(Style.cyan(displayName(name))) : displayName(name)
            let pointer = selected ? Style.cyan("›") : " "
            print("  \(pointer) \(box)  \(Style.dim(number))  \(label)")
        }
        print()
        divider("Keys")
        print("  " + pad("↑ ↓", 8) + "move up and down")
        print("  " + pad("Space", 8) + "tick or untick the highlighted video")
        if typed {
            print("  " + pad("t", 8) + "type numbers to tick or untick " + Style.dim("(e.g. 2 5 7)"))
        } else {
            print("  " + pad("1–\(names.count)", 8) + "tick or untick a video by its number")
        }
        print("  " + pad("a", 8) + "tick all")
        print("  " + pad("return", 8) + Style.bold("continue") + Style.dim("      esc  go back"))
        if let message {
            print()
            print("  " + message)
        }
        print()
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
        case .up:
            cursor = (cursor - 1 + names.count) % names.count
        case .down:
            cursor = (cursor + 1) % names.count
        case .char(let c):
            if c == " " {
                toggle(names[cursor])
            } else if c == "a" || c == "A" {
                on = Set(names)
            } else if !typed, let n = Int(String(c)), (1...names.count).contains(n) {
                toggle(names[n - 1])
                cursor = n - 1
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
