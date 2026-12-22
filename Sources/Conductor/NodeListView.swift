// Fresco — node list in show order. Drag to reorder: the numbers on the iMacs follow.
import SwiftUI

struct NodeListView: View {
    @EnvironmentObject var model: ShowModel

    var body: some View {
        List(selection: $model.selectedID) {
            Section("Show order") {
                if model.rows.isEmpty {
                    Text("No nodes yet. Open Fresco Node on each iMac on the show network.")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
                ForEach(model.rows) { row in
                    NodeRowView(row: row).tag(row.id)
                }
                .onMove { model.moveNodes(from: $0, to: $1) }
                .moveDisabled(model.locked)
            }
            if !model.foreignNodes.isEmpty {
                Section("Controlled by another Fresco") {
                    ForEach(model.foreignNodes, id: \.serviceName) { n in
                        HStack {
                            Text(n.serviceName)
                            Spacer()
                            Button("Take Over") { model.takeOver(n) }
                                .disabled(n.rejected == "locked")
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }
}

struct NodeRowView: View {
    let row: NodeRow

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(Color.node(row.hue))
                Text("\(row.number)").font(.headline).foregroundStyle(.black)
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(detailColour).lineLimit(1)
            }
            Spacer()
            if row.status?.locked == true {
                Image(systemName: "lock.fill").foregroundStyle(.red)
            }
        }
        .padding(.vertical, 2)
    }

    private var detail: String {
        guard row.connected, let s = row.status else { return "offline" }
        if row.stale { return "not responding" }
        let clock = s.synced ? String(format: "%.1f ms", s.rttMs) : "syncing"
        return "\(clock) · \(s.programState)"
    }

    private var detailColour: Color {
        guard row.connected, let s = row.status, !row.stale else { return .red }
        if s.programState == "error" || s.thermal >= 2 { return .orange }
        return .secondary
    }
}
