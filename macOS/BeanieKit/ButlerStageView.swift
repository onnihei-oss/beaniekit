import SwiftUI

/// A local character viewer. No library, approval, provider or file capabilities.
struct ButlerStageView: View {
    private enum Routine: String, CaseIterable, Identifiable {
        case greeting = "Greeting", scratch = "Beard scratch", thinking = "Thinking", nod = "Nod", statusChange = "Working → success"
        var id: String { rawValue }
        var duration: Double { self == .thinking ? 2.6 : 1.8 }
        var phases: [Double] {
            switch self {
            case .scratch, .thinking: return ButlerClipSample.scratchReviewPhases(duration: duration)
            case .greeting: return [0,0.13,0.20,0.30,0.42,0.54,0.66,0.78,0.90,1.02,1.41,1.48,1.56,1.70,1.8]
            case .nod: return [0,0.3,0.6,0.9,1.2,1.5,1.8]
            case .statusChange: return [0,0.3,0.6,0.7,0.75,0.9,1.2,1.5,1.8]
            }
        }
    }
    private struct Playback { let id = UUID(); let started = Date() }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.workshopMotion) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scene
    @State private var routine = Routine.greeting
    @State private var expression = ButlerExpression.happy
    @State private var animate = true
    @State private var pose = 0
    @State private var playback: Playback?
    private var canAnimate: Bool { motion && !reduced && animate && scene == .active && ButlerSpriteAssets.available }
    private var playing: Bool { playback != nil && canAnimate }
    private var motionNotice: String {
        if reduced { return "Reduce Motion is on. Step through still poses below." }
        if !motion { return "App motion is off. Step through still poses below." }
        if !animate { return "Preview motion is off. Still-pose controls remain available." }
        return "One gesture per play. Stops when you leave this stage." 
    }
    private func stop() { playback = nil; pose = 0 }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                WorkshopEyebrow(text: "CHARACTER STAGE")
                Spacer()
                Text("LOCAL PREVIEW").font(WorkshopType.micro).foregroundStyle(WorkshopTheme.teal)
            }
            Text("Meet your Harri").font(WorkshopType.display)
            Text("Try expressions and gestures. These are previews; app activity keeps its own status.")
                .foregroundStyle(WorkshopTheme.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 24) {
                VStack(spacing: 12) {
                    TimelineView(.animation(minimumInterval: 1.0/30, paused: !playing)) { context in
                        // Picker changes can render before onChange resets state.
                        let phases = routine.phases
                        let stillPhase = phases[min(max(0,pose),phases.count-1)]
                        let phase = playing ? max(0,context.date.timeIntervalSince(playback?.started ?? context.date)) : stillPhase
                        portrait(phase: phase)
                    }
                    Text(playing ? "Playing once" : pose == 0 ? "At rest" : "Still pose \(pose + 1) of \(routine.phases.count)")
                        .font(WorkshopType.caption).foregroundStyle(WorkshopTheme.teal)
                        .accessibilityIdentifier("stage.state")
                }.frame(width: 330)
                VStack(alignment: .leading, spacing: 16) {
                    Picker("Gesture", selection: $routine) {
                        ForEach(Routine.allCases) { Text($0.rawValue).tag($0) }
                    }.accessibilityIdentifier("stage.routine")
                    Picker("Expression", selection: $expression) {
                        ForEach(ButlerExpression.allCases) { Text($0.title).tag($0) }
                    }.disabled(routine == .statusChange).accessibilityIdentifier("stage.expression")
                    if routine == .statusChange {
                        Text("Simulated status change. The face reacts immediately while the hand lowers. No app activity is started.")
                            .font(WorkshopType.caption).foregroundStyle(WorkshopTheme.teal).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("stage.simulationNotice")
                    }
                    Toggle("Animate preview", isOn: $animate).accessibilityIdentifier("stage.motion")
                    Text(motionNotice).font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("stage.motionNotice")
                    HStack {
                        Button("Play once") { pose = 0; playback = Playback() }
                            .workshopPrimary()
                            .disabled(!canAnimate || playback != nil).accessibilityIdentifier("stage.play")
                        Button("Stop") { stop() }.disabled(playback == nil && pose == 0).accessibilityIdentifier("stage.stop")
                    }
                    Divider()
                    Text("INSPECT STILL POSES").font(.custom(WorkshopPixelFont.name, size: 12)).foregroundStyle(WorkshopTheme.brass)
                    HStack {
                        Button("Previous") { pose -= 1 }.disabled(playback != nil || pose == 0).accessibilityIdentifier("stage.previousPose")
                        Button("Next") { pose += 1 }.disabled(playback != nil || pose + 1 >= routine.phases.count).accessibilityIdentifier("stage.nextPose")
                    }
                    Text("The earlier complete-character poses and timing used by the app. No model calls or saved changes.")
                        .font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                if !ButlerSpriteAssets.available { Text("Character artwork unavailable.").foregroundStyle(.orange) }
                Spacer()
                Button("Close") { stop(); dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("stage.close")
            }
        }.padding(26).frame(width: 734).font(WorkshopType.body).foregroundStyle(WorkshopTheme.ink)
            .background(WorkshopTheme.canvas).preferredColorScheme(.dark)
            .onChange(of: routine) { _, value in
                stop(); expression = value == .scratch || value == .thinking ? .thinking : .happy
            }
            .onChange(of: canAnimate) { _, enabled in if !enabled && playback != nil { stop() } }
            .onDisappear { stop() }
            .task(id: playback?.id) {
                guard let current = playback else { return }
                do { try await Task.sleep(for: .seconds(routine.duration)) } catch { return }
                guard playback?.id == current.id else { return }
                stop()
            }
    }
    private func portrait(phase: Double) -> some View {
        let sample = ButlerClipSample(phase: phase, duration: routine.duration, active: routine == .greeting || routine == .scratch || routine == .thinking)
        let transition = routine == .statusChange ? ButlerStatusTransition(elapsed: phase) : nil
        let shownExpression = transition?.expression ?? expression
        let nod = routine == .nod && phase < routine.duration ? ButlerCurve.nod(phase / routine.duration) : 0
        let poseDescription = "artwork pose \(transition?.performance.pose?.frame ?? (routine == .greeting ? sample.waveFrame : sample.thinkingFrame))"
        return ZStack {
            PixelPanelShape().fill(WorkshopTheme.surface)
            WorkshopGrid().clipShape(PixelPanelShape())
            ButlerSpritePortrait(expression: shownExpression, behavior: transition?.behavior ?? (routine == .thinking ? .thinking : .idle),
                                 blink: false, glance: 0, waving: routine == .greeting,
                                 scratching: routine == .scratch || routine == .thinking,
                                 phase: phase, duration: routine.duration, time: playing ? phase : 0, nod: nod,
                                 pose: transition?.performance.pose)
                .frame(width: 320, height: 320)
            VStack { Spacer(); Rectangle().fill(WorkshopTheme.brass.opacity(0.3)).frame(width: 190, height: 2).padding(.bottom, 18) }
        }.frame(width: 330, height: 350)
            .overlay { WorkshopCorners().stroke(WorkshopTheme.teal.opacity(0.4), lineWidth: 1).allowsHitTesting(false) }
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isImage).accessibilityLabel("Harri character preview")
            .accessibilityValue(Text("\(shownExpression.title) · \(routine.rawValue) · \(playing ? "Playing" : "Still") · \(poseDescription)"))
            .accessibilityHint("Renderer 3. Complete-character artwork poses.")
            .accessibilityIdentifier("stage.portrait")
    }
}
