import SwiftUI
import AppKit

// Trusted standalone bootstrap. The reviewed type token is substituted once.
@MainActor final class SourcePreviewDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 560), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "BeanieKit · isolated source preview"
        let hosting = NSHostingView(rootView: __BEANIEKIT_VIEW_TYPE__())
        // The trusted window owns its viewport; a compact candidate must not
        // collapse it or impose an intrinsic maximum that prevents resizing.
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        window.contentView = hosting
        window.contentMinSize = NSSize(width: 400, height: 300)
        window.setContentSize(NSSize(width: 800, height: 560))
        window.center(); window.makeKeyAndOrderFront(nil); self.window = window
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
@main struct SourcePreviewMain {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        let delegate = SourcePreviewDelegate(); app.delegate = delegate; app.run(); withExtendedLifetime(delegate) {}
    }
}
