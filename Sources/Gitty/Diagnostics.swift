import Foundation

struct DiagnosticEntry: Codable, Identifiable {
    let id: UUID
    let date: Date
    let message: String
    let isFailure: Bool

    var line: String {
        "\(date.formatted(date: .abbreviated, time: .standard))  \(message)"
    }
}

struct DiagnosticLog {
    static let limit = 100
    private let key = "recentDiagnostics"
    private let defaults: UserDefaults
    private(set) var entries: [DiagnosticEntry] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([DiagnosticEntry].self, from: data) {
            entries = Array(saved.prefix(Self.limit))
        }
    }

    mutating func record(_ message: String, isFailure: Bool = false) {
        entries.insert(DiagnosticEntry(id: UUID(), date: .now, message: message, isFailure: isFailure), at: 0)
        if entries.count > Self.limit { entries.removeLast() }
        defaults.set(try? JSONEncoder().encode(entries), forKey: key)
    }

    mutating func clear() {
        entries.removeAll()
        defaults.removeObject(forKey: key)
    }
}

extension GhError {
    // Command output may contain credentials, repository names or private URLs.
    var diagnosticSummary: String {
        switch self {
        case .executableUnavailable: return "GitHub CLI unavailable. Check the gh installation."
        case .notAuthenticated: return "Authentication failed. Run gh auth status in Terminal."
        case .malformedResponse: return "Unexpected GitHub response."
        case .commandFailed(let detail):
            if detail.localizedCaseInsensitiveContains("rate limit") { return "GitHub rate limit reached." }
            if detail.localizedCaseInsensitiveContains("timeout") { return "GitHub request timed out." }
            if detail.localizedCaseInsensitiveContains("could not resolve host") { return "Cannot resolve GitHub host." }
            return "GitHub CLI command failed."
        }
    }
}
