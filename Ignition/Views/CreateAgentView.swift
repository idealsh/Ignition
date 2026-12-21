import SwiftUI
import AppKit

/// The first step of a new agent: pick a starting point.
struct TemplatePickerView: View {
    @Environment(\.dismiss) private var dismiss
    let onPick: (AgentTemplate) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New agent")
                .font(.title2.weight(.semibold))
            Text("Pick a starting point. You can change everything on the next screen. It's saved to ~/Library/LaunchAgents.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 10)], spacing: 10) {
                ForEach(AgentTemplate.allCases) { template in
                    Button {
                        onPick(template)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: template.icon)
                                .font(.title2)
                                .foregroundStyle(Color.accentColor)
                            Text(template.rawValue)
                                .fontWeight(.semibold)
                            Text(template.description)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
                        .padding(12)
                        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 560)
    }
}

/// A new agent, filled in where an agent's details normally show.
struct NewAgentView: View {
    @EnvironmentObject var manager: LaunchAgentManager
    @Binding var form: AgentFormData?
    @State private var tab: DetailTab = .settings
    @AppStorage("loadAfterCreating") private var loadAfter = true
    @State private var isCreating = false
    @State private var error: String?

    var body: some View {
        let draft = form ?? AgentFormData()
        let errors = draft.validate(existingLabels: Set(manager.agents.filter { $0.domain == .userAgents }.map(\.label)))
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(draft.label.isEmpty ? "New agent" : draft.label)
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.head)
                Text("Not created yet")
                    .foregroundStyle(.secondary)
                Label("\(AgentDomain.userAgents.kind) · ~/Library/LaunchAgents", systemImage: AgentDomain.userAgents.icon)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 12)

            TabView(selection: $tab) {
                Tab(DetailTab.settings.rawValue, systemImage: DetailTab.settings.symbol, value: DetailTab.settings) {
                    AgentSettingsForm(form: Binding(get: { draft }, set: { form = $0 }),
                                      errors: errors, readOnly: false, labelEditable: true, isDaemon: false)
                }
                Tab(DetailTab.plist.rawValue, systemImage: DetailTab.plist.symbol, value: DetailTab.plist) {
                    ScrollView {
                        Text(AgentDetailView.formatPlist(draft.toPlistDictionary()))
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                }
            }
            .padding([.horizontal, .bottom], 16)

            HStack {
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else {
                    Text("Saves to ~/Library/LaunchAgents/\(draft.label.isEmpty ? "…" : draft.label).plist")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Toggle("Load after creating", isOn: $loadAfter)
                Button("Cancel") { form = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Create agent") { Task { await create(draft) } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isCreating || !errors.isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
        .navigationTitle(draft.label.isEmpty ? "New agent" : draft.label)
    }

    private func create(_ draft: AgentFormData) async {
        isCreating = true
        defer { isCreating = false }
        do {
            let agent = try await manager.createAgent(from: draft, andLoad: loadAfter)
            form = nil
            manager.searchText = ""
            manager.scope = .domain(.userAgents)
            if let agent { manager.selectedIDs = [agent.id] }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The Settings form, for editing an agent and for creating one: a grouped
/// Form, so it gets the system's grouped surfaces and row layout.
struct AgentSettingsForm<Header: View>: View {
    @Binding var form: AgentFormData
    let errors: [String: String]
    let readOnly: Bool
    let labelEditable: Bool
    let isDaemon: Bool
    @ViewBuilder var header: () -> Header

    var body: some View {
        Form {
            header()

            Section {
                TextField("Label", text: $form.label, prompt: Text("com.you.backup"))
                    .disabled(!labelEditable)
                problem(errors["label"])
                LabeledContent("Program") {
                    HStack {
                        TextField("Program", text: $form.program, prompt: Text("/usr/local/bin/tool"))
                            .labelsHidden()
                        Button("Choose…", action: chooseProgram)
                    }
                }
                problem(errors["program"])
                TextField("Arguments", text: $form.arguments, prompt: Text("--flag value"))
                    .disabled(form.customArguments)
            } footer: {
                Text(form.customArguments
                     ? "An argument spans several lines. Edit it in the Plist tab."
                     : "Separate arguments with spaces. Quote anything that contains a space.")
            }

            Section("When it runs") {
                Toggle(isDaemon ? "At boot" : "At login", isOn: $form.runAtLoad)
                Toggle("Keep it running, and restart it if it exits", isOn: $form.keepAlive)
                TextField("Every (minutes)", text: $form.everyMinutes, prompt: Text("Off"))
                problem(errors["every"])
                TextField("Daily at", text: $form.dailyAt, prompt: Text("Off, or HH:MM"))
                    .disabled(form.customCalendar)
                problem(errors["at"] ?? (form.customCalendar ? "A custom schedule. Edit it in the Plist tab." : nil),
                        isError: errors["at"] != nil)
                TextField("When this path changes", text: $form.watchPath, prompt: Text("Off"))
                    .disabled(form.customWatchPaths)
                problem(form.customWatchPaths ? "Several paths. Edit them in the Plist tab." : nil, isError: false)
            }

            Section("Output") {
                TextField("Standard output file", text: $form.standardOutPath, prompt: Text("Not saved"))
                TextField("Error output file", text: $form.standardErrorPath, prompt: Text("Not saved"))
            }
        }
        .formStyle(.grouped)
        // Inside a TabView: let the tab box draw the background, not the form.
        .scrollContentBackground(.hidden)
        .disabled(readOnly)
    }

    @ViewBuilder
    private func problem(_ text: String?, isError: Bool = true) -> some View {
        if let text {
            Text(text)
                .font(.caption)
                .foregroundStyle(isError ? Color.red : Color.secondary)
        }
    }

    private func chooseProgram() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/usr/local/bin")
        if panel.runModal() == .OK, let url = panel.url {
            form.program = url.path
        }
    }
}

extension AgentSettingsForm where Header == EmptyView {
    init(form: Binding<AgentFormData>, errors: [String: String], readOnly: Bool, labelEditable: Bool, isDaemon: Bool) {
        self.init(form: form, errors: errors, readOnly: readOnly, labelEditable: labelEditable,
                  isDaemon: isDaemon, header: { EmptyView() })
    }
}
