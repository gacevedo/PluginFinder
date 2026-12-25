import Foundation

/// Runs every scanner and merges the results. Synchronous and slow-ish: call it off the main actor.
nonisolated struct PluginScanner: Sendable {
    var bundleRoots: [BundleScanner.Root] = BundleScanner.defaultRoots()
    var presets = PresetScanner()

    func scan() -> [Plugin] {
        let found = AudioUnitScanner().scan() + BundleScanner(roots: bundleRoots).scan()
        let merged = PluginMerger.merge(found.filter { !WrapperProtocol.isWrapper($0) })
        return presets.attach(to: merged)
    }

    /// Folders whose changes should trigger a rescan (FSEvents watches them recursively).
    static func watchedFolders(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let system = URL(fileURLWithPath: "/")
        return [system, home]
            .flatMap { base in
                [
                    base.appending(path: "Library/Audio/Plug-Ins"),
                    base.appending(path: "Library/Application Support/Avid/Audio/Plug-Ins"),
                ]
            }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}
