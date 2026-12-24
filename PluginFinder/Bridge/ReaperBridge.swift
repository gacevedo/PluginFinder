import AppKit

/// A running copy of REAPER that plugins can be inserted in. Scripts are handed over with REAPER's
/// own `-nonewinst` option, so nothing has to be installed or turned on in REAPER.
final class ReaperBridge {
    enum Failure: LocalizedError, Equatable {
        case noTrack, notFound, notLoaded, noReply, notRunning, failed
        /// The rest of the chain was inserted without these.
        case leftOut([String])

        var errorDescription: String? {
            switch self {
            case .noTrack: "Select a track in REAPER first."
            case .notFound: "This isn't in REAPER's plugin list. Rescan plugins in REAPER's settings."
            case .notLoaded: "REAPER couldn't load this plugin."
            case .noReply: "REAPER didn't answer. It may be showing a dialog or still loading the plugin."
            case .notRunning: "REAPER is no longer running."
            case .leftOut(let names): "Inserted without \(names.formatted(.list(type: .and))): not available in REAPER."
            case .failed: "The plugin couldn't be inserted in REAPER."
            }
        }

        /// Reads ReaperInsert.lua's outcome; nil when everything was inserted.
        init?(reply: String, script: ReaperScript) {
            let lines = reply.split(separator: "\n")
            guard lines.first == "done" else {
                self = lines.first == "no-track" ? .noTrack : .failed
                return
            }
            let problems = lines.dropFirst().map { $0.split(separator: " ") }
            if problems.isEmpty { return nil }
            if problems.count >= script.items.count {
                self = problems.contains { $0.first == "not-loaded" } ? .notLoaded : .notFound
                return
            }
            self = .leftOut(problems.compactMap { $0.last.flatMap { Int($0) } }
                .filter { script.items.indices.contains($0 - 1) }.map { script.items[$0 - 1].name })
        }
    }

    static let bundleIdentifier = "com.cockos.reaper"
    /// REAPER ignores a script it gets to later than this.
    private static let startLimit: TimeInterval = 8
    /// Longer, since a script that did start may be loading slow plugins.
    private static let replyLimit: TimeInterval = 20
    private static let replyLimitPerExtraPlugin: TimeInterval = 10

    private let app: NSRunningApplication
    private let executable: URL

    /// nil unless the app is REAPER.
    init?(app: NSRunningApplication?) {
        guard let app, app.bundleIdentifier == Self.bundleIdentifier, let executable = app.executableURL else { return nil }
        self.app = app
        self.executable = executable
    }

    /// Adds the plugins to every selected track and returns once REAPER confirms it.
    func insert(_ script: ReaperScript) async throws {
        guard let resource = Bundle.main.url(forResource: "ReaperInsert", withExtension: "lua") else { throw Failure.failed }
        let body = try String(contentsOf: resource, encoding: .utf8)
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "PluginFinder-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "Insert.lua")
        let reply = folder.appending(path: "reply")
        let start = Date.now
        try script.source(reply: reply, deadline: start + Self.startLimit, body: body)
            .write(to: file, atomically: true, encoding: .utf8)

        // Without a running copy that uses the same settings folder, `-nonewinst` opens a new REAPER.
        guard !app.isTerminated else { throw Failure.notRunning }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["-nonewinst", "-noactivate"]
            + Self.settingsArguments(in: ProcessArguments.of(app.processIdentifier)) + [file.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()

        let limit = Self.replyLimit + Self.replyLimitPerExtraPlugin * Double(script.items.count - 1)
        while Date.now < start + limit {
            if let text = try? String(contentsOf: reply, encoding: .utf8) {
                try? FileManager.default.removeItem(at: folder)
                if let failure = Failure(reply: text, script: script) { throw failure }
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        // The folder stays for a REAPER that still gets to it; macOS clears it later.
        throw Failure.noReply
    }

    /// The options that choose REAPER's settings folder, which is also how it finds its running copy.
    nonisolated static func settingsArguments(in arguments: [String]) -> [String] {
        ["-cfgfile", "-profile"].flatMap { option -> [String] in
            guard let index = arguments.firstIndex(of: option), index + 1 < arguments.count else { return [] }
            return [option, arguments[index + 1]]
        }
    }
}

/// The command line another process of this user was started with.
nonisolated enum ProcessArguments {
    static func of(_ pid: pid_t) -> [String] {
        var query = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&query, 3, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&query, 3, &buffer, &size, nil, 0) == 0 else { return [] }
        return parse(Array(buffer.prefix(size)))
    }

    /// Layout: argument count (Int32), executable path, zero padding, arguments, environment.
    static func parse(_ buffer: [UInt8]) -> [String] {
        let header = MemoryLayout<Int32>.size
        guard buffer.count > header else { return [] }
        let count = buffer.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        let afterPath = buffer[header...].drop { $0 != 0 }.drop { $0 == 0 }
        guard count > 0 else { return [] }
        return afterPath.split(separator: 0, maxSplits: count, omittingEmptySubsequences: false)
            .prefix(count).map { String(decoding: $0, as: UTF8.self) }
    }
}
