import Foundation

enum AgentTemplate: String, CaseIterable, Identifiable {
    case runScript = "Run a command on a schedule"
    case watchFolder = "Watch a folder"
    case runAtLogin = "Run at login"
    case scheduledTask = "Daily at a time"
    case blank = "Blank"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .runScript: return "terminal.fill"
        case .watchFolder: return "folder.badge.gearshape"
        case .runAtLogin: return "person.crop.circle.badge.checkmark"
        case .scheduledTask: return "clock.fill"
        case .blank: return "doc.badge.plus"
        }
    }

    var description: String {
        switch self {
        case .runScript: return "Every few minutes, with logs."
        case .watchFolder: return "Runs when files change in a folder."
        case .runAtLogin: return "Starts a program when you log in."
        case .scheduledTask: return "Runs once a day at a set time."
        case .blank: return "Start empty and fill in everything."
        }
    }

    func defaultFormData() -> AgentFormData {
        var form = AgentFormData()
        switch self {
        case .runScript:
            form.program = "/bin/sh"
            form.arguments = "-c \"echo 'Hello from Ignition'\""
            form.everyMinutes = "5"
            form.addLogFiles(in: AgentDomain.userAgents.logDirectory)
        case .watchFolder:
            form.program = "/bin/sh"
            form.arguments = "-c \"echo 'Folder changed'\""
            form.watchPath = NSHomeDirectory() + "/Downloads"
            form.addLogFiles(in: AgentDomain.userAgents.logDirectory)
        case .runAtLogin:
            form.program = "/usr/bin/open"
            form.arguments = "-a Safari"
            form.runAtLoad = true
        case .scheduledTask:
            form.program = "/bin/sh"
            form.arguments = "-c \"echo 'Scheduled run'\""
            form.dailyAt = "09:00"
            form.addLogFiles(in: AgentDomain.userAgents.logDirectory)
        case .blank:
            break
        }
        return form
    }
}

/// The Settings form: the plist keys most agents use, as text fields.
/// Saving merges only the fields that changed into the existing plist, so
/// keys the form doesn't show (EnvironmentVariables, a KeepAlive dictionary,
/// a weekly calendar...) survive an edit.
struct AgentFormData: Equatable {
    var label = "" {
        // Log paths that follow the label keep following it while you type.
        didSet {
            for dir in [AgentDomain.userAgents.logDirectory, AgentDomain.globalDaemons.logDirectory] {
                if standardOutPath == Self.logPath(dir, oldValue, ".log") { standardOutPath = Self.logPath(dir, label, ".log") }
                if standardErrorPath == Self.logPath(dir, oldValue, ".err.log") { standardErrorPath = Self.logPath(dir, label, ".err.log") }
            }
        }
    }
    var program = ""
    /// Shell-style: separated by spaces, quoted when they contain one.
    var arguments = ""
    var runAtLoad = false
    var keepAlive = false
    var everyMinutes = ""
    /// "HH:MM", 24-hour.
    var dailyAt = ""
    var watchPath = ""
    var standardOutPath = ""
    var standardErrorPath = ""
    /// The plist's calendar or watch paths are more than the form can show:
    /// those fields are read-only, edit them in the Plist tab.
    var customCalendar = false
    var customWatchPaths = false
    /// An argument spans several lines, which a one-line field can't show.
    var customArguments = false

    init() {}

    init(plist: [String: Any]) {
        label = plist["Label"] as? String ?? ""
        let argv = plist["ProgramArguments"] as? [String] ?? []
        program = plist["Program"] as? String ?? argv.first ?? ""
        arguments = argv.dropFirst().map(Self.quote).joined(separator: " ")
        customArguments = argv.dropFirst().contains { $0.contains(where: \.isNewline) }
        runAtLoad = plist["RunAtLoad"] as? Bool ?? false
        keepAlive = (plist["KeepAlive"] as? Bool ?? false) || plist["KeepAlive"] is [String: Any]
        if let s = plist["StartInterval"] as? Int, s > 0 {
            everyMinutes = s % 60 == 0 ? String(s / 60) : String(Double(s) / 60)
        }
        if let cal = plist["StartCalendarInterval"] {
            if let at = LaunchAgent.dailyTime(cal) { dailyAt = at } else { customCalendar = true }
        }
        if let paths = plist["WatchPaths"] as? [String] {
            if paths.count == 1 { watchPath = paths[0] } else { customWatchPaths = paths.count > 1 }
        }
        standardOutPath = plist["StandardOutPath"] as? String ?? ""
        standardErrorPath = plist["StandardErrorPath"] as? String ?? ""
    }

