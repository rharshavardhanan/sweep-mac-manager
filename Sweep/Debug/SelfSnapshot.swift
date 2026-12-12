#if DEBUG
import AppKit
import ScreenCaptureKit

/// Debug builds only. Launched with `-SweepSnapshot <absolute path.png>`, Sweep waits for its window to settle,
/// saves a picture of that window, and quits. This is how each phase gets its verification screenshots.
/// Optional: `-SweepAppearance light|dark` forces the appearance for that one launch, snapshot or not.
///
/// It never takes over the screen: `scripts/shot.sh` launches Sweep in the background, Sweep never makes itself the
/// active app, and its window is parked past the right edge of the displays. The picture therefore shows the window
/// as macOS draws an inactive one (greyed sidebar), at the resolution of the display it last sat on.
/// Limit: ScreenCaptureKit cannot capture a window with an open sheet while it isn't on the visible screen (parked, or
/// with a full-screen app in front), so shots of a sheet fail with -3811 then. Take those with `-SweepSnapshotFront YES`,
/// which brings Sweep forward, while the screen is free.
///
/// It uses ScreenCaptureKit's `currentProcess` content, which only ever contains Sweep's own windows.
/// An app may always capture itself, so this needs no Screen Recording permission for Sweep or for the terminal.
enum SelfSnapshot {
    /// True while a screen is still loading real data (a Space Lens scan). The snapshot waits for it, up to 10 minutes.
    @MainActor static var busy = false

    @MainActor
    static func runIfRequested() async {
        switch UserDefaults.standard.string(forKey: "SweepAppearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        guard let path = UserDefaults.standard.string(forKey: "SweepSnapshot") else { return }
        // The main window, or the borderless welcome card when that is what's open.
        let window = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) })
            ?? NSApp.windows.first(where: { $0.isVisible && $0.identifier?.rawValue.contains("welcome") == true })
        window?.ignoresMouseEvents = true
        // `-SweepWindowSize 1280x840` sizes the window first, because macOS restores whatever size it had last.
        if let size = UserDefaults.standard.string(forKey: "SweepWindowSize")?.split(separator: "x").compactMap({ Double($0) }),
           size.count == 2, let window {
            window.setContentSize(NSSize(width: size[0], height: size[1]))
        }
        // macOS remembers the frame a window had when its app quit, so it is put back before Sweep quits.
        let home = window?.frame.origin
        let behavior = window?.collectionBehavior
        // `-SweepSnapshotFront YES` comes to the front instead, for shots of a sheet, which can't be captured parked.
        let front = UserDefaults.standard.bool(forKey: "SweepSnapshotFront")
        if front {
            NSApp.activate()
        } else if let window {
            // On every Space, so a full-screen app in front doesn't take the parked window off the capturable screen.
            window.collectionBehavior.formUnion([.canJoinAllSpaces, .fullScreenAuxiliary])
            let edge = NSScreen.screens.map(\.frame.maxX).max() ?? 0
            window.setFrameOrigin(NSPoint(x: edge + 200, y: 0))
        }
        // `-SweepSnapshotDelay <seconds>` waits longer than the usual 2 s, e.g. for a live chart to fill.
        let delay = UserDefaults.standard.double(forKey: "SweepSnapshotDelay")
        try? await Task.sleep(for: .seconds(delay > 0 ? delay : 2))
        let deadline = ContinuousClock.now + .seconds(600)
        // `-SweepSnapshotNow YES` takes the picture without waiting, to show a screen mid-scan.
        if busy, !UserDefaults.standard.bool(forKey: "SweepSnapshotNow") {
            while busy, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(500)) }
            try? await Task.sleep(for: .seconds(1))   // let the finished screen draw
        }
        // ScreenCaptureKit sometimes refuses (-3811), most often over an open sheet; it clears within a few tries.
        for attempt in 1...5 {
            do {
                try await capture(to: URL(filePath: path))
                break
            } catch {
                FileHandle.standardError.write(Data("SweepSnapshot attempt \(attempt) failed: \(error)\n".utf8))
                try? await Task.sleep(for: .seconds(2))
            }
        }
        if let window, let home { window.setFrameOrigin(home) }
        if let window, let behavior { window.collectionBehavior = behavior }
        NSApp.terminate(nil)
        // Still here: an open sheet refused to let Sweep quit. The picture is saved, so quit anyway,
        // or `open -W` in shot.sh would wait for a window someone has to close by hand.
        exit(0)
    }

    private struct NoWindow: Error {}
    private struct NotEncodable: Error {}

    /// Saves the main window. An open sheet is part of its capture, drawn where macOS shows it.
    @MainActor
    private static func capture(to url: URL) async throws {
        let content = try await SCShareableContent.currentProcess
        // Sweep also owns untitled utility windows (one is screen-sized and see-through), so never pick by position or size.
        // Ask AppKit for the visible window with a title bar, then capture exactly that window by its ID.
        // The borderless welcome card counts too, when it is the window that's open.
        guard let main = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) })
            ?? NSApp.windows.first(where: { $0.isVisible && $0.identifier?.rawValue.contains("welcome") == true })
        else { throw NoWindow() }
        // ScreenCaptureKit nearly always refuses the borderless welcome card (-3811), so AppKit draws that one itself.
        let rep: NSBitmapImageRep
        if main.styleMask.contains(.titled) {
            rep = NSBitmapImageRep(cgImage: try await image(of: main, in: content))
        } else {
            guard let view = main.contentView, let drawn = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw NoWindow()
            }
            view.cacheDisplay(in: view.bounds, to: drawn)
            rep = drawn
        }
        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw NotEncodable()
        }
        try png.write(to: url)
    }

    @MainActor
    private static func image(of window: NSWindow, in content: SCShareableContent) async throws -> CGImage {
        guard let shareable = content.windows.first(where: { Int($0.windowID) == window.windowNumber }) else { throw NoWindow() }
        let filter = SCContentFilter(desktopIndependentWindow: shareable)
        let configuration = SCStreamConfiguration()
        configuration.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
        configuration.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
        configuration.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }
}

#endif
