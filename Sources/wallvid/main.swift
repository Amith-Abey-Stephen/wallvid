import AppKit

let version = "0.1.3"

/// The everyday help: short, grouped, in plain words. `wallvid help all` has everything.
func quickHelp(inMenu: Bool = false) -> String {
    func section(_ title: String) -> String { "  " + Style.bold(Style.cyan(title)) }
    func row(_ command: String, _ what: String) -> String {
        "    " + Style.bold(pad(command, 22)) + what
    }
    var lines: [String] = []
    if inMenu {
        lines += ["  You're in the menu now. These also work from any Terminal window.", ""]
    } else {
        lines += ["", "  " + Style.bold("wallvid") + Style.dim(" \(version) · video wallpaper for your Mac"), ""]
        lines += [section("Start here"),
                  row("wallvid", "open the menu (the first time, a short setup)"), ""]
    }
    lines += [
        section("Quick commands"),
        row("wallvid pause", "pause the wallpaper"),
        row("wallvid resume", "play it again"),
        row("wallvid next", "skip to the next video"),
        row("wallvid status", "what's playing, or why it's paused"),
        row("wallvid stop", "turn the wallpaper off"),
        row("wallvid set <folder>", "play a different folder"),
        row("wallvid login on|off", "start with your Mac, or don't"),
        "",
        section("Good to know"),
        "    • It pauses by itself when windows cover the desktop, the screen is",
        "      locked or asleep, or your Mac is in Low Power Mode.",
        "    • It never keeps your display awake and never goes online.",
        "",
        section("Remove wallvid"),
        "    wallvid login off && wallvid stop && brew uninstall wallvid",
        "",
        Style.dim("  Everything else: wallvid help all  ·  one command: wallvid help <command>"),
    ]
    return lines.joined(separator: "\n")
}

let usage = quickHelp()

/// The full reference, for `wallvid help all`.
let fullReference = """
wallvid \(version) — play a folder of videos as your desktop wallpaper

the easy way:
  wallvid                          open wallvid: a guided setup the first time, then a
                                   menu to pause, skip, choose videos, change folder or
                                   options, and stop (press 0 to close it)

usage: wallvid <command> [options]

commands:
  set <file-or-folder> [options]   start the wallpaper, or switch to a new folder
  pause                            pause playback (stays paused until `resume`)
  resume                           resume playback
  next                             skip to the next video
  status                           show what is playing, and why it's paused
  stop                             quit the agent and remove the wallpaper
  login [on|off]                   start the wallpaper at login (uses the last `set`)
  setup                            run the guided setup again
  agent [<file-or-folder>] [options]
                                   run the agent in this terminal, logging here (for debugging)
  help [all|<command>]             short help, everything, or help for one command
  version                          print the version

options (set, agent):
  --interval <seconds>   switch videos every <seconds> (default: play each video to its end)
  --all                  also play originals that have a *_optimized copy
  --allow-low-power      keep playing in Low Power Mode (default: pause to save battery)

examples:
  wallvid set ~/Movies/Wallpapers
  wallvid set ~/Movies/Wallpapers --interval 300
  wallvid set ~/Movies/clip.mp4 --allow-low-power
  wallvid status

playback pauses by itself when the desktop is covered, the screen is locked or
asleep, you switch user, or Low Power Mode is on.

files:
  ~/Library/Logs/wallvid.log                  agent log (capped at ~2 MB, one backup .1)
  ~/Library/Application Support/wallvid/      saved settings, control socket, lock file
  ~/Library/LaunchAgents/local.wallvid.agent.plist   login item (`wallvid login on`)

uninstall:
  wallvid login off
  wallvid stop
  rm "$(command -v wallvid)"
  rm -rf ~/Library/Application\\ Support/wallvid ~/Library/Logs/wallvid.log*

`wallvid <command> --help` shows help for one command.
"""

