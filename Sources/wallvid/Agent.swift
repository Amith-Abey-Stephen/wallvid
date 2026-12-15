import AppKit
import AVFoundation

private let logFormatter = ISO8601DateFormatter()

/// The background agent's log: stdout/stderr point at ~/Library/Logs/wallvid.log,
/// which is rotated to wallvid.log.1 once it passes `maxBytes` (so at most ~2x on disk).
enum LogFile {
    static let maxBytes: UInt64 = 2 * 1024 * 1024
    private(set) static var active = false
    private static var bytes: UInt64 = 0

    static func redirectOutput() {
        let dir = (Paths.log as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        if size() >= maxBytes { rotate() } else { reopen() }
        active = true
    }

    static func didWrite(_ count: Int) {
        guard active else { return }
        bytes += UInt64(count)
        if bytes >= maxBytes { rotate() }
    }

    private static func size() -> UInt64 {
        ((try? FileManager.default.attributesOfItem(atPath: Paths.log))?[.size] as? UInt64) ?? 0
    }

    private static func rotate() {
        let backup = Paths.log + ".1"
        unlink(backup)
        rename(Paths.log, backup)
        reopen()
    }

    private static func reopen() {
        fflush(stdout)
        let fd = open(Paths.log, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        guard fd >= 0 else { return }
        dup2(fd, STDOUT_FILENO)
        dup2(fd, STDERR_FILENO)
        close(fd)
        bytes = size()
    }
}

func log(_ msg: String) {
    let line = "[\(logFormatter.string(from: Date()))] \(msg)"
    print(line)
    fflush(stdout)
    LogFile.didWrite(line.utf8.count + 1)
}

/// The long-running agent: owns the desktop-level window and the player,
/// and answers control requests from the CLI.
final class WallpaperController: NSObject, NSApplicationDelegate {
    private var server: IPCServer?
    private var pending: PlayOptions?

    // Playlist
    private var urls: [URL] = []
    private var source: String?
    private var intervalSeconds: TimeInterval = 0
    private var includeDuplicates = false
    private var allowLowPower = false
    private var currentIndex = 0

    // Window + playback
    // One desktop-level window per display, all showing the same player (decoded once).
    private struct Display {
        let window: NSWindow
        let layer: AVPlayerLayer
        let occlusionObserver: NSObjectProtocol
    }
    private var displays: [CGDirectDisplayID: Display] = [:]
    private var player: AVQueuePlayer!
    private var switchTimer: Timer?
    private var endObserver: NSObjectProtocol?
    private var occlusionDebounce: Timer?
    private let occlusionDebounceSeconds: TimeInterval = 0.4

    // Playback gate state. ALL of these must allow playback.
    private var userPaused = false
    private var occluded = false
    private var locked = false
    private var sleeping = false
    private var sessionActive = true
    private var lowPower = false

    private var playbackAllowed: Bool {
        !urls.isEmpty && !userPaused && !displays.isEmpty && !occluded && !locked && !sleeping && sessionActive
            && (allowLowPower || !lowPower)
    }

    private var blockReason: String {
        if urls.isEmpty { return "no playlist" }
        if userPaused { return "paused by user" }
        if displays.isEmpty { return "no display" }
        if occluded { return "desktop covered" }
        if locked { return "screen locked" }
        if sleeping { return "display asleep" }
        if !sessionActive { return "session inactive" }
        if lowPower && !allowLowPower { return "low power mode" }
        return "blocked"
    }

    init(initial: PlayOptions?) {
        pending = initial
    }

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        player = AVQueuePlayer()
        player.isMuted = true
        player.actionAtItemEnd = .none
        // Critical: do not prevent display sleep.
        player.preventsDisplaySleepDuringVideoPlayback = false

        // With no screens (e.g. lid closed, no monitor) we simply have no windows and stay paused.
        syncDisplays()

        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        installObservers()

        // Start listening only once everything is ready, so a successful ping means "ready".
        let server = IPCServer(path: Paths.socket) { [weak self] request in
            self?.handle(request) ?? Response(ok: false, message: "agent shutting down")
        }
        do {
            try server.start()
            self.server = server
        } catch {
            log("failed to open control socket: \(error)")
            NSApp.terminate(nil)
            return
        }
        log("agent started (pid \(getpid()))")

        if let options = pending {
            pending = nil
            let result = apply(options)
            if !result.ok {
                log(result.message ?? "could not start playlist")
                NSApp.terminate(nil)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        server?.stop()
        player?.pause()
        log("agent stopped")
    }

    private func installObservers() {
        // Item end: next video, or loop the current one in interval mode.
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
        ) { [weak self] note in
            guard let self = self, !self.urls.isEmpty,
                  let current = self.player.currentItem, let ended = note.object as? AVPlayerItem, current == ended
            else { return }
            log("ended: \(self.urls[self.currentIndex].lastPathComponent)")
            if self.intervalSeconds <= 0 && self.urls.count > 1 {
                self.nextVideo(reason: "ended")
            } else {
                self.player.seek(to: .zero)
                self.updatePlayback(reason: "looped current")
            }
        }

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(screenLocked), name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(screenUnlocked), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)

        let wnc = NSWorkspace.shared.notificationCenter
        wnc.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wnc.addObserver(self, selector: #selector(didWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        wnc.addObserver(self, selector: #selector(sessionResigned), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        wnc.addObserver(self, selector: #selector(sessionBecameActive), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)

        NotificationCenter.default.addObserver(self, selector: #selector(powerStateChanged), name: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    // MARK: - Commands

    func handle(_ request: Request) -> Response {
        switch request.command {
        case "ping":
            return Response(ok: true)

        case "status":
            return Response(ok: true, status: status())

        case "set":
            guard let path = request.path else { return Response(ok: false, message: "missing path") }
            return apply(PlayOptions(
                path: path,
                interval: request.interval ?? 0,
                includeDuplicates: request.includeDuplicates ?? false,
                allowLowPower: request.allowLowPower ?? false,
                files: request.files))

        case "pause":
            guard !urls.isEmpty else { return Response(ok: false, message: "no playlist set") }
            userPaused = true
            updatePlayback(reason: "pause command")
            return Response(ok: true, message: "paused")

        case "resume":
            guard !urls.isEmpty else { return Response(ok: false, message: "no playlist set") }
            userPaused = false
            syncOcclusionFromWindow()
            updatePlayback(reason: "resume command")
            return Response(ok: true, message: playbackAllowed
                ? "playing"
                : "resumed; will play when unblocked (\(blockReason))")

        case "next":
            guard urls.count > 1 else {
                return Response(ok: false, message: urls.isEmpty ? "no playlist set" : "only one video in the playlist")
            }
            nextVideo(reason: "next command")
            restartSwitchTimer() // give the new video a full interval
            return Response(ok: true, message: "now: \(urls[currentIndex].lastPathComponent)")

        case "stop":
            // Reply first; terminate on the next main-queue turn.
            DispatchQueue.main.async { NSApp.terminate(nil) }
            return Response(ok: true, message: "stopped")

        default:
            return Response(ok: false, message: "unknown command: \(request.command)")
        }
    }

    private func apply(_ options: PlayOptions) -> Response {
        let found = loadVideos(from: options.path, includeDuplicates: options.includeDuplicates, only: options.files)
        guard !found.isEmpty else { return Response(ok: false, message: "no videos found at \(options.path)") }

        let previous = urls.isEmpty ? nil : urls[currentIndex]
        urls = found
        // Keep the current video when only settings changed (or it's still in the new list).
        let keepCurrent = previous.flatMap { found.firstIndex(of: $0) }
        currentIndex = keepCurrent ?? 0
        source = options.path
        intervalSeconds = options.interval
        includeDuplicates = options.includeDuplicates
        allowLowPower = options.allowLowPower
        userPaused = false

        log("playlist: \(urls.count) video(s) from \(options.path)")
        for url in urls { log("  - \(url.lastPathComponent)") }
        if lowPower && allowLowPower { log("low power mode active; playback allowed by --allow-low-power") }

        if keepCurrent == nil { installCurrent() }
        restartSwitchTimer()
        // Don't read occlusion here: right after ordering front the window isn't reported
        // visible yet. The occlusion notification updates the gate a moment later.
        for display in displays.values { display.window.orderFrontRegardless() }
        updatePlayback(reason: "set")
        let summary = "\(urls.count) video(s) from \(options.path)"
        return Response(ok: true, message: playbackAllowed
            ? "playing \(summary)"
            : "loaded \(summary); paused (\(blockReason))", status: status())
    }

    private func status() -> AgentStatus {
        let playing = player.rate != 0
        return AgentStatus(
            pid: getpid(),
            state: urls.isEmpty ? "idle" : (playing ? "playing" : "paused"),
            reason: (urls.isEmpty || playing) ? nil : blockReason,
            current: urls.isEmpty ? nil : urls[currentIndex].lastPathComponent,
            index: currentIndex,
            count: urls.count,
            source: source,
            interval: intervalSeconds,
            includeDuplicates: includeDuplicates,
            allowLowPower: allowLowPower,
            displays: displays.count,
            nextSwitchIn: switchTimer.map { max(0, $0.fireDate.timeIntervalSinceNow) })
    }

    // MARK: - Playlist

    private func installCurrent() {
        let url = urls[currentIndex]
        player.removeAllItems()
        player.insert(AVPlayerItem(url: url), after: nil)
        player.seek(to: .zero)
        log("loaded [\(currentIndex + 1)/\(urls.count)] \(url.lastPathComponent)")
    }

    private func nextVideo(reason: String) {
        guard urls.count > 1 else { return }
        currentIndex = (currentIndex + 1) % urls.count
        log("switching (\(reason))")
        installCurrent()
        updatePlayback(reason: "after switch")
    }

    private func restartSwitchTimer() {
        switchTimer?.invalidate()
        switchTimer = nil
        guard intervalSeconds > 0, urls.count > 1 else { return }
        switchTimer = Timer.scheduledTimer(withTimeInterval: intervalSeconds, repeats: true) { [weak self] _ in
            self?.nextVideo(reason: "interval")
        }
        log("interval switching every \(Int(intervalSeconds))s")
    }

    // MARK: - Displays

    private func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// Makes the set of windows match the connected screens: adds, removes and resizes.
    private func syncDisplays() {
        var seen = Set<CGDirectDisplayID>()
        for screen in NSScreen.screens {
            guard let id = displayID(of: screen) else { continue }
            seen.insert(id)
            if let existing = displays[id] {
                if existing.window.frame != screen.frame {
                    existing.window.setFrame(screen.frame, display: true)
                    log("display \(id) resized to \(Int(screen.frame.width))x\(Int(screen.frame.height))")
                }
            } else {
                displays[id] = makeDisplay(for: screen)
                if !urls.isEmpty { displays[id]!.window.orderFrontRegardless() }
                log("display \(id) added (\(Int(screen.frame.width))x\(Int(screen.frame.height)))")
            }
        }
        for (id, display) in displays where !seen.contains(id) {
            NotificationCenter.default.removeObserver(display.occlusionObserver)
            display.layer.player = nil
            display.window.orderOut(nil)
            display.window.close()
            displays[id] = nil
            log("display \(id) removed")
        }
    }

    private func makeDisplay(for screen: NSScreen) -> Display {
        // Created without `screen:` so the frame is in global coordinates (works for every display).
        let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.setFrame(screen.frame, display: false)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.hasShadow = false
        window.isOpaque = true
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        content.wantsLayer = true
        window.contentView = content

        let layer = AVPlayerLayer(player: player)
        layer.frame = content.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer.videoGravity = .resizeAspectFill
        content.layer?.addSublayer(layer)

        // Occlusion pause (main power saver)
        let observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] _ in
            self?.handleOcclusion()
        }
        return Display(window: window, layer: layer, occlusionObserver: observer)
    }

    // MARK: - Playback gate

    private func handleOcclusion() {
        // Debounce to avoid rapid visible/hidden flicker during transitions.
        occlusionDebounce?.invalidate()
        occlusionDebounce = Timer.scheduledTimer(withTimeInterval: occlusionDebounceSeconds, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.syncOcclusionFromWindow()
            self.updatePlayback(reason: "occlusion changed")
        }
    }

    private func syncOcclusionFromWindow() {
        // Covered only when no display shows any part of the wallpaper.
        let newOccluded = !displays.values.contains { $0.window.occlusionState.contains(.visible) }
        if newOccluded != occluded {
            log(newOccluded ? "occlusion hidden" : "occlusion visible")
        }
        occluded = newOccluded
    }

    @objc private func screenLocked() {
        locked = true
        updatePlayback(reason: "screen locked")
    }

    @objc private func screenUnlocked() {
        locked = false
        syncOcclusionFromWindow()
        updatePlayback(reason: "screen unlocked")
    }

    @objc private func willSleep() {
        sleeping = true
        updatePlayback(reason: "sleep")
    }

    @objc private func didWake() {
        sleeping = false
        syncOcclusionFromWindow()
        updatePlayback(reason: "wake")
    }

    @objc private func sessionResigned() {
        sessionActive = false
        updatePlayback(reason: "session resigned")
    }

    @objc private func sessionBecameActive() {
        sessionActive = true
        syncOcclusionFromWindow()
        updatePlayback(reason: "session active")
    }

    @objc private func powerStateChanged() {
        // Delivered on an arbitrary queue.
        DispatchQueue.main.async {
            self.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            self.updatePlayback(reason: self.lowPower ? "low power on" : "low power off")
        }
    }

    @objc private func screensChanged() {
        syncDisplays()
        syncOcclusionFromWindow()
        updatePlayback(reason: "screens changed")
    }

    private func updatePlayback(reason: String) {
        guard !urls.isEmpty else { return }
        if playbackAllowed {
            if player.rate == 0 {
                player.play()
                log("playing (\(reason))")
            }
        } else if player.rate != 0 {
            player.pause()
            log("paused (\(blockReason); \(reason))")
        }
    }
}
