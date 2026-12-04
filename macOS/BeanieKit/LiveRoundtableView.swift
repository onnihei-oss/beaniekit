import SwiftUI
import AppKit
import BeanieKitCore

struct LiveRoundtableControls: View {
    @ObservedObject var library: RoundtableLibrary
    @State private var limits = LiveLimits()
    @State private var showLimits = false
    @State private var claude = LiveExecutables.discover().claude
    @State private var codex = LiveExecutables.discover().codex
    @Environment(\.bkHosted) private var hosted
    var body: some View {
        GroupBox("Fixed council · existing subscriptions") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Two independent proposals → separate critique → decision brief. This pilot uses four fixed roles in either planning mode.")
                    .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                Button(showLimits ? "Hide executables and limits" : "Show executables and limits") { showLimits.toggle() }
                if showLimits {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Claude CLI", text: $claude).workshopField().accessibilityIdentifier("live.claude")
                        Button("Choose Claude CLI…") { if let path = chooseLiveExecutable() { claude = path } }
                        TextField("Codex CLI", text: $codex).workshopField().accessibilityIdentifier("live.codex")
                        Button("Choose Codex CLI…") { if let path = chooseLiveExecutable() { codex = path } }
                        LiveStepper(hosted: hosted, label: "Maximum CLI turns: \(limits.maxCalls)", value: $limits.maxCalls, in: 2...4)
                        LiveStepper(hosted: hosted, label: "Stop before next turn at \(limits.tokenStop.formatted()) reported tokens", value: $limits.tokenStop, in: 1000...200_000, step: 1000)
                        LiveStepper(hosted: hosted, label: "Per-turn timeout: \(limits.perCallSeconds) seconds", value: $limits.perCallSeconds, in: 15...60, step: 15)
                        LiveStepper(hosted: hosted, label: "Session timeout: \(limits.totalSeconds) seconds", value: $limits.totalSeconds, in: 30...240, step: 30)
                    }.padding(.vertical, 8).disabled(library.busy || library.liveRunning)
                }
                Text("No API-key fallback. Uses included subscription allowance; provider quota errors stop the run. Reported tokens are checked after each turn, so the current turn may exceed the threshold. No automatic purchase, top-up or app retry.")
                    .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                HStack {
                    Button("Review live run…") { Task { await library.prepareLive(claude: claude, codex: codex, limits: limits) } }
                        .disabled(library.busy || library.liveRunning).accessibilityIdentifier("live.review")
                    Text("Up to \(limits.maxCalls) CLI turns · \(limits.totalSeconds)s total").font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                    Spacer()
                    if library.liveRunning {
                        WorkshopSpinner()
                        Button("Cancel live run") { library.cancelLive() }.keyboardShortcut(".", modifiers: .command).accessibilityIdentifier("live.cancelRun")
                    }
                }
                if let progress = library.liveProgress, library.liveRunning {
                    Text("\(progress.callsStarted)/\(progress.maxCalls) CLI turns started · \(progress.reportedTokens.formatted()) reported tokens\(progress.usageUnknown ? " + unknown usage" : "")")
                        .font(WorkshopType.caption).monospacedDigit()
                }
            }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: Binding(get: { library.pendingLivePlan?.team == nil ? library.pendingLivePlan : nil }, set: { if $0 == nil { library.dismissLiveApproval() } })) { plan in
            VStack(alignment: .leading, spacing: 14) {
                Text("Approve this Roundtable run").font(WorkshopType.title)
                ButlerActivityStrip(context: "fixedApproval")
                Text("Maximum \(plan.limits.maxCalls) CLI turns · \(plan.limits.perCallSeconds)s per turn · \(plan.limits.totalSeconds)s total, including authentication checks.")
                    .font(WorkshopType.caption).accessibilityIdentifier("live.reviewLimits")
                Text("Stop before the next turn at \(plan.limits.tokenStop.formatted()) reported tokens. A running turn may exceed that threshold; unknown usage stops further turns.")
                    .font(WorkshopType.caption).accessibilityIdentifier("live.reviewTokenLimit")
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(plan.question).accessibilityIdentifier("live.reviewQuestion").textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        Text("The question and planning instructions are sent. Your notes, confirmed decisions and project files are excluded.").font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                        Text("1. Claude: independent product proposal\n2. Codex: independent engineering proposal\n3. Codex: critical review\n4. Claude: decision brief")
                        Text("Existing Claude/ChatGPT logins only. No API keys, project tools, global settings changes or automatic purchases. Provider defaults are used; actual models appear when reported. Included plan usage is consumed.")
                            .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                        Text("Claude: \(plan.claude)\nCodex: \(plan.codex)").accessibilityIdentifier("live.reviewExecutables").font(WorkshopType.micro).textSelection(.enabled)
                        Text("Approval is for this run only and is consumed even if it fails or is cancelled. A fresh approval is required to run again.")
                            .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack {
                    Button("Cancel") { library.dismissLiveApproval() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("live.cancelApproval")
                    Spacer()
                    Button("Approve and run this session") { library.approveLive(plan) }.workshopPrimary().accessibilityIdentifier("live.approve")
                }
            }.padding(24).frame(width: 650).frame(minHeight: 420, idealHeight: 560, maxHeight: 600)
            .foregroundStyle(WorkshopTheme.ink).background(BKColor.ground).bkSheetChrome(hosted)
        }
    }
}

