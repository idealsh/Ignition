import Foundation
import Combine
import AppKit

@MainActor
class LaunchAgentManager: ObservableObject {
    @Published var agents: [LaunchAgent] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var selectedDomain: AgentDomain? = .userAgents {
        // Bulk actions must only touch agents the user can see.
        didSet { selectedIDs.removeAll() }
    }
    @Published var searchText = ""
    @Published var pinnedLabels: Set<String> {
        didSet {
            UserDefaults.standard.set(Array(pinnedLabels), forKey: "pinnedAgentLabels")
        }
    }

    private var refreshTimer: Timer?

    // Bulk selection, by id: the same label can exist in several domains.
    @Published var selectedIDs: Set<String> = []

    init() {
        let saved = UserDefaults.standard.stringArray(forKey: "pinnedAgentLabels") ?? []
        self.pinnedLabels = Set(saved)
        startPeriodicRefresh()
    }

    var pinnedAgents: [LaunchAgent] {
        agents.filter { pinnedLabels.contains($0.label) }.sorted { $0.label < $1.label }
    }

    var runningCount: Int {
        agents.filter { $0.status == .running }.count
    }

    func togglePin(_ agent: LaunchAgent) {
        if pinnedLabels.contains(agent.label) {
            pinnedLabels.remove(agent.label)
        } else {
            pinnedLabels.insert(agent.label)
        }
    }

    func isPinned(_ agent: LaunchAgent) -> Bool {
        pinnedLabels.contains(agent.label)
    }