let commandHelp: [String: String] = [
    "set": """
    usage: wallvid set <file-or-folder> [--interval <seconds>] [--all] [--allow-low-power]

    Plays the .mp4/.mov/.m4v videos in a folder (sorted by name), or a single video,
    as the desktop wallpaper. Starts the agent in the background if it isn't running;
    otherwise switches the running agent to the new folder and options.

      --interval <seconds>   switch videos every <seconds> (default: play each to its end)
      --all                  also play name.mp4 when name_optimized.mp4 exists
      --allow-low-power      keep playing in Low Power Mode (default: pause)

    examples:
      wallvid set ~/Movies/Wallpapers
      wallvid set ~/Movies/Wallpapers --interval 300 --all
    """,
    "pause": """
    usage: wallvid pause

    Pauses playback. It stays paused (even after unlock or wake) until `wallvid resume`.
    """,
    "resume": """
    usage: wallvid resume

    Undoes `wallvid pause`. If something else still blocks playback (desktop covered,
    Low Power Mode...), it says so and plays as soon as that clears.
    """,
    "next": """
    usage: wallvid next

    Skips to the next video. With --interval, the timer restarts for the new video.
    """,
    "status": """
    usage: wallvid status

    Shows whether the agent is running, the current video, why it's paused,
    and whether launch at login is on.
    Exits 0 when running, 3 when not running.
    """,
    "stop": """
    usage: wallvid stop

    Quits the agent and removes the wallpaper. Nothing keeps running afterwards.
    With `wallvid login on`, it starts again at your next login.
    """,
    "agent": """
    usage: wallvid agent [<file-or-folder>] [--interval <seconds>] [--all] [--allow-low-power]

    Runs the agent in this terminal with logs printed here, for debugging.
    Stop it with Ctrl+C. `wallvid set` starts the same agent in the background.
    """,
    "login": """
    usage: wallvid login [on|off]

    on    start the wallpaper automatically when you log in, playing the folder and
          options from your last `wallvid set`. It also restarts after a crash.
    off   stop starting at login. The wallpaper that's running now keeps running.
    (no argument) show whether it's on.

    `wallvid stop` stops it until your next login; it is not restarted in between.
    """,
    "setup": """
    usage: wallvid setup

    Walks you through choosing a folder (browse in Finder, pick a common folder,
    drag one in or paste a path), which videos play, how often they change, and
    whether wallvid starts at login. Then it starts the wallpaper.

    Plain `wallvid` runs this the first time, and afterwards opens a menu to
    pause, skip, choose videos, change folder or options, and stop.
    """,
    "help": "usage: wallvid help [all|<command>]",
    "version": "usage: wallvid version",
]

func printHelp(_ command: String?) {
    guard let command else { print(usage); return }
    if command == "all" { print(fullReference); return }
    guard let text = commandHelp[command] else { fail("no help for unknown command: \(command)", code: 64) }
    print(text)
}

func fail(_ message: String, code: Int32 = 1) -> Never {
    fputs("wallvid: \(message)\n", stderr)
    exit(code)
}

func parsePlayOptions(_ args: [String]) -> PlayOptions {
    var path: String?
    var options = PlayOptions(path: "")
    var i = 0
    while i < args.count {
        let arg = args[i]
        switch arg {
        case "--all":
            options.includeDuplicates = true
        case "--allow-low-power":
            options.allowLowPower = true
        case "--interval":
            i += 1
            guard i < args.count, let seconds = Double(args[i]), seconds >= 0 else {
                fail("--interval needs a number of seconds", code: 64)
            }
            options.interval = seconds
        default:
            if arg.hasPrefix("-") { fail("unknown option: \(arg)", code: 64) }
            guard path == nil else { fail("unexpected argument: \(arg)", code: 64) }
            path = arg
        }
        i += 1
    }
    guard let path else { fail("missing <file-or-folder>\n\n\(usage)", code: 64) }
    options.path = absolutePath(path)
    return options
}

// MARK: - Client commands

func isAgentRunning() -> Bool {
    (try? sendRequest(Request(command: "ping"), timeoutSeconds: 1))?.ok == true
}

func request(_ req: Request) -> Response {
    do {
        let response = try sendRequest(req)
        if !response.ok { fail(response.message ?? "request failed") }
        return response
    } catch {
        fail("\(error)")
    }
}

/// Launches `wallvid agent` detached from this terminal and waits until it answers.
func spawnAgent() {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0])
    process.arguments = ["agent", "--background"]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice // the agent opens its own log file
    process.standardError = FileHandle.nullDevice
    do {
        try process.run()
    } catch {
        fail("could not start agent: \(error)")
    }

    for _ in 0..<50 {
        if isAgentRunning() { return }
        if !process.isRunning { break }
        usleep(100_000)
    }
    fail("agent did not start; see \(Paths.log)")
}

struct WallvidError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func cmdSet(_ args: [String]) {
    do {
        let status = try applyOptions(parsePlayOptions(args))
        print(statusHeadline(status))
    } catch {
        fail("\(error)")
    }
}

