import SwiftUI
import BeanieKitCore

struct HelpNavigation: Equatable {
    let action: GuardianAction
    let nonce = UUID()
}

private enum Console {
    static let background = WorkshopTheme.canvas
    static let panel = WorkshopTheme.surface
    static let ink = WorkshopTheme.ink
    static let accent = WorkshopTheme.teal
}

struct GuardianWorkspaceView: View {
    /// Settings › Developer switch. The generated-sample lab and diagnostics are developer tools, so
    /// they stay out of the way of the real cleanup unless switched on or opened from help.
    static let developerToolsKey = "bk.guardianDeveloperTools"
    @ObservedObject var lab: GuardianLab
    @ObservedObject var plans: GuardianPlanLibrary
    let target: HelpNavigation?
    private enum Tab { case cleanup, archive, lab }
    @Environment(\.bkHosted) private var hosted
    @State private var tab = Tab.cleanup
    @State private var diagnostics = false
    @State private var revealed = false
    @AppStorage(GuardianWorkspaceView.developerToolsKey) private var developerTools = false
    private var showTools: Bool { developerTools || revealed }
    var body: some View {
        VStack(spacing: 0) {
            if hosted {
                // The Workbench header with its switch; the classic shell keeps the system control its suites click by name.
                BKPageHeader(title: "Guardian") {
                    BKSegmentedSwitch(label: "Guardian workspace",
                                      options: [(Tab.cleanup, "Storage review"), (Tab.archive, "Archive plans")] + (showTools ? [(Tab.lab, "Sample lab")] : []),
                                      selection: $tab,
                                      identifiers: [.cleanup: "guardian.tab.review", .archive: "guardian.tab.archive", .lab: "guardian.tab.lab"]).fixedSize()
                    if showTools {
                        Button("Diagnostics…") { diagnostics = true }.bkKey(.small).fixedSize().accessibilityIdentifier("guardian.diagnostics")
                    }
                }
            } else {
                HStack {
                    Picker("Guardian workspace", selection: $tab) {
                        Text("Storage review").tag(Tab.cleanup)
                        Text("Archive plans").tag(Tab.archive)
                        if showTools { Text("Sample lab").tag(Tab.lab) }
                    }.pickerStyle(.segmented).fixedSize()
                    Spacer(minLength: 0)
                    if showTools {
                        Button("Diagnostics…") { diagnostics = true }.accessibilityIdentifier("guardian.diagnostics")
                    }
                }.padding(.horizontal, 14).padding(.vertical, 14)
            }
            switch tab {
            case .cleanup: StorageReviewView(plans: plans)
            case .archive: GuardianView(library: plans)
            case .lab: GuardianLabView(lab: lab, target: target)
            }
        }
        .onChange(of: target) { _, value in follow(value) }
        .onChange(of: developerTools) { _, on in if !on && !revealed && tab == .lab { tab = .cleanup } }
        .onAppear { follow(target) }
        .sheet(isPresented: $diagnostics) {
            VStack { HStack { Spacer(); Button("Close") { diagnostics = false }.keyboardShortcut(.cancelAction) }.padding(); WorkshopView(lab: lab) { diagnostics = false; tab = .lab } }.frame(width: 760, height: 520)
        }
    }
    private func follow(_ target: HelpNavigation?) {
        guard let target else { return }
        revealed = true
        if target.action == .diagnostics { diagnostics = true }
        else { tab = .lab }
    }
}