    /// Fill in per-label output files, so agents never share log files.
    mutating func addLogFiles(in directory: String) {
        standardOutPath = Self.logPath(directory, label, ".log")
        standardErrorPath = Self.logPath(directory, label, ".err.log")
    }

    static func logPath(_ directory: String, _ label: String, _ suffix: String) -> String {
        directory + "/" + (label.isEmpty ? "new-agent" : label) + suffix
    }

    /// Problems, by field. Empty when the form can be saved.
    func validate(existingLabels: Set<String> = []) -> [String: String] {
        var errors: [String: String] = [:]
        if label.isEmpty {
            errors["label"] = "Label is required"
        } else if !PlistWriteService.isSafeLabel(label) {
            errors["label"] = "Label can't contain / or start with a dot"
        } else if !label.contains(".") {
            errors["label"] = "Use reverse-DNS, like com.you.backup"
        } else if existingLabels.contains(label) {
            errors["label"] = "An agent with this label already exists"
        }
        if program.isEmpty { errors["program"] = "Program path is required" }
        if !everyMinutes.isEmpty && interval == nil { errors["every"] = "Enter a number of minutes" }
        if !dailyAt.isEmpty && time == nil { errors["at"] = "Use 24-hour HH:MM" }
        return errors
    }

    private var interval: Int? {
        guard let minutes = Double(everyMinutes), minutes > 0 else { return nil }
        return max(1, Int((minutes * 60).rounded()))
    }

    private var time: (hour: Int, minute: Int)? {
        let parts = dailyAt.split(separator: ":")
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
              let h = Int(parts[0]), let m = Int(parts[1]), (0...23).contains(h), (0...59).contains(m) else { return nil }
        return (h, m)
    }

    /// `base` with the fields that differ from `original` written into it.
    /// For a new agent, pass an empty base and a blank original.
    func merged(into base: [String: Any], from original: AgentFormData) -> [String: Any] {
        var dict = base
        func set(_ key: String, _ value: Any?) { dict[key] = value }

        if label != original.label { set("Label", label) }
        if program != original.program || arguments != original.arguments {
            let args = Self.split(arguments)
            if args.isEmpty {
                set("Program", program); set("ProgramArguments", nil)
            } else {
                set("ProgramArguments", [program] + args); set("Program", nil)
            }
        }
        if runAtLoad != original.runAtLoad { set("RunAtLoad", runAtLoad ? true : nil) }
        if keepAlive != original.keepAlive { set("KeepAlive", keepAlive ? true : nil) }
        if everyMinutes != original.everyMinutes { set("StartInterval", interval) }
        if dailyAt != original.dailyAt {
            set("StartCalendarInterval", time.map { ["Hour": $0.hour, "Minute": $0.minute] })
        }
        if watchPath != original.watchPath { set("WatchPaths", watchPath.isEmpty ? nil : [watchPath]) }
        if standardOutPath != original.standardOutPath {
            set("StandardOutPath", standardOutPath.isEmpty ? nil : standardOutPath)
        }
        if standardErrorPath != original.standardErrorPath {
            set("StandardErrorPath", standardErrorPath.isEmpty ? nil : standardErrorPath)
        }
        return dict
    }

    /// The plist for a new agent.
    func toPlistDictionary() -> [String: Any] {
        merged(into: [:], from: AgentFormData())
    }

    /// Quote an argument for the arguments field if it needs it. Double quotes,
    /// with \ and " escaped by a backslash, so any argument round-trips.
    static func quote(_ arg: String) -> String {
        guard arg.isEmpty || arg.contains(where: { $0.isWhitespace || "'\"\\".contains($0) }) else { return arg }
        return "\"" + arg.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Split the arguments field like a shell: whitespace separates, "double" or
    /// 'single' quotes group, and a backslash (outside single quotes) escapes.
    static func split(_ text: String) -> [String] {
        var args: [String] = []
        var current = ""
        var quote: Character?
        var inArg = false
        var escaped = false
        for c in text {
            if escaped {
                current.append(c); escaped = false
            } else if c == "\\" && quote != "'" {
                escaped = true; inArg = true
            } else if let q = quote {
                if c == q { quote = nil } else { current.append(c) }
            } else if c == "\"" || c == "'" {
                quote = c; inArg = true
            } else if c.isWhitespace {
                if inArg { args.append(current); current = ""; inArg = false }
            } else {
                current.append(c); inArg = true
            }
        }
        if inArg { args.append(current) }
        return args
    }
}
