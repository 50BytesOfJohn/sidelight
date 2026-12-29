import Foundation

/// An Antigravity account's model quota limits, as `agy usage --json` reports them.
///
/// Within each model group (such as Gemini models, or third-party Claude and GPT models), models share a 5-hour
/// limit and a weekly limit. Each bucket reports what fraction remains (`0...1`) and when it resets; a bucket
/// that hasn't been used yet omits its reset time.
public struct AntigravityUsage: Equatable, Sendable {
    public var groups: [AntigravityQuotaGroup]
    public var description: String?
    public var fetchedAt: Date

    public init(groups: [AntigravityQuotaGroup], description: String? = nil, fetchedAt: Date) {
        self.groups = groups
        self.description = description
        self.fetchedAt = fetchedAt
    }
}

/// One family of models sharing quota buckets in Antigravity, such as `Gemini Models` or `Claude and GPT models`.
public struct AntigravityQuotaGroup: Equatable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var description: String?
    /// Shortest window first (`5h` before `weekly`).
    public var buckets: [AntigravityQuotaBucket]

    public init(name: String, description: String? = nil, buckets: [AntigravityQuotaBucket]) {
        self.name = name
        self.description = description
        self.buckets = buckets
    }
}

/// One quota window inside an ``AntigravityQuotaGroup``.
public struct AntigravityQuotaBucket: Equatable, Sendable, Identifiable {
    public enum WindowKind: Equatable, Hashable, Sendable {
        case fiveHour
        case weekly
        case other(String)

        init(raw: String) {
            switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "5h", "5-hour", "five_hour", "five-hour": self = .fiveHour
            case "weekly", "week", "7d", "wk": self = .weekly
            default: self = .other(raw)
            }
        }

        /// Shortest window first when sorting buckets within a group.
        var sortRank: Int {
            switch self {
            case .fiveHour: 0
            case .weekly: 1
            case .other: 2
            }
        }

        var durationMinutes: Int? {
            switch self {
            case .fiveHour: 5 * 60
            case .weekly: 7 * 24 * 60
            case .other: nil
            }
        }

        public var title: String {
            switch self {
            case .fiveHour: "5-hour"
            case .weekly: "Weekly"
            case .other(let raw): raw.isEmpty ? "Quota" : raw
            }
        }

        public var shortTitle: String {
            switch self {
            case .fiveHour: "5h"
            case .weekly: "wk"
            case .other(let raw): raw.isEmpty ? "q" : raw
            }
        }

        var segments: Int {
            switch self {
            case .fiveHour: 5
            case .weekly: 7
            case .other: 5
            }
        }
    }

    public var id: String
    public var name: String
    public var description: String?
    public var windowKind: WindowKind
    public var window: RateLimitWindow

    public init(
        id: String, name: String, description: String? = nil, windowKind: WindowKind, window: RateLimitWindow
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.windowKind = windowKind
        self.window = window
    }
}

/// Why running `agy usage --json` didn't return quota numbers.
public enum AntigravityFetchProblem: Equatable, Error, Sendable {
    case cliNotFound
    case notSignedIn
    case apiKeyUnsupported
    case timedOut
    case unreadable
    case failed(String)

    public var needsSignIn: Bool {
        switch self {
        case .cliNotFound, .notSignedIn: true
        case .apiKeyUnsupported, .timedOut, .unreadable, .failed: false
        }
    }

    public var title: String {
        switch self {
        case .cliNotFound: "Antigravity CLI not found"
        case .notSignedIn: "Not signed in to Antigravity"
        case .apiKeyUnsupported: "Signed in with an API key"
        case .timedOut: "Antigravity CLI timed out"
        case .unreadable: "Can't read Antigravity usage"
        case .failed: "Can't fetch Antigravity usage"
        }
    }

    public var advice: String {
        switch self {
        case .cliNotFound: "Install the Antigravity CLI (agy) and run agy login."
        case .notSignedIn: "Run agy login in Terminal to sign in with your Google account."
        case .apiKeyUnsupported: "Plan quotas require a Google account sign-in; check API key usage in AI Studio."
        case .timedOut: "agy usage didn't finish in time. Sidelight will try again."
        case .unreadable: "agy usage returned an answer Sidelight didn't recognize."
        case .failed(let message): message
        }
    }

    public var accountStatus: AccountStatus {
        switch self {
        case .cliNotFound, .notSignedIn: .needsSignIn
        case .apiKeyUnsupported: .failed(title)
        case .timedOut: .failed("Timed out")
        case .unreadable: .failed("Unreadable response")
        case .failed(let message): .failed(message)
        }
    }
}

// MARK: - Reading `agy usage --json`

