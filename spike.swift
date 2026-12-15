import AppKit
import AVFoundation

// Spike: desktop-level video wallpaper with folder playlist + interval switching.
// Run:
//   swiftc -O spike.swift -o spike
//   ./spike /path/to/folder [intervalSeconds]
// Examples:
//   ./spike ~/Movies/Wallpapers          # play each video to end, then next
//   ./spike ~/Movies/Wallpapers 300      # switch every 5 minutes

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let urls: [URL]
    private let intervalSeconds: TimeInterval
    private var window: NSWindow!
    private var player: AVQueuePlayer!
    private var playerLayer: AVPlayerLayer!
    private var currentIndex = 0
    private var switchTimer: Timer?
    private var endObserver: NSObjectProtocol?

    init(urls: [URL], intervalSeconds: TimeInterval) {
        self.urls = urls
        self.intervalSeconds = intervalSeconds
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
        playCurrent()

        // Observe item end (for natural progression when no interval timer)
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] note in
            guard let self = self else { return }
            // Only react to current item
            if let current = self.player.currentItem, let ended = note.object as? AVPlayerItem, current == ended {
                self.log("ended: \(self.urls[self.currentIndex].lastPathComponent)")
                if self.intervalSeconds <= 0 {
                    self.nextVideo(reason: "ended")
                } else {
                    // interval mode: loop same video until timer switches
                    self.player.seek(to: .zero)
                    self.player.play()
                    self.log("looped current (interval mode)")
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
        handleOcclusion()

        // Lock/sleep/session handling
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(screenLocked), name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(screenUnlocked), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        let wnc = NSWorkspace.shared.notificationCenter
        wnc.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wnc.addObserver(self, selector: #selector(didWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        wnc.addObserver(self, selector: #selector(sessionResigned), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        wnc.addObserver(self, selector: #selector(sessionBecameActive), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func playCurrent() {
        let url = urls[currentIndex]
        let item = AVPlayerItem(url: url)
        player.removeAllItems()
        player.insert(item, after: nil)
        player.seek(to: .zero)
        player.play()
        log("playing [\(currentIndex + 1)/\(urls.count)] \(url.lastPathComponent)")
    }

    private func nextVideo(reason: String) {
        currentIndex = (currentIndex + 1) % urls.count
        log("switching (\(reason))")
        let wasPlaying = player.rate != 0
        playCurrent()
        if !wasPlaying {
            // keep paused state if paused by system/occlusion
            player.pause()
            log("stayed paused after switch")
        }
    }

    private func handleOcclusion() {
        let visible = window.occlusionState.contains(.visible)
        if visible { playIfAllowed(reason: "occlusion visible") }
        else { pause(reason: "occlusion hidden") }
    }

    @objc private func screenLocked() { pause(reason: "screen locked") }
    @objc private func screenUnlocked() { playIfAllowed(reason: "screen unlocked") }
    @objc private func willSleep() { pause(reason: "sleep") }
    @objc private func didWake() { playIfAllowed(reason: "wake") }
    @objc private func sessionResigned() { pause(reason: "session resigned") }
    @objc private func sessionBecameActive() { playIfAllowed(reason: "session active") }

    @objc private func screensChanged() {
        guard let screen = NSScreen.main else { return }
        window.setFrame(screen.frame, display: true)
        playerLayer.frame = window.contentView!.bounds
        log("screen changed -> resized")
    }

    private func pause(reason: String) {
        if player.rate != 0 {
            player.pause()
            log("paused (\(reason))")
        } else {
            log("already paused (\(reason))")
        }
    }

    private func playIfAllowed(reason: String) {
        let visible = window.occlusionState.contains(.visible)
        guard visible else {
            log("resume skipped, not visible (\(reason))")
            return
        }
        if player.rate == 0 {
            player.play()
            log("playing (\(reason))")
        } else {
            log("already playing (\(reason))")
        }
    }

    private func log(_ msg: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        print("[\(ts)] \(msg)")
        fflush(stdout)
    }
}

func loadVideos(from path: String) -> [URL] {
    let expanded = (path as NSString).expandingTildeInPath
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir) else { return [] }
    let exts = Set(["mp4", "mov", "m4v"])
    if isDir.boolValue {
        let dir = URL(fileURLWithPath: expanded)
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return items.filter { exts.contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    } else {
        let url = URL(fileURLWithPath: expanded)
        return exts.contains(url.pathExtension.lowercased()) ? [url] : []
    }
}

let args = CommandLine.arguments
let inputPath = args.count > 1 ? args[1] : "/Users/amith/Downloads/wallpaper"
let interval = args.count > 2 ? Double(args[2]) ?? 0 : 0
let urls = loadVideos(from: inputPath)

guard !urls.isEmpty else {
    fputs("No videos found at: \(inputPath)\nUsage: spike <file-or-folder> [intervalSeconds]\n", stderr)
    exit(1)
}

print("Found \(urls.count) video(s):")
for u in urls { print(" - \(u.lastPathComponent)") }
fflush(stdout)

let app = NSApplication.shared
let delegate = AppDelegate(urls: urls, intervalSeconds: interval)
app.delegate = delegate
app.run()
