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
            // The list column has its own toolbar: search and New agent.
            AgentListView(onNewAgent: { showingTemplates = true })
                .navigationSplitViewColumnWidth(min: 340, ideal: 420, max: 600)
                .toolbar {
                    // .searchable can only sit at the window's trailing edge, its centre or the
                    // sidebar (tried with DefaultToolbarItem(kind: .search) too), so the list
                    // column gets its own field to keep search beside the list.
                    ToolbarItem {
                        ToolbarSearchField(text: $manager.searchText, prompt: "Search all agents")
                            .frame(minWidth: 120, idealWidth: 200, maxWidth: 240)
                    }
                    // Its own glass shape, apart from +.
                    if #available(macOS 26, *) {
                        ToolbarSpacer(.fixed)
                    }
                    ToolbarItem {
                        Button {
                            showingTemplates = true
                        } label: {
                            Label("New agent", systemImage: "plus")
                        }
                        .help("New agent")
                    }
                }

        } detail: {
            detail
                // Without toolbar items of its own (empty or bulk view), the list
                // column's search and + drift over this pane.
                .toolbar {
                    if #available(macOS 26, *) {
                        ToolbarSpacer(.flexible)
                    }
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

    /// The highlighted row; none while searching or while a status tile is picked.
    private var selection: Binding<SidebarScope?> {
        Binding(
            get: { manager.searchText.isEmpty ? manager.scope : nil },
            set: { if let scope = $0 { pick(scope) } }
        )
    }

    var body: some View {
        List(selection: selection) {
            Section("Overview") {
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow { tile(.running); tile(.failed) }
                    GridRow { tile(.idle); tile(.notLoaded) }
                }
                .padding(.bottom, 4)
                // No row insets: the tiles span the same width as a selected row.
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

                row(.all, icon: "list.bullet")
                row(.pinned, icon: "menubar.rectangle")
            }

            Section("Locations") {
                ForEach([AgentDomain.userAgents, .globalAgents, .globalDaemons]) { domain in
                    row(.domain(domain), icon: domain.icon)
                }
            }

            Section("System", isExpanded: $showSystem) {
                ForEach([AgentDomain.systemAgents, .systemDaemons]) { domain in
                    row(.domain(domain), icon: domain.icon)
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

    private func tile(_ state: AgentState) -> some View {
        let count = manager.agents(in: .state(state)).count
        let isOn = manager.searchText.isEmpty && manager.scope == .state(state)
        return Button {
            pick(.state(state))
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(count)")
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(state.color))
                Text(state.title)
                    .font(.caption)
                    .foregroundStyle(isOn ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            // The same look as a selected sidebar row: accent fill, white text.
            .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.tertiary),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .topTrailing) {
                // A badge on the Failed card, so failures stand out without a different look.
                if state == .failed && count > 0 {
                    Circle()
                        .fill(.red)
                        .overlay(Circle().strokeBorder(.background, lineWidth: 1.5))
                        .frame(width: 10, height: 10)
                        .offset(x: 3, y: -3)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(state.title), \(count)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The system search field, for a toolbar spot `.searchable` can't reach.
struct ToolbarSearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = prompt
        field.sendsSearchStringImmediately = true
        // The action fires on each keystroke and on the clear button; the delegate misses the latter.
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed(_:))
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    @MainActor final class Coordinator: NSObject {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        @objc func changed(_ field: NSSearchField) { text.wrappedValue = field.stringValue }
    }
}
