# wallvid

A tiny, open-source macOS tool that plays **videos from a folder** as a real desktop wallpaper (behind icons and widgets), with a focus on safety, simplicity, and low power use.

> Status: **early prototype**. The CLI and background agent work; launch-at-login, multi-display and packaging are next.

## Why

macOS doesn’t support arbitrary video wallpapers natively. Existing options can be heavy, closed-source, permission-heavy, or brittle. `wallvid` aims to be:

- **Native & lightweight** — AVFoundation/VideoToolbox hardware decode, no Electron/webview
- **Safe** — no network, no telemetry, no screen recording/accessibility permissions
- **Power-aware** — pauses when the desktop isn’t visible (target ~0% CPU when paused)
- **Simple** — point it at a folder of videos and run

## What it does

- Desktop-level borderless window (behind desktop icons/widgets)
- `AVQueuePlayer` + `AVPlayerLayer` playback; does not block display sleep
- Single playback gate: you, occlusion, lock, sleep, session state and Low Power Mode must ALL allow playback
- Occlusion changes are debounced to avoid flicker during transitions
- Folder playlist (`.mp4`, `.mov`, `.m4v`), played to the end or switched on a timer
- Duplicate filtering: if `name_optimized.mp4` exists, `name.mp4` is skipped (`--all` includes both)
- A background agent controlled by the `wallvid` CLI over a Unix socket (owner-only, in `~/Library/Application Support/wallvid/`)

### Known limitations

- Desktop only (no lock screen wallpaper)
- Main screen only; multi-display is basic
- No launch at login, menu bar, or wallpaper restore yet
- Not packaged/signed/notarized yet

## Quick start

### Requirements
- macOS 14+
- Xcode Command Line Tools (Swift 5.9+)

### Build
```bash
git clone <your-repo-url>
cd wallvid
swift build -c release
# optional: put it on your PATH
cp .build/release/wallvid /usr/local/bin/
```

### Use
```bash
wallvid set ~/Movies/Wallpapers                  # play each video to its end, then the next
wallvid set ~/Movies/Wallpapers --interval 300   # switch every 5 minutes
wallvid set ~/Movies/Wallpapers --all            # include originals that have *_optimized copies
wallvid set ~/Movies/Wallpapers --allow-low-power  # keep playing in Low Power Mode (default: pause)
wallvid set ~/Movies/clip.mp4                    # a single video

wallvid status
wallvid pause      # stays paused until resume
wallvid resume
wallvid next
wallvid stop       # quits the agent and removes the wallpaper
```

`wallvid set` starts the agent in the background if it isn't running, or switches the running one to the new folder. The agent keeps running after you close the terminal; `wallvid stop` ends it completely. Logs go to `~/Library/Logs/wallvid.log` (capped at ~2 MB, with one `.1` backup).

Run `wallvid help` for every command and option, or `wallvid <command> --help` for one command.

To debug, run the agent in the foreground with logs on stdout (stop with `Ctrl+C`):
```bash
wallvid agent ~/Movies/Wallpapers --interval 20
```

### Uninstall
```bash
wallvid stop
rm "$(command -v wallvid)"
rm -rf ~/Library/Application\ Support/wallvid ~/Library/Logs/wallvid.log*
```

### Quick checks
```bash
# CPU/memory while running
ps -axo pid,%cpu,%mem,rss,comm | grep wallvid
```

For real power measurement, use Activity Monitor (Energy tab) and `powermetrics`.

## Project direction (planned)

MVP goals:
- ~~Folder → desktop wallpaper (`wallvid set <folder>`)~~ ✅
- ~~Playlist controls (`pause/resume/next/stop/status`)~~ ✅
- ~~Pause on covered/lock/sleep/low-power~~ ✅ (power numbers still to be measured)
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
- Validation: occlusion behavior across Spaces/fullscreen/Stage Manager
- Power measurements (playing vs covered vs locked) with reproducible notes
- Multi-display handling with one shared `AVPlayer`
- Folder scanning/filtering and playlist logic

### Development workflow
1. Fork the repo and create a branch:
   ```bash
   git checkout -b feat/your-change
   ```
2. Make focused changes (small PRs are easier to review).
3. Build and test locally:
   ```bash
   swift build -c release
   .build/release/wallvid agent /path/to/video.mp4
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
