import AppKit

let version = "0.1.0"

let usage = """
usage: wallvid <command> [options]

commands:
  set <file-or-folder> [options]   start the wallpaper (or switch to a new folder)
  pause                            pause playback until `resume`
  resume                           resume playback
  next                             skip to the next video
  status                           show what is playing
  stop                             stop the agent and remove the wallpaper
  agent [<file-or-folder> options] run the agent in the foreground, logging to stdout

options:
  --interval <seconds>   switch videos on a timer (default: play each video to its end)
  --all                  also play originals that have a *_optimized copy
  --allow-low-power      keep playing while Low Power Mode is on (default: pause)

The agent logs to ~/Library/Logs/wallvid.log.
"""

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
    try? Paths.ensureSupportDir()
    let logDir = (Paths.log as NSString).deletingLastPathComponent
    try? FileManager.default.createDirectory(atPath: logDir, withIntermediateDirectories: true)

    let process = Process()
    process.executableURL = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0])
    process.arguments = ["agent"]
    process.standardInput = FileHandle.nullDevice
    let logFD = open(Paths.log, O_WRONLY | O_CREAT | O_APPEND, 0o644)
    if logFD >= 0 {
        let handle = FileHandle(fileDescriptor: logFD, closeOnDealloc: true)
        process.standardOutput = handle
        process.standardError = handle
    }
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

func runAgent(_ args: [String]) -> Never {
    let initial = args.isEmpty ? nil : parsePlayOptions(args)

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
    if isatty(STDIN_FILENO) == 0 {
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

switch command {
case "set":
    cmdSet(arguments)
case "pause", "resume", "next", "stop":
    guard arguments.isEmpty else { fail("`\(command)` takes no arguments", code: 64) }
    cmdSimple(command)
case "status":
    cmdStatus()
case "agent":
    runAgent(arguments)
case "help", "-h", "--help":
    print(usage)
case "version", "-v", "--version":
    print(version)
default:
    fail("unknown command: \(command)\n\n\(usage)", code: 64)
}
