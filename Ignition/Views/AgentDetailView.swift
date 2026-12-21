import SwiftUI

enum DetailTab: String, CaseIterable {
    case overview = "Overview", logs = "Logs", settings = "Settings", plist = "Plist"

    var symbol: String {
        switch self {
        case .overview: return "info.circle"
        case .logs: return "text.alignleft"
        case .settings: return "slider.horizontal.3"
        case .plist: return "curlybraces"
        }
    }
}

struct AgentDetailView: View {
    @EnvironmentObject var manager: LaunchAgentManager
    private let selected: LaunchAgent
    private var agent: LaunchAgent { manager.current(selected) }

    @State private var tab: DetailTab = .overview
    @State private var renaming = false
    @State private var nameDraft = ""
    @FocusState private var nameFocused: Bool

    // Unsaved edits. The plist text is the whole draft; Settings edits are
    // merged into it when you leave the tab or save, so neither loses the other's.
    @State private var form: AgentFormData
    @State private var formBase: AgentFormData
    @State private var xml: String
    @State private var xmlBase: String
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var note: String?

    init(agent: LaunchAgent) {
        selected = agent
        let form = AgentFormData(plist: agent.plistContents)
        let xml = Self.formatPlist(agent.plistContents)
        _form = State(initialValue: form)
        _formBase = State(initialValue: form)
        _xml = State(initialValue: xml)
        _xmlBase = State(initialValue: xml)
    }

