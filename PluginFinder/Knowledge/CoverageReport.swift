import Foundation

/// Lists every scanned plugin with where its category came from. Plugins with neither
/// an entry nor known hardware in their name are the to-do list for KnowledgeBase.json. Ignores the user's edits.
nonisolated struct CoverageReport: Sendable {
    struct Row: Sendable {
        var plugin: Plugin
        var profile: PluginProfile
    }

    var rows: [Row]

    init(plugins: [Plugin], knowledge: KnowledgeBase) {
        rows = plugins.map { Row(plugin: $0, profile: PluginClassifier.profile(for: $0, knowledge: knowledge)) }
    }

    var withEntry: [Row] { rows.filter(\.profile.hasEntry) }

    /// Named after hardware the knowledge base describes ("UAD Neve 1073"), so an entry of
    /// their own would only repeat it.
    var namedAfterHardware: [Row] { rows.filter { !$0.profile.hasEntry && $0.profile.source == .hardware } }

    var missing: [Row] { rows.filter { !$0.profile.hasEntry && $0.profile.source != .hardware } }

    var summary: String {
        "\(withEntry.count) of \(rows.count) plugins have an entry, "
            + "\(namedAfterHardware.count) are named after known hardware, \(missing.count) are left."
    }

    /// The report as Markdown: totals, then the to-do list, plugins covered by their
    /// hardware name and those with an entry, each by vendor with the largest vendors first.
    var markdown: String {
        var lines = ["# Knowledge base coverage", ""]
        lines.append(summary)
        lines += ["", "| Category came from | Plugins |", "| --- | ---: |"]
        for source in CategorySource.allCases {
            lines.append("| \(source.rawValue) | \(rows.count { $0.profile.source == source }) |")
        }
        lines += Self.section("To do", missing)
        lines += Self.section("Named after known hardware", namedAfterHardware)
        lines += Self.section("Has an entry", withEntry)
        return lines.joined(separator: "\n") + "\n"
    }

    private static func section(_ title: String, _ rows: [Row]) -> [String] {
        var lines = ["", "## \(title) (\(rows.count))"]
        let vendors = Dictionary(grouping: rows) { $0.plugin.vendor ?? "Unknown vendor" }
            .sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }
        for (vendor, rows) in vendors {
            lines += ["", "### \(vendor) (\(rows.count))"]
            lines += rows
                .sorted { $0.plugin.name.localizedStandardCompare($1.plugin.name) == .orderedAscending }
                .map(line)
        }
        return lines
    }

    private static func line(_ row: Row) -> String {
        let categories = row.profile.categories.map(\.rawValue).joined(separator: ", ")
        let formats = row.plugin.formats.map(\.rawValue).joined(separator: " ")
        let character = row.profile.character.map(\.rawValue).joined(separator: ", ")
        let details = [character, row.profile.emulates.map { "emulates \($0)" }.joined(separator: ", ")].filter { !$0.isEmpty }
        return "- \(row.plugin.name) [\(formats)]: \(categories.isEmpty ? "uncategorized" : categories) (\(row.profile.source.rawValue))"
            + details.map { "; \($0)" }.joined()
    }

    #if DEBUG
    /// Handles `--coverage-report <path>`: scans, writes the report and returns true.
    /// Without the argument it does nothing and returns false.
    static func runFromCommandLine(_ arguments: [String] = CommandLine.arguments) -> Bool {
        guard let flag = arguments.firstIndex(of: "--coverage-report") else { return false }
        guard arguments.indices.contains(flag + 1) else {
            print("Usage: PluginFinder --coverage-report <path>")
            exit(2)
        }
        let url = URL(fileURLWithPath: arguments[flag + 1])
        let report = CoverageReport(plugins: PluginScanner().scan(), knowledge: .bundled)
        do {
            try report.markdown.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            print("Could not write \(url.path): \(error.localizedDescription)")
            exit(1)
        }
        print("\(report.summary) Report: \(url.path)")
        return true
    }
    #endif
}
