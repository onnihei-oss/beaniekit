import SwiftUI
import AppKit

@main struct UIWorkerPreviewApp: App {
    var body: some Scene {
        WindowGroup("UI + Harri · isolated candidate") {
            UIWorkerCandidateSurface(style: UIWorkerDesign.proposal,
                portrait: Bundle.main.resourceURL.flatMap { NSImage(contentsOf: $0.appendingPathComponent("Butler.png")) })
                .frame(minWidth: 820, minHeight: 640).preferredColorScheme(.dark)
                .onAppear { NSApplication.shared.setActivationPolicy(.regular); NSApplication.shared.activate(ignoringOtherApps: true) }
        }
    }
}
