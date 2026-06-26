import Foundation
import Combine

/// Drives AI categorization: on a timer and on demand, it gathers unclassified
/// activity signatures, sends them to the chosen provider in batches, caches the
/// verdicts, and stamps them back onto the stored segments.
@MainActor
final class AICategorizationService: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var lastSummary = ""
    @Published private(set) var lastError = ""
    @Published private(set) var lastRun: Date?

    /// Called on the main thread after segments are updated, so the UI can refresh.
    var onApplied: (() -> Void)?

    private var timer: Timer?
    private let lookback: TimeInterval = 3 * 24 * 3600   // classify the last few days
    private let minDuration: TimeInterval = 45
    private let batchSize = 20

    // MARK: settings (UserDefaults)

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: "aiEnabled") }
    private var provider: String { UserDefaults.standard.string(forKey: "aiProvider") ?? "claude" }
    private var model: String {
        let m = UserDefaults.standard.string(forKey: "aiModel") ?? ""
        if !m.isEmpty { return m }
        return provider == "deepseek" ? "deepseek-v4-flash" : "haiku"
    }
    private var denyList: [String] {
        let raw = UserDefaults.standard.string(forKey: "aiDenyList") ?? ""
        return raw.components(separatedBy: CharacterSet(charactersIn: ",\n"))
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
    }

    // MARK: lifecycle

    func start() {
        let t = Timer(timeInterval: 240, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.runIfEnabled() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        // Kick off shortly after launch so today fills in.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.runIfEnabled() }
    }

    private func runIfEnabled() {
        if AICategorizationService.isEnabled { categorizeNow() }
    }

    // MARK: the run

    func categorizeNow() {
        guard !isRunning else { return }

        let classifier: Classifier
        switch provider {
        case "deepseek":
            guard let key = Keychain.get("deepseek_api_key"), !key.isEmpty else {
                lastError = "Add your DeepSeek API key in Settings."
                return
            }
            classifier = DeepSeekClassifier(apiKey: key, model: model)
        default:
            classifier = ClaudeCLIClassifier(model: model)
        }

        // Gather on the main side (fast DB read), then do network/CLI work off-main.
        let since = Date().addingTimeInterval(-lookback)
        let all = Database.shared.distinctUnclassifiedSignatures(since: since, minDuration: minDuration)
        let deny = denyList
        let items = all.filter { item in
            !deny.contains { !$0.isEmpty && (item.domain.lowercased().contains($0) || item.app.lowercased().contains($0)) }
        }

        guard !items.isEmpty else {
            lastError = ""
            lastSummary = "Everything is already categorized."
            lastRun = Date()
            return
        }

        isRunning = true
        lastError = ""

        DispatchQueue.global(qos: .utility).async {
            var applied = 0
            var firstError: String?

            for chunk in stride(from: 0, to: items.count, by: self.batchSize).map({ Array(items[$0..<min($0 + self.batchSize, items.count)]) }) {
                do {
                    let results = try classifier.classify(chunk)
                    for r in results {
                        Database.shared.upsertAICache(signature: r.id, category: r.category,
                                                      intent: r.intent, productivity: r.productivity,
                                                      confidence: r.confidence)
                        Database.shared.applyClassification(signature: r.id, category: r.category,
                                                            intent: r.intent, productivity: r.productivity,
                                                            confidence: r.confidence)
                        applied += 1
                    }
                } catch {
                    if firstError == nil { firstError = "\(error)" }
                }
            }

            DispatchQueue.main.async {
                self.isRunning = false
                self.lastRun = Date()
                Categorizer.shared.reloadAICache()
                if applied > 0 {
                    self.lastSummary = "Categorized \(applied) activit\(applied == 1 ? "y" : "ies")."
                    self.lastError = firstError ?? ""
                } else {
                    self.lastError = firstError ?? "No results returned."
                }
                self.onApplied?()
            }
        }
    }
}