extension AntigravityUsage {
    /// Parses the result of `agy usage --json`.
    public static func parse(
        result: ProcessRunner.Result, receivedAt: Date
    ) -> Result<AntigravityUsage, AntigravityFetchProblem> {
        let combinedError = errorText(from: result)
        if result.status != 0 {
            return .failure(problem(fromErrorText: combinedError))
        }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: result.output) else {
            if let known = knownProblem(fromErrorText: combinedError) { return .failure(known) }
            return .failure(.unreadable)
        }
        if let status = envelope.status, status.uppercased() != "SUCCESS" {
            return .failure(problem(fromErrorText: envelope.error ?? combinedError))
        }
        guard let groups = envelope.groups else {
            return .failure(.unreadable)
        }
        return .success(AntigravityUsage(groups: groups, description: envelope.description, fetchedAt: receivedAt))
    }

    private static func errorText(from result: ProcessRunner.Result) -> String? {
        let stderr = String(data: result.error, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let stdout = String(data: result.output, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let text = stderr.isEmpty ? stdout : stderr
        let cleaned = text.replacingOccurrences(of: "\r", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func knownProblem(fromErrorText text: String?) -> AntigravityFetchProblem? {
        guard let text, !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if lower.contains("sign in") || lower.contains("authentication required") || lower.contains("not authenticated")
            || lower.contains("logged out")
        {
            return .notSignedIn
        }
        if lower.contains("api key") {
            return .apiKeyUnsupported
        }
        return nil
    }

    private static func problem(fromErrorText text: String?) -> AntigravityFetchProblem {
        if let known = knownProblem(fromErrorText: text) { return known }
        guard let text, !text.isEmpty else { return .failed("agy usage exited with an error.") }
        let stripped = text.hasPrefix("Error: ") ? String(text.dropFirst("Error: ".count)) : text
        return .failed(stripped)
    }

    private struct Envelope: Decodable {
        var status: String?
        var error: String?
        var description: String?
        var groups: [AntigravityQuotaGroup]?

        init(from decoder: any Decoder) throws {
            let root = try decoder.container(keyedBy: AnyCodingKey.self)
            status = root.lenient(String.self, "status")
            error = root.lenient(String.self, "error")
            guard
                let command = try? root.nestedContainer(keyedBy: AnyCodingKey.self, forKey: AnyCodingKey("command")),
                let data = try? command.nestedContainer(keyedBy: AnyCodingKey.self, forKey: AnyCodingKey("data"))
            else { return }
            description = data.lenient(String.self, "description")
            if let decodedGroups = try? data.decodeIfPresent(
                [LenientElement<DecodedGroup>].self, forKey: AnyCodingKey("groups"))
            {
                groups = decodedGroups.compactMap(\.value?.group)
            }
        }
    }

    private struct DecodedGroup: Decodable {
        var group: AntigravityQuotaGroup?

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: AnyCodingKey.self)
            guard let name = container.lenient(String.self, "name"), !name.isEmpty else { return }
            let description = container.lenient(String.self, "description")
            let rawBuckets =
                (try? container.decodeIfPresent(
                    [LenientElement<DecodedBucket>].self, forKey: AnyCodingKey("buckets")))?
                .compactMap(\.value?.bucket) ?? []
            let sorted = rawBuckets.sorted { lhs, rhs in
                if lhs.windowKind.sortRank != rhs.windowKind.sortRank {
                    return lhs.windowKind.sortRank < rhs.windowKind.sortRank
                }
                return lhs.id < rhs.id
            }
            group = AntigravityQuotaGroup(name: name, description: description, buckets: sorted)
        }
    }

    private struct DecodedBucket: Decodable {
        var bucket: AntigravityQuotaBucket?

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: AnyCodingKey.self)
            guard let id = container.lenient(String.self, "id"), !id.isEmpty,
                let remaining = container.lenientDouble("remaining_fraction")
            else { return }
            let name = container.lenient(String.self, "name") ?? id
            let description = container.lenient(String.self, "description")
            let windowRaw = container.lenient(String.self, "window") ?? ""
            let windowKind = AntigravityQuotaBucket.WindowKind(raw: windowRaw)
            let clampedRemaining = min(max(remaining, 0), 1)
            let usedPercent = min(max((1 - clampedRemaining) * 100, 0), 100)
            let resetsAt = container.lenient(String.self, "reset_time").flatMap { raw -> Date? in
                guard let date = Date(iso8601: raw), date.timeIntervalSince1970 > 0 else { return nil }
                return date
            }
            bucket = AntigravityQuotaBucket(
                id: id, name: name, description: description, windowKind: windowKind,
                window: RateLimitWindow(
                    usedPercent: usedPercent, resetsAt: resetsAt, durationMinutes: windowKind.durationMinutes))
        }
    }
}
