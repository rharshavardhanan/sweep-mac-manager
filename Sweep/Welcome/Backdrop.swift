import AppKit

/// The opening's dimmed desktop: a click-through black window over the main screen, just under the welcome card.
/// It fades in to 35 % while the orb grows, then fades out once the card is open, and closes itself. It never stays
/// long enough to cover System Settings when the welcome later sends the user there.
@MainActor
final class Backdrop {
    private let window: NSWindow

    init(below welcome: NSWindow?) {
        window = NSWindow(contentRect: NSScreen.main?.frame ?? .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .black
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.transient, .ignoresCycle]
        if let welcome {
            window.order(.below, relativeTo: welcome.windowNumber)
        } else {
            window.orderFront(nil)
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.5
            window.animator().alphaValue = 0.35
        }
    }

    func lift() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.7
            window.animator().alphaValue = 0
        }
        Task { [window] in
            try? await Task.sleep(for: .milliseconds(750))
            window.orderOut(nil)
        }
    }
}
