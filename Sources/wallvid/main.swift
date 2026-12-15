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
  ~/Library/Application Support/wallvid/      control socket and lock file

uninstall:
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

    Shows whether the agent is running, the current video, and why it's paused.
    Exits 0 when running, 3 when not running.
    """,
    "stop": """
    usage: wallvid stop

    Quits the agent and removes the wallpaper. Nothing keeps running afterwards.
    """,
    "agent": """
    usage: wallvid agent [<file-or-folder>] [--interval <seconds>] [--all] [--allow-low-power]

    Runs the agent in this terminal with logs printed here, for debugging.
    Stop it with Ctrl+C. `wallvid set` starts the same agent in the background.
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
    let options = parsePlayOptions(args)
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
        print("not running")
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
    if s.count > 0 {
        print("switching: \(s.interval > 0 ? "every \(Int(s.interval))s" : "when each video ends")")
        print("low power: \(s.allowLowPower ? "keeps playing" : "pauses")")
        if s.includeDuplicates { print("duplicates: included (--all)") }
    }
}

// MARK: - Agent

private var signalSources: [DispatchSourceSignal] = []

func runAgent(_ args: [String], background: Bool) -> Never {
    let initial = args.isEmpty ? nil : parsePlayOptions(args)
    if background { LogFile.redirectOutput() }

    do {
        try Paths.ensureSupportDir()
    } catch {
        fail("could not create \(Paths.supportDir.path): \(error)")
    }
    guard let lockFD = acquireAgentLock() else {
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
    print(usage)
    exit(64)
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
    let background = arguments.contains("--background") // internal: used by `wallvid set`
    runAgent(arguments.filter { $0 != "--background" }, background: background)
case "help", "-h", "--help":
    printHelp(arguments.first)
case "version", "-v", "--version":
    print(version)
default:
    fail("unknown command: \(command)\n\n\(usage)", code: 64)
}
