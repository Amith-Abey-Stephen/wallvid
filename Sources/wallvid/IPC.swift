import Foundation

// Control channel between the `wallvid` CLI and the agent: a Unix domain socket
// in the user's Application Support folder. One JSON line in, one JSON line out.

enum Paths {
    static let supportDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("wallvid", isDirectory: true)
    }()
    static var socket: String { supportDir.appendingPathComponent("agent.sock").path }
    static var lock: String { supportDir.appendingPathComponent("agent.lock").path }
    static var log: String { (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs/wallvid.log") }

    static func ensureSupportDir() throws {
        try FileManager.default.createDirectory(
            at: supportDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}

struct Request: Codable {
    var command: String
    var path: String? = nil
    var interval: Double? = nil
    var includeDuplicates: Bool? = nil
    var allowLowPower: Bool? = nil
    var files: [String]? = nil
}

struct AgentStatus: Codable {
    var pid: Int32
    var state: String          // "idle" | "playing" | "paused"
    var reason: String?        // why it is paused
    var current: String?
    var index: Int
    var count: Int
    var source: String?
    var interval: Double
    var includeDuplicates: Bool
    var allowLowPower: Bool
    var displays: Int? = nil
    var nextSwitchIn: Double? = nil // seconds until the timer changes video
}

struct Response: Codable {
    var ok: Bool
    var message: String? = nil
    var status: AgentStatus? = nil
}

enum IPCError: Error, CustomStringConvertible {
    case notRunning
    case io(String)

    var description: String {
        switch self {
        case .notRunning: return "wallvid is not running"
        case .io(let msg): return msg
        }
    }
}

private func errnoString() -> String { String(cString: strerror(errno)) }

private func makeAddress(_ path: String) -> sockaddr_un? {
    var addr = sockaddr_un()
    let bytes = path.utf8CString
    guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
    addr.sun_family = sa_family_t(AF_UNIX)
    addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &addr.sun_path) { dst in
        bytes.withUnsafeBytes { dst.copyMemory(from: $0) }
    }
    return addr
}

private func withSockaddr<T>(_ addr: inout sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
    withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
}

private func configureSocket(_ fd: Int32, timeoutSeconds: Int) {
    var tv = timeval(tv_sec: timeoutSeconds, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
}

private func writeAll(_ fd: Int32, _ data: Data) -> Bool {
    data.withUnsafeBytes { raw -> Bool in
        guard let base = raw.baseAddress else { return true }
        var offset = 0
        while offset < raw.count {
            let n = Darwin.write(fd, base + offset, raw.count - offset)
            if n < 0 {
                if errno == EINTR { continue }
                return false
            }
            offset += n
        }
        return true
    }
}

/// Reads up to the first newline (or EOF). Returns nil on error or empty input.
private func readMessage(_ fd: Int32, limit: Int = 64 * 1024) -> Data? {
    var data = Data()
    var buf = [UInt8](repeating: 0, count: 4096)
    while data.count < limit {
        let n = Darwin.read(fd, &buf, buf.count)
        if n < 0 {
            if errno == EINTR { continue }
            return nil
        }
        if n == 0 { break }
        data.append(buf, count: n)
        if let newline = data.firstIndex(of: 0x0A) { return data.prefix(upTo: newline) }
    }
    return data.isEmpty ? nil : data
}

// MARK: - Client

func sendRequest(_ request: Request, timeoutSeconds: Int = 5) throws -> Response {
    guard var addr = makeAddress(Paths.socket) else { throw IPCError.io("socket path too long: \(Paths.socket)") }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw IPCError.io("socket: \(errnoString())") }
    defer { close(fd) }
    configureSocket(fd, timeoutSeconds: timeoutSeconds)

    guard withSockaddr(&addr, { connect(fd, $0, $1) }) == 0 else { throw IPCError.notRunning }

    var payload = try JSONEncoder().encode(request)
    payload.append(0x0A)
    guard writeAll(fd, payload) else { throw IPCError.io("could not send to agent: \(errnoString())") }
    shutdown(fd, SHUT_WR)

    guard let reply = readMessage(fd) else { throw IPCError.io("no reply from agent") }
    return try JSONDecoder().decode(Response.self, from: reply)
}

// MARK: - Server (agent side)

/// Accepts connections on the main queue. Only the same user may talk to it.
final class IPCServer {
    private let path: String
    private let handler: (Request) -> Response
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?

    init(path: String, handler: @escaping (Request) -> Response) {
        self.path = path
        self.handler = handler
    }

    func start() throws {
        guard var addr = makeAddress(path) else { throw IPCError.io("socket path too long: \(path)") }
        unlink(path) // stale socket from a crashed agent; the agent lock guarantees we're the only one

        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw IPCError.io("socket: \(errnoString())") }

        let oldMask = umask(0o077) // socket file readable/writable by owner only
        let bound = withSockaddr(&addr) { bind(fd, $0, $1) }
        umask(oldMask)
        guard bound == 0 else { throw IPCError.io("bind \(path): \(errnoString())") }
        guard listen(fd, 8) == 0 else { throw IPCError.io("listen: \(errnoString())") }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)

        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        src.setEventHandler { [weak self] in self?.acceptPending() }
        src.resume()
        source = src
    }

    func stop() {
        source?.cancel()
        source = nil
        if fd >= 0 {
            close(fd)
            fd = -1
        }
        unlink(path)
    }

    private func acceptPending() {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 { return }
            serve(client)
        }
    }

    private func serve(_ client: Int32) {
        defer { close(client) }
        // Accepted sockets inherit O_NONBLOCK on Darwin; we want blocking reads with a timeout.
        let flags = fcntl(client, F_GETFL)
        _ = fcntl(client, F_SETFL, flags & ~O_NONBLOCK)

        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(client, &uid, &gid) == 0, uid == getuid() else { return }

        configureSocket(client, timeoutSeconds: 2)
        let response: Response
        if let data = readMessage(client), let request = try? JSONDecoder().decode(Request.self, from: data) {
            response = handler(request)
        } else {
            response = Response(ok: false, message: "bad request")
        }
        if var out = try? JSONEncoder().encode(response) {
            out.append(0x0A)
            _ = writeAll(client, out)
        }
    }
}

/// Single-instance guard: an exclusive lock held for the agent's lifetime.
/// Returns the open fd (keep it open), or nil if another agent holds it.
func acquireAgentLock() -> Int32? {
    let fd = open(Paths.lock, O_RDWR | O_CREAT, 0o600)
    guard fd >= 0 else { return nil }
    if flock(fd, LOCK_EX | LOCK_NB) != 0 {
        close(fd)
        return nil
    }
    return fd
}
