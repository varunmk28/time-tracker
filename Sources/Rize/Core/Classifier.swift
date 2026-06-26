import Foundation

struct ClassifyItem {
    let id: String      // the signature
    let app: String
    let domain: String
    let title: String
}

struct ClassifyResult {
    let id: String
    let category: String
    let intent: String
    let productivity: Productivity
    let confidence: Double
}

enum ClassifierError: Error, CustomStringConvertible {
    case noBinary
    case empty
    case http(Int, String)
    case badJSON(String)
    case provider(String)

    var description: String {
        switch self {
        case .noBinary: return "The `claude` CLI was not found. Install Claude Code or pick DeepSeek."
        case .empty: return "The model returned an empty response."
        case .http(let code, let body): return "HTTP \(code): \(body.prefix(200))"
        case .badJSON(let s): return "Could not parse model output: \(s.prefix(200))"
        case .provider(let s): return String(s.prefix(220))
        }
    }
}

/// Anything that can turn a batch of activities into classifications.
protocol Classifier {
    func classify(_ items: [ClassifyItem]) throws -> [ClassifyResult]
}

// MARK: - Shared prompt

enum ClassifierPrompt {
    static var categories: [String] {
        Categorizer.palette.keys.filter { $0 != "Uncategorized" }.sorted()
    }

    static func build(_ items: [ClassifyItem]) -> String {
        let itemsJSON: String = {
            let arr = items.map { ["id": $0.id, "app": $0.app, "domain": $0.domain, "title": $0.title] }
            let data = (try? JSONSerialization.data(withJSONObject: arr, options: [.prettyPrinted])) ?? Data()
            return String(data: data, encoding: .utf8) ?? "[]"
        }()

        return """
        You label computer/browser activity for a personal time-tracker. For each item, \
        infer what the user was actually doing from the app name, website domain, and \
        window/tab title. The SAME app or site can have different intent depending on the \
        title (e.g. a YouTube programming tutorial is Learning/productive, but a meme \
        compilation is Entertainment/distracting).

        Pick "category" from EXACTLY this list:
        \(categories.joined(separator: ", "))

        Pick "intent" from EXACTLY this list:
        \(Intent.all.joined(separator: ", "))

        "productivity" must be one of: productive, neutral, distracting.
        "confidence" is 0.0–1.0 (how sure you are). If a title is generic/empty, judge by \
        the app itself and lower the confidence.

        Return ONLY a JSON array, no prose, no markdown fences. One object per input id:
        [{"id":"...","category":"...","intent":"...","productivity":"...","confidence":0.0}]

        Items:
        \(itemsJSON)
        """
    }

    /// Map parsed JSON objects to results, filling productivity from intent if missing.
    static func parse(_ jsonText: String) throws -> [ClassifyResult] {
        guard let data = extractJSONArray(jsonText) else { throw ClassifierError.badJSON(jsonText) }
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw ClassifierError.badJSON(jsonText)
        }
        return arr.compactMap { obj in
            guard let id = obj["id"] as? String else { return nil }
            let category = (obj["category"] as? String) ?? "Uncategorized"
            let intent = (obj["intent"] as? String) ?? ""
            let prod: Productivity
            if let p = (obj["productivity"] as? String)?.lowercased() {
                switch p {
                case "productive": prod = .productive
                case "distracting": prod = .distracting
                case "neutral": prod = .neutral
                default: prod = Intent.productivity(for: intent)
                }
            } else {
                prod = Intent.productivity(for: intent)
            }
            let conf = (obj["confidence"] as? Double) ?? (obj["confidence"] as? NSNumber)?.doubleValue ?? 0.6
            return ClassifyResult(id: id, category: category, intent: intent, productivity: prod, confidence: conf)
        }
    }

    /// Pull the first JSON array out of arbitrary model text (handles code fences/prose).
    private static func extractJSONArray(_ text: String) -> Data? {
        if let start = text.firstIndex(of: "["), let end = text.lastIndex(of: "]"), start < end {
            return String(text[start...end]).data(using: .utf8)
        }
        return nil
    }
}

// MARK: - Claude Code CLI provider (uses the user's subscription, no API key)

final class ClaudeCLIClassifier: Classifier {
    let model: String
    let timeout: TimeInterval

    init(model: String = "haiku", timeout: TimeInterval = 90) {
        self.model = model
        self.timeout = timeout
    }

    static func locateBinary() -> String? {
        for path in ["/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                     "\(NSHomeDirectory())/.claude/local/claude"] where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        // Fall back to `which`.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["which", "claude"]
        let pipe = Pipe(); p.standardOutput = pipe
        try? p.run(); p.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (out?.isEmpty == false) ? out : nil
    }

    func classify(_ items: [ClassifyItem]) throws -> [ClassifyResult] {
        guard let bin = ClaudeCLIClassifier.locateBinary() else { throw ClassifierError.noBinary }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: bin)
        proc.arguments = ["-p", "--output-format", "json", "--model", model]
        // Run in a neutral dir so no project CLAUDE.md/context is picked up.
        proc.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
        // Use the user's stored Claude Code login; don't let a stray API-key env var
        // (which may be invalid) shadow it.
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "ANTHROPIC_API_KEY")
        env.removeValue(forKey: "ANTHROPIC_AUTH_TOKEN")
        proc.environment = env

        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        proc.standardInput = stdin
        proc.standardOutput = stdout
        proc.standardError = stderr

        try proc.run()
        stdin.fileHandleForWriting.write(Data(ClassifierPrompt.build(items).utf8))
        stdin.fileHandleForWriting.closeFile()

        // Watchdog timeout.
        let deadline = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        deadline.cancel()

        guard let raw = String(data: data, encoding: .utf8), !raw.isEmpty else { throw ClassifierError.empty }

        // `--output-format json` wraps the reply: { "result": "<text>", "is_error": ... }
        let resultText: String
        if let env = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
           let r = env["result"] as? String {
            if env["is_error"] as? Bool == true {
                throw ClassifierError.provider("Claude CLI: \(r)")
            }
            resultText = r
        } else {
            resultText = raw   // tolerate plain text
        }
        return try ClassifierPrompt.parse(resultText)
    }
}

// MARK: - DeepSeek provider (OpenAI-compatible HTTPS, needs an API key)

final class DeepSeekClassifier: Classifier {
    let apiKey: String
    let model: String
    let timeout: TimeInterval

    // Note: deepseek-chat deprecates 2026-07-24 in favor of deepseek-v4-flash.
    init(apiKey: String, model: String = "deepseek-v4-flash", timeout: TimeInterval = 90) {
        self.apiKey = apiKey
        self.model = model
        self.timeout = timeout
    }

    func classify(_ items: [ClassifyItem]) throws -> [ClassifyResult] {
        var req = URLRequest(url: URL(string: "https://api.deepseek.com/chat/completions")!)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": "You output only valid JSON. No prose."],
                ["role": "user", "content": ClassifierPrompt.build(items) + "\nReturn a JSON object {\"results\": [ ... ]} where results is the array."]
            ],
            "response_format": ["type": "json_object"],
            "max_tokens": 4000,
            "temperature": 0.2
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        var resultData: Data?
        var httpError: ClassifierError?
        let sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            defer { sem.signal() }
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                httpError = .http(http.statusCode, String(data: data ?? Data(), encoding: .utf8) ?? "")
                return
            }
            resultData = data
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 5)

        if let httpError { throw httpError }
        guard let data = resultData,
              let env = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = env["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any],
              let content = msg["content"] as? String else {
            throw ClassifierError.empty
        }
        return try ClassifierPrompt.parse(content)
    }
}
