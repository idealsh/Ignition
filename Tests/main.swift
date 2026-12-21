import Foundation

// Self-check for the app's non-UI logic. Run with Tests/run.sh.

var failures = 0
@MainActor func expect(_ condition: Bool, _ message: String, line: Int = #line) {
    if !condition {
        failures += 1
        print("FAIL line \(line): \(message)")
    }
}

func agent(_ label: String, in domain: AgentDomain, exit: Int? = nil) -> LaunchAgent {
    LaunchAgent(id: "\(domain.rawValue):\(label)", label: label, domain: domain,
                plistPath: "\(domain.path)/\(label).plist", status: .loaded,
                pid: nil, lastExitStatus: exit, plistContents: [:])
}

@MainActor func run() throws {
    // launchctl print system: pid 0 means loaded but not running; "(pe)" is no exit code.
    let system = LaunchAgentManager.parseSystemServices("""
        system = {
        \tservices = {
        \t\t       0      - \tcom.example.idle
        \t\t   43956   (pe) \tcom.example.running
        \t\t     120     78 \tcom.example.failed
        \t}
        \tother = {
        \t\t       5      5 \tnot.a.service
        \t}
        }
        """)
    expect(system.count == 3, "three services, got \(system.count)")
    expect(system["com.example.idle"] == .init(pid: nil, exitStatus: nil), "pid 0 is not running")
    expect(system["com.example.running"] == .init(pid: 43956, exitStatus: nil), "running daemon")
    expect(system["com.example.failed"]?.exitStatus == 78, "exit status")
    expect(system["not.a.service"] == nil, "stops at the end of the services block")

    let user = LaunchAgentManager.parseUserServices("PID\tStatus\tLabel\n-\t0\tcom.example.a\n812\t-9\tcom.example.b\n")
    expect(user["com.example.a"] == .init(pid: nil, exitStatus: 0), "'-' pid is not running")
    expect(user["com.example.b"] == .init(pid: 812, exitStatus: -9), "pid and signal exit")

    // One status rule for both the full load and the periodic refresh.
    var a = agent("x", in: .userAgents)
    LaunchAgentManager.apply(.init(pid: 9, exitStatus: nil), to: &a)
    expect(a.status == .running && a.pid == 9, "pid means running")
    LaunchAgentManager.apply(.init(pid: nil, exitStatus: 1), to: &a)
    expect(a.status == .loaded && a.pid == nil, "no pid means loaded")
    LaunchAgentManager.apply(nil, to: &a)
    expect(a.status == .unloaded, "not listed means unloaded")

    // launchd's own idle kill (-9) and stop (-15) are not failures.
    expect(agent("x", in: .userAgents, exit: -9).failedExitStatus == nil, "-9 is not a failure")
    expect(agent("x", in: .userAgents, exit: -15).failedExitStatus == nil, "-15 is not a failure")
    expect(agent("x", in: .userAgents, exit: 78).failedExitStatus == 78, "78 is a failure")

    // The same label in two domains: selecting one must not select the other.
    let manager = LaunchAgentManager()
    let asAgent = agent("com.apple.lsd", in: .systemAgents)
    let asDaemon = agent("com.apple.lsd", in: .systemDaemons)
    manager.agents = [asAgent, asDaemon]
    manager.toggleSelection(asAgent)
    expect(manager.selectedAgents.map(\.id) == [asAgent.id], "selection is per domain")
    manager.scope = .domain(.systemDaemons)
    expect(manager.selectedAgents.isEmpty, "switching scope clears the selection")

    // Display state: failed is loaded, not running, with a real error exit.
    var st = agent("s", in: .userAgents, exit: 23)
    expect(st.state == .failed && st.statusWord == "Exit 23", "failed state")
    st.status = .running
    expect(st.state == .running, "running wins")
    st.status = .unloaded
    expect(st.state == .notLoaded && st.statusWord == "Off", "not loaded")
    expect(agent("s", in: .userAgents, exit: 0).state == .idle, "exit 0 is idle")

    // Scopes and search: overview scopes skip system jobs; search covers everything.
    let mine = agent("com.acme.backup", in: .userAgents, exit: 1)
    let daemon = agent("com.acme.helper", in: .globalDaemons)
    manager.agents = [mine, daemon, asAgent, asDaemon]
    manager.scope = .all
    expect(manager.filteredAgents.map(\.id) == [mine.id, daemon.id], "all leaves out system jobs")
    manager.scope = .state(.failed)
    expect(manager.filteredAgents.map(\.id) == [mine.id], "failed filter")
    manager.scope = .domain(.systemAgents)
    expect(manager.filteredAgents.map(\.id) == [asAgent.id], "a location shows only its own")
    manager.searchText = "lsd"
    expect(manager.filteredAgents.count == 2, "search covers every location")
    manager.rename(mine, to: "Backups")
    manager.searchText = "backups"
    expect(manager.filteredAgents.map(\.id) == [mine.id], "search matches nicknames")
    expect(manager.name(for: mine) == "Backups", "nickname shown")
    manager.rename(mine, to: "  com.acme.backup ")
    expect(manager.nicknames[mine.id] == nil && manager.name(for: mine) == "com.acme.backup", "the label clears the nickname")
    manager.searchText = ""

    // Triggers, short and long.
    func plist(_ dict: [String: Any], in domain: AgentDomain = .userAgents) -> LaunchAgent {
        var a = agent("t", in: domain); a.plistContents = dict; return a
    }
    expect(plist(["StartInterval": 3600, "RunAtLoad": true]).schedule == "At login · Every 1 h", "long schedule")
    expect(plist(["RunAtLoad": true], in: .globalDaemons).trigger == "At boot", "daemons start at boot")
    expect(plist(["StartCalendarInterval": ["Hour": 2, "Minute": 30]]).trigger == "Daily 02:30", "daily")
    expect(plist(["StartCalendarInterval": ["Weekday": 1, "Hour": 2]]).trigger == "Scheduled", "weekly is not daily")
    expect(plist(["MachServices": ["x": true]]).trigger == "On demand", "on demand")
    expect(plist([:]).trigger == "Manual", "manual")
    expect(plist(["Program": "/Applications/Foo Bar.app/Contents/MacOS/foo"]).context == "Foo Bar", "app name")
    expect(plist(["ProgramArguments": ["/usr/bin/rsync", "-a", "my dir"]]).commandLine == "/usr/bin/rsync -a \"my dir\"", "command line: \(plist(["ProgramArguments": ["/usr/bin/rsync", "-a", "my dir"]]).commandLine)")

    // Arguments field: quoting round-trips.
    let args = ["-c", "echo 'hi'", "a b", "plain", "both ' and \" and \\ here", "line1\nline2", ""]
    expect(AgentFormData.split(args.map(AgentFormData.quote).joined(separator: " ")) == args, "quote/split round trip")

    // The Settings form only writes what changed; unknown keys survive.
    let original: [String: Any] = [
        "Label": "com.acme.backup", "ProgramArguments": ["/bin/sh", "-c", "run it"],
        "EnvironmentVariables": ["TOKEN": "x"], "KeepAlive": ["SuccessfulExit": false],
        "StartCalendarInterval": [["Weekday": 1, "Hour": 3]], "Nice": 1,
    ]
    let form = AgentFormData(plist: original)
    expect(form.keepAlive && form.customCalendar && form.arguments == "-c \"run it\"", "form reads the plist")
    let untouched = form.merged(into: original, from: form)
    expect(NSDictionary(dictionary: untouched).isEqual(to: original), "saving an unchanged form changes nothing")
    var edited = form
    edited.everyMinutes = "1.5"
    edited.standardOutPath = "/tmp/out.log"
    let merged = edited.merged(into: original, from: form)
    expect(merged["StartInterval"] as? Int == 90, "minutes become seconds")
    expect(merged["StandardOutPath"] as? String == "/tmp/out.log", "new key written")
    expect(merged["EnvironmentVariables"] != nil && merged["KeepAlive"] is [String: Any] && merged["StartCalendarInterval"] is [Any],
           "keys the form doesn't change survive")
    edited.keepAlive = false
    expect(edited.merged(into: original, from: form)["KeepAlive"] == nil, "unticking removes the key")

    var fresh = AgentTemplate.runScript.defaultFormData()
    fresh.label = "com.you.backup"
    expect(fresh.standardOutPath.hasSuffix("/Library/Logs/com.you.backup.log"), "log paths follow the label")
    expect(fresh.validate().isEmpty, "template validates")
    expect(fresh.validate(existingLabels: ["com.you.backup"])["label"] != nil, "duplicate label")
    fresh.dailyAt = "9:00"
    expect(fresh.validate()["at"] != nil, "HH:MM required")
    let newPlist = fresh.toPlistDictionary()
    expect(newPlist["Label"] as? String == "com.you.backup" && newPlist["StartInterval"] as? Int == 300
           && (newPlist["ProgramArguments"] as? [String])?.count == 3, "new plist")

    // Editing plist text keeps integer 0 and 1 as integers on save.
    let dict = try PlistWriteService.parse("""
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
        <key>Label</key><string>com.example.t</string>
        <key>Nice</key><integer>1</integer>
        <key>StartCalendarInterval</key><dict><key>Minute</key><integer>0</integer></dict>
        <key>RunAtLoad</key><true/>
        </dict></plist>
        """)
    let saved = String(decoding: try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0), as: UTF8.self)
    expect(saved.contains("<key>Nice</key>\n\t<integer>1</integer>"), "1 stays an integer")
    expect(saved.contains("<key>Minute</key>\n\t\t<integer>0</integer>"), "0 stays an integer")
    expect(saved.contains("<key>RunAtLoad</key>\n\t<true/>"), "booleans stay booleans")
    expect((try? PlistWriteService.parse("<plist><dict><key>A</key></plist>")) == nil, "broken XML is rejected")
    expect((try? PlistWriteService.parse("<plist><array/></plist>")) == nil, "top level must be a dictionary")

    // Quoting for the admin shell command.
    expect(PlistWriteService.shellQuoted("a'b $(x)") == "'a'\\''b $(x)'", "shell quoting")
    expect(!PlistWriteService.isSafeLabel("../evil") && !PlistWriteService.isSafeLabel("a/b"), "unsafe labels")
}

try MainActor.assumeIsolated { try run() }
print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
