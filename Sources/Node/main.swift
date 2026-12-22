// Fresco Node — projector output for one Mac, controlled by Fresco on the show network.
import AppKit

@MainActor
final class NodeAppDelegate: NSObject, NSApplicationDelegate {
    private var controller: NodeController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if AutoStart.otherInstanceRunning() {
            NSApp.terminate(nil)
            return
        }
        if AutoStart.handOverIfNeeded() {
            // launchd starts the managed copy now.
            exit(0)
        }
        buildMenu()
        guard let c = NodeController() else {
            let alert = NSAlert()
            alert.messageText = "Fresco Node cannot start"
            alert.informativeText = "The graphics card of this Mac could not be prepared for output."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        controller = c
        c.start()
        NSApp.activate(ignoringOtherApps: true)
    }

    /// While the show is locked, nothing can quit the app.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        (controller?.isLocked ?? false) ? .terminateCancel : .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Fresco Node \(Fresco.version)", action: nil, keyEquivalent: "")
        appMenu.addItem(.separator())
        let remove = appMenu.addItem(withTitle: "Turn Off Automatic Start…", action: #selector(removeAutoStart), keyEquivalent: "")
        remove.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Fresco Node", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        NSApp.mainMenu = main
    }

    @objc private func removeAutoStart() {
        guard !(controller?.isLocked ?? false) else { return }
        let alert = NSAlert()
        alert.messageText = "Turn off automatic start?"
        alert.informativeText = "Fresco Node will not start at login and will not restart after a problem. Open it again from Applications to turn automatic start back on."
        alert.addButton(withTitle: "Turn Off and Quit")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            AutoStart.remove()
            NSApp.terminate(nil)
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = NodeAppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
