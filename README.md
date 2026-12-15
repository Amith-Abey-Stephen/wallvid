# wallvid

A tiny, open-source macOS tool that plays **videos from a folder** as a real desktop wallpaper (behind icons and widgets), with a focus on safety, simplicity, and low power use.

> Status: **early spike/prototype**. The core desktop playback + pause behavior is being validated before building the full app.

## Why

macOS doesn’t support arbitrary video wallpapers natively. Existing options can be heavy, closed-source, permission-heavy, or brittle. `wallvid` aims to be:

- **Native & lightweight** — AVFoundation/VideoToolbox hardware decode, no Electron/webview
- **Safe** — no network, no telemetry, no screen recording/accessibility permissions
- **Power-aware** — pauses when the desktop isn’t visible (target ~0% CPU when paused)
- **Simple** — point it at a folder of videos and run

## Current spike

The spike (`spike.swift`) validates the core approach:

- Desktop-level borderless window (behind desktop icons/widgets)
- `AVQueuePlayer` + `AVPlayerLayer` playback
- `preventsDisplaySleepDuringVideoPlayback = false` (does not block display sleep)
- Single playback gate: occlusion, lock, sleep, session state, and Low Power Mode must ALL allow playback
- Occlusion changes are debounced to avoid flicker during transitions
- Interval switching does not unpause a paused wallpaper
- Pause/resume on occlusion, screen lock/unlock, sleep/wake, fast user switching, Low Power Mode
- Folder playlist support (`.mp4`, `.mov`, `.m4v`) with optional interval switching
- Duplicate filtering: if `name_optimized.mp4` exists, `name.mp4` is skipped by default (`--all` includes both)
- Basic screen-change handling

### Known limitations (spike)

- Desktop only (no lock screen wallpaper)
- Single-display/main-screen handling is basic
- Filtering is simple: only `*_optimized` dedupe is handled (no full config yet)
- No config file, CLI daemon, menu bar, launch-at-login, or wallpaper restore
- Not packaged/signed/notarized yet

## Quick start (spike)

### Requirements
- macOS 14+ (recommended)
- Xcode Command Line Tools (`swiftc`)

### Build
```bash
git clone <your-repo-url>
cd wallvid
swiftc -O spike.swift -o spike
```

### Run
Use a folder (switch every 20 seconds):
```bash
./spike "/path/to/videos" 20
```

Include original files even when optimized copies exist:
```bash
./spike "/path/to/videos" 20 --all
```

Allow playback while macOS Low Power Mode is active (safe default is to pause):
```bash
./spike "/path/to/videos" 20 --allow-low-power
```

Use a single video:
```bash
./spike "/path/to/video.mp4"
```

Stop with `Ctrl+C` (or `kill <pid>`).

### Quick checks
```bash
# CPU/memory while running
ps -axo pid,%cpu,%mem,rss,comm | grep spike
```

For real power measurement, use Activity Monitor (Energy tab) and `powermetrics`.

## Project direction (planned)

MVP goals:
- Folder → desktop wallpaper (`wallvid set <folder>`)
- Playlist controls (`pause/resume/next/stop/status`)
- Pause on covered/lock/sleep/low-power (near-zero when not visible)
- Launch at login (`SMAppService`)
- Homebrew cask + signed/notarized release

Planned later:
- Menu bar UI
- Per-display folders
- Time-of-day playlists
- First-frame sync + original wallpaper save/restore
- Optional `convert` (AVAssetExportSession, no ffmpeg dependency)

Non-goals:
- No web wallpapers, no audio-reactive effects, no store, no heavy settings UI
- No telemetry/network

## Contributing

Contributions are welcome.

### Good first areas
- Spike validation: occlusion behavior across Spaces/fullscreen/Stage Manager
- Power measurements (playing vs covered vs locked) with reproducible notes
- Multi-display handling with one shared `AVPlayer`
- Folder scanning/filtering and playlist logic
- CLI/agent architecture (Unix socket IPC)

### Development workflow
1. Fork the repo and create a branch:
   ```bash
   git checkout -b feat/your-change
   ```
2. Make focused changes (small PRs are easier to review).
3. Build and test locally:
   ```bash
   swiftc -O spike.swift -o spike
   ./spike /path/to/video.mp4
   ```
4. Open a pull request with:
   - what changed
   - why
   - how you tested (macOS version, Apple Silicon/Intel, single/multi-display)

### Guidelines
- Keep it **small, native, and dependency-free**.
- Prefer Apple system frameworks (AVFoundation/AppKit).
- Don’t add telemetry, analytics, or network calls.
- Be careful with power: avoid polling/timers where notifications exist.
- For UI/behavior changes, include a short before/after note or screenshot/video.

## Security & privacy

- No network access by design.
- No telemetry.
- Should only read user-selected video files.
- If you find a security issue, please report it privately to the maintainer before opening a public issue.

## License

MIT. See `LICENSE`.
