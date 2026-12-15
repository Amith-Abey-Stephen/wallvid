import Foundation

// Interactive terminal UI: plain prompts on stdin/stdout, no raw mode, no dependencies.

// MARK: - Prompt helpers

/// Reads one line. Ctrl+D (EOF) cancels the whole wizard.
private func readAnswer(_ prompt: String) -> String {
    print(prompt, terminator: "")
    fflush(stdout)
    guard let line = readLine() else {
        print("\ncancelled")
        exit(130)
    }
    return line.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func askYesNo(_ question: String, default defaultYes: Bool) -> Bool {
    let hint = defaultYes ? "[Y/n]" : "[y/N]"
    while true {
        switch readAnswer("\(question) \(hint) ").lowercased() {
        case "": return defaultYes
        case "y", "yes": return true
        case "n", "no": return false
        default: print("  please answer y or n")
        }
    }
}

/// Numbered choice. Returns the 0-based index. Empty answer picks `defaultIndex`.
private func askChoice(_ question: String, _ options: [String], default defaultIndex: Int = 0) -> Int {
    print(question)
    for (i, option) in options.enumerated() {
        print("  \(i + 1)) \(option)\(i == defaultIndex ? "  (default)" : "")")
    }
    while true {
        let answer = readAnswer("choose 1-\(options.count) [\(defaultIndex + 1)]: ")
        if answer.isEmpty { return defaultIndex }
        if let n = Int(answer), (1...options.count).contains(n) { return n - 1 }
        print("  please enter a number from 1 to \(options.count)")
    }
}

/// A path typed or dragged in from Finder: strips quotes and backslash escapes.
private func cleanPath(_ raw: String) -> String {
    var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if path.count >= 2, let first = path.first, let last = path.last,
       (first == "'" && last == "'") || (first == "\"" && last == "\"") {
        path = String(path.dropFirst().dropLast())
    } else {
        var unescaped = ""
        var escaping = false
        for ch in path {
            if escaping { unescaped.append(ch); escaping = false }
            else if ch == "\\" { escaping = true }
            else { unescaped.append(ch) }
        }
        path = unescaped
    }
    return path
}

/// "300", "30s", "5m", "1h" -> seconds.
private func parseDuration(_ text: String) -> TimeInterval? {
    let t = text.lowercased().replacingOccurrences(of: " ", with: "")
    let units: [(String, Double)] = [("h", 3600), ("m", 60), ("s", 1)]
    for (suffix, factor) in units where t.hasSuffix(suffix) {
        guard let n = Double(t.dropLast()), n > 0 else { return nil }
        return n * factor
    }
    guard let n = Double(t), n > 0 else { return nil }
    return n
}

private func describeInterval(_ seconds: TimeInterval) -> String {
    let s = Int(seconds)
    if s % 3600 == 0 { return "every \(s / 3600)h" }
    if s % 60 == 0 { return "every \(s / 60)m" }
    return "every \(s)s"
}

// MARK: - Setup wizard

func runSetupWizard() {
    let saved = SavedConfig.load()
    print("wallvid setup — press Enter to accept the [default], Ctrl+D to cancel\n")
    var step = 0
    func next() -> String { step += 1; return "\(step)." }

    // 1. Location
    var options: PlayOptions
    var videos: [URL]
    let locationStep = next()
    while true {
        let suggestion = saved?.path ?? (NSHomeDirectory() as NSString).appendingPathComponent("Movies")
        let raw = readAnswer("\(locationStep) Video folder or file (you can drag it in from Finder)\n   [\(suggestion)]: ")
        let path = absolutePath(raw.isEmpty ? suggestion : cleanPath(raw))
        let all = loadVideos(from: path, includeDuplicates: true)
        if all.isEmpty {
            print("   no .mp4/.mov/.m4v videos found at \(path); try another location\n")
            continue
        }
        options = PlayOptions(path: path)
        videos = all
        break
    }
    let deduped = loadVideos(from: options.path, includeDuplicates: false)
    print("   found \(videos.count) video(s)")
    for url in videos.prefix(8) { print("     - \(url.lastPathComponent)") }
    if videos.count > 8 { print("     ... and \(videos.count - 8) more") }
    print()

    // 2. Duplicates (only when there are *_optimized copies)
    let skipped = videos.count - deduped.count
    if skipped > 0 {
        options.includeDuplicates = askYesNo(
            "\(next()) \(skipped) video(s) also have an _optimized copy. Play the originals too?",
            default: saved?.includeDuplicates ?? false)
        print()
    }
    let playlistCount = options.includeDuplicates ? videos.count : deduped.count

    // 3. Switching (only with more than one video)
    if playlistCount > 1 {
        let hadTimer = (saved?.interval ?? 0) > 0
        let choice = askChoice("\(next()) When should it switch to the next video?",
                               ["when each video ends", "on a timer"], default: hadTimer ? 1 : 0)
        if choice == 1 {
            let suggestion = hadTimer ? Int(saved!.interval) : 300
            while true {
                let raw = readAnswer("   switch every (e.g. 30s, 5m, 1h) [\(suggestion)s]: ")
                if raw.isEmpty { options.interval = TimeInterval(suggestion); break }
                if let seconds = parseDuration(raw) { options.interval = seconds; break }
                print("   please enter a time like 30s, 5m or 1h")
            }
        }
        print()
    }

    // 4. Low Power Mode
    options.allowLowPower = !askYesNo(
        "\(next()) Pause while Low Power Mode is on, to save battery?",
        default: !(saved?.allowLowPower ?? false))
    print()

    // 5. Login
    let wantLogin = askYesNo("\(next()) Start the wallpaper automatically when you log in?", default: LoginItem.isEnabled)
    print()

    // Summary
    print("summary")
    print("  videos:     \(playlistCount) from \(options.path)")
    if playlistCount > 1 {
        print("  switching:  \(options.interval > 0 ? describeInterval(options.interval) : "when each video ends")")
    }
    print("  low power:  \(options.allowLowPower ? "keeps playing" : "pauses")")
    print("  at login:   \(wantLogin ? "starts automatically" : "off")")
    let command = (["wallvid set", "\"\(options.path)\""]
        + (options.interval > 0 ? ["--interval", String(Int(options.interval))] : [])
        + (options.includeDuplicates ? ["--all"] : [])
        + (options.allowLowPower ? ["--allow-low-power"] : [])).joined(separator: " ")
    print("  same as:    \(command)\(wantLogin ? " && wallvid login on" : "")")
    print()

    guard askYesNo("Start now?", default: true) else {
        print("nothing changed")
        return
    }
    startPlaying(options)
    if wantLogin {
        cmdLogin(["on"]) // also refreshes the program path
    } else if LoginItem.isEnabled {
        cmdLogin(["off"])
    }
    print("\nrun `wallvid` again for the control menu, or `wallvid help` for all commands")
}

// MARK: - Control menu (agent already running)

func runControlMenu() {
    guard let s = try? sendRequest(Request(command: "status")).status else {
        runSetupWizard()
        return
    }
    var line = "wallvid is running"
    if let current = s.current { line += " — [\(s.index + 1)/\(s.count)] \(current)" }
    print(line)
    if s.state == "paused", let reason = s.reason {
        print("paused (\(reason))")
    } else {
        print(s.state)
    }
    print()

    let userPaused = s.reason == "paused by user"
    var actions: [(String, () -> Void)] = []
    actions.append(userPaused ? ("resume", { cmdSimple("resume") }) : ("pause", { cmdSimple("pause") }))
    if s.count > 1 { actions.append(("next video", { cmdSimple("next") })) }
    actions.append(("change folder or options (setup)", { runSetupWizard() }))
    actions.append(LoginItem.isEnabled
        ? ("turn off launch at login", { cmdLogin(["off"]) })
        : ("start at login", { cmdLogin(["on"]) }))
    actions.append(("stop the wallpaper", { cmdSimple("stop") }))
    actions.append(("quit this menu", {}))

    let index = askChoice("What would you like to do?", actions.map(\.0), default: actions.count - 1)
    print()
    actions[index].1()
}
