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
    manager.selectedDomain = .systemDaemons
    expect(manager.selectedAgents.isEmpty, "switching domain clears the selection")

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
