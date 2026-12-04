import SwiftUI
import BeanieKitCore

struct AutoTeamControls: View {
    @ObservedObject var library: RoundtableLibrary
    let previewRunning: Bool
    @State private var show = false
    var body: some View {
        Button("Build your Roundtable…") { library.dismissLiveApproval(); show = true }
            .accessibilityIdentifier("team.open")
            .disabled(library.busy || library.liveRunning || previewRunning)
            .sheet(isPresented: $show) { AutoTeamSheet(library: library) }
    }
}

struct AutoTeamSheet: View {
    @ObservedObject var library: RoundtableLibrary
    @State private var catalog = TeamCatalog(models: [], note: "Check model choices to begin. This does not run a model.")
    @State private var checking = false
    @State private var mode = "auto"
    @State private var purpose: String
    @State private var replaceQuestion = false
    private let openSession: () -> Void
    init(library: RoundtableLibrary, initialPurpose: String = "general", openSession: @escaping () -> Void = {}) {
        self.library = library
        self.openSession = openSession
        _purpose = State(initialValue: initialPurpose)
    }
    private func focused(_ value: TeamConfiguration) throws -> TeamConfiguration {
        purpose == "creative" ? try CreativeBrief.applying(to: value) : value
    }
    @State private var providers: Set<TeamProvider> = [.codex]
    @State private var size = 3
    @State private var configuration: TeamConfiguration?
    @State private var limits = LiveLimits()
    @State private var claude = LiveExecutables.discover().claude
    @State private var codex = LiveExecutables.discover().codex
    @State private var message = ""
    @State private var manualProvider = TeamProvider.codex
    @State private var manualModel = ""
    @State private var reviewTask: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss
    private var locked: Bool { checking || library.busy || library.liveRunning }
    private var valid: Bool { configuration.map { (try? $0.validate()) != nil } ?? false }
    private var choicesMatch: Bool { configuration?.members.allSatisfy { member in catalog.models.contains { $0.sameSelection(as: member.model) } } ?? false }
    private var displayedRun: LiveRunResult? {
        if let progress = library.liveProgress, progress.team != nil, progress.sessionID == library.draft.id { return progress }
        return library.draft.liveRuns?.last(where: { $0.team != nil })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Build your Roundtable").font(WorkshopType.title)
            ButlerActivityStrip(context: "team")
            Text("Choose providers in Auto team, or choose every participant in Customize team. One provider can supply different models. No model runs until the exact team is reviewed and approved.").font(WorkshopType.caption)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Purpose", selection: $purpose) {
                        Text("General planning").tag("general")
                        Text("UI + Harri design").tag("creative")
                    }.accessibilityIdentifier("team.purpose")
                    if purpose == "creative" {
                        Text("Art direction · Harri character · native UI · visual critique. These planning lenses share 2–4 participants; the team returns text proposals, not assets or source changes.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                        Text("Current question: " + library.draft.prompt).font(WorkshopType.caption).lineLimit(3).accessibilityIdentifier("team.currentQuestion")
                        Button("Use UI + Harri starter question…") { replaceQuestion = true }.accessibilityIdentifier("team.starter")
                    }
                    Button(checking ? "Checking model choices…" : "Check model choices") {
                        library.dismissLiveApproval(); checking = true
                        Task { catalog = await TeamCatalog.load(); checking = false }
                    }.accessibilityIdentifier("team.check")
                    Text(catalog.note).font(WorkshopType.caption).foregroundStyle(BKColor.ink2).accessibilityIdentifier("team.catalogNote")
                    Picker("Team creation", selection: $mode) {
                        Text("Auto team").tag("auto"); Text("Customize team").tag("custom")
                    }.pickerStyle(.segmented).accessibilityIdentifier("team.mode")
                    if mode == "auto" {
                        HStack {
                            ForEach(TeamProvider.allCases, id: \.self) { provider in
                                Toggle(provider.title, isOn: Binding(get: { providers.contains(provider) }, set: {
                                    if $0 { providers.insert(provider) } else { providers.remove(provider) }
                                })).accessibilityIdentifier("team.provider.\(provider.rawValue)")
                            }
                        }
                        Stepper("Participants: \(size)", value: $size, in: 2...4).accessibilityIdentifier("team.size")
                        Button("Create Auto team") {
                            do { configuration = try focused(TeamConfiguration.auto(providers: providers, catalog: catalog.models, size: size, peerDiscussion: true)); message = "Team assembled; review or customize before running." }
                            catch { message = error.localizedDescription }
                        }.accessibilityIdentifier("team.auto").disabled(catalog.models.isEmpty)
                    }
                    if let configuration {
                        Text("\(configuration.members.count) participants · \(configuration.distinctModelCount) distinct requested models · \(configuration.callCount) planned turns").font(WorkshopType.heading).accessibilityIdentifier("team.summary")
                        if configuration.distinctModelCount < configuration.members.count {
                            Text("A model is reused for independent roles. These are not different models. Install/add more choices or reduce team size to increase model diversity.").font(WorkshopType.caption).foregroundStyle(BKColor.state(.needsYou)).accessibilityIdentifier("team.reuse")
                        }
                        Toggle("Let participants respond to each other", isOn: Binding(get: { self.configuration?.discusses == true }, set: { self.configuration?.peerDiscussion = $0 ? true : nil }))
                            .accessibilityIdentifier("team.discussion")
                        Text(configuration.discusses ? "Independent ideas → one reply each → critique → decision. No endless debate." : "Independent ideas → critique → decision. Enable peer replies for a discussion round.")
                            .font(WorkshopType.caption).accessibilityIdentifier("team.sequence")
                        ForEach(configuration.members.indices, id: \.self) { index in memberRow(index) }
                        if mode == "custom" {
                            Button("Add participant") {
                                guard let model = catalog.models.first, var value = self.configuration, value.members.count < 4 else { return }
                                value.members.append(TeamMember(model: model, focus: "An independent alternative and its risks")); self.configuration = value
                            }.accessibilityIdentifier("team.add").disabled(configuration.members.count >= 4 || catalog.models.isEmpty)
                            memberPicker("Reviewer", selection: Binding(get: { self.configuration!.reviewer }, set: { self.configuration?.reviewer = $0 }), id: "team.reviewer")
                            memberPicker("Summarizer", selection: Binding(get: { self.configuration!.summarizer }, set: { self.configuration?.summarizer = $0 }), id: "team.summarizer")
                        }
                    } else if mode == "custom" {
                        Button("Start custom team") {
                            if let first = catalog.models.first {
                                let members = [TeamMember(model: first, focus: "Product usefulness"), TeamMember(model: catalog.models.dropFirst().first ?? first, focus: "Engineering reliability")]
                                configuration = try? focused(TeamConfiguration(members: members, reviewer: members[1].id, summarizer: members[0].id, peerDiscussion: true))
                            }
                        }.accessibilityIdentifier("team.startCustom").disabled(catalog.models.isEmpty)
                    }
                    DisclosureGroup("Add a cloud model identifier") {
                        Text("For an identifier your existing CLI supports. Adding it does not verify account access. API keys, remote providers, generic aliases and credit-only Claude families are not accepted.").font(WorkshopType.caption)
                        Picker("Provider", selection: $manualProvider) { Text("Codex").tag(TeamProvider.codex); Text("Claude").tag(TeamProvider.claude) }
                        TextField("Exact model identifier", text: $manualModel).workshopField()
                        Button("Add model choice") {
                            let model = TeamModel(provider: manualProvider, model: manualModel, source: "Owner-added identifier; CLI/account access unverified")
                            do { try model.validate(); if !catalog.models.contains(where: { $0.id == model.id }) { catalog.models.append(model) }; message = "Model choice added; access remains unverified." }
                            catch { message = error.localizedDescription }
                        }
                    }.padding(.leading,24)
                    GroupBox("Run limits and existing logins") {
                        TextField("Claude CLI", text: $claude).workshopField().accessibilityIdentifier("team.claude")
                        TextField("Codex CLI", text: $codex).workshopField().accessibilityIdentifier("team.codex")
                        Stepper("Stop before the next turn at \(limits.tokenStop) reported tokens", value: $limits.tokenStop, in: 1000...200_000, step: 1000)
                        Stepper("Per-turn timeout: \(limits.perCallSeconds)s", value: $limits.perCallSeconds, in: 15...60, step: 15).accessibilityIdentifier("team.perCallSeconds")
                        Stepper("Session timeout: \(limits.totalSeconds)s", value: $limits.totalSeconds, in: 30...240, step: 30).accessibilityIdentifier("team.totalSeconds")
                    }.padding(.leading,24)
                    Text("Independent proposals share no peer replies. With peer discussion enabled, every participant receives the preceding replies, including across cloud/local providers. Review and summary also receive preceding replies. Only the question/focus and these peer replies are sent. The question includes any project memory you selected when creating it; other notes, session briefs, old runs and files are excluded. Cloud questions must fit 8 KB. Local compiled inputs must fit 4096 bytes; oversized context stops instead of truncating. Cloud replies are bounded after receipt, not by a hard output-token limit.").font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                    Text("Saving setup or reviewing saves the whole current draft and selected team locally. It grants no model approval. Up to ten runs per session; failed/partial results remain explicit. Cloud access/actual reported model and quota are only established by a real approved turn; no real model was called by checking choices.").font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                    if !message.isEmpty { Text(message).font(WorkshopType.caption).accessibilityIdentifier("team.message") }
                    if !library.error.isEmpty { Text(library.error).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("team.error") }
                }.frame(maxWidth: .infinity, alignment: .leading).disabled(locked)
            }.accessibilityIdentifier("team.contents")
            if let run = displayedRun {
                TeamRunStatusPanel(run: run, running: library.liveRunning, savePending: library.busy,
                    saved: library.isLiveRunSaved(run), cancel: { library.cancelLive() }, showReplies: { dismiss(); openSession() })
            }
            HStack {
                Button("Save team setup") {
                    guard let configuration else { return }; let reviewed = library.draft
                    Task { if await library.saveTeam(configuration, for: reviewed) != nil { message = "Team and session saved locally. No approval saved." } }
                }.disabled(locked || !valid).accessibilityIdentifier("team.save")
                Button("Review team run…") {
                    guard let configuration else { return }
                    var reviewedLimits = limits; reviewedLimits.maxCalls = configuration.callCount
                    let chosenClaude = claude, chosenCodex = codex, choices = catalog.models
                    reviewTask?.cancel()
                    reviewTask = Task { await library.prepareTeam(configuration, catalog: choices, claude: chosenClaude, codex: chosenCodex, limits: reviewedLimits) }
                }.disabled(locked || !valid || !choicesMatch).accessibilityIdentifier("team.review")
                Spacer()
                Button("Close team builder") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("team.close")
            }
        }.padding(24).frame(width: 850, height: 700)
            .onAppear {
                if let saved = library.draft.teamConfiguration {
                    if let creative = try? CreativeBrief.applying(to: saved), creative.members.map(\.focus) == saved.members.map(\.focus) { purpose = "creative" }
                    configuration = try? focused(saved); mode = "custom"
                }
            }
            .confirmationDialog("Replace this session's planning question with the UI + Harri starter? Other session content stays in the draft. Saving or running still requires its own action.", isPresented: $replaceQuestion, titleVisibility: .visible) {
                Button("Replace planning question") {
                    library.editInputs(prompt: CreativeBrief.question, mode: library.draft.mode, objective: "plan")
                }
                Button("Cancel", role: .cancel) { }
            }
            .onChange(of: purpose) {
                library.dismissLiveApproval()
                if purpose == "creative", let value = configuration { configuration = try? CreativeBrief.applying(to: value) }
                else if configuration != nil { message = "Existing models and focuses kept. Create a new Auto team or customize a focus to change them." }
            }
            .onChange(of: configuration) { library.dismissLiveApproval() }
            .onChange(of: providers) { library.dismissLiveApproval(); if mode == "auto" { configuration = nil } }
            .onChange(of: size) { library.dismissLiveApproval(); if mode == "auto" { configuration = nil } }
            .onChange(of: mode) { library.dismissLiveApproval(); if mode == "auto" { configuration = nil } }
            .onChange(of: limits) { library.dismissLiveApproval() }
            .onChange(of: claude) { library.dismissLiveApproval() }
            .onChange(of: codex) { library.dismissLiveApproval() }
            .onDisappear { reviewTask?.cancel(); library.dismissLiveApproval() }
            .sheet(item: Binding(get: { library.pendingLivePlan?.team != nil ? library.pendingLivePlan : nil }, set: { if $0 == nil { library.dismissLiveApproval() } })) { plan in
                TeamApprovalSheet(plan: plan, library: library)
            }
    }
    @ViewBuilder private func memberRow(_ index: Int) -> some View {
        if let value = configuration, value.members.indices.contains(index) {
            GroupBox("Participant \(index + 1)") {
                VStack(alignment: .leading) {
                    if mode == "custom" {
                        Picker("Model", selection: Binding(get: { configuration!.members[index].model.choiceID }, set: { id in
                            if let model = catalog.models.first(where: { $0.choiceID == id }) { configuration?.members[index].model = model }
                        })) {
                            // Preserve a saved choice visibly until metadata is checked; Review stays disabled.
                            if !catalog.models.contains(where: { $0.sameSelection(as: value.members[index].model) }) { Text(value.members[index].model.id + " · recheck required").tag(value.members[index].model.choiceID) }
                            ForEach(catalog.models) { Text($0.provider.title + " · " + $0.model).tag($0.choiceID) }
                        }.accessibilityIdentifier("team.model.\(index)")
                        TextField("Planning focus", text: Binding(get: { configuration!.members[index].focus }, set: { configuration?.members[index].focus = $0 }))
                            .workshopField().accessibilityIdentifier("team.focus.\(index)")
                        Button("Remove participant \(index + 1)") {
                            guard var config = configuration, config.members.count > 2 else { return }
                            let removed = config.members.remove(at: index)
                            if config.reviewer == removed.id { config.reviewer = config.members.last!.id }
                            if config.summarizer == removed.id { config.summarizer = config.members.first!.id }
                            configuration = config
                        }.disabled(value.members.count <= 2)
                    } else {
                        Text(value.members[index].model.provider.title + " · " + value.members[index].model.model).accessibilityIdentifier("team.member.\(index)")
                        Text(value.members[index].focus).font(WorkshopType.caption)
                    }
                    Text(value.members[index].model.source).font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    @ViewBuilder private func memberPicker(_ title: String, selection: Binding<UUID>, id: String) -> some View {
        if let configuration {
            Picker(title, selection: selection) {
                ForEach(Array(configuration.members.enumerated()), id: \.element.id) { index, member in
                    Text("\(index + 1) · \(member.model.provider.title) · \(member.model.model)").tag(member.id)
                }
            }.accessibilityIdentifier(id)
        }
    }
}

private struct TeamRunStatusPanel: View {
    let run: LiveRunResult
    let running: Bool
    let savePending: Bool
    let saved: Bool
    let cancel: () -> Void
    let showReplies: () -> Void
    private var presentation: TeamRunPresentation { TeamRunPresentation(run) }
    private var accent: Color { presentation.isComplete ? WorkshopTheme.teal : running ? WorkshopTheme.brass : BKColor.state(.needsYou) }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(presentation.title).font(WorkshopType.heading).foregroundStyle(accent).accessibilityIdentifier("team.outcomeTitle")
                Spacer()
                Text(run.state).font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary)
            }
            HStack(spacing: 4) {
                ForEach(presentation.steps, id: \.number) { step in
                    Text(String(step.number)).font(WorkshopType.micro).frame(maxWidth: .infinity).padding(.vertical, 4)
                        .foregroundStyle(step.state == .reply ? WorkshopTheme.canvas : WorkshopTheme.ink)
                        .background(step.state == .reply ? WorkshopTheme.teal : step.state == .working ? WorkshopTheme.action : WorkshopTheme.raised)
                        .overlay { Rectangle().stroke(step.state == .stopped ? BKColor.state(.needsYou) : Color.clear, lineWidth: 2) }
                        .accessibilityLabel(step.label).accessibilityIdentifier("team.step.\(step.number)").help(step.label)
                }
            }
            Text("Last team run: \(run.state) · " + presentation.counts).font(WorkshopType.caption)
                .accessibilityIdentifier(running ? "team.progress" : "team.resultState")
            Text(presentation.usage).font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("team.outcomeUsage")
            if let turn = presentation.currentTurn { Text(turn).font(WorkshopType.micro).accessibilityIdentifier("team.outcomeTurn") }
            if let error = run.error, !error.isEmpty {
                ScrollView { Text(error).font(WorkshopType.caption).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("team.outcomeReason") }
                    .frame(maxHeight: 64).accessibilityIdentifier("team.outcomeDetails")
            }
            HStack {
                Text(running ? "Closing leaves this run active." : saved ? "Saved locally. Another run needs a fresh review." : savePending ? "Saving result…" : "Result is not saved. Save before quitting.")
                    .font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("team.outcomePersistence")
                Spacer()
                if running { Button("Cancel team run", action: cancel).accessibilityIdentifier("team.cancelRun") }
                else { Button("View replies in session", action: showReplies).accessibilityIdentifier("team.viewReplies") }
            }
        }.padding(12).background(PixelPanelShape().fill(WorkshopTheme.surface))
            .overlay { PixelPanelShape().stroke(accent.opacity(0.5), lineWidth: 1).allowsHitTesting(false) }
    }
}

