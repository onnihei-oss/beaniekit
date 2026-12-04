import SwiftUI
import BeanieKitCore

struct WorkSourceHandoff: Identifiable {
    let id = UUID()
    let work: ProjectWork
    let destination: SourcePatchDraftSnapshot
}

struct WorkSourceHandoffView: View {
    let item: WorkSourceHandoff
    let use: (ProjectSourceBrief, SourcePatchDraftSnapshot) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var includesReview = false
    @State private var busy = false
    @State private var error = ""
    @State private var operation: Task<Void,Never>?
    private var prepared: ProjectSourceBrief? { try? ProjectSourceBrief(work: item.work, includesReview: includesReview) }
    private var previewText: String? { try? ProjectSourceBrief.previewText(work: item.work, includesReview: includesReview) }
    private var validation: String? {
        do { _ = try ProjectSourceBrief(work: item.work, includesReview: includesReview); return nil }
        catch { return error.localizedDescription }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WorkshopEyebrow(text: "SAVED WORK / SOURCE WORKER TASK")
            Text("Review the source task").font(WorkshopType.title)
            Text("Copies the exact task below into Work. Choose one original source file and approve its full model request separately.").font(WorkshopType.caption)
            Text("One small change to one supported UTF-8 file up to 16 KB. This does not implement the whole project, apply a patch or run generated code.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
            if item.work.currentAssessment != nil {
                Toggle("Include the owner review for these criteria", isOn: $includesReview).disabled(busy).accessibilityIdentifier("work.sourceTaskIncludeReview")
            } else { Text("No current owner review. Earlier reviews remain excluded.").font(WorkshopType.caption) }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let previewText {
                        Text("\(previewText.utf8.count) / 2048 UTF-8 bytes").font(WorkshopType.caption).accessibilityIdentifier("work.sourceTaskSize")
                        Text(previewText).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("work.sourceTaskText")
                    }
                    if let validation { Text(validation).foregroundStyle(BKColor.state(.needsYou)).accessibilityIdentifier("work.sourceTaskValidation") }
                    Text("Excluded: local commentary, original decision/question, earlier reviews, build files and model replies. Criteria are requested checks, not verified results. Recorded owner judgment is historical; no artifact check occurs here.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("work.sourceTaskExclusions")
                    GroupBox("SOURCE WORKER TASK THAT WILL BE REPLACED") {
                        Text(item.destination.brief).textSelection(.enabled).font(WorkshopType.caption).frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("work.sourceTaskPrevious")
                    }
                    GroupBox("FILE SELECTION THAT WILL BE CLEARED") {
                        Text(item.destination.selectedSourceSummary ?? "No file selected.").font(WorkshopType.caption).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("work.sourceTaskPreviousSource")
                    }
                }
            }.accessibilityIdentifier("work.sourceTaskContents")
            Text("The editable task stays in memory until a separately approved source run records it. Quit discards an unrun draft. Existing source and compiler approvals are cleared on replacement; select the original file again. Later work edits do not update this text.").font(WorkshopType.caption).accessibilityIdentifier("work.sourceTaskNotice")
            if !error.isEmpty { Text(error).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("work.sourceTaskError") }
            HStack {
                Button("Cancel", role: .cancel) { operation?.cancel(); dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("work.sourceTaskCancel")
                Spacer()
                if busy { WorkshopSpinner() }
                Button("Replace source task") {
                    guard let prepared, !busy else { return }; busy = true; error = ""
                    operation = Task {
                        defer { busy = false; operation = nil }
                        do { try await use(prepared, item.destination) }
                        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
                    }
                }.workshopPrimary().disabled(busy || prepared == nil).accessibilityIdentifier("work.sourceTaskUse")
            }
        }.padding(24).frame(width: 720, height: 650).interactiveDismissDisabled(busy)
            .onDisappear { operation?.cancel() }
    }
}
