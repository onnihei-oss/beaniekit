import SwiftUI
import AppKit
import BeanieKitCore

@MainActor final class CreativeKitLibrary: ObservableObject {
    @Published var brief = CreativeBrief.question { didSet { pending = nil; revision += 1 } }
    @Published private(set) var busy = false
    @Published private(set) var approvedWork = false
    @Published private(set) var butlerResult: ButlerSignal?
    @Published private(set) var pending: CreativeKitReview?
    @Published private(set) var records: [CreativeKitRecord] = []
    @Published private(set) var message = ""
    @Published private(set) var error = ""
    let root: URL
    private let store: CreativeKitStore
    private var revision = 0
    private var task: Task<Void, Never>?
    init(root: URL) { self.root = root; store = CreativeKitStore(root: root) }
    func load() async {
        // An absent library is the ordinary empty state. Explicit refresh rechecks hashes.
        do { records = try await store.history(); error = "" }
        catch { if FileManager.default.fileExists(atPath: root.appendingPathComponent("local-data/creative-kits").path) { self.error = error.localizedDescription } }
    }
    func review() {
        guard !busy else { return }; busy = true; pending = nil; error = ""
        let submitted = revision, text = brief
        task = Task {
            defer { busy = false; task = nil }
            do {
                guard let url = WorkshopAssets.bundle?.url(forResource: "HarriSprite-v1", withExtension: "png") else { throw SessionStoreError.invalid("Bundled portrait unavailable.") }
                let data = try Data(contentsOf: url)
                let review = try await store.review(brief: text, portrait: data)
                if revision == submitted { pending = review } else { await store.revoke(review.id) }
            } catch { self.error = error.localizedDescription }
        }
    }
    func dismissReview() {
        revision += 1
        let ticket = pending?.id; pending = nil
        if let ticket { Task { await store.revoke(ticket) } }
    }
    func approve(_ plan: CreativeKitReview) {
        guard !busy, pending?.id == plan.id else { return }
        pending = nil; busy = true; approvedWork = true; butlerResult = nil; error = ""
        task = Task {
            defer { approvedWork = false; busy = false; task = nil }
            do {
                let record = try await store.approve(plan)
                message = "Design reference prepared · owner review pending."
                butlerResult = .init(.success, "Local design kit prepared · owner review pending", event: record.id.uuidString)
                await load()
                if !records.contains(where: { $0.id == record.id }) { error = "Output created but could not be rechecked. Inspect the new kit folder." }
            } catch { self.error = error.localizedDescription + " Any partial output remains; nothing will retry automatically." }
        }
    }
    func wait() async { await task?.value }
}

