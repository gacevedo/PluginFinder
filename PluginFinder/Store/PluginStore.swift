import AVFoundation
import Foundation
import Observation
import SwiftData
import os

/// The app's source of truth for installed plugins: loads the cache, rescans, and persists.
@Observable
final class PluginStore {
    private(set) var plugins: [Plugin] = []
    private(set) var isScanning = false
    private(set) var lastScan: Date?

    @ObservationIgnored private let container: ModelContainer?
    @ObservationIgnored private let scanner: PluginScanner
    @ObservationIgnored private var rescanRequested = false
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var registrationObserver: NSObjectProtocol?

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.gabrielacevedo.pluginfinder", category: "store")
    private static let lastScanKey = "lastScan"

    init(container: ModelContainer? = PluginStore.makeContainer(), scanner: PluginScanner = PluginScanner()) {
        self.container = container
        self.scanner = scanner
        lastScan = UserDefaults.standard.object(forKey: Self.lastScanKey) as? Date
    }

    static func makeContainer() -> ModelContainer? {
        do {
            let folder = URL.applicationSupportDirectory.appending(path: "PluginFinder", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let config = ModelConfiguration(url: folder.appending(path: "Plugins.store"))
            return try ModelContainer(for: PluginRecord.self, configurations: config)
        } catch {
            log.error("Could not open plugin cache: \(error.localizedDescription)")
            return nil
        }
    }

    /// Loads the cached inventory from the last scan.
    func loadCache() {
        guard let context = container?.mainContext else { return }
        do {
            let records = try context.fetch(FetchDescriptor<PluginRecord>(sortBy: [SortDescriptor(\.name)]))
            plugins = records.map(\.plugin)
        } catch {
            Self.log.error("Could not read plugin cache: \(error.localizedDescription)")
        }
    }

    /// Scans in the background. Calls made during a scan queue exactly one more scan.
    func rescan() async {
        if isScanning {
            rescanRequested = true
            return
        }
        isScanning = true
        defer { isScanning = false }

        repeat {
            rescanRequested = false
            let scanner = scanner
            let found = await Task.detached(priority: .utility) { scanner.scan() }.value
            plugins = found
            lastScan = .now
            UserDefaults.standard.set(lastScan, forKey: Self.lastScanKey)
            save(found)
            Self.log.info("Scan found \(found.count) plugins")
        } while rescanRequested
    }

    /// Rescan shortly after a burst of changes (installers touch many files).
    func scheduleRescan(after delay: Duration = .seconds(2)) {
        debounceTask?.cancel()
        debounceTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await rescan()
        }
    }

    /// Rescans automatically when plugin folders or AU registrations change.
    func startWatching() {
        let watcher = FolderWatcher { [weak self] in self?.scheduleRescan() }
        watcher.start(folders: PluginScanner.watchedFolders())
        self.watcher = watcher

        registrationObserver = NotificationCenter.default.addObserver(
            forName: AVAudioUnitComponentManager.registrationsChangedNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRescan() }
        }
    }

    private func save(_ plugins: [Plugin]) {
        guard let context = container?.mainContext else { return }
        do {
            try context.delete(model: PluginRecord.self)
            plugins.forEach { context.insert(PluginRecord($0)) }
            try context.save()
        } catch {
            Self.log.error("Could not save plugin cache: \(error.localizedDescription)")
        }
    }
}
