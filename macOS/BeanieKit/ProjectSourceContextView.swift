import SwiftUI
import AppKit
import BeanieKitCore

struct ProjectSourceStart: Identifiable {
    let id = UUID()
    let work: ProjectWork
    let replacing: RoundtableSession
    let unsaved: Bool
}
private struct SourceExcerptDraft: Identifiable {
    let id = UUID()
    let source: SelectedProjectSource
    var label: String
    var first = "1"
    var last: String
    func excerpt() throws -> ProjectSourceExcerpt {
        guard let a = Int(first), let b = Int(last) else { throw SessionStoreError.invalid("Use whole line numbers for the inclusive range.") }
        return try source.excerpt(label: label, first: a, last: b)
    }
}

struct ProjectSourceContextSheet: View {
    let root: URL
    @ObservedObject var library: RoundtableLibrary
    let start: ProjectSourceStart
    let onCreated: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var files: [SourceExcerptDraft] = []
    @State private var question = ""
    @State private var reviewed: ProjectSourceReview?
    @State private var discard = false
    @State private var busy = false
    @State private var error = ""
    @State private var needsFreshSelection = false
    @State private var operation: Task<Void,Never>?
    @State private var picker: NSOpenPanel?
    @State private var access = ProjectSourceAccess()
    private func invalidate() { reviewed = nil; discard = false; error = "" }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WorkshopEyebrow(text: "PROJECT / SOURCE REVIEW")
            Text("Bring the right evidence").font(WorkshopType.title)
            Text("Choose up to two text files and exact line ranges for this saved work. Review the full new question before saving a separate Roundtable. No model starts here.")
                .font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(start.work.title).font(WorkshopType.heading)
                    Text("\(start.work.outcome)\nAcceptance: \(start.work.acceptance)").font(WorkshopType.caption).textSelection(.enabled)
                    Text("128 KB and 8192 lines per selected file · 4096 excerpt bytes total · 8192 bytes for the full question. UTF-8 text only; links and special files are refused. Nothing is shortened automatically.")
                        .font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary)
                    ForEach($files) { $file in
                        GroupBox {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Local file: \(file.source.url.lastPathComponent) · \(file.source.byteCount) bytes · \(file.source.lineCount) lines").font(WorkshopType.caption)
                                Text("Local filename/path metadata is excluded. Review your sharing label and chosen text before including them.").font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary)
                                TextField("Sharing label", text: $file.label).workshopField().accessibilityIdentifier("source.label.\(files.firstIndex(where: {$0.id == file.id}) ?? 0)")
                                HStack {
                                    Text("Lines"); TextField("First", text: $file.first).frame(width: 70).accessibilityIdentifier("source.first.\(files.firstIndex(where: {$0.id == file.id}) ?? 0)")
                                    Text("through"); TextField("Last", text: $file.last).frame(width: 70).accessibilityIdentifier("source.last.\(files.firstIndex(where: {$0.id == file.id}) ?? 0)")
                                    Spacer(); Button("Remove") { files.removeAll {$0.id == file.id}; invalidate() }.accessibilityIdentifier("source.remove.\(files.firstIndex(where: {$0.id == file.id}) ?? 0)")
                                }
                                if let e = try? file.excerpt() {
                                    Text(e.text).font(WorkshopType.mono).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                        .accessibilityIdentifier("source.excerpt.\(files.firstIndex(where: {$0.id == file.id}) ?? 0)")
                                    Text("\(e.text.utf8.count) excerpt bytes · SHA-256 \(e.fileHash)").font(WorkshopType.micro).textSelection(.enabled)
                                } else { Text("Choose a valid range of at most 4096 bytes.").font(WorkshopType.caption).foregroundStyle(BKColor.state(.needsYou)) }
                            }.padding(6)
                        }.disabled(busy)
                    }
                    Button("Choose a text file…", action: chooseFile).disabled(busy || files.count >= 2).accessibilityIdentifier("source.choose")
                    if needsFreshSelection { Text("A source/work check failed. Your selections and question remain available for inspection. Close this review, reload saved work and choose the files again before creating a session.").font(WorkshopType.caption).foregroundStyle(BKColor.state(.needsYou)) }
                    Text("Your question").font(WorkshopType.heading)
                    TextEditor(text: $question).font(WorkshopType.body).frame(height: 85).padding(6).disabled(busy).accessibilityIdentifier("source.question")
                    Text("\(question.utf8.count)/1200 question bytes · no private commentary, decisions, replies, memory or local file path metadata is added automatically. Selected text is copied verbatim, including any paths it contains.").font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary)
                    if let reviewed {
                        Divider(); Text("EXACT NEW QUESTION").font(WorkshopType.heading)
                        Text(reviewed.origin.question).font(WorkshopType.caption).textSelection(.enabled).accessibilityIdentifier("source.reviewQuestion")
                        Text("\(reviewed.origin.question.utf8.count)/8192 total bytes · \(reviewed.origin.mode.capitalized) · Plan\n\(reviewed.origin.team?.members.map { $0.model.provider.rawValue + " · " + $0.model.model }.joined(separator: "\n") ?? "No custom team saved; choose one separately")")
                            .font(WorkshopType.caption).accessibilityIdentifier("source.setup")
                        Text("Saving creates an immutable historical origin and a separate session. Source files are checked again now, but are never watched or reread on reopen. A later run requires separate review of providers, sharing and usage limits.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.teal)
                        if start.unsaved { Toggle("Leave my unsaved current Roundtable edits behind when opening this new session", isOn: $discard).accessibilityIdentifier("source.discard").disabled(busy) }
                    }
                }.padding(4)
            }.accessibilityIdentifier("source.contents")
            if !error.isEmpty { Text(error).font(WorkshopType.caption).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("source.error") }
            HStack {
                Button("Cancel") { library.dismissLiveApproval(); dismiss() }.keyboardShortcut(.cancelAction).disabled(busy).accessibilityIdentifier("source.cancel")
                Spacer(); if busy { WorkshopSpinner() }
                if let reviewed {
                    Button("Create separate session") {
                        self.reviewed = nil; busy = true
                        operation = Task {
                            let ok = await library.createSourceSession(reviewed, replacing: start.replacing)
                            busy = false; operation = nil
                            if ok { onCreated() } else { error = library.error; needsFreshSelection = true }
                        }
                    }.workshopPrimary().disabled(busy || (start.unsaved && !discard)).accessibilityIdentifier("source.create")
                } else {
                    Button("Review exact context…", action: review).workshopPrimary()
                        .disabled(busy || needsFreshSelection || files.isEmpty || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("source.review")
                }
            }
        }.padding(24).frame(width: 740, height: 680).font(WorkshopType.body).background(WorkshopTheme.canvas).foregroundStyle(WorkshopTheme.ink)
            .interactiveDismissDisabled(busy)
            .onChange(of: question) { invalidate() }
            .onChange(of: files.map { $0.label + ":" + $0.first + ":" + $0.last }) { invalidate() }
            .onAppear { access.activate() }
            .onDisappear { access.close(); picker?.cancel(nil); picker = nil; operation?.cancel(); operation = nil }
    }
    private func chooseFile() {
        guard let ticket = access.beginSelection() else { return }
        let panel = NSOpenPanel(); panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        panel.resolvesAliases = false; panel.message = "Choose one UTF-8 source or specification file. It is read locally; only reviewed excerpts can enter a new Roundtable."
        panel.directoryURL = root
        picker = panel; busy = true
        panel.begin { response in
            guard access.accepts(ticket) else { return }
            picker = nil
            guard response == .OK, let url = panel.url else { access.cancelSelection(ticket); busy = false; return }
            invalidate()
            operation = Task {
                defer { busy = false; operation = nil }
                do {
                    let source = try await access.finish(ticket, url: url)
                    try Task.checkCancellation()
                    guard files.count < 2, !files.contains(where: {$0.source.url == source.url}) else { throw SessionStoreError.invalid("Choose each file once, at most two files.") }
                    let label = files.contains(where: {$0.label == "Source 1"}) ? "Source 2" : "Source 1"
                    files.append(SourceExcerptDraft(source: source, label: label, last: String(min(source.lineCount, 20))))
                } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
            }
        }
    }
    private func review() {
        do {
            reviewed = try ProjectSourceReview(work: start.work, sources: files.map(\.source), excerpts: files.map {try $0.excerpt()}, nextQuestion: question, replacing: start.replacing)
            discard = false; error = ""
        } catch { self.error = error.localizedDescription }
    }
}

struct ProjectSourceOriginSheet: View {
    let origin: ProjectSourceContext
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WorkshopEyebrow(text: "SELECTED SOURCE ORIGIN")
            Text("The evidence you chose").font(WorkshopType.title)
            Text("Historical creation snapshot. Current question/team edits do not change it. Opening this view reads no external file and grants no run approval.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("\(origin.work.title) · work revision \(origin.work.revision) · \(origin.createdAt.formatted())").font(WorkshopType.heading)
                    Text(origin.question).font(WorkshopType.caption).textSelection(.enabled).accessibilityIdentifier("source.originQuestion")
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("source.originClose") }
        }.padding(24).frame(width: 720, height: 620).font(WorkshopType.body).background(WorkshopTheme.canvas).foregroundStyle(WorkshopTheme.ink)
    }
}
