import SwiftUI

struct ContentView: View {
    @EnvironmentObject var manager: LaunchAgentManager
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showingTemplates = false
    /// A new agent being filled in, shown in the detail column until it's created.
    @State private var newAgent: AgentFormData?

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 300)
        } content: {
            AgentListView(onNewAgent: { showingTemplates = true })
                .navigationSplitViewColumnWidth(min: 340, ideal: 420, max: 600)
        } detail: {
            detail
        }
        .searchable(text: $manager.searchText, placement: .toolbar, prompt: "Search all agents")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingTemplates = true
                } label: {
                    Label("New agent", systemImage: "plus")
                }
                .help("New agent")
            }
        }
        .sheet(isPresented: $showingTemplates) {
            TemplatePickerView { template in
                showingTemplates = false
                manager.selectedIDs.removeAll()
                newAgent = template.defaultFormData()
            }
        }
        // Picking an agent leaves the unsaved new one.
        .onChange(of: manager.selectedIDs) {
            if !manager.selectedIDs.isEmpty { newAgent = nil }
        }
        .task {
            await manager.loadAllAgents()
        }
    }

    @ViewBuilder
    private var detail: some View {
        let selected = manager.selectedAgents
        if newAgent != nil {
            NewAgentView(form: $newAgent)
        } else if selected.count > 1 {
            BulkActionsView(agents: selected)
        } else if let agent = selected.first {
            AgentDetailView(agent: agent)
                .id(agent.id)
        } else {
            Text("No agent selected")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct SidebarView: View {
    @EnvironmentObject var manager: LaunchAgentManager
    @AppStorage("showSystemJobs") private var showSystem = false

    /// The highlighted row; none while searching.
    private var selection: Binding<SidebarScope?> {
        Binding(
            get: { manager.searchText.isEmpty ? manager.scope : nil },
            set: { if let scope = $0 { pick(scope) } }
        )
    }

    var body: some View {
        List(selection: selection) {
            row(.all, icon: "list.bullet")
            row(.pinned, icon: "menubar.rectangle")

            Section("Locations") {
                ForEach([AgentDomain.userAgents, .globalAgents, .globalDaemons]) { domain in
                    row(.domain(domain), icon: domain.icon)
                }
            }

            Section("System locations", isExpanded: $showSystem) {
                ForEach([AgentDomain.systemAgents, .systemDaemons]) { domain in
                    row(.domain(domain), icon: domain.icon)
                }
            }

            Section("Status") {
                ForEach([AgentState.running, .failed, .idle, .notLoaded], id: \.self) { state in
                    row(.state(state), icon: Self.statusIcon(state))
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Ignition")
        .toolbar {
            ToolbarItem {
                Button {
                    Task { await manager.loadAllAgents() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(manager.isLoading)
                .help("Read every agent again")
            }
        }
    }

    /// Outlined, so they sit with the other sidebar icons; list rows keep the filled state glyphs.
    private static func statusIcon(_ state: AgentState) -> String {
        switch state {
        case .running: "play.circle"
        case .failed: "exclamationmark.triangle"
        case .idle: "clock"
        case .notLoaded: "minus.circle"
        }
    }

    private func pick(_ scope: SidebarScope) {
        manager.searchText = ""
        manager.scope = scope
    }

    /// System sidebar styling: the icon takes the tint, and turns white when selected.
    private func row(_ scope: SidebarScope, icon: String) -> some View {
        Label(scope.title, systemImage: icon)
            .badge(manager.agents(in: scope).count)
            .tag(scope)
    }
}
