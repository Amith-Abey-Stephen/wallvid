import Foundation

/// Options for what to play. Shared by `wallvid set` and `wallvid agent`.
struct PlayOptions {
    var path: String
    var interval: TimeInterval = 0
    var includeDuplicates = false
    var allowLowPower = false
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
func loadVideos(from path: String, includeDuplicates: Bool) -> [URL] {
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
