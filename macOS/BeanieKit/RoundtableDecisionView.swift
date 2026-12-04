import SwiftUI
import AppKit
import UniformTypeIdentifiers
import BeanieKitCore

struct RoundtableDecisionControls: View {
    @ObservedObject var library: RoundtableLibrary
    let previewRunning: Bool
    var work:MultiFileLibrary? = nil
    @State private var decisionSnapshot: RoundtableSession?
    @State private var exportSnapshot: RoundtableSession?
    @State private var comparisonSnapshot: RoundtableSession?
    @State private var exportHasEdits = false
    @State private var showDecisions = false
    @State private var followUpSource: FollowUpSourceReview?
    @State private var followUpTask: Task<Void, Never>?
    @State private var origin: RoundtableFollowUp?
    @State private var sourceOrigin: ProjectSourceContext?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button("Capture decision…") {
                    library.dismissLiveApproval(); decisionSnapshot = library.draft
                }.accessibilityIdentifier("decision.capture")
                Button("Export Markdown…") {
                    library.dismissLiveApproval(); exportHasEdits = library.hasUnsavedChanges
                    exportSnapshot = library.draft
                }.accessibilityIdentifier("export.open")
                Button("Compare proposals…") {
                    Task { comparisonSnapshot = await library.comparisonSnapshot() }
                }.accessibilityIdentifier("comparison.open")
                Text("Local planning only").font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
            }.disabled(library.busy || library.liveRunning || previewRunning)
            if let work {DecisionWorkTaskStatus(worker:work)}
            Text("Confirmed records stay unchanged. Add another decision to record a revision.")
                .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
            if let decisions = library.draft.decisions, !decisions.isEmpty {
                Button(showDecisions ? "Hide confirmed decisions" : "Show confirmed decisions (\(decisions.count))") {
                    showDecisions.toggle()
                }.accessibilityIdentifier("decision.show")
                if showDecisions {
                    ForEach(decisions) { decision in
                        GroupBox("Owner-confirmed · \(decision.confirmedAt.formatted())") {
                            VStack(alignment: .leading, spacing: 7) {
                                Text(decision.choice).font(WorkshopType.heading).accessibilityIdentifier("decision.savedChoice")
                                Text("Recorded question: \(decision.question)")
                                Text("Source: \(decision.sourceRunID.map { "saved run " + $0.uuidString } ?? "owner planning; no run linked")")
                                Text("Rationale: \(decision.rationale)")
                                Text("Dissent / open questions: \(decision.dissent)")
                                Text("Next steps: \(decision.nextSteps)")
                                Text("Planning record; no permission to run agents or change files.").foregroundStyle(BKColor.ink2)
                                if let work {
                                    DecisionWorkTaskButton(worker:work,library:library,decisionID:decision.id,previewRunning:previewRunning)
                                } else {Text("Select a named project above to create a task in Work.").foregroundStyle(WorkshopTheme.secondary)}
                                Button("Follow up from this decision…") {
                                    let current = library.draft
                                    followUpTask?.cancel()
                                    followUpTask = Task {
                                        if let source = await library.followUpSource(decisionID: decision.id, replacing: current), !Task.isCancelled {
                                            followUpSource = FollowUpSourceReview(source: source, decisionID: decision.id, replacing: current,
                                                                                 hasUnsavedEdits: library.hasUnsavedChanges)
                                        }
                                    }
                                }.disabled(library.busy || library.liveWorkPending || previewRunning || !library.isSaved)
                                    .accessibilityIdentifier("followup.open." + decision.id.uuidString)
                            }.font(WorkshopType.caption).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(6)
                        }
                    }
                }
            }
            if !library.sourceContextWarning.isEmpty { Text(library.sourceContextWarning).font(WorkshopType.caption).foregroundStyle(BKColor.state(.needsYou)).accessibilityIdentifier("source.originWarning") }
            if let context = library.sourceContextOrigin {
                HStack {
                    Text("Selected source · \(context.work.title) · historical snapshot").font(WorkshopType.caption).accessibilityIdentifier("source.originSummary")
                    Spacer()
                    Button("Review selected source…") { library.dismissLiveApproval(); sourceOrigin = context }
                        .disabled(library.busy || library.liveWorkPending || previewRunning).accessibilityIdentifier("source.originOpen")
                }
            }
            if !library.followUpWarning.isEmpty {
                Text(library.followUpWarning).font(WorkshopType.caption).foregroundStyle(BKColor.state(.needsYou)).accessibilityIdentifier("followup.originWarning")
            }
            if let source = library.followUpOrigin {
                HStack {
                    Text("Follow-up from \(source.source.sessionTitle) · saved revision \(source.source.sessionRevision)")
                        .font(WorkshopType.caption).accessibilityIdentifier("followup.originSummary")
                    Spacer()
                    Button("Review origin…") { library.dismissLiveApproval(); origin = source }
                        .disabled(library.busy || library.liveWorkPending || previewRunning).accessibilityIdentifier("followup.originOpen")
                }
            }
        }
        .sheet(item: $decisionSnapshot) { snapshot in DecisionCaptureSheet(library: library, snapshot: snapshot) }
        .sheet(item: $exportSnapshot) { snapshot in MarkdownExportSheet(snapshot: snapshot, unsavedChanges: exportHasEdits) }
        .sheet(item: $comparisonSnapshot) { snapshot in ProposalComparisonSheet(snapshot: snapshot) }
        .sheet(item: $followUpSource) { source in RoundtableFollowUpSheet(library: library, selection: source) }
        .sheet(item: $sourceOrigin) { value in ProjectSourceOriginSheet(origin: value) }
        .sheet(item: $origin) { origin in RoundtableFollowUpOriginSheet(library: library, origin: origin, snapshot: library.draft, hasUnsavedEdits: library.hasUnsavedChanges) }
        .onDisappear { followUpTask?.cancel(); followUpTask = nil; followUpSource = nil; origin = nil }
    }
}