struct LiveRunResultsView: View {
    let run: LiveRunResult
    var body: some View {
        GroupBox("\(run.team == nil ? "Live run" : "Team run") · \(run.state) · \(run.callsStarted)/\(run.maxCalls) \(run.team == nil ? "CLI" : "model") turns") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Question: \(run.question)").font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                Text("\(run.reportedTokens.formatted()) reported tokens\(run.usageUnknown ? " + unknown usage" : "") · \(run.elapsedSeconds, specifier: "%.1f")s · charge not reported")
                    .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                if let error = run.error { Text(error).foregroundStyle(BKColor.state(.failed)).textSelection(.enabled) }
                ForEach(Array(run.turns.enumerated()), id: \.offset) { _, turn in
                    LiveTurnResultView(turn: turn)
                }
                Text("Model opinions are not verified research or task approval. Saved results never grant another run.")
                    .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
            }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct LiveTurnResultView: View {
    let turn: LiveTurn
    @State private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(turn.role) · \(turn.provider) · \(turn.state)").font(WorkshopType.heading)
            Button(expanded ? "Hide \(turn.role) reply" : "Show \(turn.role) reply") { expanded.toggle() }.accessibilityIdentifier("live.reply.\(turn.role)")
            if expanded {
                Text("Requested: \(turn.requestedModel ?? "provider default") · reported model: \(turn.model ?? "not reported") · tokens: \(turn.tokens.map(String.init) ?? "unknown")")
                    .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                if let error = turn.error { Text(error).foregroundStyle(BKColor.state(.failed)).textSelection(.enabled) }
                Text(turn.response).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("live.response.\(turn.role)")
                ForEach(turn.warnings, id: \.self) { Text($0).font(WorkshopType.caption).foregroundStyle(BKColor.ink2) }
            }
        }.padding(.vertical, 6)
    }
}

@MainActor
private func chooseLiveExecutable() -> String? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
    return panel.runModal() == .OK ? panel.url?.resolvingSymlinksInPath().path : nil
}

@MainActor
final class BeanieKitLifecycle: NSObject, NSApplicationDelegate {
    weak var settings: WorkspaceSettings?
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if settings?.switchingProject==true {settings?.error="Wait for the project switch to finish before quitting.";return .terminateCancel}
        if settings?.hasUnsavedTaskEdits==true {settings?.error="Save or discard task and Toolbox edits before quitting.";return .terminateCancel}
        if settings?.terminating != true, settings?.confirmQuitDuringRun() == false { return .terminateCancel }
        var saveFirst = false
        if settings?.terminating != true {
            switch settings?.askSaveBeforeQuit() {
            case .cancel: return .terminateCancel
            case .save: saveFirst = true
            case .dontSave, nil: break
            }
        }
        guard let settings, settings.hasPendingLive || saveFirst else { return .terminateNow }
        settings.terminating = true
        Task {
            let saved = await settings.finishWorkBeforeQuit(save: saveFirst)
            if !saved {
                settings.quitDuringRunConfirmed = false; settings.quitUnsavedAnswered = false
                if settings.error.isEmpty { settings.error = "Current work could not be saved. Check the local checkpoint or sample job and save before quitting." }
            }
            settings.terminating = false
            sender.reply(toApplicationShouldTerminate: saved)
        }
        return .terminateLater
    }
}

/// A bounded integer control: the system Stepper in the classic shell, a label with two square keys in the Workbench.
private struct LiveStepper: View {
    let hosted: Bool
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step = 1
    init(hosted: Bool, label: String, value: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1) {
        self.hosted = hosted; self.label = label; self._value = value; self.range = range; self.step = step
    }
    var body: some View {
        if hosted {
            HStack(spacing: 8) {
                Text(label).font(BKType.body()).foregroundStyle(BKColor.ink)
                Button("\u{2212}") { value = max(range.lowerBound, value - step) }
                    .bkKey(.secondary).disabled(value <= range.lowerBound).accessibilityLabel("Decrease: " + label)
                Button("+") { value = min(range.upperBound, value + step) }
                    .bkKey(.secondary).disabled(value >= range.upperBound).accessibilityLabel("Increase: " + label)
            }
        } else {
            Stepper(label, value: $value, in: range, step: step)
        }
    }
}