struct GuardianLabView: View {
    @ObservedObject var lab: GuardianLab
    let target: HelpNavigation?
    @State private var scenario: GuardianJob.Scenario = .healthy
    @State private var approval: GuardianJob?
    @FocusState private var focus: GuardianAction?
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("GUARDIAN // SAMPLE LAB").font(WorkshopType.label)
                            Text("A small, real copy and recovery check using generated sample files.")
                        }
                        Spacer()
                        Label("LOCAL ONLY", systemImage: "internaldrive").font(WorkshopType.label).foregroundStyle(Console.accent)
                    }
                    Text("Originals stay. No personal folders, server, model calls or removal actions.")
                        .fixedSize(horizontal: false, vertical: true)
                    card("01 / PREPARE") {
                        Picker("Sample scenario", selection: $scenario) {
                            Text("Healthy sample").tag(GuardianJob.Scenario.healthy)
                            Text("Deliberately damaged archive").tag(GuardianJob.Scenario.damaged)
                        }.accessibilityIdentifier("guardian.scenario")
                        Button("Prepare sample plan") { lab.prepare(scenario) }
                            .accessibilityIdentifier("guardian.prepare").disabled(!lab.canPrepare)
                        Text("Creates 3 small synthetic source files and empty archive/recovery folders inside this workspace. Up to 20 sample jobs; artifacts are retained.").font(WorkshopType.caption)
                    }
                    if !lab.jobs.isEmpty {
                        Picker("Saved sample job", selection: $lab.selectedID) {
                            ForEach(lab.jobs) { job in Text("\(job.shortID) · \(job.scenario.rawValue) · \(job.execution.rawValue)").tag(Optional(job.id)) }
                        }.disabled(lab.busy).accessibilityIdentifier("guardian.history")
                    }
                    if let job = lab.current {
                        card("02 / SAVED JOB \(job.shortID)") {
                            Text(job.statusText).textSelection(.enabled).accessibilityIdentifier("guardian.status")
                            Text("Last phase: \(job.phase.rawValue) · revision \(job.revision)").font(WorkshopType.caption)
                            if !job.issue.isEmpty { Text(job.issue).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("guardian.issue") }
                            if job.execution == .awaitingApproval {
                                Button("Review sample plan…") { approval = job }
                                    .focused($focus, equals: .reviewSample).accessibilityIdentifier("guardian.review")
                                    .disabled(lab.busy || lab.unsaved)
                            }
                            if job.canReconcile {
                                Button("Reconcile existing evidence (read only)") { lab.reconcile(id: job.id, revision: job.revision) }
                                    .disabled(lab.busy || lab.unsaved).accessibilityIdentifier("guardian.reconcile")
                            }
                            if job.canAccept {
                                Button("Mark sample result reviewed") { lab.accept(id: job.id, revision: job.revision) }
                                    .disabled(lab.busy || lab.unsaved).accessibilityIdentifier("guardian.accept")
                            }
                            if lab.busy { HStack { WorkshopSpinner(); Button("Cancel sample work") { lab.cancel() }.accessibilityIdentifier("guardian.cancel") } }
                        }.id(GuardianAction.reviewSample)
                        card("03 / EVIDENCE & CLEANUP PROPOSAL") {
                            Text("Original files retained · reclaimed bytes: 0 · removal eligible: 0")
                                .foregroundStyle(Console.accent).accessibilityIdentifier("guardian.zeroRemoval")
                            Text("Local redundancy, retention and grace-window requirements for real cleanup are not established. No removal approval or control is available.")
                            ForEach(job.evidence, id: \.name) { item in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(item.name) · \(item.bytes) bytes")
                                    Text(item.sha256).font(WorkshopType.mono).textSelection(.enabled)
                                }
                            }
                            if job.evidence.isEmpty { Text("No successful verification evidence recorded yet.") }
                            DisclosureGroup("Saved event history") {
                                ForEach(job.events) { event in Text("\(event.sequence). \(event.message)").frame(maxWidth: .infinity, alignment: .leading) }
                            }
                        }.id(GuardianAction.inspectEvidence)
                    } else { Text("Prepare a sample to begin. No archive job has run.").accessibilityIdentifier("guardian.empty") }
                    if !lab.error.isEmpty { Text(lab.error).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("guardian.error") }
                    Button("Reload saved jobs") { Task { await lab.load() } }.disabled(lab.busy)
                }.padding(BKLayout.pageInset).frame(maxWidth: 1000, alignment: .leading).frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("guardian.contents")
            .background(Console.background).foregroundStyle(Console.ink).tint(Console.accent)
            .environment(\.colorScheme, .dark)
            .onChange(of: target) { _, value in
                guard let action = value?.action else { return }
                proxy.scrollTo(action, anchor: .center); focus = action
            }
            .onAppear { if let action = target?.action { proxy.scrollTo(action, anchor: .center); focus = action } }
        }
        .butlerSignal("guardian.review", approval == nil ? .idle : .init(.waiting,"Guardian sample copy/verify/restore"))
            .sheet(item: $approval) { snapshot in
            VStack(alignment: .leading, spacing: 16) {
                Text("Approve one sample run").font(WorkshopType.title)
                Text("\(snapshot.shortID) · \(snapshot.scenario == .healthy ? "Healthy sample" : "Deliberately damaged archive test")")
                Text("Copy the three generated samples to this job’s archive folder, check SHA-256 hashes, then restore into a separate recovery folder and check again. No existing files are overwritten. Originals and partial evidence stay.")
                ForEach(snapshot.plannedFiles, id: \.name) { item in Text("\(item.name) · \(item.bytes) bytes").font(WorkshopType.mono) }
                Text("Plan SHA-256: \(snapshot.planHash)").font(WorkshopType.mono).textSelection(.enabled)
                DisclosureGroup("Exact frozen plan") { ScrollView { Text(snapshot.plan).font(WorkshopType.mono).textSelection(.enabled) }.frame(height: 130) }
                Text("Approval covers this job and revision once. Reopening does not authorize a retry. No server, model spending or removal permission.").font(WorkshopType.caption)
                HStack {
                    Button("Cancel") { approval = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Approve sample copy and restore check") {
                        approval = nil; lab.approve(id: snapshot.id, revision: snapshot.revision, hash: snapshot.planHash)
                    }.accessibilityIdentifier("guardian.approve")
                }
            }.padding(24).frame(width: 650)
        }
    }
    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(WorkshopType.label).foregroundStyle(Console.accent)
            content()
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Console.panel).overlay(Rectangle().stroke(Console.accent.opacity(0.5), lineWidth: 1).allowsHitTesting(false))
    }
}

struct WorkshopView: View {
    @ObservedObject var lab: GuardianLab
    let showGuardian: () -> Void
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Heading(title: "Guardian sample diagnostics", subtitle: "Saved test evidence · no automatic repair")
                if let job = lab.current {
                    Text("Guardian job \(job.shortID)").font(WorkshopType.heading)
                    Text(job.statusText).accessibilityIdentifier("workshop.status")
                    Text(job.issue.isEmpty ? "No failure recorded for the selected job." : job.issue).accessibilityIdentifier("workshop.issue")
                    Text("\(job.events.count) saved events · \(job.evidence.count) verified file records · reclaimed bytes: 0")
                    Text("Diagnostic fields are fixed app-authored summaries. Credentials, raw subprocess logs and personal paths are not collected here.")
                    Button("Show this job in Guardian", action: showGuardian).accessibilityIdentifier("workshop.guardian")
                } else { Text("No saved sample job. Prepare one in Guardian to collect real local evidence.") }
                Text("Repair execution, support bundles, staging installers and production migration remain planned.").font(WorkshopType.caption)
            }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