private struct DecisionCaptureSheet: View {
    @ObservedObject var library: RoundtableLibrary
    let snapshot: RoundtableSession
    @Environment(\.dismiss) private var dismiss
    @State private var choice = ""
    @State private var rationale = ""
    @State private var dissent = ""
    @State private var nextSteps = ""
    @State private var sourceRunID: UUID?
    @State private var localError = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Capture your decision").font(WorkshopType.title)
            Text("Confirming saves this decision and the current session edits locally. Model briefs are proposals until you confirm a choice. This grants no execution approval.")
                .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Decision context", selection: $sourceRunID) {
                        Text("Current question · no run linked").tag(Optional<UUID>.none)
                        ForEach(Array((snapshot.liveRuns ?? []).enumerated()), id: \.element.id) { index, run in
                            Text("Run \(index + 1) · \(run.state) · \(run.id.uuidString.prefix(8))").tag(Optional(run.id))
                        }
                    }.accessibilityIdentifier("decision.source")
                    Text(snapshot.liveRuns?.first(where: { $0.id == sourceRunID })?.question ?? snapshot.prompt)
                        .font(WorkshopType.caption).textSelection(.enabled)
                    field("Your choice", value: $choice, id: "decision.choice")
                    field("Why this choice", value: $rationale, id: "decision.rationale")
                    field("Dissent and open questions", value: $dissent, id: "decision.dissent")
                    field("Next steps", value: $nextSteps, id: "decision.nextSteps")
                }
            }.accessibilityIdentifier("decision.contents")
            if !localError.isEmpty { Text(localError).font(WorkshopType.caption).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("decision.error") }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("decision.cancel").disabled(library.busy)
                Spacer()
                if library.busy { WorkshopSpinner() }
                Button("Confirm and save decision") {
                    do {
                        let decision = try RoundtableDecision(session: snapshot, sourceRunID: sourceRunID,
                            choice: choice, rationale: rationale, dissent: dissent, nextSteps: nextSteps)
                        Task {
                            if await library.confirmDecision(decision, for: snapshot) { dismiss() }
                            else { localError = library.error }
                        }
                    } catch { localError = error.localizedDescription }
                }.workshopPrimary().accessibilityIdentifier("decision.confirm")
                    .disabled(choice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || library.busy)
            }
        }.padding(24).frame(width: 650, height: 650).interactiveDismissDisabled(library.busy)
    }
    private func field(_ title: String, value: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(WorkshopType.heading)
            TextEditor(text: value).font(WorkshopType.body).frame(height: 65).padding(5).accessibilityIdentifier(id)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.25)).allowsHitTesting(false))
        }.disabled(library.busy)
    }
}

private struct MarkdownExportSheet: View {
    let snapshot: RoundtableSession
    let unsavedChanges: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var options = RoundtableExportOptions()
    @State private var exportError = ""
    @State private var saved = false
    private var rendered: Result<String, Error> { Result { try RoundtableMarkdown.render(snapshot, options: options, unsavedChanges: unsavedChanges) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review Markdown export").font(WorkshopType.title)
            Text("Review the exact text before choosing a destination. Confirmed decisions are included. Export does not save edits to the session or approve actions.")
                .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
            Toggle("Include your private notes", isOn: $options.includeNotes).accessibilityIdentifier("export.notes")
            Toggle("Include saved model replies", isOn: $options.includeReplies).accessibilityIdentifier("export.replies")
            ScrollView {
                switch rendered {
                case .success(let text):
                    Text(text).font(WorkshopType.mono).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("export.preview")
                case .failure(let error): Text(error.localizedDescription).foregroundStyle(BKColor.state(.failed))
                }
            }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            if !exportError.isEmpty { Text(exportError).foregroundStyle(BKColor.state(.failed)).font(WorkshopType.caption) }
            if saved { Text("Markdown exported. Session and live permissions unchanged.").accessibilityIdentifier("export.saved").font(WorkshopType.caption) }
            HStack {
                Button(saved ? "Done" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("export.cancel")
                Spacer()
                Button("Save Markdown…") { save() }.workshopPrimary().accessibilityIdentifier("export.save")
                    .disabled((try? rendered.get()) == nil)
            }
        }.padding(24).frame(width: 700, height: 650)
            .onChange(of: options) { _, _ in saved = false; exportError = "" }
    }
    private func save() {
        guard let text = try? rendered.get() else { return }
        let panel = NSSavePanel()
        panel.title = "Save reviewed Roundtable Markdown"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "Roundtable-\(snapshot.id.uuidString.prefix(8)).md"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            exportError = ""; saved = true
        } catch { exportError = "Could not export Markdown: \(error.localizedDescription)" }
    }
}
