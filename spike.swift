import AppKit
import AVFoundation

// Spike: one display, one video, desktop-level window, occlusion pause.
// Run:
//   swiftc -O spike.swift -o spike && ./spike /path/to/video.mp4
// For power measurement (separate terminal):
//   sudo powermetrics --samplers cpu_power,gpu_power -n 30 | rg 'Aerial|wallvid|spike'

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let videoURL: URL
    private var window: NSWindow!
    private var player: AVPlayer!
    private var playerLayer: AVPlayerLayer!
    private var observers: [NSObjectProtocol] = []

    init(videoURL: URL) {
        self.videoURL = videoURL
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        guard let screen = NSScreen.main else {
            fputs("No screen found\n", stderr)
            NSApp.terminate(nil)
            return
        }

        let frame = screen.frame
        window = NSWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.hasShadow = false
        window.isOpaque = true
        window.backgroundColor = .black
        window.contentView = NSView(frame: NSRect(origin: .zero, size: frame.size))

        let item = AVPlayerItem(url: videoURL)
        player = AVPlayer(playerItem: item)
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
        player.play()
        log("playing \(videoURL.lastPathComponent)")

        // Loop
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            self?.player.seek(to: .zero)
            self?.player.play()
            self?.log("looped")
        }

        // Occlusion pause (main power saver)
        observers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.handleOcclusion()
        })
        handleOcclusion()

        // Screen lock/unlock
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(screenLocked), name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(screenUnlocked), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)

        // Sleep/wake
        let wnc = NSWorkspace.shared.notificationCenter
        wnc.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wnc.addObserver(self, selector: #selector(didWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        wnc.addObserver(self, selector: #selector(sessionResigned), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        wnc.addObserver(self, selector: #selector(sessionBecameActive), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)

        // Display changes
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func handleOcclusion() {
        let visible = window.occlusionState.contains(.visible)
        if visible {
            playIfAllowed(reason: "occlusion visible")
        } else {
            pause(reason: "occlusion hidden")
        }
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

    private var manuallyPausedForSystem = false

    private func pause(reason: String) {
        manuallyPausedForSystem = true
        if player.rate != 0 {
            player.pause()
            log("paused (\(reason))")
        } else {
            log("already paused (\(reason))")
        }
    }

    private func playIfAllowed(reason: String) {
        manuallyPausedForSystem = false
        // Re-check occlusion before resuming.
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

let args = CommandLine.arguments
let defaultPath = "/Users/amith/Downloads/wallpaper/wallpaper-1_optimized.mp4"
let path = args.count > 1 ? args[1] : defaultPath
let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)

guard FileManager.default.fileExists(atPath: url.path) else {
    fputs("Video not found: \(url.path)\nUsage: spike <video-path>\n", stderr)
    exit(1)
}

let app = NSApplication.shared
let delegate = AppDelegate(videoURL: url)
app.delegate = delegate
app.run()
