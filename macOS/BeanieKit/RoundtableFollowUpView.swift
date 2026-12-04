import SwiftUI
import BeanieKitCore

struct FollowUpSourceReview: Identifiable {
    var id: UUID { decisionID }
    let source: RoundtableSession
    let decisionID: UUID
    let replacing: RoundtableSession
    let hasUnsavedEdits: Bool
}
struct RoundtableFollowUpSheet: View {
    @ObservedObject var library: RoundtableLibrary
    let selection: FollowUpSourceReview
    @Environment(\.dismiss) private var dismiss
    @State private var source: RoundtableSession?
    @State private var nextQuestion = ""
    @State private var reviewed: RoundtableFollowUp?
    @State private var discardEdits = false
    @State private var busy = false
    @State private var error = ""
    @State private var notice = ""
    @State private var needsSourceReload = false
    private var selected: RoundtableSession { source ?? selection.source }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WorkshopEyebrow(text: "THE NEXT QUESTION")
            Text("Follow up on your decision").font(WorkshopType.title)
            Text("Review one complete saved choice and its dissent. Creating the follow-up saves a separate session; running its team needs fresh approval.")
                .font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let reference = try? ProjectDecisionReference(session: selected, decisionID: selection.decisionID) {
                        Text(reference.context).font(WorkshopType.caption).textSelection(.enabled).accessibilityIdentifier("followup.source")
                    }
                    Text("Your next question").font(WorkshopType.heading)
                    TextEditor(text: $nextQuestion).font(WorkshopType.body).frame(height: 90).padding(6)
                        .accessibilityIdentifier("followup.question").disabled(busy)
                    Text("\(nextQuestion.utf8.count)/1200 UTF-8 bytes · complete context must also fit the selected models.")
                        .font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary)
                    if let reviewed {
                        Divider()
                        Text("EXACT NEW QUESTION").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.brass)
                        Text(reviewed.question).font(WorkshopType.caption).textSelection(.enabled).accessibilityIdentifier("followup.reviewQuestion")
                        FollowUpSetup(reviewed: reviewed)
                        Text("Current notes, local brief, other decisions, replies and run history are excluded. No run approval is transferred.")
                            .font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                        if selection.hasUnsavedEdits {
                            Toggle("Leave my unsaved current edits behind when opening this follow-up", isOn: $discardEdits)
                                .accessibilityIdentifier("followup.discard").disabled(busy)
                        }
                    }
                }.padding(4)
            }.accessibilityIdentifier("followup.contents")
            if !error.isEmpty { Text(error).font(WorkshopType.caption).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("followup.error") }
            if !notice.isEmpty { Text(notice).font(WorkshopType.caption).foregroundStyle(WorkshopTheme.teal).accessibilityIdentifier("followup.notice") }
            HStack {
                Button("Cancel") { library.dismissLiveApproval(); dismiss() }.keyboardShortcut(.cancelAction).disabled(busy).accessibilityIdentifier("followup.cancel")
                Button("Reload saved source") {
                    reviewed = nil; discardEdits = false; busy = true; needsSourceReload = true; notice = ""
                    Task {
                        if let value = await library.followUpSource(decisionID: selection.decisionID, replacing: selection.replacing) {
                            source = value; needsSourceReload = false; error = ""; notice = "Saved source reloaded. Review the complete question and setup again."
                        } else { error = library.error }
                        busy = false
                    }
                }.disabled(busy).accessibilityIdentifier("followup.reload")
                Spacer()
                if busy { WorkshopSpinner() }
                if let reviewed {
                    Button("Create separate session") {
                        self.reviewed = nil; busy = true; notice = ""
                        Task {
                            let created = await library.createFollowUp(reviewed, replacing: selection.replacing)
                            busy = false
                            if created { dismiss() } else { needsSourceReload = true; error = library.error + " Reload the saved source before another creation review." }
                        }
                    }.workshopPrimary()
                        .disabled(busy || (selection.hasUnsavedEdits && !discardEdits)).accessibilityIdentifier("followup.create")
                } else {
                    Button("Review follow-up…") {
                        do {
                            reviewed = try RoundtableFollowUp(session: selected, decisionID: selection.decisionID, nextQuestion: nextQuestion)
                            discardEdits = false; error = ""; notice = ""
                        } catch { self.error = error.localizedDescription }
                    }.workshopPrimary()
                        .disabled(busy || needsSourceReload || nextQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("followup.review")
                }
            }
        }.padding(24).frame(width: 720, height: 660).font(WorkshopType.body)
            .background(WorkshopTheme.canvas).foregroundStyle(WorkshopTheme.ink).interactiveDismissDisabled(busy)
            .onChange(of: nextQuestion) { reviewed = nil; discardEdits = false; notice = "" }
    }
}
private struct FollowUpSetup: View {
    let reviewed: RoundtableFollowUp
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Saved source setup · \(reviewed.mode.capitalized) · Plan").font(WorkshopType.heading)
            if let team = reviewed.team {
                ForEach(team.members) { member in Text("\(member.model.provider.rawValue) · \(member.model.model) · \(member.focus)") }
                Text("\(team.callCount) calls if later reviewed and approved; readiness is not checked here.")
            } else { Text("No custom team was saved. Choose or review a team separately before a live run.") }
            Text("This is the source session’s saved setup; it may differ from the decision’s original run.")
                .foregroundStyle(WorkshopTheme.secondary)
        }.font(WorkshopType.caption).accessibilityElement(children: .combine).accessibilityIdentifier("followup.setup")
    }
}
struct RoundtableFollowUpOriginSheet: View {
    @ObservedObject var library: RoundtableLibrary
    let origin: RoundtableFollowUp
    let snapshot: RoundtableSession
    let hasUnsavedEdits: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var discardEdits = false
    @State private var busy = false
    @State private var error = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WorkshopEyebrow(text: "FOLLOW-UP ORIGIN")
            Text("The context you chose").font(WorkshopType.title)
            Text("Frozen at creation. The current question and team can be edited independently; this record stays unchanged.")
                .font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(origin.source.context).textSelection(.enabled).accessibilityIdentifier("followup.originContext")
                    Text("INITIAL FOLLOW-UP QUESTION").foregroundStyle(WorkshopTheme.brass)
                    Text(origin.question).textSelection(.enabled).accessibilityIdentifier("followup.initialQuestion")
                    FollowUpSetup(reviewed: origin)
                    Text("Open current source session reads its current saved contents, which may have changed since revision \(origin.source.sessionRevision). This frozen record remains on the follow-up.")
                    if hasUnsavedEdits {
                        Toggle("Leave my unsaved current edits behind when opening the source", isOn: $discardEdits)
                            .accessibilityIdentifier("followup.originDiscard").disabled(busy)
                    }
                }.font(WorkshopType.caption).padding(4)
            }.accessibilityIdentifier("followup.originContents")
            if !error.isEmpty { Text(error).font(WorkshopType.caption).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("followup.originError") }
            HStack {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy).accessibilityIdentifier("followup.originClose")
                Spacer()
                Button("Open current source session") {
                    busy = true
                    Task {
                        let opened = await library.openFollowUpSource(origin, replacing: snapshot)
                        busy = false
                        if opened { dismiss() } else { error = library.error }
                    }
                }.disabled(busy || (hasUnsavedEdits && !discardEdits)).accessibilityIdentifier("followup.originSource")
            }
        }.padding(24).frame(width: 720, height: 660).font(WorkshopType.body)
            .background(WorkshopTheme.canvas).foregroundStyle(WorkshopTheme.ink).interactiveDismissDisabled(busy)
    }
}
