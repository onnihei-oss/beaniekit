import SwiftUI
import AppKit
import BeanieKitCore

struct UIAppearanceEditRequest: Identifiable {
    let id = UUID()
    let parent: UIAppearanceParent
    let style: UIWorkerStyle
    let savedAt: Date?
    init(job: UIWorkerJob) throws {
        parent = try UIAppearanceParent(job: job); style = parent.style; savedAt = nil
    }
    init(variant: UIAppearanceVariant) { parent = variant.parent; style = variant.style; savedAt = variant.createdAt }
}

/// Local appearance data only. This editor has no model, compiler or apply client.
struct UIAppearanceVariantView: View {
    let request: UIAppearanceEditRequest
    let discardUnsaved: () -> Void
    let accept: (UIAppearanceVariant) throws -> Task<Void,Never>
    let failure: () -> String?
    let didSave: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var style: UIWorkerStyle
    @State private var busy = false
    @State private var error = ""
    @State private var discard = false
    @State private var operation: Task<Void,Never>?
    @State private var submitted: UIAppearanceVariant?
    private var dirty: Bool { style != request.style }
    private var candidate: UIAppearanceVariant? { try? UIAppearanceVariant(parent: request.parent, style: style) }
    private var validation: String? { do { try style.validate(); return nil } catch { return error.localizedDescription } }
    private var portrait: NSImage? { WorkshopAssets.bundle?.url(forResource: "ButlerPortrait-v1", withExtension: "png").flatMap { NSImage(contentsOf: $0) } }
    init(request: UIAppearanceEditRequest, discardUnsaved: @escaping () -> Void,
         accept: @escaping (UIAppearanceVariant) throws -> Task<Void,Never>, failure: @escaping () -> String?, didSave: @escaping () async -> Void) {
        self.request = request; self.discardUnsaved = discardUnsaved; self.accept = accept; self.failure = failure; self.didSave = didSave
        _style = State(initialValue: request.style)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WorkshopEyebrow(text: "CREATIVE STUDIO / LOCAL APPEARANCE LAB")
            HStack {
                Text("Try your own finishing touches").font(WorkshopType.title)
                Spacer()
                Text("NO MODEL RUN").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.teal)
            }
            Text("Compare the original style with your edits using the current app renderer and Harri artwork. This is a local visual study; it does not recheck or replace the retained standalone build.")
                .font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("variant.scope")
            ScrollView {
            VStack(alignment: .leading, spacing: 12) {
            if let savedAt = request.savedAt {
                Text("Edited by you · saved \(savedAt.formatted()) · original candidate \(request.parent.id.uuidString.prefix(8)), revision \(request.parent.revision)")
                    .font(WorkshopType.caption).foregroundStyle(WorkshopTheme.brass).accessibilityIdentifier("variant.origin")
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 16) {
                    textField("Headline", text: $style.headline, id: "headline", limit: 96)
                    textField("Subtitle", text: $style.subtitle, id: "subtitle", limit: 180)
                }
                HStack(spacing: 16) {
                    Picker("Layout", selection: $style.layout) { Text("Side by side").tag("split"); Text("Stacked").tag("stacked") }.accessibilityIdentifier("variant.layout")
                    Picker("Spacing", selection: $style.density) { Text("Compact").tag("compact"); Text("Comfortable").tag("comfortable") }.accessibilityIdentifier("variant.density")
                    Picker("Accent", selection: $style.accent) { Text("Teal").tag("teal"); Text("Brass").tag("brass") }.accessibilityIdentifier("variant.accent")
                    Picker("Harri", selection: $style.butlerSize) { ForEach([56,64,72,80], id: \.self) { size in Text("\(size) px").tag(size) } }.accessibilityIdentifier("variant.butlerSize")
                }
            }.disabled(busy || submitted != nil)
            HStack(alignment: .top, spacing: 16) {
                preview("ORIGINAL STYLE", style: request.parent.style, id: "original")
                preview("YOUR LOCAL EDITS", style: style, id: "edited")
            }.frame(height: 400)
            }.padding(.trailing, 4)
            }.accessibilityIdentifier("variant.contents")
            if let validation { Text(validation + " Nothing is shortened automatically.").font(WorkshopType.caption).foregroundStyle(BKColor.state(.needsYou)).accessibilityIdentifier("variant.validation") }
            if !error.isEmpty { Text(error).font(WorkshopType.caption).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("variant.error") }
            Text("Saving creates a separate owner-edited style record. It starts no model or compiler, installs nothing and grants no approval. The original candidate stays intact.")
                .font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
            HStack {
                Button("Cancel", role: .cancel) { if dirty { discard = true } else { dismiss() } }.keyboardShortcut(.cancelAction).disabled(busy).accessibilityIdentifier("variant.cancel")
                Button("Reset edits") {
                    // Commit/end the native field editor before replacing its
                    // bound struct, so an active edit cannot restore old text.
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    style = request.style; error = ""
                }.disabled(busy || !dirty || submitted != nil).accessibilityIdentifier("variant.reset")
                Spacer()
                if busy { WorkshopSpinner("Saving locally…").controlSize(.small) }
                Button(submitted == nil ? "Save local variant" : "Retry exact local save") {
                    guard !busy else { return }
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    guard dirty, let value = submitted ?? candidate else { return }
                    do {
                        // Register synchronously in the cached workspace before
                        // yielding to any task or normal Quit event.
                        let accepted = try accept(value)
                        submitted = value; busy = true; error = ""
                        operation = Task {
                            defer { busy = false; operation = nil }
                            await accepted.value
                            guard !Task.isCancelled else { return }
                            if let failure = failure() { error = failure }
                            else { await didSave(); guard !Task.isCancelled else { return }; dismiss() }
                        }
                    } catch {
                        self.error = error.localizedDescription
                    }
                }.workshopPrimary().disabled(busy || !dirty || (submitted == nil && candidate == nil)).accessibilityIdentifier("variant.save")
            }
        }.padding(22).frame(width: 940, height: 650).interactiveDismissDisabled(dirty || busy)
            .confirmationDialog("Discard these local appearance edits?", isPresented: $discard) {
                Button("Discard local edits", role: .destructive) { discardUnsaved(); dismiss() }
            }.onDisappear { operation?.cancel() }
    }
    private func textField(_ title: String, text: Binding<String>, id: String, limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(WorkshopType.heading)
            TextField(title, text: text).workshopField().accessibilityIdentifier("variant." + id)
            Text("\(text.wrappedValue.utf8.count) / \(limit) UTF-8 bytes").font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("variant." + id + "Count")
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func preview(_ label: String, style: UIWorkerStyle, id: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(WorkshopType.caption).foregroundStyle(WorkshopTheme.teal)
            UIWorkerCandidateSurface(style: style, portrait: portrait)
                .environment(\.butlerSpriteArtwork, true).environment(\.butlerSpriteVersion, UIWorkerContract.currentRendererVersion)
                .accessibilityIdentifier("variant.preview." + id)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
