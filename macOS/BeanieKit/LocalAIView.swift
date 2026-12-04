import SwiftUI
import BeanieKitCore

struct LocalAIControls: View {
    @ObservedObject var library: RoundtableLibrary
    let previewRunning: Bool
    @State private var snapshot: RoundtableSession?
    @State private var history: RoundtableSession?
    var body: some View {
        HStack {
        Button("Local AI readiness…") {
            library.dismissLiveApproval(); snapshot = library.draft
        }.accessibilityIdentifier("local.open").disabled(library.busy || library.liveRunning || previewRunning)
            .sheet(item: $snapshot) { session in LocalAIReadinessSheet(library: library, snapshot: session) }
            Button("Saved local replies…") {
                Task { history = await library.localReplySnapshot() }
            }.accessibilityIdentifier("local.history.open").disabled(library.busy || library.liveRunning || previewRunning)
                .sheet(item: $history) { session in SavedLocalRepliesSheet(snapshot: session) }
        }
    }
}

struct LocalAIReadinessSheet: View {
    @EnvironmentObject private var reactor: ButlerReactor
    @ObservedObject var library: RoundtableLibrary
    @State private var snapshot: RoundtableSession
    @State private var brief: String
    @State private var includeBrief = false
    @State private var editBrief = false
    @State private var briefStatus = ""
    @State private var replyStatus = ""
    @StateObject private var local = LocalAIController()
    @State private var selected = ""
    @Environment(\.dismiss) private var dismiss
    private var butlerState: ButlerSignal {
        if local.pending != nil { return .init(.waiting,"Local model trial") }
        if local.running { return .init(.working,"Local model trial") }
        if local.busy { return .init(.checking,"Local model metadata") }
        if !local.error.isEmpty { return .init(local.error.hasPrefix("Cancelled") ? .cancelled : .error,"Local model trial",event:local.error) }
        if let reply = local.completedReply {
            return .init(local.reply?.outputLimitReached == true ? .error : .success,
                         local.reply?.outputLimitReached == true ? "Local reply capped · inspect partial output" : "Local model reply · save separately", event:reply.id.uuidString)
        }
        return .idle
    }
    private var model: LocalModel? { local.readiness.models.first { $0.name == selected } }
    private var validInputs: Bool {
        !snapshot.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        snapshot.prompt.utf8.count + (includeBrief ? brief.utf8.count : 0) <= 4096 &&
        (!includeBrief || (brief.utf8.count <= 2048 && !brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
    }
    init(library: RoundtableLibrary, snapshot: RoundtableSession) {
        self.library = library
        _snapshot = State(initialValue: snapshot)
        _brief = State(initialValue: snapshot.localPlanningBrief ?? "")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Local AI readiness").font(WorkshopType.title)
            ButlerActivityStrip(context: "local")
            Text("Checks read local model metadata only. No installations, downloads, server starts, login changes or model generation during a check.")
                .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
            HStack {
                Button("Check local services") { Task { await local.check(); selected = "" } }
                    .accessibilityIdentifier("local.check").disabled(local.busy || local.running)
                if local.busy { WorkshopSpinner() }
                Spacer()
                Text("Mac memory: \(ByteCountFormatter.string(fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory), countStyle: .memory))")
                    .font(WorkshopType.caption)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Ollama · 127.0.0.1:11434").font(WorkshopType.heading)
                    Text(local.readiness.ollama).accessibilityIdentifier("local.ollama")
                    Text("App in Applications: \(FileManager.default.fileExists(atPath: "/Applications/Ollama.app") ? "present" : "not found") · app presence does not mean a running server.").font(WorkshopType.caption)
                    Text(local.readiness.cloudDisabled ? "Server reports cloud disabled." : "Local-only mode not confirmed; generation is blocked.")
                        .accessibilityIdentifier("local.cloud").font(WorkshopType.caption)
                    Text(local.readiness.loadedKnown ? "Loaded in memory: \(local.readiness.loaded.isEmpty ? "none" : local.readiness.loaded.joined(separator: ", "))" : "Loaded models: unknown")
                        .accessibilityIdentifier("local.loaded").font(WorkshopType.caption)
                    if local.readiness.models.isEmpty { Text("No installed Ollama models detected.").accessibilityIdentifier("local.empty") }
                    ForEach(local.readiness.models) { model in
                        Text("\(model.name) · \(ByteCountFormatter.string(fromByteCount: model.bytes, countStyle: .file)) · \(model.localWeights ? "local GGUF metadata" : "remote or unverified; blocked")")
                            .font(WorkshopType.caption).textSelection(.enabled)
                    }
                    Divider()
                    Text("LM Studio · 127.0.0.1:1234").font(WorkshopType.heading)
                    Text(local.readiness.studio).accessibilityIdentifier("local.studio")
                    Text("App in Applications: \(FileManager.default.fileExists(atPath: "/Applications/LM Studio.app") ? "present" : "not found") · metadata detection only; no generation adapter yet.").font(WorkshopType.caption)
                    ForEach(local.readiness.studioModels, id: \.self) { Text($0).font(WorkshopType.caption) }
                    Text("Standalone MLX and other custom servers are not probed. Trials require installed local weights. Speed and memory use vary by model; installed or loaded status does not establish answer quality.")
                        .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                    Divider()
                    Text("One local planning trial").font(WorkshopType.heading)
                    Text("The trial uses this sheet's frozen question and a project brief only if you choose to include it. Notes, decisions, files and prior replies are excluded. A reply stays temporary until you explicitly save it with this session; closing discards unsaved replies.")
                        .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                    Button(editBrief ? "Hide project brief" : "Edit project brief…") { editBrief.toggle() }
                        .accessibilityIdentifier("local.briefEdit")
                    if editBrief {
                        Text("Current capabilities, remaining work and constraints — owner-provided, not independently verified.").font(WorkshopType.caption)
                        TextEditor(text: $brief).font(WorkshopType.body).frame(height: 130)
                            .accessibilityLabel("Project brief").accessibilityIdentifier("local.brief")
                        HStack {
                            Text("\(brief.utf8.count)/2048 UTF-8 bytes").font(WorkshopType.caption)
                            Spacer()
                            Button("Use BeanieKit starter") { brief = LocalPlanningBrief.beanieKitStarter }
                                .accessibilityIdentifier("local.briefStarter")
                        }
                        Text("Save brief and session saves this exact draft, including its question and notes, locally. Saving does not authorize sending the brief; the inclusion choice resets when you reopen this window. Unsaved brief edits are discarded on close.").font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                        Button("Save brief and session") {
                            local.dismissApproval()
                            let submittedBrief = brief, reviewed = snapshot
                            Task {
                                if let saved = await library.saveLocalBrief(submittedBrief, for: reviewed) {
                                    snapshot = saved
                                    briefStatus = brief == submittedBrief ? "Brief and session saved locally." : "Reviewed brief saved; newer brief edits are not saved."
                                } else { briefStatus = library.error }
                            }
                        }.accessibilityIdentifier("local.briefSave").disabled(brief.utf8.count > 2048)
                        if !briefStatus.isEmpty { Text(briefStatus).font(WorkshopType.caption).accessibilityIdentifier("local.briefStatus") }
                    }
                    Toggle("Include project brief in this trial", isOn: $includeBrief)
                        .accessibilityIdentifier("local.includeBrief")
                    Text(includeBrief ? "The exact brief will appear in approval. Question plus brief: \(snapshot.prompt.utf8.count + brief.utf8.count)/4096 UTF-8 bytes." : "No project brief will be sent, even if one is saved.")
                        .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                    Picker("Installed local model", selection: $selected) {
                        Text("Choose after checking readiness").tag("")
                        ForEach(local.readiness.models.filter(\.localWeights)) { Text($0.name).tag($0.name) }
                    }.disabled(local.busy || local.running).accessibilityIdentifier("local.model")
                    if (snapshot.localReplies?.count ?? 0) >= 10 {
                        Text("This session has ten saved local replies. Start a new session before a trial if you want to save more.").font(WorkshopType.caption).foregroundStyle(BKColor.state(.needsYou))
                    }
                    Button("Review local trial…") {
                        let reviewed = snapshot, submittedBrief = includeBrief ? brief : ""
                        if let model { Task { await local.review(session: reviewed, model: model, brief: submittedBrief) } }
                    }.accessibilityIdentifier("local.review")
                        .disabled(model == nil || !local.readiness.cloudDisabled || local.busy || local.running || !validInputs)
                    if !validInputs { Text("Use a nonempty question; an included brief must be nonempty, at most 2048 bytes, and fit the combined 4096-byte limit.").font(WorkshopType.caption).foregroundStyle(BKColor.state(.needsYou)) }
                    if let reply = local.reply {
                        Text(snapshot.localReplies?.contains(where: { $0.id == local.completedReply?.id }) == true ? "Local trial reply · saved" : "Local trial reply · not saved").font(WorkshopType.heading)
                        if reply.outputLimitReached {
                            Text("Output limit reached — this reply may be incomplete.").foregroundStyle(BKColor.state(.needsYou)).accessibilityIdentifier("local.limitReached")
                        }
                        Text("\(reply.model) · input tokens: \(reply.promptTokens.map(String.init) ?? "unknown") · output: \(reply.outputTokens.map(String.init) ?? "unknown") · \(reply.elapsedSeconds, specifier: "%.1f")s")
                            .font(WorkshopType.caption).accessibilityIdentifier("local.replyUsage")
                        Text(verbatim: reply.text).textSelection(.enabled).accessibilityIdentifier("local.reply")
                        if let used = local.replyPlan {
                            DisclosureGroup("Inputs used for this reply") {
                                Text(verbatim: used.question).textSelection(.enabled)
                                Text(used.brief.isEmpty ? "No project brief included." : "Owner-provided project brief (unverified):")
                                if !used.brief.isEmpty { Text(verbatim: used.brief).textSelection(.enabled) }
                            }.font(WorkshopType.caption)
                        }
                        if let record = local.completedReply {
                            Text("Save reply and session saves this whole draft, including question and notes, with the reply's original inputs. Unsaved brief-editor changes are not saved as the session brief. Saving grants no permission to run again.").font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                            Button("Save reply and session") {
                                local.dismissApproval()
                                let reviewed = snapshot
                                Task {
                                    if let saved = await library.saveLocalReply(record, for: reviewed) {
                                        snapshot = saved; replyStatus = "Reply and session saved locally."
                                    } else { replyStatus = library.error }
                                }
                            }.accessibilityIdentifier("local.saveReply")
                                .disabled(snapshot.localReplies?.contains(where: { $0.id == record.id }) == true)
                            if !replyStatus.isEmpty { Text(replyStatus).font(WorkshopType.caption).accessibilityIdentifier("local.replySaveStatus") }
                        }
                    }
                    if !local.error.isEmpty { Text(local.error).foregroundStyle(BKColor.state(.failed)).textSelection(.enabled).accessibilityIdentifier("local.error") }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.accessibilityIdentifier("local.contents").disabled(local.running || local.busy || library.busy)
            HStack {
                if local.running {
                    WorkshopSpinner()
                    Button("Cancel local trial") { local.cancel() }.accessibilityIdentifier("local.cancelRun")
                }
                Spacer()
                Button("Close local AI") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("local.close")
            }
        }.padding(24).frame(width: 760, height: 650)
            .onDisappear { local.cancel() }
            .butlerSignal("local", butlerState)
            .onReceive(local.$running) { if $0 { reactor.update(source: "local", signal: .init(.working,"Local model trial")) } }
            .onChange(of: brief) { local.dismissApproval(); briefStatus = "" }
            .onChange(of: includeBrief) { local.dismissApproval() }
            .onChange(of: selected) { local.dismissApproval() }
            .onChange(of: local.completedReply?.id) { replyStatus = "" }
            .sheet(item: Binding(get: { local.pending }, set: { if $0 == nil { local.dismissApproval() } })) { plan in
                VStack(alignment: .leading, spacing: 14) {
                    Text("Approve one local trial").font(WorkshopType.title)
                    ButlerActivityStrip(context: "localApproval")
                    Text("Model: \(plan.model.name)\nDigest: \(plan.model.digest)").font(WorkshopType.caption).textSelection(.enabled).accessibilityIdentifier("local.reviewModel")
                    Text("One local request · 256 output-token request limit · 2048-token context · 60s generation timeout. Local verification may take another 12s. Model loading uses Mac memory; requested keep-alive is 30s. Cancellation may not stop server-side computation.")
                        .font(WorkshopType.caption).accessibilityIdentifier("local.reviewLimits")
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Question").font(WorkshopType.heading)
                            Text(verbatim: plan.question).textSelection(.enabled).accessibilityIdentifier("local.reviewQuestion")
                            Text(plan.brief.isEmpty ? "No project brief included." : "Project brief included — unverified owner context").font(WorkshopType.heading)
                            Text(verbatim: plan.brief).textSelection(.enabled).accessibilityIdentifier("local.reviewBrief")
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text("Only this question, the brief shown here (if included), and fixed instructions are sent to 127.0.0.1. No tools, cloud fallback, API keys, downloads or settings changes. Approval is consumed on failure/cancellation. Replies remain unverified proposals.").font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                    HStack {
                        Button("Cancel") { local.dismissApproval() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("local.cancelApproval")
                        Spacer()
                        Button("Approve local trial") { local.approve(plan) }.workshopPrimary().accessibilityIdentifier("local.approve")
                    }
                }.padding(24).frame(width: 660, height: 540)
            }
    }
}
