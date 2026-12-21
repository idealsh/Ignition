import SwiftUI
import AppKit

struct AgentListView: View {
    @EnvironmentObject var manager: LaunchAgentManager
    let onNewAgent: () -> Void

    private var isSearching: Bool { !manager.searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        let agents = manager.filteredAgents
        Group {
            if manager.isLoading && manager.agents.isEmpty {
                ProgressView("Reading agents…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if agents.isEmpty {
                emptyState
            } else {
                List(agents, selection: $manager.selectedIDs) { agent in
                    AgentRowView(agent: agent)
                        .tag(agent.id)
                        .contextMenu { AgentContextMenu(agent: agent) }
                }
                .listStyle(.inset)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if !isSearching, case .domain(let domain) = manager.scope, let banner = domain.listBanner {
                Text(banner)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.bar)
                    .overlay(alignment: .bottom) { Divider() }
            }
        }
        .navigationTitle(isSearching ? "Search results" : manager.scope.title)
        .navigationSubtitle(subtitle(count: agents.count))
    }

    private func subtitle(count: Int) -> String {
        if isSearching { return "\(count) in every location, system included" }
        let agents = count == 1 ? "1 agent" : "\(count) agents"
        switch manager.scope {
        case .domain(let domain): return agents + " · " + LaunchAgent.tilde(domain.path)
        case .all: return agents + " · system jobs hidden"
        default: return agents
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if isSearching {
            ContentUnavailableView {
                Label("No agents match “\(manager.searchText)”", systemImage: "magnifyingglass")
            } description: {
                Text("Searched every location, macOS jobs included. Try part of the label or the program path.")
            } actions: {
                Button("Clear search") { manager.searchText = "" }
            }
        } else {
            switch manager.scope {
            case .state(.failed):
                ContentUnavailableView("Nothing has failed", systemImage: AgentState.failed.symbol,
                                       description: Text("Agents whose last run exited with an error show up here."))
            case .state(.running):
                ContentUnavailableView("Nothing is running", systemImage: AgentState.running.symbol,
                                       description: Text("Agents with a live process show up here."))
            case .state(.notLoaded):
                ContentUnavailableView("Everything is loaded", systemImage: AgentState.notLoaded.symbol,
                                       description: Text("Agents launchd doesn’t know about show up here."))
            case .pinned:
                ContentUnavailableView("Nothing in the menu bar", systemImage: "menubar.rectangle",
                                       description: Text("Choose “Show in menu bar” from an agent’s ⋯ menu to control it from the menu bar."))
            case .domain(.userAgents):
                ContentUnavailableView {
                    Label("No agents yet", systemImage: AgentDomain.userAgents.icon)
                } description: {
                    Text("Agents you make are saved in ~/Library/LaunchAgents.")
                } actions: {
                    Button("New agent", action: onNewAgent)
                }
            default:
                ContentUnavailableView("No agents here", systemImage: "tray",
                                       description: Text("Nothing is installed in this location."))
            }
        }
    }
}

/// The same actions as the detail view's controls and ⋯ menu.
struct AgentContextMenu: View {
    @EnvironmentObject var manager: LaunchAgentManager
    let agent: LaunchAgent

    var body: some View {
        let agent = manager.current(agent)
        ForEach([AgentAction.load, .unload, .start, .stop, .reload], id: \.self) { action in
            if action.applies(to: agent) {
                Button(action.title) {
                    Task { await manager.perform(action, on: [agent]) }
                }
            }
        }
        Divider()
        AgentFileMenuItems(agent: agent)
    }
}

/// Menu bar, Finder, editor and copy items, shared by the context menu and ⋯ menu.
struct AgentFileMenuItems: View {
    @EnvironmentObject var manager: LaunchAgentManager
    let agent: LaunchAgent

    var body: some View {
        Button(manager.isPinned(agent) ? "Remove from menu bar" : "Show in menu bar") {
            manager.togglePin(agent)
        }
        Divider()
        Button("Reveal in Finder") { manager.revealInFinder(agent) }
        Button("Open in text editor") { manager.openInEditor(agent) }
        Divider()
        Button("Copy label") { copyToPasteboard(agent.label) }
        Button("Copy plist path") { copyToPasteboard(agent.plistPath) }
    }
}

func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

/// The detail column when several agents are selected (⌘- or ⇧-click).
struct BulkActionsView: View {
    @EnvironmentObject var manager: LaunchAgentManager
    let agents: [LaunchAgent]

    var body: some View {
        let agents = agents.map(manager.current)
        let needAuth = agents.filter { $0.domain.isDaemon }.count
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("\(agents.count) agents selected")
                    .font(.title2.weight(.semibold))

                HStack(spacing: 8) {
                    ForEach([AgentAction.load, .unload, .start, .stop], id: \.self) { action in
                        let targets = agents.filter(action.applies)
                        Button("\(action.title) \(targets.count)") {
                            Task { await manager.perform(action, on: targets) }
                        }
                        .disabled(targets.isEmpty)
                    }
                }
                .controlSize(.large)

                if needAuth > 0 {
                    Label("Authentication is required for \(needAuth) of them.", systemImage: "lock.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 0) {
                    ForEach(agents) { agent in
                        HStack(alignment: .firstTextBaseline) {
                            Text(manager.name(for: agent))
                                .lineLimit(1)
                                .truncationMode(.head)
                            Spacer()
                            statusText(agent)
                        }
                        .padding(.vertical, 6)
                        if let error = manager.errors[agent.id] {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .padding(.bottom, 6)
                        }
                        Divider()
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func statusText(_ agent: LaunchAgent) -> some View {
        Text(manager.busy[agent.id] ?? agent.statusWord)
            .font(.callout.weight(.medium))
            .foregroundStyle(manager.busy[agent.id] == nil ? agent.state.color : .secondary)
    }
}
