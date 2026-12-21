import SwiftUI

enum AgentDomain: String, CaseIterable, Identifiable {
    case userAgents = "User Agents"
    case globalAgents = "Global Agents"
    case globalDaemons = "Global Daemons"
    case systemAgents = "System Agents"
    case systemDaemons = "System Daemons"

    var id: String { rawValue }

    var path: String {
        switch self {
        case .userAgents: return "\(NSHomeDirectory())/Library/LaunchAgents"
        case .globalAgents: return "/Library/LaunchAgents"
        case .globalDaemons: return "/Library/LaunchDaemons"
        case .systemAgents: return "/System/Library/LaunchAgents"
        case .systemDaemons: return "/System/Library/LaunchDaemons"
        }
    }

    /// Agents show people, daemons gears; system jobs use the same shapes in grey.
    var icon: String {
        switch self {
        case .userAgents: return "person.fill"
        case .globalAgents, .systemAgents: return "person.2.fill"
        case .globalDaemons, .systemDaemons: return "gearshape.2.fill"
        }
    }

    /// For the sidebar, in sentence case. The raw value stays as is: agent ids use it.
    var title: String {
        switch self {
        case .userAgents: return "User agents"
        case .globalAgents: return "Global agents"
        case .globalDaemons: return "Global daemons"
        case .systemAgents: return "System agents"
        case .systemDaemons: return "System daemons"
        }
    }

    /// One of them, for "User agent · ~/Library/LaunchAgents".
    var kind: String {
        switch self {
        case .userAgents: return "User agent"
        case .globalAgents: return "Global agent"
        case .globalDaemons: return "Global daemon"
        case .systemAgents: return "System agent"
        case .systemDaemons: return "System daemon"
        }
    }

    /// Installed by macOS: read-only, and hidden from the overview counts.
    var isSystem: Bool { self == .systemAgents || self == .systemDaemons }

    /// Saving the plist goes through the admin prompt.
    var needsAuthToEdit: Bool { self == .globalAgents || self == .globalDaemons }

    /// Why editing needs authentication, shown above the Settings form.
    var editReason: String? {
        switch self {
        case .globalAgents: return "Shared by every user on this Mac. Authentication is required to change it."
        case .globalDaemons: return "Runs as root. Authentication is required to change it."
        default: return nil
        }
    }

    /// Shown above the list when this location is picked in the sidebar.
    var listBanner: String? {
        switch self {
        case .userAgents: return nil
        case .globalAgents: return "Shared by every user on this Mac. Authentication is required to edit them."
        case .globalDaemons: return "These run as root. Authentication is required to control or edit them."
        case .systemAgents: return "Installed by macOS. They are read-only."
        case .systemDaemons: return "Installed by macOS and run as root. They are read-only, and authentication is required to control them."
        }
    }

    /// Where "Add log files" points the output: daemons run as root, so not in a home folder.
    var logDirectory: String { isDaemon ? "/Library/Logs" : NSHomeDirectory() + "/Library/Logs" }

    var isEditable: Bool {
        switch self {
        case .userAgents: return true
        case .globalAgents, .globalDaemons: return true
        case .systemAgents, .systemDaemons: return false
        }
    }

    /// Daemons live in launchd's system domain, so controlling them needs root.
    var isDaemon: Bool { self == .globalDaemons || self == .systemDaemons }

    /// launchctl's name for that domain: the system domain or this user's GUI session.
    var launchdTarget: String { isDaemon ? "system" : "gui/\(getuid())" }
}

enum AgentStatus: String {
    case loaded = "Loaded"
    case unloaded = "Unloaded"
    case running = "Running"

    var color: Color {
        switch self {
        case .running: return .green
        case .loaded: return .blue
        case .unloaded: return .gray
        }
    }

    var icon: String {
        switch self {
        case .running: return "circle.fill"
        case .loaded: return "circle.lefthalf.filled"
        case .unloaded: return "circle"
        }
    }
}

/// What the user sees: launchd's loaded/running plus whether the last run failed.
enum AgentState: CaseIterable, Hashable {
    case running, failed, idle, notLoaded

    var title: String {
        switch self {
        case .running: return "Running"
        case .failed: return "Failed"
        case .idle: return "Idle"
        case .notLoaded: return "Not loaded"
        }
    }

    var symbol: String {
        switch self {
        case .running: return "circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .idle: return "clock"
        case .notLoaded: return "minus.circle"
        }
    }

    var color: Color {
        switch self {
        case .running: return .green
        case .failed: return .red
        case .idle: return .blue
        case .notLoaded: return .secondary
        }
    }
}

struct LaunchAgent: Identifiable, Hashable {
    let id: String
    let label: String
    let domain: AgentDomain
    let plistPath: String
    var status: AgentStatus
    var pid: Int?
    var lastExitStatus: Int?
    var plistContents: [String: Any]

