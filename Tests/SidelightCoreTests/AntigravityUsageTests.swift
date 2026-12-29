import Foundation
import Testing

@testable import SidelightCore

private enum AntigravityFixture {
    /// Real-shape JSON from `agy usage --json`, with made-up values.
    static let multiGroup = #"""
        {"conversation_id":"","status":"SUCCESS","response":"...","duration_seconds":0,"num_turns":0,
         "command":{"name":"usage","data":{
           "description":"Within each group, models share a weekly limit and a 5-hour limit.",
           "groups":[
             {"name":"Gemini Models",
              "description":"Models within this group: Gemini Neon, Gemini Helium",
              "buckets":[
                {"id":"gemini-weekly","name":"Weekly Limit Remaining",
                 "description":"You have used some of your weekly limit.",
                 "window":"weekly","remaining_fraction":0.70,"reset_time":"2027-01-04T21:35:22Z"},
                {"id":"gemini-5h","name":"Five Hour Limit Remaining",
                 "description":"You have used some of your 5-hour limit.",
                 "window":"5h","remaining_fraction":0.43,"reset_time":"2026-12-29T16:00:00Z"}
              ]},
             {"name":"Claude and GPT models",
              "description":"Models within this group: Claude Opus 5.5, Claude Sonnet 5.5",
              "buckets":[
                {"id":"3p-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":1},
                {"id":"3p-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":1,
                 "reset_time":"1970-01-01T00:00:00Z"}
              ]}
           ]}}}
        """#

    static let singleGroup = #"""
        {"conversation_id":"","status":"SUCCESS",
         "command":{"name":"usage","data":{
           "groups":[
             {"name":"Gemini Models",
              "buckets":[
                {"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.80,
                 "reset_time":"2027-01-04T00:00:00Z"},
                {"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":0.25,
                 "reset_time":"2026-12-29T16:00:00Z"}
              ]}
           ]}}}
        """#

    static func ok(_ json: String) -> ProcessRunner.Result {
        ProcessRunner.Result(status: 0, output: Data(json.utf8), error: Data())
    }
}

struct AntigravityUsageTests {
    private let now = Date(iso8601: "2026-12-29T14:00:00Z")!

    @Test func `parses groups and sorts 5-hour before weekly`() throws {
        let usage = try AntigravityUsage.parse(
            result: AntigravityFixture.ok(AntigravityFixture.multiGroup), receivedAt: now
        ).get()
        #expect(usage.fetchedAt == now)
        #expect(usage.groups.count == 2)

        let gemini = usage.groups[0]
        #expect(gemini.name == "Gemini Models")
        #expect(gemini.buckets.map(\.id) == ["gemini-5h", "gemini-weekly"])
        #expect(abs(gemini.buckets[0].window.usedPercent - 57) < 0.01)
        #expect(gemini.buckets[0].window.durationMinutes == 300)
        #expect(gemini.buckets[0].window.resetsAt == Date(iso8601: "2026-12-29T16:00:00Z"))
        #expect(abs(gemini.buckets[1].window.usedPercent - 30) < 0.01)
        #expect(gemini.buckets[1].window.durationMinutes == 7 * 24 * 60)

        let thirdParty = usage.groups[1]
        #expect(thirdParty.buckets.map(\.id) == ["3p-5h", "3p-weekly"])
        #expect(thirdParty.buckets[0].window.usedPercent == 0)
        // Epoch zero and omitted reset_time both mean "not started".
        #expect(thirdParty.buckets[0].window.resetsAt == nil)
        #expect(thirdParty.buckets[1].window.resetsAt == nil)
    }

    @Test func `maps sign-in, API key, non-zero exit and unreadable JSON to problems`() {
        let signedOut = ProcessRunner.Result(
            status: 1, output: Data(),
            error: Data("Error: Please sign in to view account usage. Launch the CLI without arguments.\n".utf8))
        #expect(AntigravityUsage.parse(result: signedOut, receivedAt: now) == .failure(.notSignedIn))

        let apiKey = ProcessRunner.Result(
            status: 1, output: Data(),
            error: Data("Error: Usage command is not available when signed in with an API key.\n".utf8))
        #expect(AntigravityUsage.parse(result: apiKey, receivedAt: now) == .failure(.apiKeyUnsupported))

        let failed = ProcessRunner.Result(status: 1, output: Data(), error: Data("Error: backend unavailable\n".utf8))
        #expect(AntigravityUsage.parse(result: failed, receivedAt: now) == .failure(.failed("backend unavailable")))

        #expect(AntigravityUsage.parse(result: AntigravityFixture.ok("{}"), receivedAt: now) == .failure(.unreadable))
        #expect(
            AntigravityUsage.parse(result: AntigravityFixture.ok("not json"), receivedAt: now) == .failure(.unreadable))
    }

    @Test func `builds AIUsageSummary with group prefixes when multiple groups exist`() throws {
        let usage = try AntigravityUsage.parse(
            result: AntigravityFixture.ok(AntigravityFixture.multiGroup), receivedAt: now
        ).get()
        let summary = AIUsageSummary.antigravity(
            isConnected: true, usage: usage, problem: nil, isStale: false, now: now)
        #expect(summary.status == .limits)
        #expect(summary.source == "agy usage")
        #expect(
            summary.limits.map(\.title) == [
                "Gemini 5-hour", "Gemini Weekly", "Claude/GPT 5-hour", "Claude/GPT Weekly",
            ])
        #expect(summary.limits.map(\.shortTitle) == ["Gem 5h", "Gem wk", "3P 5h", "3P wk"])
        #expect(summary.lead(at: now)?.id == "antigravity.0.gemini-5h")
    }

    @Test func `selects the most-used later limit as lead and keeps duplicate bucket IDs distinct across groups`() {
        let usage = AntigravityUsage(
            groups: [
                AntigravityQuotaGroup(
                    name: "Gemini Models",
                    buckets: [
                        AntigravityQuotaBucket(
                            id: "5h", name: "Five Hour", windowKind: .fiveHour,
                            window: RateLimitWindow(usedPercent: 15, resetsAt: now.addingTimeInterval(3600))),
                        AntigravityQuotaBucket(
                            id: "weekly", name: "Weekly", windowKind: .weekly,
                            window: RateLimitWindow(usedPercent: 80, resetsAt: now.addingTimeInterval(86_400))),
                    ]),
                AntigravityQuotaGroup(
                    name: "Claude and GPT models",
                    buckets: [
                        AntigravityQuotaBucket(
                            id: "5h", name: "Five Hour", windowKind: .fiveHour,
                            window: RateLimitWindow(usedPercent: 25, resetsAt: now.addingTimeInterval(3600)))
                    ]),
            ],
            fetchedAt: now)
        let summary = AIUsageSummary.antigravity(
            isConnected: true, usage: usage, problem: nil, isStale: false, now: now)
        #expect(Set(summary.limits.map(\.id)).count == 3)
        #expect(summary.lead(at: now)?.id == "antigravity.0.weekly")
        #expect(summary.others(at: now).count == 2)
    }

    @Test func `omits group prefix when only one group is reported`() throws {
        let usage = try AntigravityUsage.parse(
            result: AntigravityFixture.ok(AntigravityFixture.singleGroup), receivedAt: now
        ).get()
        let summary = AIUsageSummary.antigravity(
            isConnected: true, usage: usage, problem: nil, isStale: false, now: now)
        #expect(summary.limits.map(\.title) == ["5-hour", "Weekly"])
        #expect(summary.limits.map(\.shortTitle) == ["5h", "wk"])
    }

    @Test func `handles disconnected, sign-in required, API key and stale states`() throws {
        let disconnected = AIUsageSummary.antigravity(
            isConnected: false, usage: nil, problem: nil, isStale: false, now: now)
        guard case .setup(let title, _) = disconnected.status else {
            Issue.record("Expected setup status when disconnected")
            return
        }
        #expect(title == "Not connected")

        let signedOut = AIUsageSummary.antigravity(
            isConnected: true, usage: nil, problem: .notSignedIn, isStale: false, now: now)
        guard case .setup = signedOut.status else {
            Issue.record("Expected setup status when signed out")
            return
        }

        let apiKey = AIUsageSummary.antigravity(
            isConnected: true, usage: nil, problem: .apiKeyUnsupported, isStale: false, now: now)
        guard case .noLimits = apiKey.status else {
            Issue.record("Expected noLimits status for API key")
            return
        }

        let usage = try AntigravityUsage.parse(
            result: AntigravityFixture.ok(AntigravityFixture.singleGroup), receivedAt: now
        ).get()
        let stale = AIUsageSummary.antigravity(
            isConnected: true, usage: usage, problem: .timedOut, isStale: true, now: now)
        #expect(stale.freshness == .stale)
        #expect(stale.notice?.severity == .warning)
    }

    @Test func `settings decode with defaults and feed UsageServiceDemand`() throws {
        let defaults = AIUsageSettings()
        #expect(!defaults.refreshesAntigravity)
        #expect(defaults.antigravityRefreshMinutes == 5)

        let legacy = try JSONDecoder().decode(AIUsageSettings.self, from: Data("{}".utf8))
        #expect(!legacy.refreshesAntigravity)
        #expect(legacy.antigravityRefreshMinutes == 5)

        let decoded = try JSONDecoder().decode(
            AIUsageSettings.self,
            from: Data(#"{"refreshesAntigravity":true,"antigravityRefreshMinutes":0}"#.utf8))
        #expect(decoded.refreshesAntigravity)
        #expect(decoded.antigravityRefreshMinutes == 1)

        let widget = WidgetInstance(
            settings: .aiUsage(
                AIUsageSettings(
                    blocks: [.antigravity], refreshesAntigravity: true, antigravityRefreshMinutes: 15)))
        let demand = UsageServiceDemand(widgets: [widget])
        #expect(demand.providers == [.antigravity])
        #expect(demand.antigravityRefreshMinutes == 15)
    }
}
