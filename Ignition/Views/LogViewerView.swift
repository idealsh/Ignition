import SwiftUI

/// The Logs tab: the agent's output files, tailed live.
struct LogViewerView: View {
    let stdoutPath: String?
    let stderrPath: String?
    /// Fills in log paths in Settings; nil for agents that can't be edited.
    let onAddLogs: (() -> Void)?

    @StateObject private var logService = LogTailService()
    @AppStorage("logAutoScroll") private var autoScroll = true
    @State private var errorsOnly = false
    @State private var filter = ""

    private var shownLines: [LogLine] {
        logService.lines.filter {
            (!errorsOnly || $0.isError) && (filter.isEmpty || $0.text.localizedCaseInsensitiveContains(filter))
        }
    }

    private var source: String {
        [stdoutPath, stderrPath == stdoutPath ? nil : stderrPath]
            .compactMap { $0.map(LaunchAgent.tilde) }
            .joined(separator: " + ")
    }

    var body: some View {
        let lines = shownLines
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Filter lines", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 200)
                Toggle(isOn: $errorsOnly) {
                    Label("Errors only", systemImage: "exclamationmark.circle")
                }
                Toggle(isOn: $autoScroll) {
                    Label("Auto-scroll", systemImage: "arrow.down.to.line")
                }
                Text(source)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer()
                Button("Copy") { copyToPasteboard(lines.map(\.text).joined(separator: "\n")) }
                    .disabled(lines.isEmpty)
                Button("Clear view") { logService.clear() }
                    .help("Clears this view, not the file")
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .padding(8)

            Divider()

            if lines.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView([.horizontal, .vertical]) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(lines) { line in
                                Text(line.text)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(line.isError ? .red : .primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 1)
                                    .padding(.horizontal, 4)
                                    .id(line.id)
                            }
                        }
                        .textSelection(.enabled)
                        .padding(8)
                    }
                    .onChange(of: lines.last?.id) {
                        if autoScroll, let last = lines.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                    .onAppear {
                        if autoScroll, let last = lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
        }
        // No background of its own: it sits in the tab box, like the other tabs.
        .task(id: "\(stdoutPath ?? "")|\(stderrPath ?? "")") {
            logService.startTailing(stdoutPath: stdoutPath, stderrPath: stderrPath)
        }
        .onDisappear { logService.stop() }
    }

    @ViewBuilder
    private var emptyState: some View {
        if stdoutPath == nil && stderrPath == nil {
            ContentUnavailableView {
                Label("This agent doesn’t save its output", systemImage: "doc.text")
            } description: {
                Text(onAddLogs == nil ? "Its plist sets no output files."
                                      : "Add log files and Ignition shows its output here as it runs.")
            } actions: {
                if let onAddLogs {
                    Button("Add log files", action: onAddLogs)
                        .buttonStyle(.borderedProminent)
                }
            }
        } else if let path = logService.unreadablePath, logService.lines.isEmpty {
            ContentUnavailableView("Can’t read \(LaunchAgent.tilde(path))", systemImage: "lock.doc",
                                   description: Text("The file belongs to root and your account can’t read it. Open it in Console, or point the output somewhere you can read."))
        } else if logService.lines.isEmpty {
            ContentUnavailableView("No output yet", systemImage: "text.page",
                                   description: Text("Lines appear here when the agent writes to its log files."))
        } else {
            ContentUnavailableView("No matching lines", systemImage: "line.3.horizontal.decrease",
                                   description: Text("Nothing matches the filter."))
        }
    }
}
