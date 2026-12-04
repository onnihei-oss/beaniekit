import SwiftUI
import AppKit
import BeanieKitCore

enum WorkshopTheme {
    static func color(_ hex: String) -> Color {
        let value = UInt32(hex, radix: 16) ?? 0
        return Color(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
    // M6: the surfaces and text follow the Workbench tokens (design/tokens.json, BKTheme.swift), so old and new
    // screens share one palette. The action, teal and brass accents stay until the owner decides on them
    // (DEFERRED 22): the spec reserves colour for state, and these are decoration on the older screens.
    static let canvas = BKColor.ground, surface = BKColor.surface, raised = BKColor.raised
    static let action = color("246B63")
    static let ink = BKColor.ink, secondary = BKColor.ink2, teal = color(UIWorkerDesign.proposal.accent == "brass" ? "DAB76C" : "65C9BC"), brass = color("DAB76C")
}
struct WorkshopPanelStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View { WorkshopPanel(configuration: configuration) }
}
private struct WorkshopPanel: View {
    let configuration: GroupBoxStyleConfiguration
    @State private var hover = false
    @Environment(\.workshopMotion) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.bkHosted) private var hosted
    var body: some View {
        if hosted { hostedBody } else { classicBody }
    }
    /// The Workbench panel: square surface, 1 pt line, mono label, no hover animation or corner brackets.
    private var hostedBody: some View {
        VStack(alignment: .leading, spacing: BKSpace.s10) {
            configuration.label.font(BKType.sectionLabel).tracking(BKSize.labelTracking).textCase(.uppercase).foregroundStyle(BKColor.ink2)
            configuration.content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(BKSpace.s14).background(BKColor.surface)
        .overlay { Rectangle().strokeBorder(BKColor.line, lineWidth: 1).allowsHitTesting(false) }
    }
    private var classicBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                PixelMotif(index: 0).frame(width: 10, height: 10).accessibilityHidden(true)
                configuration.label.font(.custom(WorkshopPixelFont.name, size: 14)).foregroundStyle(WorkshopTheme.ink)
            }
            configuration.content.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(16).background {
            PixelPanelShape().fill(WorkshopTheme.surface)
                .shadow(color: WorkshopTheme.canvas, radius: 0, x: 4, y: 4)
        }
            .overlay { PixelPanelShape().stroke(hover ? WorkshopTheme.teal.opacity(0.5) : WorkshopTheme.raised, lineWidth: 1).allowsHitTesting(false) }
            .overlay { WorkshopCorners().stroke(WorkshopTheme.teal.opacity(hover ? 0.8 : 0.4), lineWidth: 1).allowsHitTesting(false).accessibilityHidden(true) }
            .onHover { hover = $0 }
            .animation(motion && !reduced ? .easeOut(duration: 0.18) : nil, value: hover)
    }
}
enum WorkshopAssets {
    static var bundle: Bundle? {
        if Bundle.main.bundleURL.pathExtension == "app" {
            guard let resources = Bundle.main.resourceURL else { return nil }
            return Bundle(url: resources.appendingPathComponent("BeanieKit_BeanieKit.bundle"))
        }
        return Bundle.module
    }
}
struct ButlerPortrait: View {
    var size: CGFloat = 72
    var baseOnly = false
    var body: some View {
        let portrait = WorkshopAssets.bundle?.url(forResource: "ButlerPortrait-v1", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
        Group {
            if baseOnly, let portrait {
                Image(nsImage: portrait).resizable().interpolation(.none).scaledToFit().frame(width: size, height: size)
                    .accessibilityLabel("Harri original portrait")
                    .accessibilityValue("Original PNG; no expression or gesture layers")
            } else { RetroButlerImage(portrait: portrait, size: size) }
        }.accessibilityIdentifier("butler.art")
    }
}

struct WorkshopEyebrow: View {
    let text: String
    @Environment(\.bkHosted) private var hosted
    var body: some View {
        if hosted { Text(text).font(BKType.sectionLabel).tracking(BKSize.labelTracking).foregroundStyle(BKColor.ink2) }
        else { Text(text).font(.custom(WorkshopPixelFont.name, size: 14)).tracking(1.5).foregroundStyle(WorkshopTheme.brass) }
    }
}