    private var isDirty: Bool { form != formBase || xml != xmlBase }
    private var readOnly: Bool { !agent.domain.isEditable }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 12)

            TabView(selection: tabBinding) {
                ForEach(DetailTab.allCases, id: \.self) { tab in
                    Tab(tab.rawValue, systemImage: tab.symbol, value: tab) {
                        content(tab)
                    }
                }
            }
            .padding([.horizontal, .bottom], 16)

            if isDirty && (tab == .settings || tab == .plist) {
                saveBar
            }
        }
        // The column's minimum height is measured at a narrower width, where a note in the
        // header wraps to more lines; past the window's height it pushed the save bar off screen.
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .navigationTitle(manager.name(for: agent))
        // A save elsewhere or a refresh brings new contents: show them unless you're editing.
        .onChange(of: Self.formatPlist(agent.plistContents)) { _, newXML in
            if !isDirty { reset(to: newXML) }
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            if renaming {
                renameField
            } else {
                HStack(spacing: 6) {
                    Text(manager.name(for: agent))
                        .font(.title2.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.head)
                        .textSelection(.enabled)
                    Button(action: startRename) {
                        Image(systemName: "pencil")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Rename")
                    .accessibilityLabel("Rename")
                }
                if manager.nicknames[agent.id] != nil {
                    Text(agent.label)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .textSelection(.enabled)
                }
            }

            HStack(spacing: 8) {
                StateGlyph(state: agent.state)
                Text(agent.state.title)
                    .fontWeight(.semibold)
                    .foregroundStyle(agent.state.color)
                statusMeta
            }

            Label {
                Text("\(agent.domain.kind) · \(LaunchAgent.tilde(agent.domain.path))")
            } icon: {
                Image(systemName: agent.domain.icon)
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            controls

            if let error = manager.errors[agent.id] {
                Banner(text: error, style: .error) {
                    Button("Copy") { copyToPasteboard(error) }
                    Button("Dismiss") { manager.errors[agent.id] = nil }
                }
            }
            if let note {
                Banner(text: note, style: .info) {
                    Button("Dismiss") { self.note = nil }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var statusMeta: some View {
        switch agent.state {
        case .running:
            if let pid = agent.pid {
                Text("PID \(pid)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                    .textSelection(.enabled)
            }
        case .failed:
            Text("Exit code \(agent.failedExitStatus ?? 0)").foregroundStyle(.secondary)
        case .idle:
            Text(agent.schedule).foregroundStyle(.secondary).lineLimit(1)
        case .notLoaded:
            EmptyView()
        }
    }

    private var renameField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Name", text: $nameDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.title3)
                    .focused($nameFocused)
                    .onSubmit(saveRename)
                    .onExitCommand { renaming = false }
                Button("Cancel") { renaming = false }
                Button("Save", action: saveRename)
                    .buttonStyle(.borderedProminent)
            }
            Text("Only shown in Ignition; the plist keeps its label. Leave it empty to show the label again.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func startRename() {
        nameDraft = manager.name(for: agent)
        renaming = true
        nameFocused = true
    }

    private func saveRename() {
        manager.rename(agent, to: nameDraft)
        renaming = false
    }

    // MARK: - Controls

    private var controls: some View {
        let busy = manager.busy[agent.id]
        let loaded = agent.status != .unloaded
        let running = agent.status == .running
        return HStack(spacing: 10) {
            Toggle("Loaded", isOn: Binding(
                get: { loaded },
                set: { on in Task { await manager.perform(on ? .load : .unload, on: [agent]) } }
            ))
            .toggleStyle(.switch)
            .disabled(busy != nil)

            Button(role: running ? .destructive : nil) {
                Task { await manager.perform(running ? .stop : .start, on: [agent]) }
            } label: {
                Label(running ? "Stop" : "Run now", systemImage: running ? "stop.fill" : "play.fill")
            }
            .foregroundStyle(running ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
            .disabled(!loaded || busy != nil)

            Button {
                Task { await manager.perform(.reload, on: [agent]) }
            } label: {
                Label("Reload", systemImage: "arrow.clockwise")
            }
            .disabled(!loaded || busy != nil)
            .help("Unload and load it again, so launchd rereads its plist")

            if agent.domain.isDaemon {
                // The title stays for VoiceOver; the hover text explains the padlock.
                Label("Authentication required", systemImage: "lock.fill")
                    .labelStyle(.iconOnly)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .help("Authentication is required to control it")
            }

            if let busy {
                ProgressView().controlSize(.small)
                Text(busy).font(.callout).foregroundStyle(.secondary)
            }

            Spacer()

            Menu {
                Button("Rename…", action: startRename)
                AgentFileMenuItems(agent: agent)
            } label: {
                Label("More", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .foregroundStyle(.secondary)
            .font(.title3)
            .fixedSize()
            .help("More actions")
        }
    }

    // MARK: - Tabs

    /// Switching tabs carries unsaved Settings edits into the plist text, and
    /// edited plist text back into the form.
    private var tabBinding: Binding<DetailTab> {
        Binding(get: { tab }, set: { newTab in
            if tab == .settings, form != formBase, let base = try? PlistWriteService.parse(xml) {
                xml = Self.formatPlist(form.merged(into: base, from: formBase))
                formBase = form
            } else if tab == .plist, xml != xmlBase, let dict = try? PlistWriteService.parse(xml) {
                form = AgentFormData(plist: dict)
                formBase = form
            }
            tab = newTab
        })
    }

    @ViewBuilder
    private func content(_ tab: DetailTab) -> some View {
        switch tab {
        case .overview:
            overview
        case .logs:
            LogViewerView(stdoutPath: agent.standardOutPath, stderrPath: agent.standardErrorPath,
                          onAddLogs: readOnly ? nil : { addLogFiles() })
        case .settings:
            AgentSettingsForm(form: $form, errors: formErrors, readOnly: readOnly,
                              labelEditable: false, isDaemon: agent.domain.isDaemon) {
                if readOnly {
                    Section { Banner(text: "Installed by macOS. These settings are read-only.", style: .info).inForm() }
                } else if let why = agent.domain.editReason {
                    Section { Banner(text: why, style: .warning).inForm() }
                }
                if xml != xmlBase, (try? PlistWriteService.parse(xml)) == nil {
                    Section { Banner(text: "The plist text has an error. Fix it in the Plist tab, or revert.", style: .error).inForm() }
                }
            }
        case .plist:
            VStack(alignment: .leading, spacing: 0) {
                Text("The raw property list. Editing it as text keeps every value's exact type; it's checked before saving.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                Divider()
                TextEditor(text: $xml)
                    .font(.system(size: 12, design: .monospaced))
                    .autocorrectionDisabled()
                    .disabled(readOnly)
            }
        }
    }

    /// A grouped Form, like System Settings: the system draws the surfaces.
    private var overview: some View {
        Form {
            if let code = agent.failedExitStatus {
                Section {
                    Banner(text: "Last run failed with exit code \(code)", style: .error) {
                        Button("Open logs") { tab = .logs }
                    } detail: {
                        let lines = Self.lastLines(of: agent.standardErrorPath ?? agent.standardOutPath, count: 2)
                        Text(lines.isEmpty ? "No error output was saved." : lines.joined(separator: "\n"))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .inForm()
                }
            }

            Section {
                stackedRow("Program", lines: [agent.program ?? "None"])
                if !agent.arguments.isEmpty {
                    // Quoted like the Settings field, so an argument with spaces stays one argument.
                    stackedRow("Arguments", lines: [agent.arguments.map(AgentFormData.quote).joined(separator: " ")])
                }
                LabeledContent("When", value: agent.schedule)
                LabeledContent("Process") {
                    if let pid = agent.pid {
                        Text("PID \(pid)").monospaced().textSelection(.enabled)
                    } else if agent.status == .loaded, let code = agent.lastExitStatus {
                        Text("Not running · last exit code \(code)")
                    } else {
                        Text("Not running")
                    }
                }
                let outputPaths = [agent.standardOutPath, agent.standardErrorPath == agent.standardOutPath ? nil : agent.standardErrorPath]
                    .compactMap { $0 }
                if outputPaths.isEmpty {
                    LabeledContent("Output") {
                        HStack {
                            Text("Not saved")
                            if !readOnly { Button("Add log files", action: addLogFiles) }
                        }
                    }
                } else {
                    stackedRow("Output", lines: outputPaths.map(LaunchAgent.tilde))
                }
                stackedRow("File", lines: [LaunchAgent.tilde(agent.plistPath)])
            } footer: {
                if readOnly {
                    Text("Installed by macOS. Its file is read-only, and stopping it can break parts of macOS.")
                }
            }
        }
        .formStyle(.grouped)
        // Inside a TabView: let the tab box draw the background, not the form.
        .scrollContentBackground(.hidden)
    }

    /// Paths and arguments can be long: one per line, read left to right under the label.
    private func stackedRow(_ label: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .monospaced()
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func addLogFiles() {
        form.addLogFiles(in: agent.domain.logDirectory)
        tab = .settings
        note = "Log paths filled in. Save to apply them."
    }

    // MARK: - Saving

    private var formErrors: [String: String] {
        form == formBase ? [:] : form.validate()
    }

    private var saveBar: some View {
        HStack {
            if let saveError {
                Label(saveError, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .lineLimit(2)
            } else {
                Text("Unsaved changes" + (agent.status != .unloaded ? ". Saving reloads the agent." : "."))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Revert") { reset(to: Self.formatPlist(agent.plistContents)) }
                .disabled(isSaving)
            Button("Save") { Task { await save() } }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("s")
                .disabled(isSaving || !formErrors.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func reset(to newXML: String) {
        let contents = (try? PlistWriteService.parse(newXML)) ?? agent.plistContents
        form = AgentFormData(plist: contents)
        formBase = form
        xml = newXML
        xmlBase = newXML
        saveError = nil
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let wasLoaded = agent.status != .unloaded
        do {
            let dict = form.merged(into: try PlistWriteService.parse(xml), from: formBase)
            try await manager.save(dict, for: agent)
            reset(to: Self.formatPlist(manager.current(agent).plistContents))
            note = wasLoaded ? "Saved and reloaded. launchd now uses the new settings."
                             : "Saved. The changes apply next time it’s loaded."
        } catch {
            saveError = error.localizedDescription
        }
    }

    // MARK: - Helpers

    static func formatPlist(_ dict: [String: Any]) -> String {
        guard let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0) else {
            return ""
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// The last non-empty lines of a log file, read from its final 4 KB.
    static func lastLines(of path: String?, count: Int) -> [String] {
        guard let path, let handle = FileHandle(forReadingAtPath: NSString(string: path).expandingTildeInPath) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 4096 ? size - 4096 : 0)
        let text = String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
        return Array(text.split(separator: "\n").map(String.init).suffix(count))
    }
}

/// An inline message tied to what it's about, in place of a modal alert.
struct Banner<Actions: View, Detail: View>: View {
    enum Style { case error, warning, info }

    let text: String
    let style: Style
    @ViewBuilder var actions: () -> Actions
    @ViewBuilder var detail: () -> Detail
    /// Off inside a Form section, which already draws the surface.
    var hasSurface = true

    func inForm() -> Self {
        var copy = self
        copy.hasSurface = false
        return copy
    }

    init(text: String, style: Style,
         @ViewBuilder actions: @escaping () -> Actions,
         @ViewBuilder detail: @escaping () -> Detail) {
        self.text = text
        self.style = style
        self.actions = actions
        self.detail = detail
    }

    private var color: Color {
        switch style {
        case .error: return .red
        case .warning: return .orange
        case .info: return .blue
        }
    }

    private var symbol: String {
        switch style {
        case .error: return "exclamationmark.triangle.fill"
        case .warning: return "lock.fill"
        case .info: return "info.circle.fill"
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 4) {
                Text(text)
                    .fontWeight(style == .error ? .medium : .regular)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                detail()
            }
            Spacer(minLength: 8)
            HStack { actions() }
                .controlSize(.small)
        }
        .padding(hasSurface ? 10 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(hasSurface ? AnyShapeStyle(.fill.quaternary) : AnyShapeStyle(.clear),
                    in: RoundedRectangle(cornerRadius: 8))
    }
}

extension Banner where Detail == EmptyView {
    init(text: String, style: Style, @ViewBuilder actions: @escaping () -> Actions) {
        self.init(text: text, style: style, actions: actions, detail: { EmptyView() })
    }
}

extension Banner where Actions == EmptyView, Detail == EmptyView {
    init(text: String, style: Style) {
        self.init(text: text, style: style, actions: { EmptyView() }, detail: { EmptyView() })
    }
}