/// Starts the agent if needed, applies the options, and saves them for next time and for login.
@discardableResult
func applyOptions(_ options: PlayOptions) throws -> AgentStatus? {
    guard !loadVideos(from: options.path, includeDuplicates: options.includeDuplicates).isEmpty else {
        throw WallvidError("No videos found in \(displayPath(options.path)). wallvid plays .mp4, .mov and .m4v files.")
    }
    if !isAgentRunning() { spawnAgent() }

    let response = try sendRequest(Request(
        command: "set",
        path: options.path,
        interval: options.interval,
        includeDuplicates: options.includeDuplicates,
        allowLowPower: options.allowLowPower,
        files: options.files))
    guard response.ok else { throw WallvidError(response.message ?? "Couldn't start the wallpaper.") }

    do {
        try SavedConfig(options).save()
    } catch {
        fputs("wallvid: warning: could not save your settings: \(error)\n", stderr)
    }
    return response.status
}

// MARK: - Status in plain words

func fetchStatus() -> AgentStatus? {
    try? sendRequest(Request(command: "status"), timeoutSeconds: 2).status
}

func isRunning(_ status: AgentStatus?) -> Bool {
    guard let status else { return false }
    return status.state != "idle"
}

/// "▶ Playing beach" / "⏸ Paused: windows are covering the desktop" / "○ The wallpaper is off"
func statusHeadline(_ status: AgentStatus?) -> String {
    guard let s = status, isRunning(s) else { return Style.dim("○") + " The wallpaper is off" }
    if s.state == "playing" {
        return Style.green("▶") + " Playing " + Style.bold(s.current.map(displayName) ?? "your video")
    }
    return Style.yellow("⏸") + " Paused: " + friendlyReason(s.reason ?? "")
}

/// Two short lines under the headline.
func statusDetails(_ s: AgentStatus) -> [String] {
    var first = s.state == "paused" ? (s.current.map(displayName) ?? "") + "  ·  " : ""
    if s.count > 1 {
        first += "video \(s.index + 1) of \(s.count)  ·  \(switchingText(s.interval))"
        if s.interval > 0, let next = s.nextSwitchIn {
            let rounded = next >= 60 ? (next / 60).rounded() * 60 : next.rounded()
            first += " (next in \(humanDuration(rounded)))"
        }
    } else {
        first += "1 video, playing on repeat"
    }
    var second = s.source.map { "from \(displayPath($0))" } ?? ""
    if LoginItem.isEnabled { second += "  ·  starts at login" }
    if s.allowLowPower { second += "  ·  plays in Low Power Mode" }
    return [first, second]
}

/// Runs pause/resume/next/stop and describes the result in plain words.
func perform(_ command: String) -> (ok: Bool, message: String) {
    let response: Response
    do {
        response = try sendRequest(Request(command: command))
    } catch IPCError.notRunning {
        return (false, Style.red("✗ ") + "The wallpaper isn't running. Type wallvid to start it.")
    } catch {
        return (false, Style.red("✗ ") + "\(error)")
    }
    guard response.ok else {
        switch response.message {
        case "only one video in the playlist":
            return (false, "There's only one video, so there's nothing to skip to.")
        case "no playlist set":
            return (false, "No videos are chosen yet. Type wallvid to set it up.")
        default:
            return (false, Style.red("✗ ") + (response.message ?? "Something went wrong."))
        }
    }
    switch command {
    case "stop":
        return (true, Style.dim("■") + " Stopped. The wallpaper is off.")
    case "pause":
        return (true, Style.yellow("⏸") + " Paused. It stays paused until you resume it.")
    case "next":
        let name = fetchStatus()?.current.map(displayName) ?? "the next video"
        return (true, Style.green("▶") + " Now playing " + Style.bold(name))
    default: // resume
        let status = fetchStatus()
        if let s = status, s.state == "paused", let reason = s.reason {
            return (true, Style.yellow("▶") + " Resumed. It will play as soon as \(friendlyReason(reason)) no longer applies.")
        }
        return (true, Style.green("▶") + " Playing again.")
    }
}

func cmdSimple(_ command: String) {
    let result = perform(command)
    print(result.message)
    if !result.ok { exit(1) }
}

func cmdStatus() {
    let status = fetchStatus()
    print(statusHeadline(status))
    if let s = status, isRunning(s) {
        for line in statusDetails(s) { print("  " + Style.dim(line)) }
    } else {
        print(Style.dim("  Type wallvid to start it."))
        exit(3)
    }
}

// MARK: - Login

func setLogin(_ on: Bool) throws {
    do {
        if on {
            try LoginItem.enable(program: invokedProgramPath())
        } else {
            try LoginItem.disable()
        }
    } catch {
        throw WallvidError("Couldn't change the start-at-login setting: \(error.localizedDescription)")
    }
}

