import SwiftUI
import SweepCore

/// The menu-bar companion's window: how full the disk is, how busy the Mac is, and one button to Smart Care.
/// Readings only; nothing here changes anything.
struct MenuBarView: View {
    let model: MenuBarModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            disk
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                row("Memory", symbol: "memorychip", value: memoryText, tint: pressureTint)
                row("CPU", symbol: "cpu", value: model.cpu.map { "\(Int($0.rounded())) %" } ?? "Measuring…")
                row("Trash", symbol: "trash", value: model.trashBytes.map { $0 == 0 ? "Empty" : $0.bytesText } ?? "Measuring…")
                row("Network", symbol: "arrow.up.arrow.down", value: networkText)
                if let battery = model.battery {
                    row("Battery", symbol: "battery.75percent",
                        value: "\(battery.maximumCapacityPercent) % capacity · \(battery.cycleCount) cycles")
                }
            }
            Divider()
            Button {
                open()
                NotificationCenter.default.post(name: .sweepRunSmartCare, object: nil)
            } label: {
                Label("Run Smart Care", systemImage: "sparkles").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            HStack {
                Button("Open Sweep") { open() }
                Spacer()
                SettingsLink { Text("Settings…") }
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(16)
        .frame(width: 300)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("menuBarPanel")
        .onAppear { model.setOpen(true) }
        .onDisappear { model.setOpen(false) }
    }

    private var disk: some View {
        let used = model.diskTotal.flatMap { total in model.diskFree.map { 1 - Double($0) / Double(max(total, 1)) } } ?? 0
        return HStack(spacing: 14) {
            Gauge(value: used) {
                Text("Disk")
            } currentValueLabel: {
                Text("\(Int((used * 100).rounded()))%")
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(used > 0.9 ? .orange : .accentColor)
            .accessibilityLabel("Disk used")
            VStack(alignment: .leading, spacing: 2) {
                Text(model.diskFree.map { "\($0.bytesText) free" } ?? "Measuring…").font(.headline)
                if let total = model.diskTotal {
                    Text("of \(total.bytesText) on this Mac's disk").font(.callout).foregroundStyle(.readableSecondary)
                }
            }
        }
    }

    private func row(_ title: String, symbol: String, value: String, tint: Color = .secondary) -> some View {
        GridRow {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 18).accessibilityHidden(true)
            Text(title)
            Text(value).monospacedDigit().gridColumnAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private var memoryText: String {
        let state = switch model.pressure {
        case .normal?: "Normal"
        case .warning?: "Under pressure"
        case .critical?: "Critical"
        case nil: "Unknown"
        }
        return model.memoryFree.map { "\(state) · \($0) % free" } ?? state
    }

    private var pressureTint: Color {
        switch model.pressure {
        case .warning?: .orange
        case .critical?: .red
        default: .secondary
        }
    }

    private var networkText: String {
        guard let down = model.download, let up = model.upload else { return "Measuring…" }
        return "↓ \(Int64(down).bytesText)/s  ↑ \(Int64(up).bytesText)/s"
    }

    private func open() {
        openWindow(id: "main")
        NSApp.activate()
    }
}
