import Foundation

/// Options for what to play. Shared by `wallvid set` and `wallvid agent`.
struct PlayOptions {
    var path: String
    var interval: TimeInterval = 0
    var includeDuplicates = false
    var allowLowPower = false
    /// File names to play from the folder; nil means all of them.
    var files: [String]? = nil
}

let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

/// Expands `~` and makes a path absolute against the current directory.
func absolutePath(_ path: String) -> String {
    let expanded = (path as NSString).expandingTildeInPath
    return URL(fileURLWithPath: expanded).standardizedFileURL.path
}

private func isOptimized(_ url: URL) -> Bool {
    url.deletingPathExtension().lastPathComponent.hasSuffix("_optimized")
}

private func baseName(_ url: URL) -> String {
    let name = url.deletingPathExtension().lastPathComponent
    return isOptimized(url) ? String(name.dropLast("_optimized".count)) : name
}

/// Lists playable videos in a file or folder, sorted by name.
/// Unless `includeDuplicates` is set, `name.mp4` is skipped when `name_optimized.mp4` exists.
func loadVideos(from path: String, includeDuplicates: Bool, only: [String]? = nil) -> [URL] {
    let all = allVideos(from: path, includeDuplicates: includeDuplicates)
    guard let only, !only.isEmpty else { return all }
    let wanted = Set(only)
    let picked = all.filter { wanted.contains($0.lastPathComponent) }
    return picked.isEmpty ? all : picked // chosen files gone: fall back to everything
}

private func allVideos(from path: String, includeDuplicates: Bool) -> [URL] {
    let expanded = absolutePath(path)
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir) else { return [] }

    let candidates: [URL]
    if isDir.boolValue {
        let dir = URL(fileURLWithPath: expanded)
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        candidates = items.filter { videoExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    } else {
        let url = URL(fileURLWithPath: expanded)
        candidates = videoExtensions.contains(url.pathExtension.lowercased()) ? [url] : []
    }

    guard !includeDuplicates else { return candidates }

    let optimizedBases = Set(candidates.filter(isOptimized).map(baseName))
    return candidates.filter { url in
        isOptimized(url) || !optimizedBases.contains(baseName(url))
    }
}

// MARK: - Friendly display

/// "beach_optimized.mp4" -> "beach"
func displayName(_ fileName: String) -> String {
    let url = URL(fileURLWithPath: fileName)
    return isOptimized(url) ? baseName(url) : url.deletingPathExtension().lastPathComponent
}

/// "/Users/me/Movies" -> "~/Movies"
func displayPath(_ path: String) -> String {
    let home = NSHomeDirectory()
    return path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}

/// 30 -> "30 seconds", 300 -> "5 minutes", 3600 -> "1 hour", 5000 -> "1h 23m"
func humanDuration(_ seconds: TimeInterval) -> String {
    let s = Int(seconds.rounded())
    func plural(_ n: Int, _ unit: String) -> String { "\(n) \(unit)\(n == 1 ? "" : "s")" }
    if s < 60 { return plural(s, "second") }
    if s % 3600 == 0 { return plural(s / 3600, "hour") }
    if s < 3600 { return s % 60 == 0 ? plural(s / 60, "minute") : "\(s / 60)m \(s % 60)s" }
    let h = s / 3600, m = (s % 3600) / 60
    return m == 0 ? plural(h, "hour") : "\(h)h \(m)m"
}

/// "changes when each video ends" / "changes every 5 minutes"
func switchingText(_ interval: TimeInterval) -> String {
    interval > 0 ? "changes every \(humanDuration(interval))" : "changes when each video ends"
}

/// Plain-language reasons for the agent's pause codes.
func friendlyReason(_ code: String) -> String {
    switch code {
    case "paused by user": return "you paused it"
    case "desktop covered": return "windows are covering the desktop"
    case "low power mode": return "your Mac is in Low Power Mode"
    case "screen locked": return "the screen is locked"
    case "display asleep": return "the display is asleep"
    case "session inactive": return "another user is using the Mac"
    case "no display": return "no display is connected"
    case "no playlist": return "no videos are chosen yet"
    default: return code
    }
}