    private func startPeriodicRefresh() {
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshStatus()
            }
        }
    }

    var filteredAgents: [LaunchAgent] {
        guard let selectedDomain else { return [] }
        let domainFiltered = agents.filter { $0.domain == selectedDomain }
        if searchText.isEmpty {
            return domainFiltered.sorted { $0.label < $1.label }
        }
        return domainFiltered.filter {
            $0.label.localizedCaseInsensitiveContains(searchText) ||
            ($0.program?.localizedCaseInsensitiveContains(searchText) ?? false)
        }.sorted { $0.label < $1.label }
    }

    var domainCounts: [AgentDomain: Int] {
        var counts: [AgentDomain: Int] = [:]
        for domain in AgentDomain.allCases {
            counts[domain] = agents.filter { $0.domain == domain }.count
        }
        return counts
    }

    func loadAllAgents() async {
        isLoading = true
        errorMessage = nil

        var allAgents: [LaunchAgent] = []
        let runningServices = await fetchRunningServices()

        for domain in AgentDomain.allCases {
            let domainAgents = await loadAgents(from: domain, runningServices: runningServices)
            allAgents.append(contentsOf: domainAgents)
        }

        agents = allAgents
        isLoading = false
    }

    func refreshStatus() async {
        let runningServices = await fetchRunningServices()
        for i in agents.indices {
            Self.apply(runningServices.info(agents[i].label, in: agents[i].domain), to: &agents[i])
        }
    }

    // MARK: - Bulk Operations

    func isSelected(_ agent: LaunchAgent) -> Bool {
        selectedIDs.contains(agent.id)
    }

    func toggleSelection(_ agent: LaunchAgent) {
        if selectedIDs.contains(agent.id) {
            selectedIDs.remove(agent.id)
        } else {
            selectedIDs.insert(agent.id)
        }
    }

    func selectAll() {
        selectedIDs = Set(filteredAgents.map(\.id))
    }

    func deselectAll() {
        selectedIDs.removeAll()
    }

    var selectedAgents: [LaunchAgent] {
        agents.filter { selectedIDs.contains($0.id) }
    }

    func bulkLoad() async {
        for agent in selectedAgents where agent.status == .unloaded {
            _ = await loadAgent(agent)
        }
        deselectAll()
    }

    func bulkUnload() async {
        for agent in selectedAgents where agent.status != .unloaded {
            if agent.status == .running {
                _ = await stopAgent(agent)
            }
            _ = await unloadAgent(agent)
        }
        deselectAll()
    }

    func bulkStart() async {
        for agent in selectedAgents where agent.status == .loaded {
            _ = await startAgent(agent)
        }
        deselectAll()
    }

    func bulkStop() async {
        for agent in selectedAgents where agent.status == .running {
            _ = await stopAgent(agent)
        }
        deselectAll()
    }

    @discardableResult
    func loadAgent(_ agent: LaunchAgent) async -> Bool {
        // bootstrap/bootout, not load/unload: those exit 0 even when they fail.
        let result = await control(agent, "Load", ["bootstrap", agent.domain.launchdTarget, agent.plistPath])
        if result.success {
            await refreshStatus()
        }
        return result.success
    }

    @discardableResult
    func unloadAgent(_ agent: LaunchAgent) async -> Bool {
        let result = await control(agent, "Unload", ["bootout", agent.domain.launchdTarget, agent.plistPath])
        if result.success {
            await refreshStatus()
        }
        return result.success
    }

    @discardableResult
    func startAgent(_ agent: LaunchAgent) async -> Bool {
        let result = await control(agent, "Start", ["start", agent.label])
        if result.success {
            try? await Task.sleep(for: .milliseconds(500))
            await refreshStatus()
        }
        return result.success
    }

    @discardableResult
    func stopAgent(_ agent: LaunchAgent) async -> Bool {
        let result = await control(agent, "Stop", ["stop", agent.label])
        if result.success {
            try? await Task.sleep(for: .milliseconds(500))
            await refreshStatus()
        }
        return result.success
    }

    /// Run launchctl for an agent: as root for daemons, as the user otherwise.
    /// A failure is surfaced through `errorMessage`.
    private func control(_ agent: LaunchAgent, _ action: String, _ arguments: [String]) async -> LaunchctlResult {
        let result = agent.domain.isDaemon
            ? await runLaunchctlAsRoot(arguments)
            : await runLaunchctl(arguments)
        if !result.success, !result.error.isEmpty {
            errorMessage = "\(action) \(agent.label) failed: \(result.error)"
        }
        return result
    }

    /// Run launchctl as root through the macOS admin prompt. macOS remembers
    /// the password for a few minutes, so bulk actions prompt once.
    private func runLaunchctlAsRoot(_ arguments: [String]) async -> LaunchctlResult {
        let command = (["/bin/launchctl"] + arguments)
            .map(PlistWriteService.shellQuoted)
            .joined(separator: " ")
        do {
            let output = try await PlistWriteService.runAsRoot(command)
            return LaunchctlResult(success: true, output: output, error: "")
        } catch is CancellationError {
            // The user cancelled the password prompt, nothing to report.
            return LaunchctlResult(success: false, output: "", error: "")
        } catch {
            return LaunchctlResult(success: false, output: "", error: error.localizedDescription)
        }
    }

    /// Views hold LaunchAgent snapshots, and == only compares id, so SwiftUI may
    /// keep showing a stale one after a refresh. Views read the live copy here.
    /// ponytail: linear scan per row; index agents by id if lists get slow.
    func current(_ agent: LaunchAgent) -> LaunchAgent {
        agents.first { $0.id == agent.id } ?? agent
    }

    func revealInFinder(_ agent: LaunchAgent) {
        let url = URL(fileURLWithPath: agent.plistPath)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openInEditor(_ agent: LaunchAgent) {
        let url = URL(fileURLWithPath: agent.plistPath)
        NSWorkspace.shared.open(url)
    }

    /// Hand a loaded job's saved plist to launchd again, so an edit takes effect.
    func reloadAgent(_ agent: LaunchAgent) async {
        if await unloadAgent(agent) {
            await loadAgent(agent)
        }
    }

    func reloadPlistContents(for agent: LaunchAgent) async {
        guard let data = FileManager.default.contents(atPath: agent.plistPath),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return
        }
        if let idx = agents.firstIndex(where: { $0.id == agent.id }) {
            agents[idx].plistContents = plist
        }
    }

    func createAgent(from formData: AgentFormData, andLoad: Bool) async throws {
        let dict = formData.toPlistDictionary()
        try await PlistWriteService.create(dict)
        await loadAllAgents()
        if andLoad {
            if let agent = agents.first(where: { $0.label == formData.label }) {
                _ = await loadAgent(agent)
            }
        }
    }

    // MARK: - Private

    struct ServiceInfo: Equatable {
        let pid: Int?
        let exitStatus: Int?
    }

    /// The one place launchctl's view of a job becomes the agent's status.
    static func apply(_ info: ServiceInfo?, to agent: inout LaunchAgent) {
        agent.pid = info?.pid
        agent.lastExitStatus = info?.exitStatus
        agent.status = info == nil ? .unloaded : (info?.pid != nil ? .running : .loaded)
    }

    /// Loaded services in the user's domain and in the system domain (daemons).
    private struct Services {
        var user: [String: ServiceInfo]
        var system: [String: ServiceInfo]

        func info(_ label: String, in domain: AgentDomain) -> ServiceInfo? {
            domain.isDaemon ? system[label] : user[label]
        }
    }

    private func fetchRunningServices() async -> Services {
        Services(user: await fetchUserServices(), system: await fetchSystemServices())
    }

    private func fetchSystemServices() async -> [String: ServiceInfo] {
        let result = await runLaunchctl(["print", "system"])
        return result.success ? Self.parseSystemServices(result.output) : [:]
    }

    private func fetchUserServices() async -> [String: ServiceInfo] {
        let result = await runLaunchctl(["list"])
        return result.success ? Self.parseUserServices(result.output) : [:]
    }

    /// `launchctl print system` is readable without root. Its services block
    /// has one "pid  last-exit  label" row per loaded daemon; pid 0 = not running.
    static func parseSystemServices(_ output: String) -> [String: ServiceInfo] {
        var services: [String: ServiceInfo] = [:]
        var inServices = false
        for line in output.split(separator: "\n") {
            let row = line.trimmingCharacters(in: .whitespaces)
            if row == "services = {" { inServices = true; continue }
            guard inServices else { continue }
            if row == "}" { break }

            let cols = row.split(whereSeparator: \.isWhitespace)
            guard cols.count == 3, let pid = Int(cols[0]) else { continue }
            services[String(cols[2])] = ServiceInfo(pid: pid > 0 ? pid : nil, exitStatus: Int(cols[1]))
        }
        return services
    }

    /// `launchctl list`: a header, then "pid<TAB>status<TAB>label"; "-" = none.
    static func parseUserServices(_ output: String) -> [String: ServiceInfo] {
        var services: [String: ServiceInfo] = [:]
        for line in output.split(separator: "\n").dropFirst() {
            let cols = line.split(separator: "\t", maxSplits: 2)
            guard cols.count == 3 else { continue }

            let pid = Int(cols[0].trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil }
            let exitStatus = Int(cols[1].trimmingCharacters(in: .whitespaces))
            let label = cols[2].trimmingCharacters(in: .whitespaces)
            services[label] = ServiceInfo(pid: pid, exitStatus: exitStatus)
        }
        return services
    }

    private func loadAgents(from domain: AgentDomain, runningServices: Services) async -> [LaunchAgent] {
        let path = domain.path
        let fm = FileManager.default

        guard fm.fileExists(atPath: path) else { return [] }
        guard let files = try? fm.contentsOfDirectory(atPath: path) else { return [] }

        var agents: [LaunchAgent] = []

        for file in files where file.hasSuffix(".plist") {
            let fullPath = (path as NSString).appendingPathComponent(file)
            guard let data = fm.contents(atPath: fullPath),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let label = plist["Label"] as? String else { continue }

            var agent = LaunchAgent(
                id: "\(domain.rawValue):\(label)",
                label: label,
                domain: domain,
                plistPath: fullPath,
                status: .unloaded,
                pid: nil,
                lastExitStatus: nil,
                plistContents: plist
            )
            Self.apply(runningServices.info(label, in: domain), to: &agent)
            agents.append(agent)
        }

        return agents
    }

    private struct LaunchctlResult {
        let success: Bool
        let output: String
        let error: String
    }

    private func runLaunchctl(_ arguments: [String]) async -> LaunchctlResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
                process.arguments = arguments

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                do {
                    try process.run()

                    // Read before waiting: output over the 64 KB pipe buffer
                    // (e.g. `print system`) would block launchctl forever.
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()

                    let result = LaunchctlResult(
                        success: process.terminationStatus == 0,
                        output: String(data: outData, encoding: .utf8) ?? "",
                        error: String(data: errData, encoding: .utf8) ?? ""
                    )
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(returning: LaunchctlResult(
                        success: false, output: "", error: error.localizedDescription
                    ))
                }
            }
        }
    }
}
