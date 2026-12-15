import AppKit

let version = "0.1.0"

let usage = """
wallvid \(version) — play a folder of videos as your desktop wallpaper

usage: wallvid <command> [options]

commands:
  set <file-or-folder> [options]   start the wallpaper, or switch to a new folder
  pause                            pause playback (stays paused until `resume`)
  resume                           resume playback
  next                             skip to the next video
  status                           show what is playing, and why it's paused
  stop                             quit the agent and remove the wallpaper
  login [on|off]                   start the wallpaper at login (uses the last `set`)
  setup                            answer a few questions instead of using options
                                   (running plain `wallvid` does this too, or shows a
                                   control menu when it's already running)
  agent [<file-or-folder>] [options]
                                   run the agent in this terminal, logging here (for debugging)
  help [<command>]                 show this help, or help for one command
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

    Asks a few questions (folder, how to switch, Low Power Mode, launch at login),
    shows a summary and starts the wallpaper. You can drag a folder from Finder
    into the terminal when it asks for the location.

    Running plain `wallvid` does the same, or shows a control menu
    (pause/resume, next, change setup, login, stop) when it's already running.
    """,
    "help": "usage: wallvid help [<command>]",
    "version": "usage: wallvid version",
]

func printHelp(_ command: String?) {
    guard let command else { print(usage); return }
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

func cmdSet(_ args: [String]) {
    startPlaying(parsePlayOptions(args))
}

/// Starts the agent if needed, applies the options, and saves them for login.
func startPlaying(_ options: PlayOptions) {
    let videos = loadVideos(from: options.path, includeDuplicates: options.includeDuplicates)
    guard !videos.isEmpty else {
        fail("no .mp4/.mov/.m4v videos found at \(options.path)")
    }
    if !isAgentRunning() { spawnAgent() }

    let response = request(Request(
        command: "set",
        path: options.path,
        interval: options.interval,
        includeDuplicates: options.includeDuplicates,
        allowLowPower: options.allowLowPower))
    print(response.message ?? "ok")

    do {
        try SavedConfig(options).save()
    } catch {
        fputs("wallvid: warning: could not save settings for login: \(error)\n", stderr)
    }
}

func cmdSimple(_ command: String) {
    let response = request(Request(command: command))
    print(response.message ?? "ok")
}

func cmdStatus() {
    let response: Response
    do {
        response = try sendRequest(Request(command: "status"))
    } catch IPCError.notRunning {
        print("agent:     not running")
        print("login:     \(loginSummary())")
        exit(3)
    } catch {
        fail("\(error)")
    }
    guard let s = response.status else { fail("agent sent no status") }

    print("agent:     running (pid \(s.pid))")
    if s.state == "paused", let reason = s.reason {
        print("state:     paused (\(reason))")
    } else {
        print("state:     \(s.state)")
    }
    if let current = s.current { print("video:     [\(s.index + 1)/\(s.count)] \(current)") }
    if let source = s.source { print("source:    \(source)") }
    if let n = s.displays { print("displays:  \(n)") }
    if s.count > 0 {
        print("switching: \(s.interval > 0 ? "every \(Int(s.interval))s" : "when each video ends")")
        print("low power: \(s.allowLowPower ? "keeps playing" : "pauses")")
        if s.includeDuplicates { print("duplicates: included (--all)") }
    }
    print("login:     \(loginSummary())")
}

func loginSummary() -> String {
    guard LoginItem.isEnabled else { return "off" }
    guard let saved = SavedConfig.load() else { return "on (nothing saved yet; run `wallvid set`)" }
    return "on (plays \(saved.path))"
}

func cmdLogin(_ args: [String]) {
    switch args.first {
    case nil:
        print("launch at login: \(loginSummary())")
        if let program = LoginItem.registeredProgram, !FileManager.default.isExecutableFile(atPath: program) {
            print("warning: login item points to a missing program: \(program)")
            print("         run `wallvid login on` again to fix it")
        }
    case "on" where args.count == 1:
        let program = invokedProgramPath()
        do {
            try LoginItem.enable(program: program)
        } catch {
            fail("could not write \(LoginItem.plistPath): \(error)")
        }
        print("launch at login: on")
        if let saved = SavedConfig.load() {
            print("at login it plays the last `wallvid set`: \(saved.path)")
        } else {
            print("nothing to play yet: run `wallvid set <folder>` once and it will be used at login")
        }
        if program.contains("/.build/") {
            print("note: the login item runs \(program); move wallvid somewhere permanent (e.g. /usr/local/bin) and run `wallvid login on` again")
        }
        print("macOS may show a \"Background Items Added\" notice; it's listed under")
        print("System Settings > General > Login Items & Extensions.")
    case "off" where args.count == 1:
        do {
            try LoginItem.disable()
        } catch {
            fail("could not remove \(LoginItem.plistPath): \(error)")
        }
        print("launch at login: off (the wallpaper keeps running until `wallvid stop` or logout)")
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
    isAgentRunning() ? runControlMenu() : runSetupWizard()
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
    runSetupWizard()
case "help", "-h", "--help":
    printHelp(arguments.first)
case "version", "-v", "--version":
    print(version)
default:
    fail("unknown command: \(command)\n\n\(usage)", code: 64)
}
