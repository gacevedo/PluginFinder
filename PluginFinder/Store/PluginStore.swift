import AVFoundation
import Foundation
import Observation
import SwiftData
import os

/// The app's source of truth for installed plugins: loads the cache, rescans, classifies
/// plugins with the knowledge base, and keeps the user's Library edits.
@Observable
final class PluginStore {
    /// Installed plugins with categories, character and the user's edits applied.
    private(set) var plugins: [Plugin] = []
    private(set) var edits: [String: PluginEdits] = [:]
    /// Ids of the starred plugins, installed or not.
    private(set) var favorites: Set<Plugin.ID> = []
    private(set) var isScanning = false
    private(set) var lastScan: Date?

    @ObservationIgnored private let container: ModelContainer?
    @ObservationIgnored private let scanner: PluginScanner
    @ObservationIgnored private let knowledge: KnowledgeBase
    @ObservationIgnored private let editsFile: PluginEditsFile?
    @ObservationIgnored private let favoritesFile: FavoritesFile?
    /// Plugins as scanned, before classification.
    @ObservationIgnored private var scanned: [Plugin] = []
    @ObservationIgnored private var rescanRequested = false
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var registrationObserver: NSObjectProtocol?

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.gabrielacevedo.pluginfinder", category: "store")
    private static let lastScanKey = "lastScan"

    init(
        container: ModelContainer? = PluginStore.makeContainer(),
        scanner: PluginScanner = PluginScanner(),
        knowledge: KnowledgeBase = .bundled,
        editsFile: PluginEditsFile? = .standard,
        favoritesFile: FavoritesFile? = .standard
    ) {
        self.container = container
        self.scanner = scanner
        self.knowledge = knowledge
        self.editsFile = editsFile
        self.favoritesFile = favoritesFile
        lastScan = UserDefaults.standard.object(forKey: Self.lastScanKey) as? Date
        do {
            edits = try editsFile?.load() ?? [:]
        } catch {
            Self.log.error("Could not read Library edits: \(error.localizedDescription)")
        }
        do {
            favorites = try favoritesFile?.load() ?? []
        } catch {
            Self.log.error("Could not read favorites: \(error.localizedDescription)")
        }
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
            setScanned(records.map(\.plugin))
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
            setScanned(found)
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

    // MARK: - Library edits

    /// What PluginFinder worked out for a plugin, ignoring the user's edits.
    func automaticProfile(for plugin: Plugin) -> PluginProfile {
        PluginClassifier.profile(for: plugin, knowledge: knowledge)
    }

    func edit(_ id: Plugin.ID, _ change: (inout PluginEdits) -> Void) {
        var edit = edits[id] ?? PluginEdits()
        change(&edit)
        edits[id] = edit.isEmpty ? nil : edit
        saveEdits()
        reclassify(ids: [id])
    }

    func resetEdits(for id: Plugin.ID) {
        guard edits.removeValue(forKey: id) != nil else { return }
        saveEdits()
        reclassify(ids: [id])
    }

    // MARK: - Favorites

    func toggleFavorite(_ id: Plugin.ID) {
        guard let index = plugins.firstIndex(where: { $0.id == id }) else { return } // a suggestion that isn't installed
        if favorites.remove(id) == nil { favorites.insert(id) }
        plugins[index].isFavorite = favorites.contains(id)
        do {
            try favoritesFile?.save(favorites)
        } catch {
            Self.log.error("Could not save favorites: \(error.localizedDescription)")
        }
    }

    private func saveEdits() {
        do {
            try editsFile?.save(edits)
        } catch {
            Self.log.error("Could not save Library edits: \(error.localizedDescription)")
        }
    }

    /// Shows these plugins as if a scan had found them. For tests.
    func show(_ found: [Plugin]) { setScanned(found) }

    private func setScanned(_ found: [Plugin]) {
        scanned = found
        plugins = found.map(prepared)
    }

    private func reclassify(ids: Set<Plugin.ID>) {
        for index in plugins.indices where ids.contains(plugins[index].id) {
            guard let raw = scanned.first(where: { $0.id == plugins[index].id }) else { continue }
            plugins[index] = prepared(raw)
        }
    }

    private func prepared(_ scanned: Plugin) -> Plugin {
        var plugin = PluginClassifier.classify(scanned, knowledge: knowledge, edits: edits[scanned.id])
        plugin.isFavorite = favorites.contains(plugin.id)
        return plugin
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
