import Foundation
import Observation

/// Every guess made in the exposure game, kept so the photographer can see their habits.
@MainActor
@Observable
final class GuessLog {
    struct Guess: Codable, Identifiable, Equatable {
        let id: UUID
        let date: Date
        /// The exposure value the photographer chose.
        let guess: Int
        /// The exposure value the meter read.
        let truth: Double
        let stockID: String

        /// Stops between guess and meter. Above 0 means the guess was too bright.
        var miss: Double { Double(guess) - truth }
        var isClose: Bool { abs(miss) <= 1 }
    }

    /// Newest first.
    private(set) var guesses: [Guess] = []
    private(set) var showHints: Bool

    private let defaults = UserDefaults.standard
    private static let key = "guessLog"
    private static let limit = 500

    init() {
        showHints = defaults.object(forKey: "guessHints") as? Bool ?? true
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([Guess].self, from: data) {
            guesses = saved
        }
    }

    @discardableResult
    func add(guess: Int, truth: Double, stockID: String) -> Guess {
        let entry = Guess(id: UUID(), date: Date(), guess: guess, truth: truth, stockID: stockID)
        guesses.insert(entry, at: 0)
        if guesses.count > Self.limit { guesses.removeLast(guesses.count - Self.limit) }
        save()
        return entry
    }

    func setShowHints(_ enabled: Bool) {
        showHints = enabled
        defaults.set(enabled, forKey: "guessHints")
    }

    func clear() {
        guesses = []
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(guesses) { defaults.set(data, forKey: Self.key) }
    }

    // MARK: What the log shows

    /// The last 20 guesses, newest first.
    var recent: [Guess] { Array(guesses.prefix(20)) }

    /// Average distance from the meter over the last 20 guesses, in stops.
    var averageMiss: Double? {
        let recent = recent
        guard !recent.isEmpty else { return nil }
        return recent.map { abs($0.miss) }.reduce(0, +) / Double(recent.count)
    }

    /// Guesses in a row within 1 stop, counting back from the newest.
    var streak: Int { guesses.prefix { $0.isClose }.count }

    var bestStreak: Int {
        var best = 0, run = 0
        for guess in guesses {
            run = guess.isClose ? run + 1 : 0
            best = max(best, run)
        }
        return best
    }

    /// Which way the photographer leans in dim or bright light. Nil until there are 4 guesses to judge.
    func tendency(dim: Bool) -> String? {
        let sample = guesses.prefix(60).filter { ($0.truth < 8) == dim }
        guard sample.count >= 4 else { return nil }
        let lean = sample.map(\.miss).reduce(0, +) / Double(sample.count)
        let light = dim ? "In dim light" : "In bright light"
        if abs(lean) < 0.4 {
            // No lean either way. That only means a good eye if the guesses are also close.
            let scatter = sample.map { abs($0.miss) }.reduce(0, +) / Double(sample.count)
            return scatter <= 1
                ? "\(light) your eye is level with the meter."
                : "\(light) you miss by \(LightScale.stops(scatter)) on average, as often too bright as too dark."
        }
        let amount = LightScale.stops(abs(lean))
        return lean > 0
            ? "\(light) you guess \(amount) too bright. Your frames would come out dark."
            : "\(light) you guess \(amount) too dark. Your frames would come out bright."
    }
}