func cmdLogin(_ args: [String]) {
    switch args.first {
    case nil:
        print(LoginItem.isEnabled
            ? Style.cyan("↻") + " wallvid starts automatically when you log in."
            : "wallvid doesn't start at login. Turn it on with: wallvid login on")
        if let program = LoginItem.registeredProgram, !FileManager.default.isExecutableFile(atPath: program) {
            print(Style.yellow("!") + " The login item points to a program that no longer exists (\(program)).")
            print("  Run wallvid login on again to fix it.")
        }
    case "on" where args.count == 1:
        do { try setLogin(true) } catch { fail("\(error)") }
        print(Style.cyan("↻") + " wallvid will start automatically when you log in.")
        if SavedConfig.load() == nil {
            print("  Choose your videos first: type wallvid.")
        }
        let program = invokedProgramPath()
        if program.contains("/.build/") {
            print(Style.yellow("!") + " This copy runs from a build folder (\(program)).")
            print("  Install wallvid somewhere permanent and run wallvid login on again.")
        }
        print(Style.dim("  macOS may show a “Background Items Added” notice. That's wallvid."))
    case "off" where args.count == 1:
        do { try setLogin(false) } catch { fail("\(error)") }
        print("wallvid won't start at login anymore. The wallpaper keeps playing for now.")
    default:
        fail("usage: wallvid login [on|off]", code: 64)
    }
}

// MARK: - Agent

private var signalSources: [DispatchSourceSignal] = []

func runAgent(_ args: [String], background: Bool, resume: Bool) -> Never {
    var initial = args.isEmpty ? nil : parsePlayOptions(args)
    if background { LogFile.redirectOutput() }

    // At login (`--resume`), replay the last `wallvid set`. Exiting 0 tells launchd not to retry.
    if resume && initial == nil {
        guard let saved = SavedConfig.load() else {
            log("login: nothing saved yet (run `wallvid set`); not starting")
            exit(0)
        }
        guard !loadVideos(from: saved.path, includeDuplicates: saved.includeDuplicates).isEmpty else {
            log("login: no videos at \(saved.path); not starting")
            exit(0)
        }
        initial = saved.options
    }

    do {
        try Paths.ensureSupportDir()
    } catch {
        fail("could not create \(Paths.supportDir.path): \(error)")
    }
    guard let lockFD = acquireAgentLock() else {
        if background {
            // Not an error for launchd or `wallvid set`: one agent is already doing the job.
            log("another wallvid agent is already running; exiting")
            exit(0)
        }
        fail("another wallvid agent is already running")
    }
    _ = lockFD // held open for the life of the process

    // When launched by `wallvid set`, detach from the terminal so closing it doesn't kill us.
    if background {
        setsid()
        signal(SIGHUP, SIG_IGN)
    }
    signal(SIGPIPE, SIG_IGN)
    for sig in [SIGINT, SIGTERM] {
        signal(sig, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        src.setEventHandler { NSApp.terminate(nil) }
        src.resume()
        signalSources.append(src)
    }

    let controller = WallpaperController(initial: initial)
    let app = NSApplication.shared
    app.delegate = controller
    app.run()
    exit(0)
}

// MARK: - Entry

var arguments = Array(CommandLine.arguments.dropFirst())
guard let command = arguments.first else {
    // Bare `wallvid` in a terminal: guided setup, or a control menu if it's running.
    guard isatty(STDIN_FILENO) != 0, isatty(STDOUT_FILENO) != 0 else {
        print(usage)
        exit(64)
    }
    runHome()
    exit(0)
}
arguments.removeFirst()

if arguments.contains("--help") || arguments.contains("-h"), commandHelp[command] != nil {
    printHelp(command)
    exit(0)
}

switch command {
case "set":
    cmdSet(arguments)
case "pause", "resume", "next", "stop":
    guard arguments.isEmpty else { fail("`\(command)` takes no arguments", code: 64) }
    cmdSimple(command)
case "status":
    cmdStatus()
case "agent":
    // Internal flags: --background (used by `wallvid set` and login), --resume (login).
    let internalFlags: Set<String> = ["--background", "--resume"]
    runAgent(arguments.filter { !internalFlags.contains($0) },
             background: arguments.contains("--background"),
             resume: arguments.contains("--resume"))
case "login":
    cmdLogin(arguments)
case "setup":
    guard arguments.isEmpty else { fail("`setup` takes no arguments", code: 64) }
    guard isatty(STDIN_FILENO) != 0, isatty(STDOUT_FILENO) != 0 else {
        fail("setup needs a terminal window; use `wallvid set <folder>` in scripts")
    }
    runSetupCommand()
case "help", "-h", "--help":
    printHelp(arguments.first)
case "version", "-v", "--version":
    print(version)
default:
    fail("unknown command: \(command)\n\n\(usage)", code: 64)
}
