import Foundation

/// One plugin instance's connection. Reading and writing happen on its own queue.
/// Unchecked: everything mutable is only touched on `queue`.
nonisolated final class WrapperConnection: @unchecked Sendable {
    /// Whole lines as they arrive. Ends when the plugin goes away or sends too much.
    let lines: AsyncStream<Data>

    private let descriptor: Int32
    private let queue = DispatchQueue(label: "PluginFinder.wrapper.connection")
    private let source: DispatchSourceRead
    private let continuation: AsyncStream<Data>.Continuation
    private var buffer = LineBuffer()

    /// Takes over the descriptor and closes it at the end.
    init(descriptor: Int32) {
        self.descriptor = descriptor
        (lines, continuation) = AsyncStream.makeStream()
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        // A plugin that stops reading (a hung DAW) must not hold the queue forever.
        var limit = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self] in self?.read() }
        source.setCancelHandler { [continuation] in
            Darwin.close(descriptor)
            continuation.finish()
        }
        source.activate()
    }

    deinit { source.cancel() }

    func send(_ reply: WrapperReply) {
        guard var data = try? JSONEncoder().encode(reply) else { return }
        data.append(UInt8(ascii: "\n"))
        queue.async { [self] in
            guard !source.isCancelled else { return }
            var rest = data[...]
            while !rest.isEmpty {
                let count = rest.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return source.cancel() }
                rest = rest.dropFirst(count)
            }
        }
    }

    /// After anything already sent.
    func close() { queue.async { [self] in source.cancel() } }

    private func read() {
        var bytes = [UInt8](repeating: 0, count: 4096)
        let count = Darwin.read(descriptor, &bytes, bytes.count)
        if count < 0, errno == EINTR || errno == EAGAIN { return }
        guard count > 0, let lines = try? buffer.append(Data(bytes[..<count])) else { return source.cancel() }
        lines.forEach { continuation.yield($0) }
    }
}

/// The Unix socket plugins connect to. Only this user can open it.
nonisolated final class WrapperListener: Sendable {
    enum Failure: Error, Equatable {
        /// Another copy of the app is already answering there.
        case inUse
        case system(String, Int32)
    }

    let path: String
    private let source: DispatchSourceRead

    init(path: String, accept: @escaping @Sendable (WrapperConnection) -> Void) throws {
        self.path = path
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        if Self.isAnswering(path) { throw Failure.inUse }
        unlink(path) // left by a copy that quit or crashed

        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Failure.system("socket", errno) }
        func fail(_ step: String) -> Failure {
            defer { Darwin.close(descriptor) }
            return .system(step, errno)
        }
        guard try Self.withAddress(path, { bind(descriptor, $0, $1) }) == 0 else { throw fail("bind") }
        // Nobody can connect before listen(), so there is no moment when others could get in.
        guard chmod(path, 0o600) == 0 else { throw fail("chmod") }
        guard fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0, listen(descriptor, 16) == 0 else { throw fail("listen") }

        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: DispatchQueue(label: "PluginFinder.wrapper.listener"))
        source.setEventHandler {
            while true {
                let client = Darwin.accept(descriptor, nil, nil)
                guard client >= 0 else { return }
                var user = uid_t.max, group = gid_t.max
                guard getpeereid(client, &user, &group) == 0, user == getuid() else {
                    Darwin.close(client)
                    continue
                }
                _ = fcntl(client, F_SETFL, 0) // accept() passes on O_NONBLOCK; writes here should wait
                accept(WrapperConnection(descriptor: client))
            }
        }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.activate()
    }

    /// Leaves the socket file; the next copy replaces it. Deleting it here could delete that copy's.
    deinit { source.cancel() }

    private static func isAnswering(_ path: String) -> Bool {
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { return false }
        defer { Darwin.close(probe) }
        return (try? withAddress(path) { connect(probe, $0, $1) }) == 0
    }

    static func withAddress<Result>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Result) throws -> Result {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let fits = withUnsafeMutableBytes(of: &address.sun_path) { space in
            let bytes = Array(path.utf8) + [0]
            guard bytes.count <= space.count else { return false }
            space.copyBytes(from: bytes)
            return true
        }
        guard fits else { throw Failure.system("path too long", ENAMETOOLONG) }
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
}