    var program: String? {
        if let prog = plistContents["Program"] as? String {
            return prog
        }
        if let args = plistContents["ProgramArguments"] as? [String], let first = args.first {
            return first
        }
        return nil
    }

    var programArguments: [String]? {
        plistContents["ProgramArguments"] as? [String]
    }

    var isKeepAlive: Bool {
        if let keepAlive = plistContents["KeepAlive"] as? Bool {
            return keepAlive
        }
        if plistContents["KeepAlive"] is [String: Any] {
            return true
        }
        return false
    }

    var runAtLoad: Bool {
        plistContents["RunAtLoad"] as? Bool ?? false
    }

    var startInterval: Int? {
        plistContents["StartInterval"] as? Int
    }

    var watchPaths: [String]? {
        plistContents["WatchPaths"] as? [String]
    }

    var standardOutPath: String? {
        plistContents["StandardOutPath"] as? String
    }

    var standardErrorPath: String? {
        plistContents["StandardErrorPath"] as? String
    }

    /// Last exit code if the job failed. launchd itself ends idle jobs with
    /// SIGKILL (-9) and stops them with SIGTERM (-15), so those aren't failures.
    var failedExitStatus: Int? {
        guard status != .running, let code = lastExitStatus, ![0, -9, -15].contains(code) else { return nil }
        return code
    }

    var isDisabled: Bool {
        plistContents["Disabled"] as? Bool ?? false
    }

    var state: AgentState {
        if status == .running { return .running }
        if status == .unloaded { return .notLoaded }
        return failedExitStatus == nil ? .idle : .failed
    }

    /// The short status word in the list.
    var statusWord: String {
        switch state {
        case .running: return "Running"
        case .failed: return "Exit \(failedExitStatus ?? 0)"
        case .idle: return "Idle"
        case .notLoaded: return "Off"
        }
    }

    /// The app it belongs to, else the program's file name: the list's second line.
    var context: String {
        guard let program else { return "" }
        let parts = program.split(separator: "/")
        if let app = parts.first(where: { $0.hasSuffix(".app") }) { return String(app.dropLast(4)) }
        return parts.last.map(String.init) ?? program
    }

    /// The command as you would type it in a shell.
    var commandLine: String {
        guard let program else { return "" }
        // ProgramArguments[0] is argv[0], which is the program itself.
        return ([program] + (programArguments ?? []).dropFirst()).map(AgentFormData.quote).joined(separator: " ")
    }

    /// Every trigger in words, e.g. "At login · Every 1 h".
    var schedule: String { triggers.map(\.long).joined(separator: " · ") }

    /// The first trigger, short, for the list.
    var trigger: String { triggers.first?.short ?? "" }

    private var triggers: [(long: String, short: String)] {
        var out: [(String, String)] = []
        if isKeepAlive { out.append(("Kept running", "Kept alive")) }
        if runAtLoad { out.append(domain.isDaemon ? ("At boot", "At boot") : ("At login", "At login")) }
        if let s = startInterval, s > 0 { out.append(("Every " + Self.duration(s), "Every " + Self.duration(s))) }
        if let cal = plistContents["StartCalendarInterval"] {
            if let at = Self.dailyTime(cal) { out.append(("Daily at " + at, "Daily " + at)) }
            else { out.append(("On a calendar schedule", "Scheduled")) }
        }
        if let paths = watchPaths, !paths.isEmpty {
            out.append((paths.count == 1 ? "When \(Self.tilde(paths[0])) changes" : "When watched paths change", "On change"))
        } else if plistContents["QueueDirectories"] != nil {
            out.append(("When a queued file arrives", "On change"))
        }
        if out.isEmpty {
            // Most system jobs start when another process looks up their service.
            let onDemand = plistContents["MachServices"] != nil || plistContents["Sockets"] != nil
            out.append(onDemand ? ("When another process asks for it", "On demand") : ("Only when started by hand", "Manual"))
        }
        return out
    }

    static func duration(_ s: Int) -> String {
        if s == 86400 { return "day" }
        if s % 3600 == 0 { return "\(s / 3600) h" }
        if s % 60 == 0 { return "\(s / 60) min" }
        return "\(s) s"
    }

    /// "HH:MM" for a calendar interval that only sets Hour (and Minute); nil otherwise.
    static func dailyTime(_ value: Any) -> String? {
        guard let cal = value as? [String: Int], let hour = cal["Hour"],
              Set(cal.keys).isSubset(of: ["Hour", "Minute"]) else { return nil }
        return String(format: "%02d:%02d", hour, cal["Minute"] ?? 0)
    }

    static func tilde(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    static func == (lhs: LaunchAgent, rhs: LaunchAgent) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
