import Foundation
import Observation

/// The questions asked in the panel, latest first. They stay in this Mac's preferences.
@Observable
final class AskHistory {
    static let defaultsKey = "askHistory"
    static let limit = 20

    private(set) var questions: [String]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        questions = defaults.stringArray(forKey: Self.defaultsKey) ?? []
    }

    /// Asking something again moves it to the front.
    func add(_ question: String) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        questions.removeAll { $0.caseInsensitiveCompare(question) == .orderedSame }
        questions.insert(question, at: 0)
        questions = Array(questions.prefix(Self.limit))
        defaults.set(questions, forKey: Self.defaultsKey)
    }

    func clear() {
        questions = []
        defaults.removeObject(forKey: Self.defaultsKey)
    }
}
