import Foundation

// MARK: - Saved settings (what to play at login)

struct SavedConfig: Codable {
    var path: String
    var interval: Double
    var includeDuplicates: Bool
    var allowLowPower: Bool
    var files: [String]?

    init(_ o: PlayOptions) {
        path = o.path
        interval = o.interval
        includeDuplicates = o.includeDuplicates
        allowLowPower = o.allowLowPower
        files = o.files
    }

    var options: PlayOptions {
        PlayOptions(path: path, interval: interval, includeDuplicates: includeDuplicates,
                    allowLowPower: allowLowPower, files: files)
    }

    static var url: URL { Paths.supportDir.appendingPathComponent("config.json") }

    static func load() -> SavedConfig? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SavedConfig.self, from: data)
    }

    func save() throws {
        try Paths.ensureSupportDir()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: SavedConfig.url, options: .atomic)
    }
}

// MARK: - Launch at login (a per-user LaunchAgent)
//
// SMAppService needs an .app bundle; wallvid is a plain CLI, so we write a classic
// LaunchAgent plist. launchd loads it at the next login. Nothing is started now.

enum LoginItem {
    static let label = "local.wallvid.agent"

    static var plistPath: String {
        (NSHomeDirectory() as NSString).appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool { FileManager.default.fileExists(atPath: plistPath) }

    /// The program path the login item runs, if enabled.
    static var registeredProgram: String? {
        guard let data = FileManager.default.contents(atPath: plistPath),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let args = plist["ProgramArguments"] as? [String]
        else { return nil }
        return args.first
    }

    static func enable(program: String) throws {
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [program, "agent", "--background", "--resume"],
            "RunAtLoad": true,
            // Restart only after a crash; `wallvid stop` exits cleanly and stays stopped.
            "KeepAlive": ["SuccessfulExit": false],
            // Needs the window server: only run in GUI login sessions.
            "LimitLoadToSessionType": "Aqua",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        let dir = (plistPath as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try data.write(to: URL(fileURLWithPath: plistPath), options: .atomic)
    }

    static func disable() throws {
        guard isEnabled else { return }
        try FileManager.default.removeItem(atPath: plistPath)
    }
}

/// The path this binary was invoked by, keeping symlinks (e.g. a Homebrew link in
/// /opt/homebrew/bin) so the login item survives upgrades.
func invokedProgramPath() -> String {
    let argv0 = CommandLine.arguments[0]
    if argv0.contains("/") { return absolutePath(argv0) }
    let searchPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
    for dir in searchPath.split(separator: ":") {
        let candidate = (String(dir) as NSString).appendingPathComponent(argv0)
        if FileManager.default.isExecutableFile(atPath: candidate) { return absolutePath(candidate) }
    }
    return Bundle.main.executablePath ?? absolutePath(argv0)
}
