// Fresco Node — blocks keyboard and mouse while the show plays.
//
// Basic lock (always): kiosk presentation options (no Dock, menu bar, app switching, Force Quit or log out),
// every event to this app is dropped, the cursor is hidden and frozen.
// Full lock (when Accessibility access is granted): a system event tap also drops all keyboard and mouse
// events for every app, so shortcuts such as Spotlight or Mission Control do nothing.
// Only the conductor can release the lock.
import AppKit
import ApplicationServices

private let tapCallback: CGEventTapCallBack = { _, type, event, refcon in
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let refcon {
            let lock = Unmanaged<InputLock>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { lock.reenableTap() }
        }
        return Unmanaged.passUnretained(event)
    }
    return nil
}

@MainActor
final class InputLock {
    private(set) var engaged = false
    private var monitor: Any?
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?

    /// Accessibility access, needed for the full lock.
    var fullLockAvailable: Bool { AXIsProcessTrusted() }

    var levelDescription: String { fullLockAvailable ? "full" : "basic" }

    /// Shows the Accessibility request once, during preparation (never while locked).
    func requestAccessOnce() {
        let key = "AskedForAccessibility"
        guard !AXIsProcessTrusted(), !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func engage() {
        guard !engaged else { return }
        engaged = true
        NSApp.activate(ignoringOtherApps: true)
        NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching, .disableForceQuit,
                                     .disableSessionTermination, .disableHideApplication, .disableAppleMenu]
        monitor = NSEvent.addLocalMonitorForEvents(matching: .any) { _ in nil }
        NSCursor.hide()
        CGAssociateMouseAndMouseCursorPosition(0)
        installTap()
    }

    func release() {
        guard engaged else { return }
        engaged = false
        removeTap()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
        NSApp.presentationOptions = []
    }

    fileprivate func reenableTap() {
        if let tap, engaged { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    private func installTap() {
        guard AXIsProcessTrusted(), tap == nil else { return }
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged,
                                    .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                    .otherMouseDown, .otherMouseUp, .mouseMoved,
                                    .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]
        var mask: CGEventMask = 0
        for t in types { mask |= CGEventMask(1) << CGEventMask(t.rawValue) }
        mask |= CGEventMask(1) << 14   // system-defined events: media and brightness keys
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: tapCallback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            NSLog("Fresco: event tap not available")
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        tapSource = source
    }

    private func removeTap() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        tapSource = nil
    }
}
