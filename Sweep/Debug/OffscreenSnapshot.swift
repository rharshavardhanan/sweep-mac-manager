#if DEBUG
import AppKit
import SwiftUI

/// Debug builds only. `-SweepOffscreenShots <folder>` draws the Settings tabs and the menu-bar window, light and dark,
/// into PNGs with `cacheDisplay`, which needs no screen capture: it works while the Mac is locked or another app is
/// full screen. `-SweepExportLog <file>` writes the log export there. Then Sweep quits.
@MainActor
enum OffscreenSnapshot {
    static func runIfRequested(cleanup: CleanupModel, menuBar: MenuBarModel) async {
        let defaults = UserDefaults.standard
        if let path = defaults.string(forKey: "SweepExportLog") {
            let ok = await LogExport.write(to: URL(fileURLWithPath: path))
            FileHandle.standardError.write(Data("SweepExportLog \(ok ? "wrote" : "failed") \(path)\n".utf8))
        }
        guard let folder = defaults.string(forKey: "SweepOffscreenShots") else {
            if defaults.string(forKey: "SweepExportLog") != nil { NSApp.terminate(nil) }
            return
        }
        // Two samples, so CPU and network have a previous reading to compare with.
        await menuBar.sample()
        try? await Task.sleep(for: .seconds(3))
        await menuBar.sample()
        let original = defaults.string(forKey: "SweepSettingsTab")
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for tab in SettingsView.Tab.allCases {
                defaults.set(tab.rawValue, forKey: "SweepSettingsTab")
                await render(SettingsView(cleanup: cleanup), appearance: appearance, to: "\(folder)/p9-settings-\(tab.rawValue)-\(name).png")
            }
            await render(MenuBarView(model: menuBar), appearance: appearance, to: "\(folder)/p9-menubar-\(name).png")
        }
        defaults.set(original, forKey: "SweepSettingsTab")
        NSApp.terminate(nil)
    }

    private static func render(_ view: some View, appearance: NSAppearance.Name, to path: String) async {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 600, height: 400),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(600))   // let SwiftUI lay out and draw
        window.setContentSize(host.fittingSize)
        try? await Task.sleep(for: .milliseconds(600))
        defer { window.orderOut(nil) }
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