struct TeamApprovalSheet: View {
    let plan: LivePlan
    @ObservedObject var library: RoundtableLibrary
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Approve this exact team").font(WorkshopType.title)
            ButlerActivityStrip(context: "teamApproval")
            Text("\(plan.limits.maxCalls) planned model turns · \(plan.limits.perCallSeconds)s per turn including checks · \(plan.limits.totalSeconds)s total · stop before next turn at \(plan.limits.tokenStop) reported tokens. Current turns can exceed the token threshold; unknown usage stops later turns. Time limits include Mac sleep; valid late replies are retained and the session stops.").font(WorkshopType.caption).accessibilityIdentifier("team.reviewLimits")
            Text(plan.team?.discusses == true ? "Peer discussion ON: each participant gets one response turn after the independent proposals. Earlier proposals and responses are sent to the next selected model, including across cloud/local providers; the reviewer and summarizer receive the full preceding discussion." : "Peer discussion OFF: proposals start independently; only the reviewer and summarizer receive peer replies, including across cloud/local providers.").font(WorkshopType.caption).accessibilityIdentifier("team.reviewSharing")
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("The exact question below includes any project context selected for this session. It will be shared with the models listed here only if you approve once.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("team.reviewContextNotice")
                    Text(verbatim: plan.question).textSelection(.enabled).accessibilityIdentifier("team.reviewQuestion")
                    if let team = plan.team {
                        Text("\(team.distinctModelCount) distinct requested models; repeated models remain the same model.").font(WorkshopType.heading)
                        ForEach(0..<team.callCount, id: \.self) { index in
                            let member = team.member(at: index)
                            Text("\(index + 1). \(team.role(at: index)) · \(member.model.provider.title) · \(member.model.model)\n\(index < team.members.count ? member.focus : "Uses the earlier replies from this run")")
                                .accessibilityIdentifier("team.reviewTurn.\(index)")
                            if let digest = member.model.digest, let bytes = member.model.bytes {
                                Text("Installed local weights: \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) · SHA-256: \(digest)")
                                    .font(WorkshopType.caption).textSelection(.enabled).accessibilityIdentifier("team.reviewLocal.\(index)")
                            }
                        }
                    }
                    Text("Notes, session briefs, files and old history are excluded. No tools, downloads, global changes, API keys or automatic provider/model fallback. Only existing subscription/local routes are used. Cloud catalogue entries do not prove account access. Actual reported models may be unknown; unavailable models stop the run. Local output requests are capped at 256 tokens; capped output stops later phases. Local context overflow stops without truncation.").font(WorkshopType.caption)
                    Text("This approval is one-use, including failure/cancellation. Reviewing saves the draft/setup; terminal replies save with the session. A failed save keeps the draft in memory; save before quitting. Closing the builder after approval leaves the run active; Cancel stops further turns.").font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Cancel") { library.dismissLiveApproval() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("team.cancelApproval")
                Spacer()
                Button("Approve and run team") { library.approveLive(plan) }.workshopPrimary().accessibilityIdentifier("team.approve")
            }
        }.padding(24).frame(width: 720, height: 600)
    }
}
