import SidelightCore
import SwiftUI

/// The opt-in to fetch Antigravity's model quotas on a timer, and how often.
struct AntigravityFetchPicker: View {
    @Binding var isOn: Bool
    @Binding var minutes: Int

    var body: some View {
        RefreshIntervalPicker(
            title: "Fetch usage from Antigravity",
            info: "Runs agy usage --json on your schedule to read your Google Antigravity plan's 5-hour and weekly "
                + "model quotas, using the Antigravity CLI's sign-in (agy login).",
            isOn: $isOn, minutes: $minutes, choices: AIUsageSettings.antigravityRefreshMinuteChoices)
    }
}

/// How the last `agy usage --json` run went, with a button to fetch now.
struct AntigravityFetchStatus: View {
    @Environment(AntigravityUsageService.self) private var antigravity

    var body: some View {
        StatusRow(
            color: antigravity.problem != nil ? Color.orange : antigravity.usage != nil ? .green : .secondary,
            alignment: .firstTextBaseline
        ) {
            if let problem = antigravity.problem {
                Text("\(problem.title). \(problem.advice)")
            } else if let usage = antigravity.usage {
                Text("Fetched \(usage.fetchedAt, format: .relative(presentation: .named))")
            } else {
                Text(antigravity.isFetching ? "Fetching…" : "Waiting for the first fetch")
            }
        } trailing: {
            Spacer(minLength: 4)
            RefreshButton(help: "Fetch now", isDisabled: antigravity.isFetching) { antigravity.refreshNow() }
        }
    }
}