struct CreativeStudioView: View {
    @ObservedObject var kits: CreativeKitLibrary
    @ObservedObject var worker: UIImplementationLibrary
    let openRoundtable: () -> Void
    var allowsTeam=true
    /// The Workbench page header; off under Harri, whose own header already names the page.
    var showsPageHeader = false
    @State private var showingButlerStage = false
    @Environment(\.bkHosted) private var hosted
    var body: some View {
        VStack(spacing: 0) {
            if hosted && showsPageHeader { BKPageHeader(title: "Appearance", subtitle: "Customize BeanieKit’s interface and Harri.") }
            studioContents
        }
    }
    private var studioContents: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                hero.padding(UIWorkerDesign.proposal.density == "compact" ? 16 : 24).background(WorkshopTheme.surface)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) { roleCards }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) { roleCards }
                }
                GroupBox("01 / Design reference") {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Workbench v1 · candidate palette and portrait").font(WorkshopType.heading)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92))], alignment: .leading, spacing: 12) {
                            ForEach(WorkshopPalette.colors, id: \.0) { name, hex in
                                VStack(alignment: .leading, spacing: 6) {
                                    Rectangle().fill(WorkshopTheme.color(hex)).frame(height: 22).overlay { Rectangle().stroke(.white.opacity(0.15), lineWidth: 1) }
                                    Text(name).font(WorkshopType.captionStrong); Text("#" + hex).font(WorkshopType.mono).foregroundStyle(BKColor.ink2)
                                }.accessibilityElement(children: .combine)
                            }
                        }
                        Text("Your brief").font(WorkshopType.heading)
                        TextEditor(text: $kits.brief).font(WorkshopType.body).scrollContentBackground(.hidden).padding(8)
                            .frame(height: 112).background(WorkshopTheme.canvas)
                            .overlay { Rectangle().stroke(WorkshopTheme.raised, lineWidth: 1).allowsHitTesting(false) }
                            .accessibilityIdentifier("creative.brief")
                        HStack {
                            Text("\(kits.brief.utf8.count) / 2048 bytes").font(WorkshopType.mono).foregroundStyle(kits.brief.utf8.count > 2048 ? BKColor.state(.needsYou) : WorkshopTheme.secondary)
                            Spacer()
                            Button("Review design kit…") { kits.review() }.workshopPrimary()
                                .disabled(kits.busy || kits.brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || kits.brief.utf8.count > 2048).accessibilityIdentifier("creative.review")
                        }
                        Text("Creates a new local folder containing this brief, the palette, bundled Harri PNG and a checksum manifest. Fixed reference output; no model calls or project edits.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                    }
                }
                GroupBox("02 / Design team") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Choose Codex, Claude and installed local models in the Roundtable. Select the UI + Harri purpose to assign these four lenses across 2–4 participants, then customize any focus.")
                        HStack {
                            Button("Open Roundtable team builder") { openRoundtable() }.accessibilityIdentifier("creative.team").disabled(!allowsTeam)
                            Text("Proposals → critique → decision brief").font(WorkshopType.mono).foregroundStyle(BKColor.state(.ok))
                        }
                        if !allowsTeam {Text("Switch to Earlier workspace to plan BeanieKit customization here. Your selected project’s Roundtable stays separate.").font(WorkshopType.caption).foregroundStyle(BKColor.ink2)}
                        Text("The team currently plans in text. It does not draw, animate, edit source or run builds. Each live run still needs exact review and one-use approval; the local kit grants none.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                    }
                }
                UIImplementationView(worker: worker)
                if kits.busy { WorkshopSpinner("Preparing the local reference…").accessibilityIdentifier("creative.busy") }
                if !kits.message.isEmpty { Label(kits.message, systemImage: "checkmark.seal").foregroundStyle(BKColor.state(.ok)).accessibilityIdentifier("creative.result") }
                if !kits.error.isEmpty { Text(kits.error).foregroundStyle(BKColor.state(.failed)).textSelection(.enabled).accessibilityIdentifier("creative.error") }
                GroupBox("Saved design references") {
                    VStack(alignment: .leading, spacing: 12) {
                        if kits.records.isEmpty { Text("No verified kits yet. Review the exact output before creating the first one. Incomplete or changed kits are excluded.").foregroundStyle(WorkshopTheme.secondary) }
                        ForEach(kits.records) { record in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text((record.theme == "workshop-v1" ? "Workshop v1 · " : "Workbench v1 · ") + record.created.formatted(date: .abbreviated, time: .shortened)).font(WorkshopType.heading)
                                    Text(record.folder).font(WorkshopType.mono).textSelection(.enabled)
                                    Text("Files rechecked · owner review pending").font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                                }
                                Spacer()
                                Button("Show folder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: kits.root.appendingPathComponent(record.folder).path) }
                            }.accessibilityIdentifier("creative.saved.\(record.id)")
                        }
                        Button("Recheck saved kits") { Task { await kits.load() } }.disabled(kits.busy).accessibilityIdentifier("creative.refresh")
                    }
                }
            }.padding(BKLayout.pageInset).frame(maxWidth: 1200, alignment: .leading).frame(maxWidth: .infinity)
        }.accessibilityIdentifier("creative.contents").task { await kits.load() }.onDisappear { kits.dismissReview() }
            .sheet(item: Binding(get: { kits.pending }, set: { if $0 == nil { kits.dismissReview() } })) { plan in
                CreativeKitApproval(plan: plan, kits: kits)
            }
            .sheet(isPresented: $showingButlerStage) { ButlerStageView() }
    }
    private var heroCopy: some View {
        VStack(alignment: .leading, spacing: 10) {
            WorkshopEyebrow(text: Destination.workshop.shownTitle.uppercased() + " / BEANIEKIT INTERFACE")
            Heading(title: UIWorkerDesign.proposal.headline, subtitle: UIWorkerDesign.proposal.subtitle)
            Text("Customize BeanieKit’s interface and Harri here. For work on your own projects, use Projects, Roundtable and Work. Appearance previews remain separate from the running app.")
                .foregroundStyle(WorkshopTheme.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Pixel type. Playful tools. Your workshop.").font(.custom(WorkshopPixelFont.name, size: 16)).foregroundStyle(BKColor.ink2)
                .accessibilityIdentifier("pixel.font").accessibilityValue(WorkshopPixelFont.name)
            // The Butler stage button is hidden: Harri is the only character. The stage view and its sheet stay in place.
        }
    }
    @ViewBuilder private var hero: some View {
        // No portrait here: the screen header already shows Harri.
        if hosted {
            // In the Workbench the Harri screen header already names the place: one plain line of what this is for.
            VStack(alignment: .leading, spacing: BKSpace.s6) {
                Text("Customize BeanieKit’s interface and Harri here. Previews stay separate from the running app; project work belongs in Roundtable and Work.")
                    .font(BKType.body()).foregroundStyle(BKColor.ink2).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .top) { heroCopy; Spacer(minLength: 20) }
        }
    }
    private var roleCards: some View {
        ForEach(Array(CreativeBrief.roles.enumerated()), id: \.offset) { index, name in
            VStack(alignment: .leading, spacing: 7) {
                PixelMotif(index: index).frame(width: 24, height: 24)
                Text("0\(index + 1)").font(WorkshopType.label).foregroundStyle(BKColor.ink2)
                Text(name).font(WorkshopType.heading)
                Text(["Hierarchy & atmosphere", "Identity & useful help", "SwiftUI & interaction", "Readability & challenge"][index]).font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
            }.frame(minWidth: 138, maxWidth: .infinity, minHeight: 64, alignment: .leading).padding(14).background(WorkshopTheme.surface)
        }
    }
}
struct CreativeKitApproval: View {
    let plan: CreativeKitReview
    @ObservedObject var kits: CreativeKitLibrary
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            WorkshopEyebrow(text: "LOCAL OUTPUT / ONE-USE REVIEW")
            ButlerActivityStrip(context: "kitApproval")
            Text("Create this design reference?").font(WorkshopType.title)
            Text(plan.record.folder).font(WorkshopType.mono).textSelection(.enabled)
            Text("New exclusive folder · no overwrite · owner review stays pending. No model execution, source editing or external service.").font(WorkshopType.caption)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack { BKHarriSprite(size: 112, accessible: true).accessibilityValue("Original PNG; no expression or gesture layers").accessibilityIdentifier("creative.basePortrait"); Text("Harri portrait · \(plan.portraitBytes) bytes (saved in the kit as Butler.png, the name older kits use)\nBase PNG only.").font(WorkshopType.caption) }
                    ForEach(plan.record.hashes.keys.sorted(), id: \.self) { name in
                        Text(name + " · SHA-256 " + plan.record.hashes[name]!).font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    Text("brief.md").font(WorkshopType.heading)
                    Text(verbatim: plan.brief).textSelection(.enabled).accessibilityIdentifier("creative.reviewText")
                    Text("palette.json").font(WorkshopType.heading)
                    Text(verbatim: plan.palette).font(WorkshopType.mono).textSelection(.enabled)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Cancel") { kits.dismissReview() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("creative.cancel")
                Spacer()
                Button("Approve and create kit") { kits.approve(plan) }.workshopPrimary().accessibilityIdentifier("creative.approve")
            }
        }.padding(24).frame(width: 700, height: 650)
    }
}
