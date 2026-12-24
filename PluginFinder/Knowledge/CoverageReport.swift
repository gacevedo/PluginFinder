import Foundation

/// Lists every scanned plugin with where its category came from. Plugins without a
/// knowledge-base entry are the to-do list for KnowledgeBase.json. Ignores the user's edits.
nonisolated struct CoverageReport: Sendable {
    struct Row: Sendable {
        var plugin: Plugin
        var profile: PluginProfile
    }

    var rows: [Row]

    init(plugins: [Plugin], knowledge: KnowledgeBase) {
        rows = plugins.map { Row(plugin: $0, profile: PluginClassifier.profile(for: $0, knowledge: knowledge)) }
    }

    var missing: [Row] { rows.filter { !$0.profile.hasEntry } }

    /// The report as Markdown: totals, then plugins without an entry, then those with one,
    /// each by vendor with the largest vendors first.
    var markdown: String {
        var lines = ["# Knowledge base coverage", ""]
        lines.append("\(rows.count - missing.count) of \(rows.count) plugins have an entry.")
        lines += ["", "| Category came from | Plugins |", "| --- | ---: |"]
        for source in CategorySource.allCases {
            lines.append("| \(source.rawValue) | \(rows.count { $0.profile.source == source }) |")
        }
        lines += Self.section("No entry", missing)
        lines += Self.section("Has an entry", rows.filter(\.profile.hasEntry))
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
        return "- \(row.plugin.name) [\(formats)]: \(categories.isEmpty ? "uncategorized" : categories) (\(row.profile.source.rawValue))"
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
        print("\(report.rows.count - report.missing.count) of \(report.rows.count) plugins have an entry. Report: \(url.path)")
        return true
    }
    #endif
}
