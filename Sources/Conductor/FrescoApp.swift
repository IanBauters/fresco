// Fresco — the conductor app on the MacBook.
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class FrescoAppDelegate: NSObject, NSApplicationDelegate {
    weak var model: ShowModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let locked = MainActor.assumeIsolated { model?.locked ?? false }
        guard locked else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "The iMacs are locked"
        alert.informativeText = "If you quit Fresco now, the iMacs stay locked and keep playing until Fresco is opened again and you unlock them."
        alert.addButton(withTitle: "Keep Fresco Open")
        alert.addButton(withTitle: "Quit Anyway")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct FrescoApp: App {
    @NSApplicationDelegateAdaptor(FrescoAppDelegate.self) private var appDelegate
    @StateObject private var model = ShowModel()

    var body: some Scene {
        Window("Fresco", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 1100, minHeight: 720)
                .onAppear { appDelegate.model = model }
        }
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .saveItem) {
                Button("Export Show…") { exportShow() }
                Button("Import Show…") { importShow() }
            }
            CommandMenu("Show") {
                Button("Black") { model.showBlack() }
                    .keyboardShortcut(".", modifiers: .command)
                Button("Play") { model.play() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(model.mode != .armed)
                Divider()
                Button(model.identify ? "Hide Identify" : "Identify Nodes") { model.identify.toggle() }
                    .keyboardShortcut("i", modifiers: .command)
                    .disabled(model.locked)
                Divider()
                Button("Lock iMacs") { model.lockNow() }.disabled(model.locked)
                Button("Unlock iMacs…") { model.unlock() }.disabled(!model.locked)
            }
        }
    }

    private func exportShow() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Fresco show.json"
        if panel.runModal() == .OK, let url = panel.url { model.exportShow(to: url) }
    }

    private func importShow() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url { model.importShow(from: url) }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: ShowModel
    @State private var tab = 0

    var body: some View {
        NavigationSplitView {
            NodeListView()
                .navigationSplitViewColumnWidth(min: 260, ideal: 300)
        } detail: {
            VStack(spacing: 0) {
                ShowBar()
                Divider()
                TabView(selection: $tab) {
                    DesignView().tabItem { Text("Design") }.tag(2)
                    SetupView().tabItem { Text("Setup") }.tag(0)
                    ShowView().tabItem { Text("Show") }.tag(1)
                }
                .padding(.top, 8)
            }
        }
        .alert(model.alert?.title ?? "", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } }),
               presenting: model.alert) { info in
            if let confirm = info.confirm {
                Button(confirm, role: info.destructive ? .destructive : nil) { info.action?() }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { info in
            Text(info.message)
        }
    }
}

/// Always visible: what the projectors show, and the Black button.
struct ShowBar: View {
    @EnvironmentObject var model: ShowModel

    var body: some View {
        HStack(spacing: 16) {
            Text(modeText).font(.title3.weight(.semibold)).monospacedDigit()
            if !model.inControl {
                Text("Fresco just opened: the nodes keep what they show until you press a button.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let problem = model.engine.clockServer.failure {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
            if model.locked {
                Label("iMacs locked", systemImage: "lock.fill").foregroundStyle(.red).font(.headline)
            }
            Spacer()
            Button(role: .destructive) { model.showBlack() } label: {
                Label("Black", systemImage: "rectangle.fill").frame(minWidth: 90)
            }
            .controlSize(.large)
            .keyboardShortcut(".", modifiers: .command)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var modeText: String {
        switch model.mode {
        case .black: return "Projectors: black"
        case .pattern(let p): return "Projectors: pattern “\(p)”"
        case .armed: return "Armed — ready to play"
        case .playing:
            guard let t = model.playElapsed else { return "" }
            if t < 0 { return String(format: "Starting in %.1f s", -t) }
            if model.hasEnded { return "Ended — projectors black" }
            let d = model.doc.masterInfo?.duration ?? 0
            return "Playing \(timeText(t)) / \(timeText(d))"
        }
    }
}

func timeText(_ t: Double) -> String {
    let s = max(0, Int(t))
    return String(format: "%d:%02d", s / 60, s % 60)
}

extension Color {
    static func node(_ hue: Double) -> Color { Color(hue: hue, saturation: 0.75, brightness: 1) }
}
