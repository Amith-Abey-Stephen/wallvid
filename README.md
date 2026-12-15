# wallvid

A tiny, open-source macOS tool that plays **videos from a folder** as a real desktop wallpaper (behind icons and widgets), with a focus on safety, simplicity, and low power use.

> Status: **early prototype**. The CLI, background agent, launch at login and multi-display work; packaging is next.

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
- Every connected display shows the same video from one shared player (decoded once); displays can be added/removed while it runs
- A background agent controlled by the `wallvid` CLI over a Unix socket (owner-only, in `~/Library/Application Support/wallvid/`)

### Known limitations

- Desktop only (no lock screen wallpaper)
- Same video on every display (no per-display folders yet)
- No menu bar or wallpaper restore yet
- No prebuilt signed/notarized download yet (Homebrew builds from source)

## Install

### Homebrew
```bash
brew install amith-abey-stephen/tap/wallvid
wallvid
```
Homebrew builds it from source on your Mac (about a minute), so nothing prebuilt is downloaded and Gatekeeper has nothing to block. Uninstall with `wallvid login off && wallvid stop && brew uninstall wallvid`.

### From source

#### Requirements
- macOS 14+
- Xcode Command Line Tools (Swift 5.9+)

#### Build
```bash
git clone <your-repo-url>
cd wallvid
swift build -c release
# optional: put it on your PATH
cp .build/release/wallvid /usr/local/bin/
```

### Use
The easiest way: run `wallvid` with no arguments. It asks a few questions (folder, how to switch, Low Power Mode, launch at login), shows a summary and starts. You can drag a folder from Finder into the terminal. When it's already running, `wallvid` shows a menu instead: pause/resume, next, change setup, launch at login, stop. `wallvid setup` always opens the questions.

Or use commands directly:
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

### Launch at login
```bash
wallvid login on    # start at login, playing the folder/options from your last `wallvid set`
wallvid login       # show whether it's on
wallvid login off
```
This writes a per-user LaunchAgent (`~/Library/LaunchAgents/local.wallvid.agent.plist`); `SMAppService` needs an `.app` bundle, which a CLI doesn't have. launchd restarts the agent if it crashes, but not after `wallvid stop` (it comes back at the next login). Install `wallvid` somewhere permanent (e.g. `/usr/local/bin`) before `wallvid login on`, since the login item stores its path. macOS lists it under System Settings › General › Login Items & Extensions.

`wallvid set` starts the agent in the background if it isn't running, or switches the running one to the new folder. The agent keeps running after you close the terminal; `wallvid stop` ends it completely. Logs go to `~/Library/Logs/wallvid.log` (capped at ~2 MB, with one `.1` backup).

Run `wallvid help` for every command and option, or `wallvid <command> --help` for one command.

To debug, run the agent in the foreground with logs on stdout (stop with `Ctrl+C`):
```bash
wallvid agent ~/Movies/Wallpapers --interval 20
```

### Uninstall
```bash
wallvid login off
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
- ~~Launch at login~~ ✅ (LaunchAgent plist; `SMAppService` once there's an app bundle)
- ~~Homebrew install~~ ✅ (formula that builds from source)
- Signed/notarized prebuilt binary (needs a Developer ID certificate)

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
- Multi-display testing (hot-plug, different resolutions, arrangement changes)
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

### Releasing
1. Bump `version` in `Sources/wallvid/main.swift`, commit, then tag and push:
   ```bash
   git tag v0.1.0 && git push origin master v0.1.0
   ```
2. Regenerate the formula in the tap repo (`github.com/Amith-Abey-Stephen/homebrew-tap`) and push it:
   ```bash
   scripts/make-formula.sh 0.1.0 > ../homebrew-tap/Formula/wallvid.rb
   ```

## Security & privacy

- No network access by design.
- No telemetry.
- Should only read user-selected video files.
- If you find a security issue, please report it privately to the maintainer before opening a public issue.

## License

MIT. See `LICENSE`.
