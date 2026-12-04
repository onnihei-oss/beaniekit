import SwiftUI
import BeanieKitCore

/// Component gallery (Settings › Developer › Open component gallery). Shows only the states the app uses,
/// with sample words that describe the component, never invented project data.
struct BKGalleryView: View {
    @State private var segment = "classic"
    @State private var fontCheck: [String: Bool] = [:]

    var body: some View {
        VStack(spacing: 0) {
        Rectangle().fill(BKColor.line).frame(height: 1).accessibilityHidden(true)
        ScrollView {
            VStack(alignment: .leading, spacing: BKSpace.s20) {
                Text("Component gallery").font(BKType.pixelSmall).foregroundStyle(BKColor.ink).accessibilityAddTraits(.isHeader)
                Text("Workbench parts with the states they are used in. Sample text describes the part; nothing here is project data.")
                    .font(BKType.body()).foregroundStyle(BKColor.ink2).fixedSize(horizontal: false, vertical: true)

                section("Fonts") {
                    VStack(alignment: .leading, spacing: BKSpace.s6) {
                        ForEach(BKFonts.files, id: \.self) { file in
                            HStack(spacing: BKSpace.s8) {
                                BKLED(signal: fontCheck[file] == true ? .ok : .failed)
                                Text(file).font(BKType.mono())
                                Text(fontCheck[file] == true ? "registered" : "missing").font(BKType.mono()).foregroundStyle(BKColor.ink2)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(file) \(fontCheck[file] == true ? "registered" : "missing")")
                            .accessibilityIdentifier("bk.font.\(file)")
                        }
                        Text("Body 14 · Atkinson Hyperlegible Next").font(BKType.body())
                        Text("Bold 14 · decisions and primary keys").font(BKType.bold())
                        Text("Question 17 · the Roundtable question").font(BKType.question)
                        BKSectionLabel(text: "Section label 12 mono caps")
                        Text("Pixel 20 · BEANIEKIT › STATUS ? 100%").font(BKType.pixelSmall)
                        Text("Pixel 30 · DASHBOARD").font(BKType.pixelLarge)
                        Text("⌘K  ⌘1  ⌘.").font(BKType.shortcut).foregroundStyle(BKColor.ink2)
                    }
                }

                section("Keys") {
                    HStack(spacing: BKSpace.s12) {
                        Button("Primary") {}.bkKey(.primary)
                        Button("Secondary") {}.bkKey(.secondary)
                        Button("Stop") {}.bkKey(.stop)
                        Button("Small") {}.bkKey(.small)
                        Button("Disabled") {}.bkKey(.secondary).disabled(true)
                        Button("Primary disabled") {}.bkKey(.primary).disabled(true)
                    }
                    HStack(spacing: BKSpace.s12) {
                        Button("Hover") {}.bkKey(.secondary, forced: .hover)
                        Button("Pressed") {}.bkKey(.secondary, forced: .pressed)
                        Button("Focus") {}.bkKey(.secondary, forced: .focus)
                        Button("Primary pressed") {}.bkKey(.primary, forced: .pressed)
                        Button("Stop disabled") {}.bkKey(.stop).disabled(true)
                        Button("Small disabled") {}.bkKey(.small).disabled(true)
                    }
                    Text("Pinned specimens: hover, pressed and keyboard focus (2 pt ink outline, 2 pt offset).")
                        .font(BKType.small).foregroundStyle(BKColor.ink2)
                    HStack(spacing: BKSpace.s12) {
                        BKSegmentedSwitch(label: "View", options: [("classic", "Classic"), ("table", "Table")], selection: $segment)
                        BKPickerKey(title: "Picker", value: "Picker key") { Button("First choice") {}; Button("Second choice") {} }
                        BKSegmentedSwitch(label: "Disabled view", options: [("classic", "Classic"), ("table", "Table")], selection: $segment).disabled(true)
                        BKPickerKey(title: "Disabled picker", value: "Picker disabled") { Button("First choice") {} }.disabled(true)
                    }
                }

                section("LEDs") {
                    HStack(alignment: .top, spacing: BKSpace.s16) {
                        ForEach(WorkbenchSignal.allCases, id: \.self) { signal in
                            VStack(spacing: BKSpace.s6) {
                                BKLED(signal: signal)
                                Text(signal.words).font(BKType.mono(BKSize.label)).foregroundStyle(BKColor.ink2)
                                    .multilineTextAlignment(.center).frame(width: 112).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }

                section("Stage bar") {
                    BKStageBar(label: "Sample stages", stages: [
                        .init(id: "a", title: "Done", status: .done), .init(id: "b", title: "Working", status: .working),
                        .init(id: "c", title: "Needs you", status: .needsYou), .init(id: "d", title: "To do", status: .todo),
                        .init(id: "e", title: "Stopped", status: .stopped)])
                }

                section("Counters") {
                    HStack(spacing: BKSpace.s20) {
                        BKSegmentCounter(value: 0, label: "Sample zero")
                        BKSegmentCounter(value: 12, label: "Sample twelve")
                        BKSegmentCounter(value: 3, label: "Needs-you digits", color: BKColor.state(.needsYou))
                    }
                }

                section("Surfaces") {
                    HStack(alignment: .top, spacing: BKSpace.s12) {
                        BKNotchedPanel(signal: .needsYou, title: "Decision surface") {
                            Text("Notched corners only on approvals, disputed claims, expired requests and the needs-you card.")
                                .font(BKType.body()).foregroundStyle(BKColor.ink2).fixedSize(horizontal: false, vertical: true)
                        }
                        BKPanel(title: "Panel") {
                            Text("Square corners, hairline, no shadow.").font(BKType.body()).foregroundStyle(BKColor.ink2)
                        }
                    }
                    BKInset {
                        Text("Inset field: deep top and left edge, line bottom and right edge.")
                            .font(BKType.mono()).foregroundStyle(BKColor.ink).padding(BKSpace.s10).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ZStack { BKColor.terminal; BKScanlines(); Text("Terminal with static scanlines").font(BKType.mono()).foregroundStyle(BKColor.phosphor) }
                        .frame(height: 44)
                }

                section("States") {
                    BKLoadingLine(text: "Loading: LED queued and one line of text")
                    BKStatePanel(signal: nil, headline: "Empty state", happened: "Says what is missing.", kept: "Says what was kept.", next: "Says what the owner can do next.")
                    BKStatePanel(signal: nil, headline: "First launch, no project", happened: "Says that no project is chosen yet.", kept: "Earlier work stays in the earlier workspace.", next: "Pick or create a project from the project picker.")
                    BKStatePanel(signal: .failed, headline: "Permission denied", happened: "Says which folder or action macOS refused.", kept: "Nothing was read or changed.", next: "Says where to allow it, or to pick another folder.")
                    BKStatePanel(signal: .failed, headline: "Error state", happened: "Says what failed, in one sentence.", kept: "Nothing was changed.", next: "Try again, or open the details.", actionTitle: "Sample action", action: {})
                    BKStatePanel(signal: .off, headline: "Expired request", happened: "A decision surface with notched corners, grey because the request is no longer valid.", decision: true)
                    HStack(spacing: BKSpace.s8) {
                        Text("Long text truncates at the end of the line and shows the whole text in a tooltip and to VoiceOver, so nothing is lost when the window is narrow")
                            .font(BKType.body()).foregroundStyle(BKColor.ink).lineLimit(1).truncationMode(.tail)
                            .help("Long text truncates at the end of the line and shows the whole text in a tooltip and to VoiceOver, so nothing is lost when the window is narrow")
                    }.frame(maxWidth: 520, alignment: .leading)
                }

                section("Status line") {
                    BKStatusLine(items: [
                        .init(id: "a", signal: .ok, name: "Sample", detail: "found"),
                        .init(id: "b", signal: .off, name: "Sample", detail: "not found"),
                        .init(id: "c", signal: .queued, name: "Sample", detail: "checking")], trailing: "no live gauge")
                }
            }
            .padding(BKSpace.s26)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        }
        .background { ZStack { BKColor.ground; BKDotGrid() } }
        .foregroundStyle(BKColor.ink)
        .frame(minWidth: 980, minHeight: 700)
        .preferredColorScheme(.dark)
        .onAppear { fontCheck = BKFonts.register() }
        .accessibilityIdentifier("bk.gallery")
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: BKSpace.s10) {
            BKSectionLabel(text: title)
            content()
        }
    }
}

/// Settings › Developer: screen effects, Guardian's developer tools and the
/// component gallery.
struct BKDeveloperSettings: View {
    @AppStorage(GuardianWorkspaceView.developerToolsKey) private var guardianTools = false
    @AppStorage(WorkbenchScreenEffects.defaultsKey) private var effects = WorkbenchScreenEffects.calm.rawValue
    @Environment(\.openWindow) private var openWindow
    @Environment(\.bkHosted) private var hosted
    private static let effectNames = [(WorkbenchScreenEffects.off.rawValue, "Off"), (WorkbenchScreenEffects.calm.rawValue, "Calm"), (WorkbenchScreenEffects.full.rawValue, "Full")]

    /// The Workbench draws its own square picker key; the classic shell keeps the system pop-up.
    @ViewBuilder private func choice(_ title: String, _ options: [(String, String)], _ selection: Binding<String>, id: String) -> some View {
        if hosted {
            LabeledContent(title) {
                BKPickerKey(title: title, value: options.first { $0.0 == selection.wrappedValue }?.1 ?? selection.wrappedValue) {
                    ForEach(options, id: \.0) { option in Button(option.1) { selection.wrappedValue = option.0 } }
                }.accessibilityIdentifier(id)
            }
        } else {
            Picker(title, selection: selection) {
                ForEach(options, id: \.0) { option in Text(option.1).tag(option.0) }
            }.accessibilityIdentifier(id)
        }
    }

    var body: some View {
        Form {
            choice("Screen effects", Self.effectNames, $effects, id: "bk.settings.effects")
            Text("Reduce Motion turns effects off. Increase Contrast removes scanlines and the dot grid.")
                .font(BKType.small).foregroundStyle(BKColor.ink2)
            Toggle("Show Guardian sample lab and diagnostics", isOn: $guardianTools)
                .accessibilityIdentifier("bk.settings.guardianTools")
            Text("Generated-sample tests for the archive, copy and restore checks. They never touch your files.")
                .font(BKType.small).foregroundStyle(BKColor.ink2)
            Button("Open component gallery") { openWindow(id: BKGalleryWindow.id) }.accessibilityIdentifier("bk.settings.gallery")
        }.padding(24).frame(width: 640).frame(minHeight: 460, alignment: .top)
    }
}

enum BKGalleryWindow { static let id = "bk.gallery" }
