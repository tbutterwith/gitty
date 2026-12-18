import AppKit
import Combine
import SwiftUI
import UserNotifications

final class GittyAppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        UNUserNotificationCenter.current().delegate = self
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        defer { completionHandler() }
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let url = pullRequestURL(from: response.notification.request.content.userInfo) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open(url, configuration: configuration)
    }
}

@main
struct GittyApp: App {
    @NSApplicationDelegateAdaptor(GittyAppDelegate.self) private var appDelegate
    @StateObject private var viewModel = GittyViewModel()

    var body: some Scene {
        MenuBarExtra {
            GittyMenu(viewModel: viewModel)
                .frame(width: 390, height: 460)
        } label: {
            Image(systemName: viewModel.menuBarSymbol)
                .symbolRenderingMode(.hierarchical)
        }
        .menuBarExtraStyle(.window)

        Settings {
            GittySettingsView(viewModel: viewModel)
        }
    }
}

private struct GittyMenu: View {
    @ObservedObject var viewModel: GittyViewModel

    private var attention: [PullRequest] {
        viewModel.pullRequests.filter { $0.needsAttention && !viewModel.isAcknowledged($0) }
    }
    private var authored: [PullRequest] {
        viewModel.pullRequests.filter {
            $0.isAuthoredByViewer && !$0.isWaitingForReview && (!$0.needsAttention || viewModel.isAcknowledged($0))
        }
    }
    private var waitingForReview: [PullRequest] {
        viewModel.pullRequests.filter(\.isWaitingForReview)
    }
    private var reviewRequests: [PullRequest] {
        viewModel.pullRequests.filter {
            $0.isReviewRequested && !$0.isAuthoredByViewer && (!$0.needsAttention || viewModel.isAcknowledged($0))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            content
            Divider()
            VStack(spacing: 0) {
                HStack {
                    if let lastRefreshed = viewModel.lastRefreshed {
                        Text("Last updated \(lastRefreshed, format: .dateTime.hour().minute())")
                    } else {
                        Text("Last updated —")
                    }
                    Spacer()
                    Button {
                        Task { await viewModel.refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isRefreshing)
                    .accessibilityLabel("Refresh pull requests")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 3)

                GittySettingsMenuAction()

                Button {
                    NSApp.terminate(nil)
                } label: {
                    MenuActionLabel("Quit Gitty")
                }
                .buttonStyle(.plain)
                .keyboardShortcut("q")
            }
            .padding(.bottom, 6)
        }
        .task { viewModel.start() }
    }

    @ViewBuilder private var content: some View {
        if let error = viewModel.errorMessage {
            VStack(spacing: 12) {
                ContentUnavailableView("GitHub unavailable", systemImage: "exclamationmark.triangle", description: Text(error))
                if viewModel.needsGhInstallation {
                    Button("Install GitHub CLI") {
                        openLink(URL(string: "https://cli.github.com/")!)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding()
        } else if viewModel.isRefreshing && viewModel.pullRequests.isEmpty {
            ProgressView("Checking your pull requests…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.pullRequests.isEmpty {
            ContentUnavailableView("No open pull requests", systemImage: "checkmark.circle", description: Text("You are all caught up."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !attention.isEmpty {
                        PullRequestSection(
                            title: "Needs attention", pullRequests: attention, openPullRequest: openPullRequest,
                            isAcknowledged: viewModel.isAcknowledged, toggleAcknowledgement: viewModel.toggleAcknowledgement
                        )
                    }
                    if !waitingForReview.isEmpty {
                        PullRequestSection(
                            title: "Waiting for review", pullRequests: waitingForReview, openPullRequest: openPullRequest,
                            isAcknowledged: viewModel.isAcknowledged, toggleAcknowledgement: viewModel.toggleAcknowledgement
                        )
                    }
                    if !authored.isEmpty {
                        PullRequestSection(
                            title: "Your pull requests", pullRequests: authored, openPullRequest: openPullRequest,
                            isAcknowledged: viewModel.isAcknowledged, toggleAcknowledgement: viewModel.toggleAcknowledgement
                        )
                    }
                    if !reviewRequests.isEmpty {
                        PullRequestSection(
                            title: "Review requests", pullRequests: reviewRequests, openPullRequest: openPullRequest,
                            isAcknowledged: viewModel.isAcknowledged, toggleAcknowledgement: viewModel.toggleAcknowledgement
                        )
                    }
                }
                .padding(.top, 7)
            }
        }
    }

    private func openPullRequest(_ pullRequest: PullRequest) {
        // Capture the menu window before opening the browser changes focus.
        let menuWindow = NSApp.currentEvent?.window ?? NSApp.keyWindow
        defer { menuWindow?.orderOut(nil) }

        if !NSEvent.modifierFlags.intersection([.command, .control]).isEmpty {
            copyPullRequestLink(pullRequest)
        } else {
            NSWorkspace.shared.open(pullRequest.url)
        }
    }

    private func openLink(_ url: URL) {
        let menuWindow = NSApp.currentEvent?.window ?? NSApp.keyWindow
        defer { menuWindow?.orderOut(nil) }
        NSWorkspace.shared.open(url)
    }
}

private struct MenuActionLabel: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        HStack {
            Text(title)
            Spacer()
        }
        .contentShape(Rectangle())
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
    }
}

private struct GittySettingsMenuAction: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button {
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
        } label: {
            MenuActionLabel("Preferences…")
        }
        .buttonStyle(.plain)
    }
}

private struct PullRequestSection: View {
    let title: String
    let pullRequests: [PullRequest]
    let openPullRequest: (PullRequest) -> Void
    var isAcknowledged: ((PullRequest) -> Bool)?
    var toggleAcknowledgement: ((PullRequest) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.top, 3)
            ForEach(pullRequests) { pullRequest in
                PullRequestMenuItem(
                    pullRequest: pullRequest,
                    openPullRequest: openPullRequest,
                    isAcknowledged: isAcknowledged?(pullRequest) ?? false,
                    toggleAcknowledgement: toggleAcknowledgement
                )
            }
        }
    }
}

