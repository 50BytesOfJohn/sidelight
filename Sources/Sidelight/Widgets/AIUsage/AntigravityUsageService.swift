import Foundation
import Observation
import SidelightCore
import os

/// A Google Antigravity account's model quota limits, fetched by running `agy usage --json` every ``refreshInterval``
/// once an AI Usage widget showing Antigravity opts in.
///
/// Without the opt-in, or while no Antigravity block is visible, nothing runs at all.
@Observable
final class AntigravityUsageService: DataService {
    nonisolated static let executableName = "agy"
    /// How long one `agy usage --json` call may take before it's cancelled.
    nonisolated static let commandTimeout: Duration = .seconds(20)

    /// The last usage fetched; kept through later failures, which ``problem`` reports.
    private(set) var usage: AntigravityUsage?
    /// Why the last fetch failed; `nil` after a success.
    private(set) var problem: AntigravityFetchProblem?

    /// Hears how Antigravity's CLI sign-in is doing.
    @ObservationIgnored private let accounts: AccountAccess
    /// "Refresh now" waits at least 30 seconds after the last fetch, so it can't hammer `agy`.
    private let schedule = FetchSchedule(minimumManualGap: .seconds(30), tolerance: .seconds(30))

    var isFetching: Bool { schedule.isFetching }
    /// When the last fetch finished, successful or not.
    var lastAttempt: Date? { schedule.lastAttempt }

    /// How often to fetch; `nil` not to. Set from the widgets' settings.
    var refreshInterval: Duration? {
        get { schedule.interval }
        set {
            guard newValue != schedule.interval else { return }
            if newValue == nil {
                usage = nil
                problem = nil
            }
            schedule.interval = newValue
        }
    }

    /// Whether the last good data is old: a fetch has failed since, or it's missed more than two refreshes.
    func isStale(at now: Date) -> Bool {
        guard let usage else { return false }
        if problem != nil { return true }
        guard let refreshInterval else { return false }
        return now.timeIntervalSince(usage.fetchedAt) > 2 * refreshInterval.timeInterval + 60
    }

    init(accounts: AccountAccess) {
        self.accounts = accounts
    }

    func start() {
        schedule.start { [weak self] in await self?.fetch() }
    }

    func stop() {
        schedule.stop()
    }

    /// Fetches now, then carries on at the interval. Ignored right after another fetch.
    func refreshNow() {
        schedule.refreshNow()
    }

    private func fetch() async -> FetchSchedule.Outcome? {
        let result = await Self.fetchUsage()
        guard !Task.isCancelled else { return nil }
        switch result {
        case .success(let fetched):
            usage = fetched
            problem = nil
            accounts.report(.connected, .antigravityCLI)
            return .succeeded
        case .failure(let failure):
            if failure != problem {
                Log.antigravity.notice(
                    "Can't fetch Antigravity usage: \(String(describing: failure), privacy: .public)")
            }
            problem = failure
            accounts.report(failure.accountStatus, .antigravityCLI)
            return .failed
        }
    }

    @concurrent
    private static func fetchUsage() async -> Result<AntigravityUsage, AntigravityFetchProblem> {
        guard let executable = ExecutableLocator.find(executableName) else {
            return .failure(.cliNotFound)
        }
        let outcome = await runWithTimeout(executable: executable)
        switch outcome {
        case .timedOut:
            return .failure(.timedOut)
        case .finished(nil):
            return .failure(.failed("Couldn't start agy."))
        case .finished(let result?):
            return AntigravityUsage.parse(result: result, receivedAt: .now)
        }
    }

    private enum CommandOutcome: Sendable {
        case finished(ProcessRunner.Result?)
        case timedOut
    }

    @concurrent
    private static func runWithTimeout(executable: URL) async -> CommandOutcome {
        await withTaskGroup(of: CommandOutcome.self) { group in
            group.addTask {
                let result = await ProcessRunner.result(
                    of: executable, arguments: ["usage", "--json"],
                    environment: ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"])
                return .finished(result)
            }
            group.addTask {
                try? await Task.sleep(for: commandTimeout)
                return .timedOut
            }
            let first = await group.next() ?? .timedOut
            group.cancelAll()
            return first
        }
    }
}
