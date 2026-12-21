import SwiftUI

struct ContentView: View {
    @EnvironmentObject var manager: LaunchAgentManager
    @State private var selectedAgent: LaunchAgent?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showingCreateSheet = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(selectedAgent: $selectedAgent)
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } content: {
            AgentListView(selectedAgent: $selectedAgent)
                .navigationSplitViewColumnWidth(min: 350, ideal: 450, max: 600)
        } detail: {
            Group {
                if let agent = selectedAgent {
                    AgentDetailView(agent: agent)
                        .id(agent.id)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                } else {
                    EmptyDetailView()
                }
            }
            .animation(.smooth(duration: 0.25), value: selectedAgent?.id)
        }
        .searchable(text: $manager.searchText, prompt: "Filter agents...")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingCreateSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .help("Create new agent")
            }
        }
        .sheet(isPresented: $showingCreateSheet) {
            CreateAgentView()
                .environmentObject(manager)
        }
        .alert("Action Failed", isPresented: Binding(
            get: { manager.errorMessage != nil },
            set: { if !$0 { manager.errorMessage = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(manager.errorMessage ?? "")
        }
        .task {
            await manager.loadAllAgents()
        }
    }
}

struct SidebarView: View {
    @EnvironmentObject var manager: LaunchAgentManager
    @Binding var selectedAgent: LaunchAgent?
    @State private var isRefreshing = false

    var body: some View {
        List(selection: $manager.selectedDomain) {
            Section("Domains") {
                ForEach(AgentDomain.allCases) { domain in
                    SidebarRow(domain: domain, count: manager.domainCounts[domain] ?? 0)
                        .tag(domain)
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Ignition")
        .toolbar {
            ToolbarItem {
                Button {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        isRefreshing = true
                    }
                    Task {
                        await manager.loadAllAgents()
                        withAnimation(.easeInOut(duration: 0.3)) {
                            isRefreshing = false
                        }
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .rotationEffect(.degrees(isRefreshing ? 360 : 0))
                        .animation(
                            isRefreshing
                                ? .linear(duration: 0.8).repeatForever(autoreverses: false)
                                : .default,
                            value: isRefreshing
                        )
                }
                .help("Refresh all agents")
            }
        }
        .animation(.smooth, value: manager.selectedDomain)
    }
}

struct SidebarRow: View {
    let domain: AgentDomain
    let count: Int
    @State private var isHovered = false

    var body: some View {
        Label {
            HStack {
                Text(domain.rawValue)
                Spacer()
                Text("\(count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
        } icon: {
            Image(systemName: domain.icon)
                .foregroundColor(domain.isEditable ? .accentColor : .secondary)
                .scaleEffect(isHovered ? 1.15 : 1.0)
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isHovered)
        }
        .onHover { isHovered = $0 }
    }
}

struct EmptyDetailView: View {
    @State private var flameScale: CGFloat = 0.9
    @State private var flameOpacity: Double = 0.3

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "flame")
                .font(.system(size: 64))
                .foregroundStyle(.tertiary)
                .scaleEffect(flameScale)
                .opacity(flameOpacity)
                .onAppear {
                    withAnimation(.easeInOut(duration: 2.0).repeatForever(autoreverses: true)) {
                        flameScale = 1.05
                        flameOpacity = 0.5
                    }
                }
            Text("Select an agent")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("Choose a launch agent from the list to view its details")
                .font(.body)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
