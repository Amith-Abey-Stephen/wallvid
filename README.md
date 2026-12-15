# wallvid

**Turn your favourite videos into your Mac's desktop wallpaper.**

Pick a folder of videos and wallvid plays them behind your desktop icons and widgets, like a live wallpaper. It's free, open source, and built to be light on your battery.

- 🎬 **Any video you like:** `.mp4`, `.mov` or `.m4v` files from any folder
- 🔋 **Battery-friendly:** pauses by itself when you can't see the desktop, when the screen is locked or asleep, and in Low Power Mode
- 🖥️ **Every screen:** the same video plays on all your monitors
- 🚀 **Starts with your Mac:** optional, if you want it there every time you log in
- 🔒 **Private:** no internet access, no tracking, no special permissions

> wallvid is new (version 0.1). It works well on a single screen; multi-monitor support is newer and less tested. Feedback is welcome!

---

## What you need

- A Mac running **macOS 14 (Sonoma) or newer**
- [**Homebrew**](https://brew.sh), a free, popular tool for installing apps from the Terminal. Don't have it? Open **Terminal** (press `⌘ Space`, type *Terminal*, press Enter), paste the install command from [brew.sh](https://brew.sh), and follow the steps.

You do **not** need Xcode.

## Install

Open **Terminal** and paste:

```bash
brew install amith-abey-stephen/tap/wallvid
```

- The first time, Homebrew asks **"Do you want to proceed with the trust change?"**. Type `y`; that's Homebrew checking you want to install from wallvid's own source.
- On Apple Silicon Macs (M1 and newer) it installs in seconds. Intel Macs build it first, which takes about a minute.
- You may see notes from Homebrew itself (for example about updating Xcode). They're harmless and don't affect wallvid.

## Get started

In Terminal, type:

```bash
wallvid
```

You'll see the wallvid logo and a short guided setup. Each choice is a single number key (`0` goes back):

1. **Choose your videos folder.** Press `1` to pick it in a Finder window, press the number of a common folder (like Movies or Downloads), or drag a folder from Finder into the Terminal window.
2. **Choose which videos play.** All of them are on to start; press a video's number to turn it off, then Enter.
3. **Choose how often the video changes:** when each video ends, every 5 minutes, every hour, every day, or your own time.
4. **Start with your Mac?** Press `1` to have it start every time you log in.

```
  wallvid  ›  Setup · Step 1: your videos
  ────────────────────────────────────────────

  Where are your videos?

     1   Browse in Finder…      opens a window to pick a folder
     2   Movies                 ~/Movies  ·  3 videos
     3   Type or paste a path
     0   Back
```

When it's done you'll see **✓ All set! Your wallpaper is playing.** You can close Terminal; the wallpaper keeps playing.

### Where's my folder?

- **Easiest:** press `1` and pick the folder in the window that opens.
- **Drag and drop:** drag the folder from Finder into the Terminal window.
- **Copy its path:** in Finder, right-click the folder, hold the **Option (⌥)** key, and choose **Copy "…" as Pathname**. Then choose **Type or paste a path** in wallvid and paste.

## Everyday use

Type `wallvid` any time. It shows what's playing and a menu that stays open until you press `0`:

```
  ▶ Playing beach
    video 1 of 3  ·  changes every hour (next in 42 minutes)
    from ~/Movies/Wallpapers  ·  starts at login

     1   Pause
     2   Next video
     3   Choose videos    pick which ones play
     4   Change folder
     5   Options          timing, Low Power Mode, start at login
     6   Stop wallpaper
     0   Quit             the wallpaper keeps playing
```

Prefer typing commands? These work too:

| Type this | What it does |
|---|---|
| `wallvid` | open wallvid (setup the first time, then the menu) |
| `wallvid status` | see what's playing, or why it's paused |
| `wallvid pause` / `wallvid resume` | pause, or play again |
| `wallvid next` | skip to the next video |
| `wallvid stop` | turn the video wallpaper off |
| `wallvid setup` | run the guided setup again |
| `wallvid help` | list every command and option |

## Good to know

- **It pauses itself to save power** when the desktop is covered by windows, the screen is locked or asleep, or your Mac is in Low Power Mode. `wallvid status` tells you why it's paused. To keep playing in Low Power Mode, open `wallvid` and go to **Options**.
- **No sound.** Videos always play muted.
- **Your screen can still go to sleep** as normal. wallvid never keeps it awake.
- **Start at login:** turn it on or off in `wallvid` › **Options**, or with `wallvid login on` / `wallvid login off`. The first time, macOS may show a "Background Items Added" notice; that's wallvid. You'll find it under **System Settings › General › Login Items & Extensions**.
- **Duplicate files:** if a folder has both `beach.mp4` and `beach_optimized.mp4`, wallvid plays only the optimized one.
- **Big videos use more battery.** For the lightest wallpaper, use 1080p or 4K H.264/HEVC files.

## Troubleshooting

**The wallpaper isn't playing.** Type `wallvid status`. It tells you why, for example:
- `⏸ Paused: windows are covering the desktop`: it plays again when you can see the desktop.
- `⏸ Paused: your Mac is in Low Power Mode`: turn off Low Power Mode, or in `wallvid` go to **Options › In Low Power Mode** and choose to keep playing.
- `⏸ Paused: you paused it`: type `wallvid resume`.
- `○ The wallpaper is off`: type `wallvid` and press `1` (Start wallpaper).

**It didn't start after I restarted my Mac.** Check that it's set to start at login with `wallvid login`, and that it's switched on under System Settings › General › Login Items & Extensions.

**Something else is wrong.** The log is at `~/Library/Logs/wallvid.log`. Please [open an issue](https://github.com/Amith-Abey-Stephen/wallvid/issues) and include what `wallvid status` says.

## Uninstall

```bash
wallvid login off && wallvid stop && brew uninstall wallvid
```

To also remove saved settings and logs:

```bash
rm -rf ~/Library/Application\ Support/wallvid ~/Library/Logs/wallvid.log*
```

## Privacy

wallvid never connects to the internet, collects no data, and only reads the videos you point it at. It doesn't need screen recording or accessibility permissions.

---

# For developers

Everything below is about how wallvid works and how to build it yourself.

## How it works

- **A background agent and a command-line tool.** `wallvid set` (or the setup questions) starts the agent in the background; the other commands talk to it over a Unix socket that only your user can access (`~/Library/Application Support/wallvid/agent.sock`).
- **The wallpaper:** one borderless window per display at desktop level (behind icons and widgets), all showing a single `AVQueuePlayer` through `AVPlayerLayer`s, so the video is decoded once (hardware decode via AVFoundation/VideoToolbox).
- **One playback gate:** it plays only when *all* of these allow it: not paused by you, at least one display, desktop visible on some display (window occlusion, debounced to avoid flicker), screen unlocked, display awake, session active (fast user switching), and Low Power Mode off unless allowed.
- **Display sleep:** `preventsDisplaySleepDuringVideoPlayback = false`.
- **Launch at login:** a per-user LaunchAgent (`~/Library/LaunchAgents/local.wallvid.agent.plist`) that replays the last `wallvid set`. launchd restarts it after a crash but not after `wallvid stop`. (`SMAppService` needs an `.app` bundle; that comes with the planned menu bar app.)
- **Files:** settings in `~/Library/Application Support/wallvid/config.json`; log at `~/Library/Logs/wallvid.log`, rotated at ~2 MB with one `.1` backup.

## Command reference

```bash
wallvid set <file-or-folder> [--interval <seconds>] [--all] [--allow-low-power]
wallvid pause | resume | next | status | stop
wallvid login [on|off]
wallvid setup
wallvid agent [<file-or-folder> options]   # run in the foreground with logs on stdout (Ctrl+C to stop)
wallvid help [<command>]  |  wallvid <command> --help
wallvid version
```

| Option | Meaning |
|---|---|
| `--interval <seconds>` | switch videos on a timer (default: play each video to its end) |
| `--all` | also play `name.mp4` when `name_optimized.mp4` exists |
| `--allow-low-power` | keep playing in Low Power Mode (default: pause) |

## Build from source

Requires macOS 14+ and the Xcode Command Line Tools (Swift 5.9+).

```bash
git clone https://github.com/Amith-Abey-Stephen/wallvid.git
cd wallvid
swift build -c release
.build/release/wallvid
```

To use your build everywhere, copy it onto your PATH (do this before `wallvid login on`, since the login item stores the program's path):

```bash
sudo cp .build/release/wallvid /usr/local/bin/
```

## Project layout

| Path | What's in it |
|---|---|
| `Sources/wallvid/main.swift` | command-line parsing, help text, client commands |
| `Sources/wallvid/Agent.swift` | the agent: windows, player, playback gate, log |
| `Sources/wallvid/IPC.swift` | Unix socket protocol (client and server), single-instance lock |
| `Sources/wallvid/Playlist.swift` | finding videos in a folder, duplicate filtering |
| `Sources/wallvid/Login.swift` | saved settings and the launch-at-login LaunchAgent |
| `Sources/wallvid/Wizard.swift` | guided setup, home menu, folder/video/timing pickers |
| `Sources/wallvid/Terminal.swift` | banner, colours, single-key input, full-screen session |
| `scripts/make-formula.sh` | generates the Homebrew formula for a release |
| `scripts/make-bottle.sh` | builds and checks the prebuilt Apple Silicon bottle, writes the final formula |

## Roadmap

Done:
- ✅ Folder → desktop wallpaper, playlist controls, power-aware pausing
- ✅ Launch at login
- ✅ Multiple displays (one shared player)
- ✅ Guided setup and menu (single key presses, Finder folder picker, choose which videos play)
- ✅ Homebrew install (prebuilt on Apple Silicon)

Next:
- Menu bar app (no Terminal needed), distributed as a signed and notarized `.dmg`
- Power measurements (playing vs covered vs locked)

Later:
- Per-display folders
- Time-of-day playlists
- First-frame sync and saving/restoring the original wallpaper
- Optional `convert` (AVAssetExportSession, no ffmpeg dependency)

Not planned: web wallpapers, audio-reactive effects, a store, a heavy settings UI, telemetry or network features.

## Contributing

Contributions are welcome. Good places to start:
- Testing occlusion behaviour across Spaces, full-screen apps and Stage Manager
- Power measurements with reproducible notes (Activity Monitor's Energy tab, `powermetrics`)
- Multi-display testing (hot-plug, different resolutions, arrangement changes)

Workflow:
1. Fork the repo and create a branch: `git checkout -b feat/your-change`
2. Keep changes focused; small PRs are easier to review.
3. Build and test: `swift build -c release && .build/release/wallvid agent /path/to/video.mp4`
4. Open a pull request with what changed, why, and how you tested (macOS version, Apple Silicon/Intel, single/multi-display).

Guidelines:
- Keep it **small, native and dependency-free**; prefer Apple frameworks (AVFoundation, AppKit).
- No telemetry, analytics or network calls.
- Be careful with power: use notifications rather than polling or timers.
- For behaviour changes, include a short before/after note, screenshot or video.

## Releasing

1. Bump `version` in `Sources/wallvid/main.swift`, commit, then tag and push:
   ```bash
   git tag v0.2.0 && git push origin master v0.2.0
   ```
2. Build the Apple Silicon bottle (prebuilt package). The script builds it, checks it installs, and writes the formula. Run `brew uninstall wallvid` first if you have it installed.
   ```bash
   scripts/make-bottle.sh 0.2.0
   ```
3. On GitHub, open the `v0.2.0` tag, create a release, attach `dist/wallvid-0.2.0.arm64_sonoma.bottle.tar.gz`, and publish.
4. Update the [tap](https://github.com/Amith-Abey-Stephen/homebrew-tap):
   ```bash
   cp dist/wallvid.rb ../homebrew-tap/Formula/wallvid.rb
   cd ../homebrew-tap && git commit -am "wallvid 0.2.0" && git push
   ```

Without step 2–3 (`scripts/make-formula.sh <version>` alone), the formula builds from source on every Mac.

## Security

If you find a security issue, please report it privately to the maintainer before opening a public issue.

## License

MIT. See [`LICENSE`](LICENSE).
