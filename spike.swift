import AppKit
import AVFoundation

// Spike: desktop-level video wallpaper with folder playlist + interval switching.
// Run:
//   swiftc -O spike.swift -o spike
//   ./spike /path/to/folder [intervalSeconds]
//   ./spike /path/to/folder 300 --all
//   ./spike /path/to/folder 20 --allow-low-power
// Examples:
//   ./spike ~/Movies/Wallpapers          # play each video to end, then next
//   ./spike ~/Movies/Wallpapers 300      # switch every 5 minutes
//   ./spike /path/to/folder 20 --all     # include originals + optimized files

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let urls: [URL]
    private let intervalSeconds: TimeInterval
    private let allowLowPower: Bool
    private var window: NSWindow!
    private var player: AVQueuePlayer!
    private var playerLayer: AVPlayerLayer!
    private var currentIndex = 0
    private var switchTimer: Timer?
    private var endObserver: NSObjectProtocol?
    private var occlusionDebounce: Timer?
    private let occlusionDebounceSeconds: TimeInterval = 0.4

    // Playback gate state. ALL of these must allow playback.
    private var occluded = false
    private var locked = false
    private var sleeping = false
    private var sessionActive = true
    private var lowPower = false

    private var playbackAllowed: Bool {
        !occluded && !locked && !sleeping && sessionActive && (allowLowPower || !lowPower)
    }

    private var blockReason: String {
        if occluded { return "occlusion hidden" }
        if locked { return "screen locked" }
        if sleeping { return "sleep" }
        if !sessionActive { return "session inactive" }
        if lowPower && !allowLowPower { return "low power mode" }
        return "blocked"
    }

    init(urls: [URL], intervalSeconds: TimeInterval, allowLowPower: Bool) {
        self.urls = urls
        self.intervalSeconds = intervalSeconds
        self.allowLowPower = allowLowPower
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        guard let screen = NSScreen.main else {
            fputs("No screen found\n", stderr)
            NSApp.terminate(nil)
            return
        }

        let frame = screen.frame
        window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.hasShadow = false
        window.isOpaque = true
        window.backgroundColor = .black
        window.contentView = NSView(frame: NSRect(origin: .zero, size: frame.size))

        player = AVQueuePlayer()
        player.isMuted = true
        player.actionAtItemEnd = .none
        // Critical: do not prevent display sleep.
        player.preventsDisplaySleepDuringVideoPlayback = false

        playerLayer = AVPlayerLayer(player: player)
        playerLayer.frame = window.contentView!.bounds
        playerLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        playerLayer.videoGravity = .resizeAspectFill
        window.contentView!.wantsLayer = true
        window.contentView!.layer?.addSublayer(playerLayer)

        window.orderFrontRegardless()
        syncOcclusionFromWindow()
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        if lowPower && allowLowPower {
            log("low power mode active; playback allowed by --allow-low-power")
        }
        installCurrent()
        updatePlayback(reason: "startup")

        // Observe item end (for natural progression when no interval timer)
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] note in
            guard let self = self else { return }
            if let current = self.player.currentItem, let ended = note.object as? AVPlayerItem, current == ended {
                self.log("ended: \(self.urls[self.currentIndex].lastPathComponent)")
                if self.intervalSeconds <= 0 {
                    self.nextVideo(reason: "ended")
                } else {
                    // interval mode: loop same video until timer switches
                    self.player.seek(to: .zero)
                    self.updatePlayback(reason: "looped current")
                }
            }
        }

        // Interval timer
        if intervalSeconds > 0 {
            switchTimer = Timer.scheduledTimer(withTimeInterval: intervalSeconds, repeats: true) { [weak self] _ in
                self?.nextVideo(reason: "interval")
            }
            log("interval switching every \(Int(intervalSeconds))s")
        }

        // Occlusion pause (main power saver)
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
            self?.handleOcclusion()
        }

        // Lock/sleep/session/power handling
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

    private func installCurrent() {
        let url = urls[currentIndex]
        let item = AVPlayerItem(url: url)
        player.removeAllItems()
        player.insert(item, after: nil)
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
        let newOccluded = !window.occlusionState.contains(.visible)
        if newOccluded != occluded {
            occluded = newOccluded
            log(occluded ? "occlusion hidden" : "occlusion visible")
        } else {
            occluded = newOccluded
        }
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
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        updatePlayback(reason: lowPower ? "low power on" : "low power off")
    }

    @objc private func screensChanged() {
        guard let screen = NSScreen.main else { return }
        window.setFrame(screen.frame, display: true)
        playerLayer.frame = window.contentView!.bounds
        syncOcclusionFromWindow()
        updatePlayback(reason: "screens changed")
    }

    private func updatePlayback(reason: String) {
        if playbackAllowed {
            if player.rate == 0 {
                player.play()
                log("playing (\(reason))")
            } else {
                log("already playing (\(reason))")
            }
        } else {
            if player.rate != 0 {
                player.pause()
                log("paused (\(blockReason); \(reason))")
            } else {
                log("already paused (\(blockReason); \(reason))")
            }
        }
    }

    private func log(_ msg: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        print("[\(ts)] \(msg)")
        fflush(stdout)
    }
}

private func isOptimized(_ url: URL) -> Bool {
    url.deletingPathExtension().lastPathComponent.hasSuffix("_optimized")
}

private func baseName(_ url: URL) -> String {
    let name = url.deletingPathExtension().lastPathComponent
    return isOptimized(url) ? String(name.dropLast("_optimized".count)) : name
}

func loadVideos(from path: String, includeDuplicates: Bool) -> [URL] {
    let expanded = (path as NSString).expandingTildeInPath
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir) else { return [] }
    let exts = Set(["mp4", "mov", "m4v"])

    let candidates: [URL]
    if isDir.boolValue {
        let dir = URL(fileURLWithPath: expanded)
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        candidates = items.filter { exts.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    } else {
        let url = URL(fileURLWithPath: expanded)
        candidates = exts.contains(url.pathExtension.lowercased()) ? [url] : []
    }

    guard !includeDuplicates else { return candidates }

    let optimizedBases = Set(candidates.filter(isOptimized).map(baseName))
    return candidates.filter { url in
        if isOptimized(url) { return true }
        return !optimizedBases.contains(baseName(url))
    }
}

let rawArgs = Array(CommandLine.arguments.dropFirst())
let includeDuplicates = rawArgs.contains("--all")
let allowLowPower = rawArgs.contains("--allow-low-power")
let positional = rawArgs.filter { !$0.hasPrefix("--") }
let inputPath = positional.first ?? "/Users/amith/Downloads/wallpaper"
let interval = positional.count > 1 ? Double(positional[1]) ?? 0 : 0
let urls = loadVideos(from: inputPath, includeDuplicates: includeDuplicates)

guard !urls.isEmpty else {
    fputs("No videos found at: \(inputPath)\nUsage: spike <file-or-folder> [intervalSeconds] [--all] [--allow-low-power]\n", stderr)
    exit(1)
}

print("Found \(urls.count) video(s)\(includeDuplicates ? "" : " (originals with optimized copies skipped; pass --all to include them)"):")
for u in urls { print(" - \(u.lastPathComponent)") }
fflush(stdout)

let app = NSApplication.shared
let delegate = AppDelegate(urls: urls, intervalSeconds: interval, allowLowPower: allowLowPower)
app.delegate = delegate
app.run()