private final class PullRequestMenuItemState: ObservableObject {
    @Published var isHovered = false
}

private struct PullRequestMenuItem: View {
    let pullRequest: PullRequest
    let openPullRequest: (PullRequest) -> Void
    let isAcknowledged: Bool
    let toggleAcknowledgement: ((PullRequest) -> Void)?
    @StateObject private var state = PullRequestMenuItemState()

    private var canAcknowledge: Bool {
        pullRequest.needsAttention && toggleAcknowledgement != nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if state.isHovered, canAcknowledge, let toggleAcknowledgement {
                Button {
                    toggleAcknowledgement(pullRequest)
                } label: {
                    Image(systemName: isAcknowledged ? "checkmark.circle.fill" : "checkmark.circle")
                        .foregroundStyle(isAcknowledged ? .secondary : .primary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isAcknowledged ? "Mark as unacknowledged" : "Acknowledge")
                .accessibilityLabel(isAcknowledged ? "Mark \(pullRequest.title) as unacknowledged" : "Acknowledge \(pullRequest.title)")
            } else {
                Button { openPullRequest(pullRequest) } label: {
                    Image(systemName: pullRequest.ciState.symbol)
                        .foregroundStyle(pullRequest.ciState == .failing ? .red : pullRequest.ciState == .passing ? .green : .secondary)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open \(pullRequest.title)")
            }

            Button { openPullRequest(pullRequest) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(pullRequest.repository) #\(pullRequest.number)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(pullRequest.title)
                        .lineLimit(1)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        if pullRequest.isDraft { Text("Draft") }
                        Text(pullRequest.ciState.label)
                        Text("·")
                        Text(pullRequest.reviewState.label)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(pullRequest.title)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 2)
        .onHover { state.isHovered = $0 }
    }
}

private final class GittySettingsState: ObservableObject {
    @Published var selectedOrganization = ""
}

private struct GittySettingsView: View {
    @ObservedObject var viewModel: GittyViewModel
    @StateObject private var state = GittySettingsState()

    private var availableOrganizations: [String] {
        viewModel.availableOrganizations.filter { !viewModel.hiddenOrganizations.contains($0) }
    }

    var body: some View {
        TabView {
            general
                .tabItem { Label("General", systemImage: "gearshape") }
            DiagnosticsView(viewModel: viewModel)
                .tabItem { Label("Diagnostics", systemImage: "waveform.path.ecg") }
        }
        .frame(width: 520, height: 480)
    }

    private var general: some View {
        Form {
            Section("Organisation filters") {
                Text("Hide pull requests from an organisation. Organisations are discovered from your open pull requests.")
                HStack {
                    Picker("Organisation", selection: $state.selectedOrganization) {
                        Text("Choose an organisation").tag("")
                        ForEach(availableOrganizations, id: \.self) { organization in
                            Text(organization).tag(organization)
                        }
                    }
                    .labelsHidden()

                    Button("Hide") {
                        viewModel.hideOrganization(state.selectedOrganization)
                        state.selectedOrganization = ""
                    }
                    .disabled(state.selectedOrganization.isEmpty)
                }

                if viewModel.hiddenOrganizations.isEmpty {
                    Text("No organisations are hidden.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.hiddenOrganizations, id: \.self) { organization in
                        HStack {
                            Text(organization)
                            Spacer()
                            Button("Remove", role: .destructive) {
                                viewModel.showOrganization(organization)
                            }
                        }
                    }
                }
            }
            Section("GitHub CLI") {
                Text("Gitty uses your existing gh CLI session. If GitHub is unavailable, run gh auth login in Terminal and refresh Gitty.")
            }
            Section("Refresh") {
                Picker("Check for updates", selection: Binding(
                    get: { viewModel.refreshInterval },
                    set: { viewModel.setRefreshInterval($0) }
                )) {
                    Text("Every minute").tag(TimeInterval(60))
                    Text("Every 5 minutes").tag(TimeInterval(300))
                    Text("Every 10 minutes").tag(TimeInterval(600))
                }
                Text("Gitty also refreshes when it launches.")
                    .foregroundStyle(.secondary)
            }
            Section("Notifications") {
                Text("Gitty alerts you when new pull requests appear, CI fails, review is requested, or new feedback arrives after its first successful refresh.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct DiagnosticsView: View {
    @ObservedObject var viewModel: GittyViewModel

    private var entries: [DiagnosticEntry] { viewModel.diagnostics.entries }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if viewModel.isRefreshing {
                    ProgressView().controlSize(.small)
                } else if viewModel.failureSummary != nil {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else if viewModel.lastRefreshed != nil {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                Text(viewModel.refreshStatus).font(.headline)
                Spacer()
                Button("Refresh Now") { Task { await viewModel.refresh() } }
                    .disabled(viewModel.isRefreshing)
            }
            if let summary = viewModel.failureSummary, !viewModel.isRefreshing {
                Text(summary).foregroundStyle(.secondary)
            }
            GroupBox {
                VStack(spacing: 6) {
                    LabeledContent("Last attempt", value: timestamp(viewModel.lastAttempt))
                    LabeledContent("Last success", value: timestamp(viewModel.lastRefreshed))
                    LabeledContent("Refresh interval", value: "\(Int(viewModel.refreshInterval / 60)) min")
                    LabeledContent("Visible pull requests", value: viewModel.lastRefreshed == nil ? "—" : String(viewModel.pullRequests.count))
                }
                .padding(6)
            }
            HStack {
                Text("Recent activity").font(.headline)
                Spacer()
                Button("Copy Log") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(entries.map(\.line).joined(separator: "\n"), forType: .string)
                }
                Button("Clear") { viewModel.clearDiagnostics() }
            }
            .disabled(entries.isEmpty)
            List(entries) { entry in
                Text(entry.line)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(entry.isFailure ? Color.red : Color.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .listStyle(.bordered)
            .overlay {
                if entries.isEmpty { Text("No recent activity").foregroundStyle(.secondary) }
            }
            Text("The last \(DiagnosticLog.limit) events are saved on this Mac, newest first.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(20)
    }

    private func timestamp(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .standard) ?? "Never this session"
    }
}
