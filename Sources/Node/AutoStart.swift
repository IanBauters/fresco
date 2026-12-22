// Fresco Node — starts at login and restarts after a crash, through a user LaunchAgent (no admin rights).
//
// When the app is opened by hand from /Applications, it installs the agent, hands over to launchd and quits.
// launchd then starts the app at every login, and again if it ever stops with an error.
// A normal Quit does not restart it.
import Foundation
import AppKit

enum AutoStart {
    static let label = "be.filmwright.fresco.node"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    /// True when launchd started this process through our agent.
    static var isManaged: Bool {
        ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label
    }

    static var isInApplications: Bool {
        Bundle.main.bundlePath.hasPrefix("/Applications/")
    }

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    /// Call first at launch. Returns true if this process must quit now (launchd starts the managed copy).
    static func handOverIfNeeded() -> Bool {
        if isManaged { return false }
        guard isInApplications, let exe = Bundle.main.executablePath else { return false }
        guard writePlist(executable: exe) else { return false }
        let domain = "gui/\(getuid())"
        _ = launchctl(["bootout", "\(domain)/\(label)"])
        return launchctl(["bootstrap", domain, plistURL.path]) == 0
    }

    /// Removes the agent. The app keeps running until it quits.
    static func remove() {
        let domain = "gui/\(getuid())"
        try? FileManager.default.removeItem(at: plistURL)
        _ = launchctl(["bootout", "\(domain)/\(label)"])
    }

    private static func writePlist(executable: String) -> Bool {
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executable],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ThrottleInterval": 3,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua"
        ]
        do {
            try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: plistURL, options: .atomic)
            return true
        } catch {
            NSLog("Fresco: cannot write LaunchAgent: \(error)")
            return false
        }
    }

    private static func launchctl(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus
        } catch {
            return -1
        }
    }

    /// Another copy of the node app is running. A managed copy waits briefly for a hand-over copy to quit.
    static func otherInstanceRunning() -> Bool {
        let me = ProcessInfo.processInfo.processIdentifier
        func others() -> [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? label)
                .filter { $0.processIdentifier != me && !$0.isTerminated }
        }
        if others().isEmpty { return false }
        if isManaged {
            let deadline = Date().addingTimeInterval(4)
            while Date() < deadline {
                Thread.sleep(forTimeInterval: 0.1)
                if others().isEmpty { return false }
            }
        }
        return !others().isEmpty
    }
}
