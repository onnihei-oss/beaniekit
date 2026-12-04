import SwiftUI
import AppKit
import CoreText
#if !UI_WORKER_STANDALONE
import BeanieKitCore
#endif

/// Shared by the native review sheet and the independently compiled candidate app.
/// All interactions are preview controls; this surface has no provider/process/file-write capability.
struct UIWorkerCandidateSurface: View {
    let style: UIWorkerStyle
    let portrait: NSImage?
    @State private var help = false
    @State private var avatar = true
    @State private var reviewing = false
    @State private var question = "Plan one useful UI improvement for BeanieKit."
    @State private var motionRequested=true
    @State private var expression=ButlerExpression.happy
    @State private var gesture:ButlerGesture?
    @Environment(\.workshopMotion) private var inheritedMotion
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.butlerSpriteArtwork) private var spriteArtwork
    private var gap: CGFloat { style.density == "compact" ? 12 : 24 }
    private var accent: Color { style.accent == "brass" ? color(0xE2B44C) : color(0x65C9BC) }
    private func color(_ rgb: UInt32) -> Color { Color(red: Double((rgb >> 16) & 255)/255, green: Double((rgb >> 8) & 255)/255, blue: Double(rgb & 255)/255) }
    private var ink: Color { color(0xF5EAD4) }
    private var panel: Color { color(0x1E2232) }
    private func art(_ size: CGFloat) -> some View {
        RetroButlerImage(portrait: portrait, size: size).accessibilityIdentifier(size>=100 ? "worker.previewHeroButler" : "worker.previewDockButler")
    }
    private var heading: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("BEANIEKIT / UI + HARRI").font(WorkshopType.label).tracking(2).foregroundStyle(accent)
            Text(style.headline).font(WorkshopType.display).accessibilityIdentifier("worker.previewHeadline")
            Text(style.subtitle).font(WorkshopType.body).foregroundStyle(color(0xC3BCAA)).fixedSize(horizontal: false, vertical: true)
            Text("Isolated implementation candidate · owner visual review pending").font(WorkshopType.caption).foregroundStyle(accent)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: gap) {
                    Group {
                        if style.layout == "split" { HStack(spacing: gap) { heading; art(150) } }
                        else { VStack(alignment: .leading, spacing: gap) { art(112); heading } }
                    }.padding(gap).background { PixelPanelShape().fill(panel) }.overlay(alignment: .topLeading) { Rectangle().fill(accent).frame(width: 50, height: 3).allowsHitTesting(false) }
                    HStack(spacing: 12) {
                        ForEach(["DESIGN", "BUILD", "REVIEW"], id: \.self) { title in
                            VStack(alignment: .leading, spacing: 8) { Text(title).font(WorkshopType.mono).foregroundStyle(accent); Text(title == "DESIGN" ? "One clear direction" : title == "BUILD" ? "An isolated patch" : "Your final choice").font(WorkshopType.heading) }
                                .frame(maxWidth: .infinity, alignment: .leading).padding(16).background { PixelPanelShape().fill(panel) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("The Roundtable").font(WorkshopType.title)
                        Text("Preview the question and approval interaction.").foregroundStyle(color(0xC3BCAA))
                        TextEditor(text: $question).font(WorkshopType.body).frame(height: 85).padding(8).scrollContentBackground(.hidden).background(color(0x171A26)).accessibilityIdentifier("worker.previewQuestion")
                        HStack {
                            Label("Sample controls · no model connection", systemImage: "lock").font(WorkshopType.caption)
                            Spacer()
                            Button { reviewing = true } label: { Text("Review sample…").foregroundStyle(color(0x171A26)) }.buttonStyle(.borderedProminent).tint(ink).accessibilityIdentifier("worker.previewReview")
                        }
                    }.padding(gap).background { PixelPanelShape().fill(panel) }
                    Text("This preview exercises the generated appearance with a fixed native renderer. It cannot run models, install the patch or change the working app.").font(WorkshopType.caption).foregroundStyle(color(0xC3BCAA))
                }.padding(gap)
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 16) {
                    if avatar { art(CGFloat(style.butlerSize)) }
                    VStack(alignment: .leading, spacing: 5) { Text("HARRI / PREVIEW").font(WorkshopType.label).foregroundStyle(accent); Text("Your isolated candidate is ready for visual review.").font(WorkshopType.caption) }
                    Spacer()
                    Toggle("Avatar", isOn: $avatar).toggleStyle(.checkbox).accessibilityIdentifier("worker.previewAvatar")
                    Button(help ? "Close help" : "Help") { help.toggle() }.accessibilityIdentifier("worker.previewHelp")
                }
                if help {
                    Text("Try editing the sample question, reviewing it and hiding Harri's portrait. Every control here is local preview behavior; no execution approval is created.").font(WorkshopType.caption).accessibilityIdentifier("worker.previewHelpText")
                    HStack(spacing:12) {
                        Toggle("Motion",isOn:$motionRequested).toggleStyle(.checkbox).disabled(!inheritedMotion || reducedMotion).accessibilityIdentifier("worker.previewMotion")
                        Picker("Expression",selection:$expression) {ForEach(ButlerExpression.allCases) {Text($0.title).tag($0)}}.frame(width:210).accessibilityIdentifier("worker.previewExpression")
                        #if !UI_WORKER_STANDALONE || UI_WORKER_ANIMATED
                        if spriteArtwork {
                            Button("Wave") {gesture=ButlerGesture(kind:.wave)}.disabled(!inheritedMotion || !motionRequested || reducedMotion).accessibilityIdentifier("worker.previewWave")
                            Button("Beard scratch") {gesture=ButlerGesture(kind:.scratch)}.disabled(!inheritedMotion || !motionRequested || reducedMotion).accessibilityIdentifier("worker.previewScratch")
                        }
                        #endif
                    }.disabled(reviewing)
                }
            }.padding(16).background { PixelPanelShape().fill(panel) }.overlay(alignment: .top) { Rectangle().fill(accent.opacity(0.5)).frame(height: 1).allowsHitTesting(false) }
        }.font(WorkshopType.body).buttonBorderShape(.roundedRectangle(radius: 3)).foregroundStyle(ink).background { ZStack { color(0x171A26); WorkshopGrid() } }
            .environment(\.workshopMotion,inheritedMotion && motionRequested)
            .environment(\.butlerExpression,reviewing ? .patient : expression)
            .environment(\.butlerGesture,inheritedMotion && motionRequested && !reducedMotion ? gesture : nil)
            .environment(\.butlerBehavior,reviewing ? .awaiting : .idle)
            .onChange(of:motionRequested) {if !motionRequested {gesture=nil}}
            .onChange(of:inheritedMotion) {if !inheritedMotion {gesture=nil}}
            .onChange(of:reducedMotion) {if reducedMotion {gesture=nil}}
            .sheet(isPresented: $reviewing) {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Sample approval preview").font(WorkshopType.title)
                    Text(question).textSelection(.enabled)
                    Text("This is a visual interaction test. Closing it starts no model or file operation.").font(WorkshopType.caption)
                    Button("Close sample review") { reviewing = false }.keyboardShortcut(.cancelAction).accessibilityIdentifier("worker.previewCloseSample")
                }.padding(28).frame(width: 520)
            }
    }
}

// Legacy previews retain four fixed inputs. Animated previews add only the
// trusted complete-pose renderer and three exact, reviewed PNG resources.
// Text is Atkinson Hyperlegible at 12 pt or larger; mono (code, hashes, paths) and caps labels use Atkinson Mono.
// The preview build has no bundled fonts, so a missing face falls back to the system font.
// The needs-you state colour (design/tokens.json); this file is compiled without BKColor.
let workshopNeedsYou = Color(red: 226.0 / 255, green: 180.0 / 255, blue: 76.0 / 255)
enum WorkshopType {
    private static func face(_ name: String, _ size: CGFloat, _ weight: Font.Weight = .regular, mono: Bool = false) -> Font {
        #if !UI_WORKER_STANDALONE
        BKFonts.register()
        #endif
        let found = CTFontCopyPostScriptName(CTFontCreateWithName(name as CFString, size, nil)) as String == name
        return found ? .custom(name, fixedSize: size) : .system(size: size, weight: weight, design: mono ? .monospaced : .default)
    }
    static let body = face("AtkinsonHyperlegibleNext-Regular", 14)
    static let heading = face("AtkinsonHyperlegibleNext-Bold", 14, .bold)
    static let title = face("AtkinsonHyperlegibleNext-Bold", 20, .bold)
    static let display = Font.custom(WorkshopPixelFont.name, size: 30)
    static let caption = face("AtkinsonHyperlegibleNext-Regular", 12)
    static let captionStrong = face("AtkinsonHyperlegibleNext-Medium", 12, .medium)
    static let micro = caption
    static let mono = face("AtkinsonHyperlegibleMono-Regular", 12, mono: true)
    static let label = face("AtkinsonHyperlegibleMono-Medium", 12, .medium, mono: true)
}
private struct WorkshopMotionKey: EnvironmentKey { static let defaultValue = true }
private struct ButlerSpriteArtworkKey:EnvironmentKey {static let defaultValue=true}
private struct ButlerSpriteVersionKey:EnvironmentKey {
    #if UI_WORKER_ART_V6
    static let defaultValue=6
    #elseif UI_WORKER_ART_V5
    static let defaultValue=5
    #elseif UI_WORKER_ART_V4
    static let defaultValue=4
    #elseif !UI_WORKER_STANDALONE || UI_WORKER_ART_V3
    static let defaultValue=3
    #else
    static let defaultValue=2
    #endif
}
extension EnvironmentValues {
    var butlerSpriteArtwork:Bool {get {self[ButlerSpriteArtworkKey.self]}set {self[ButlerSpriteArtworkKey.self]=newValue}}
    var butlerSpriteVersion:Int {get {self[ButlerSpriteVersionKey.self]}set {self[ButlerSpriteVersionKey.self]=newValue}}
    var workshopMotion: Bool {
        get { self[WorkshopMotionKey.self] }
        set { self[WorkshopMotionKey.self] = newValue }
    }
}
struct WorkshopGrid: View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            for x in stride(from: 0.0, through: size.width, by: 32) { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)) }
            for y in stride(from: 0.0, through: size.height, by: 32) { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)) }
            context.stroke(path, with: .color(.white.opacity(0.025)), lineWidth: 0.5)
            // Quiet pixel constellations between working panels, never controls.
            for x in stride(from: 16.0, through: size.width, by: 192) {
                for y in stride(from: 16.0, through: size.height, by: 160) {
                    for (dx,dy) in [(0.0,-3.0),(-3.0,0.0),(0.0,0.0),(3.0,0.0),(0.0,3.0)] {
                        context.fill(Path(CGRect(x:x+dx,y:y+dy,width:2,height:2)),with:.color(Color(red:0.40,green:0.79,blue:0.74).opacity(0.10)))
                    }
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
struct WorkshopCorners: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (x, y, dx, dy) in [(rect.minX, rect.minY, 1.0, 1.0), (rect.maxX, rect.minY, -1.0, 1.0), (rect.minX, rect.maxY, 1.0, -1.0), (rect.maxX, rect.maxY, -1.0, -1.0)] {
            path.move(to: CGPoint(x: x + dx * 9, y: y)); path.addLine(to: CGPoint(x: x, y: y)); path.addLine(to: CGPoint(x: x, y: y + dy * 9))
        }
        return path
    }
}
enum ButlerExpression: String, CaseIterable, Identifiable {
    case happy, curious, focused, celebrating, thinking, patient, delighted, concerned, surprised, sleepy, determined, puzzled
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}
struct ButlerGesture: Equatable {
    enum Kind { case wave, nod, scratch }
    let kind: Kind
    let started: Date
    init(kind: Kind, started: Date = Date()) { self.kind = kind; self.started = started }
}
enum ButlerBehavior: String { case idle, inspect, awaiting, thinking, celebrate, concern, rest }
struct ButlerMotionInput: Equatable {
    let enabled: Bool
    let behavior: ButlerBehavior
    let gesture: ButlerGesture?
    var riggedScratch:Bool=false
    var attachedScratch:Bool=false
}
struct ButlerPose: Equatable {
    let kind: ButlerGesture.Kind
    let frame: Int
    var armPhase:Double?=nil
    var armDuration:Double=1.8
    var armReturn:Double?=nil
}
struct ButlerMotionSample {
    var pose: ButlerPose? = nil
    var nod: Double = 0
    static let rest = ButlerMotionSample()
}
/// Presentation only: at most one arm action, one bounded return and one next gesture.
/// An ordinary status change lowers the current hand. Hard motion gates reset immediately.
struct ButlerPlayback {
    private struct Clip {
        let kind: ButlerGesture.Kind
        let start: Date
        let duration: Double
        var rigged:Bool=false
        var end: Date { start.addingTimeInterval(duration) }
        func sample(at date: Date) -> ButlerMotionSample {
            let phase = date.timeIntervalSince(start)
            guard phase >= 0, phase < duration else { return .rest }
            if kind == .nod { return ButlerMotionSample(nod: ButlerCurve.nod(phase / duration)) }
            let clip = ButlerClipSample(phase: phase, duration: duration, active: true)
            return ButlerMotionSample(pose: ButlerPose(kind: kind, frame: kind == .wave ? clip.waveFrame : clip.thinkingFrame, armPhase:rigged && kind == .scratch ? phase:nil, armDuration:duration))
        }
    }
    private struct Withdrawal {
        let start: Date
        let kind: ButlerGesture.Kind?
        let frames: [Int]
        let nod: Double
        let armPhase:Double?
        let armDuration:Double
        let attached:Bool
        var duration: Double { kind == nil ? 0.15 : max(Double(frames.count) * 0.075,armPhase == nil ? 0:attached ? 0.65:0.3) }
        var end: Date { start.addingTimeInterval(duration) }
        func active(at date: Date) -> Bool { date >= start && date < end }
        func sample(at date: Date) -> ButlerMotionSample {
            guard active(at: date) else { return .rest }
            let phase = date.timeIntervalSince(start)
            let frame = frames[min(frames.count - 1, Int(phase / 0.075))]
            return ButlerMotionSample(pose: kind.map { ButlerPose(kind: $0, frame: frame, armPhase:armPhase,armDuration:armDuration,armReturn:phase==0 ? nil:phase/duration) }, nod: nod * (1 - ButlerCurve.ease(phase / duration)))
        }
        init?(sample: ButlerMotionSample, at date: Date,attached:Bool=false) {
            guard sample.pose.map({ $0.frame != 0 || ($0.kind == .scratch && ($0.armPhase ?? 0)>0) }) == true || sample.nod > 0 else { return nil }
            start = date; kind = sample.pose?.kind; nod = sample.nod;armPhase=sample.pose?.armPhase;armDuration=sample.pose?.armDuration ?? 1.8;self.attached=attached
            if let pose = sample.pose {
                if pose.kind == .wave { frames = pose.frame >= 4 ? [pose.frame,3,2,1,0] : Array(stride(from: pose.frame, through: 0, by: -1)) }
                else if pose.frame <= 3 { frames = Array(stride(from: pose.frame, through: 0, by: -1)) }
                else if pose.frame >= 8 { frames = Array(pose.frame...10) + [0] }
                else { frames = [pose.frame,8,9,10,0] }
            } else { frames = [0] }
        }
    }
    private var input: ButlerMotionInput?
    private var manual: Clip?
    private var withdrawal: Withdrawal?
    private(set) var behaviorStarted = Date()
    mutating func update(_ next: ButlerMotionInput, at date: Date) {
        guard date.timeIntervalSinceReferenceDate.isFinite else { self = ButlerPlayback(); return }
        let previous = input
        defer { input = next }
        guard next.enabled else { manual = nil; withdrawal = nil; behaviorStarted = date; return }
        // A mount/reactivation starts at rest and consumes any earlier manual event.
        guard let previous, previous.enabled else { manual = nil; withdrawal = nil; behaviorStarted = date; return }
        guard previous.behavior != next.behavior || previous.gesture != next.gesture || previous.riggedScratch != next.riggedScratch || previous.attachedScratch != next.attachedScratch else { return }
        let current = sample(at: date)
        if withdrawal?.active(at: date) != true { withdrawal = Withdrawal(sample: current, at: date,attached:previous.attachedScratch) }
        let ready = withdrawal?.active(at: date) == true ? withdrawal!.end : date
        manual = nil
        behaviorStarted = ready
        if previous.gesture != next.gesture, let gesture = next.gesture {
            let duration=next.attachedScratch && gesture.kind == .scratch ? 2.4:1.8
            if date.timeIntervalSince(gesture.started) >= 0, date.timeIntervalSince(gesture.started) < duration {
                manual = Clip(kind: gesture.kind, start: ready, duration: duration,rigged:next.riggedScratch || next.attachedScratch)
            }
        }
    }
    func sample(at date: Date) -> ButlerMotionSample {
        guard date.timeIntervalSinceReferenceDate.isFinite, input?.enabled == true else { return .rest }
        if let withdrawal, withdrawal.active(at: date) { return withdrawal.sample(at: date) }
        var automaticStart = behaviorStarted
        if let manual {
            if date < manual.start { return .rest }
            if date < manual.end { return manual.sample(at: date) }
            automaticStart = max(automaticStart, manual.end.addingTimeInterval(0.6))
        }
        guard input?.behavior == .thinking, date >= automaticStart else { return .rest }
        let attached=input?.attachedScratch ?? false
        let cycle = date.timeIntervalSince(automaticStart).truncatingRemainder(dividingBy: attached ? 6.0:5.4)
        return Clip(kind: .scratch, start: date.addingTimeInterval(-cycle), duration: attached ? 3.2:2.6,rigged:(input?.riggedScratch ?? false) || attached).sample(at: date)
    }
}
/// Local stage example; it never emits an app activity signal or grants permission.
struct ButlerStatusTransition {
    static let changeAt = 0.7
    let behavior: ButlerBehavior
    let expression: ButlerExpression
    let performance: ButlerMotionSample
    var artworkPose: Int { performance.pose?.frame ?? 0 }
    init(elapsed: Double,riggedScratch:Bool=false,attachedScratch:Bool=false) {
        let phase = elapsed.isFinite ? max(0,elapsed) : 0
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var playback = ButlerPlayback()
        playback.update(ButlerMotionInput(enabled: true, behavior: .thinking, gesture: nil,riggedScratch:riggedScratch,attachedScratch:attachedScratch), at: start)
        let changeAt=attachedScratch ? 1.2:Self.changeAt
        let changed = phase >= changeAt
        if changed { playback.update(ButlerMotionInput(enabled: true, behavior: .celebrate, gesture: nil,riggedScratch:riggedScratch,attachedScratch:attachedScratch), at: start.addingTimeInterval(changeAt)) }
        behavior = changed ? .celebrate : .thinking
        expression = changed ? .delighted : .thinking
        performance = playback.sample(at: start.addingTimeInterval(phase))
    }
}
private struct ButlerBehaviorKey: EnvironmentKey { static let defaultValue = ButlerBehavior.idle }
private struct ButlerExpressionKey: EnvironmentKey { static let defaultValue = ButlerExpression.happy }
private struct ButlerGestureKey: EnvironmentKey { static let defaultValue: ButlerGesture? = nil }
extension EnvironmentValues {
    var butlerBehavior: ButlerBehavior { get { self[ButlerBehaviorKey.self] } set { self[ButlerBehaviorKey.self] = newValue } }
    var butlerExpression: ButlerExpression { get { self[ButlerExpressionKey.self] } set { self[ButlerExpressionKey.self] = newValue } }
    var butlerGesture: ButlerGesture? { get { self[ButlerGestureKey.self] } set { self[ButlerGestureKey.self] = newValue } }
}
struct RetroButlerImage: View {
    let portrait: NSImage?
    let size: CGFloat
    @Environment(\.workshopMotion) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scene
    @Environment(\.butlerExpression) private var expression
    @Environment(\.butlerGesture) private var gesture
    @Environment(\.butlerBehavior) private var behavior
    @Environment(\.butlerSpriteArtwork) private var spriteArtwork
    @Environment(\.butlerSpriteVersion) private var spriteVersion
    @State private var playback = ButlerPlayback()
    private var animated: Bool { motion && !reduced && scene == .active }
    private var motionInput: ButlerMotionInput { ButlerMotionInput(enabled: animated, behavior: behavior, gesture: gesture,riggedScratch:spriteVersion>=4,attachedScratch:spriteVersion>=6) }
    var body: some View {
        TimelineView(AnimationTimelineSchedule(minimumInterval: spriteVersion>=4 ? 1.0/30:1.0/24, paused: !animated)) { context in
            portraitFrame(ButlerFrame(date: context.date, behaviorStarted: playback.behaviorStarted, animated: animated,
                                      performance: animated ? playback.sample(at: context.date) : .rest, behavior: behavior, expression: expression))
        }.frame(width: size, height: size)
            .onChange(of: motionInput, initial: true) { _, next in playback.update(next, at: Date()) }
            .onDisappear { playback = ButlerPlayback() }
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isImage)
            .accessibilityLabel(portrait == nil ? "Harri portrait unavailable" : "Harri candidate portrait")
            .accessibilityValue(Text(accessibilitySummary))
    }
    private var accessibilitySummary: String {
        let summary="\(expression.title) expression; \(animated ? "Animated portrait" : "Still portrait"); \(behavior.rawValue) reaction"
        #if !UI_WORKER_STANDALONE || UI_WORKER_ANIMATED
        if spriteArtwork && ButlerSpriteAssets.available(version:spriteVersion) {return summary+"; Complete character artwork"}
        #endif
        return summary
    }
    @ViewBuilder private func portraitFrame(_ frame: ButlerFrame) -> some View {
        #if !UI_WORKER_STANDALONE || UI_WORKER_ANIMATED
        if spriteArtwork && ButlerSpriteAssets.available(version:spriteVersion) {
            ButlerSpritePortrait(expression:expression,behavior:behavior,blink:frame.blink,glance:frame.glance,
                                 waving:frame.waving,scratching:frame.scratching,
                                 phase:frame.waving ? frame.elapsed : frame.scratchPhase,duration:frame.waving ? 1.8 : frame.scratchDuration,
                                 time:frame.time,nod:frame.nod,pose:frame.pose)
                .rotationEffect(.degrees(frame.wave*0.4),anchor:.bottom).offset(y:-frame.wave*0.5).padding(3).frame(width:size,height:size)
        } else { legacyPortraitFrame(frame) }
        #else
        legacyPortraitFrame(frame)
        #endif
    }
    private func legacyPortraitFrame(_ frame: ButlerFrame) -> some View {
        ZStack {
            if let portrait {
                GeometryReader { bounds in
                    let image = Image(nsImage: portrait).resizable().interpolation(.none).scaledToFit()
                    ZStack {
                        image.mask(alignment: .bottom) { Rectangle().frame(height: bounds.size.height * 0.24) }
                        ZStack {
                            image
                            ButlerFace(expression: expression, blink: frame.blink, glance: frame.glance)
                        }.mask(alignment: .top) { Rectangle().frame(height: bounds.size.height * 0.78) }
                            .rotationEffect(.degrees(frame.nod * 5 + frame.tilt), anchor: UnitPoint(x: 0.5, y: 0.78)).offset(y: frame.nod * 2)
                        if behavior != .idle && behavior != .rest { ButlerEmote(behavior: behavior, phase: frame.time) }
                    }
                }
            } else { Image(systemName: "person.crop.square").resizable().scaledToFit().padding(12) }
        }.rotationEffect(.degrees(frame.wave * 0.7), anchor: .bottom).offset(y: -frame.wave)
            .padding(3).frame(width: size, height: size)
    }
}
private struct ButlerFrame {
    let time: Double, elapsed: Double, wave: Double, nod: Double, tilt: Double, scratchPhase: Double, scratchDuration: Double
    let waving: Bool, scratching: Bool, blink: Bool
    let glance: Int
    let pose: ButlerPose?
    init(date: Date, behaviorStarted: Date, animated: Bool, performance: ButlerMotionSample, behavior: ButlerBehavior, expression: ButlerExpression) {
        let local = date.timeIntervalSince(behaviorStarted)
        let clock = local.isFinite ? max(0,local) : 0
        time = animated ? clock : 0
        elapsed = 0
        pose = animated ? performance.pose : nil
        wave = animated && behavior != .rest ? sin(clock * .pi / 2.4) : 0
        nod = animated ? performance.nod : 0
        tilt = !animated ? 0 : behavior == .concern ? -3 : behavior == .thinking ? -1.5 : 0
        waving = pose?.kind == .wave
        scratching = pose?.kind == .scratch
        scratchPhase = 0; scratchDuration = 1.8
        blink = animated && (clock + 3.5).truncatingRemainder(dividingBy: 4.8) < 0.18
        glance = animated && (behavior == .awaiting || expression == .thinking || expression == .patient) ? ButlerCurve.glance(clock) : 0
    }
}
struct ButlerFace: View {
    let expression: ButlerExpression
    let blink: Bool
    let glance: Int
    var centers:[Double] = [0.4075,0.6355]
    private func eye(_ right: Bool) -> [String] {
        if blink { return ["0000000", "0000000", "1111111", "0000000", "0000000"] }
        switch expression {
        case .happy: return ["0011100", "0110110", "1100011", "1000001", "0000000"]
        case .curious: return right ? ["0000000", "0011100", "0110110", "0011100", "0000000"] : ["0111110", "1100011", "1100011", "1100011", "0111110"]
        case .focused: return ["0000000", "1111111", "0011100", "0011100", "0000000"]
        case .delighted: return ["0101010","1111111","1111111","0111110","0011100"]
        case .celebrating: return ["0001000", "0101010", "0011100", "0111110", "0001000"]
        case .thinking: return right ? ["1111100","0001100","0001100","0000000","0000000"] : ["0011111","0011000","0011000","0000000","0000000"]
        case .patient: return ["0000000","0111110","0011000","0011000","0000000"]
        case .concerned: return right ? ["1000000","0111110","0011100","0011100","0000000"] : ["0000001","0111110","0011100","0011100","0000000"]
        case .surprised: return ["0011100","0110110","1100011","0110110","0011100"]
        case .sleepy: return ["0000000","0000000","1111111","0000000","0000000"]
        case .determined: return right ? ["1000000","0111111","0001100","0001100","0000000"] : ["0000001","1111110","0011000","0011000","0000000"]
        case .puzzled: return right ? ["0011100","0000110","0011100","0000000","0010000"] : ["0111110","1100011","1100011","0111110","0000000"]
        }
    }
    var body: some View {
        Canvas { context, size in
            for (index, center) in centers.enumerated() {
                let mask = CGRect(x: (center - 0.05) * size.width, y: size.height * 0.463, width: size.width * 0.10, height: size.height * 0.075)
                context.fill(Path(mask), with: .color(Color(red: 0, green: 0.075, blue: 0.088)))
                let unit = size.width * 0.011
                for (y, row) in eye(index == 1).enumerated() {
                    for (x, pixel) in row.enumerated() where pixel == "1" {
                        let rect = CGRect(x: center * size.width + (Double(x + glance) - 3.5) * unit, y: size.height * 0.476 + Double(y) * unit, width: unit, height: unit)
                        context.fill(Path(rect), with: .color(expression == .concerned ? Color(red: 1, green: 0.55, blue: 0.40) : expression == .patient ? Color(red: 1, green: 0.83, blue: 0.45) : Color(red: 0.05, green: 0.91, blue: 0.94)))
                    }
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
/// Eased timing for the inspected complete-character pose clips.
enum ButlerCurve {
    static func ease(_ value:Double)->Double {let x=min(1,max(0,value));return x*x*(3-2*x)}
    static func nod(_ progress: Double) -> Double { progress < 0.5 ? ease(progress * 2) : 1 - ease((progress - 0.5) * 2) }
    static func glance(_ time: Double) -> Int {
        guard time.isFinite, time >= 0 else { return 0 }
        return [0,0,-1,0,0,1,0,0][Int((time / 1.1).truncatingRemainder(dividingBy: 8))]
    }
}
struct ButlerClipSample {
    // Authored contact sweeps, rather than a sine truncated to integer frames:
    // every pose gets screen time and the last touch joins the lowering hand.
    static func scratchContacts(duration:Double)->[Int] {
        duration > 2.2 ? [7,6,5,4,5,6,7,6,5,4,5,6,7,6,5,4] : [7,6,5,4,5,6,7,6,5,4]
    }
    static func scratchEntry(duration:Double)->Double {min(0.36,duration*0.2)}
    static func scratchReturn(duration:Double)->Double {min(0.48,duration*0.3)}
    /// Midpoints of the production sequence for explicit still-pose inspection.
    static func scratchReviewPhases(duration:Double)->[Double] {
        guard duration.isFinite,duration>0.8 else {return [0]}
        let entry=scratchEntry(duration:duration),lower=scratchReturn(duration:duration)
        let contacts=scratchContacts(duration:duration),span=duration-entry-lower
        let contact=contacts.indices.map {entry+(Double($0)+0.5)/Double(contacts.count)*span}
        let withdrawal=[0.105,0.315,0.545,0.835].map {duration-lower+$0*lower}
        return [0,entry*0.36,entry*0.5,entry*0.85]+contact+withdrawal+[duration]
    }
    let active:Bool
    let thinkingFrame:Int,waveFrame:Int
    init(phase:Double,duration:Double,active:Bool) {
        self.active=active && phase.isFinite && duration.isFinite && duration>0.8 && phase>=0 && phase<duration
        guard self.active else { thinkingFrame=0;waveFrame=0;return }
        let rise=ButlerCurve.ease(phase/0.36)
        let leave=ButlerCurve.ease((phase-(duration-0.42))/0.42)
        if phase<0.36 {waveFrame=min(3,Int(rise*4))}
        else if phase>duration-0.42 {waveFrame=max(0,3-Int(leave*4))}
        else {
            // The wrist travels back through centre before repeating, avoiding
            // a direct jump from the inward extreme to the outward extreme.
            let wrist=[4,5,6,7,6,5]
            waveFrame=wrist[min(wrist.count-1,Int((phase-0.36).truncatingRemainder(dividingBy:0.72)/0.12))]
        }
        let entry=Self.scratchEntry(duration:duration),lower=Self.scratchReturn(duration:duration)
        if phase<entry {thinkingFrame=min(3,Int(ButlerCurve.ease(phase/entry)*4))}
        else if phase>=duration-lower {
            let progress=(phase-(duration-lower))/lower
            thinkingFrame=progress<0.21 ? 8 : progress<0.42 ? 9 : progress<0.67 ? 10 : 0
        } else {
            let contacts=Self.scratchContacts(duration:duration)
            let progress=(phase-entry)/(duration-entry-lower)
            thinkingFrame=contacts[min(contacts.count-1,Int(progress*Double(contacts.count)))]
        }
    }
}
struct ButlerEmote: View {
    let behavior: ButlerBehavior
    let phase: Double
    var body: some View {
        Canvas { context,size in
            let unit = size.width / 100
            context.scaleBy(x:unit,y:unit)
            let ink = Color(red:0.96,green:0.92,blue:0.83), dark = Color(red:0.08,green:0.13,blue:0.16)
            func box(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ c:Color) { context.fill(Path(CGRect(x:x,y:y,width:w,height:h)),with:.color(c)) }
            box(78,32,18,14,dark);box(80,30,14,18,dark);box(78,47,4,4,dark)
            switch behavior {
            case .thinking: for i in 0..<3 { box(81+Double(i)*4,38,2,2,ink.opacity(phase == 0 || Int(phase*3)%3 == i ? 1 : 0.4)) }
            case .awaiting: box(84,34,2,7,ink);box(84,42,2,2,ink)
            case .concern: box(84,34,3,6,workshopNeedsYou);box(84,42,3,2,workshopNeedsYou)
            case .celebrate:
                box(84,33,2,12,ink);box(79,38,12,2,ink)
                if phase != 0 { box(72,26,2,2,ink);box(94,24,2,2,ink);box(98,52,2,2,ink) }
            case .inspect: box(82,34,6,6,ink);box(83,35,4,4,dark);box(88,40,3,3,ink)
            case .idle, .rest: break
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
struct PixelReactionBadge: View {
    let behavior: ButlerBehavior
    var body: some View {
        Canvas { context,size in
            let unit = floor(min(size.width,size.height)/8)
            let pattern: [String]
            switch behavior {
            case .awaiting: pattern=["..1111..","...11...","...11...","..1111..",".111111.",".11..11.",".111111.","........"]
            case .thinking: pattern=["........",".111111.",".1.11.1.",".111111.","...11...",".1.11.1.",".111111.","........"]
            case .celebrate: pattern=["........","......11",".....11.",".11.11..","..111...","...1....","........","........"]
            case .concern: pattern=["...11...","..1111..","..1..1..",".11..11.",".111111.","11.11.11","11111111","........"]
            default: pattern=["........","..1111..",".11..11.",".11..11.","..1111..","......1.",".......1","........"]
            }
            for (y,row) in pattern.enumerated() { for (x,p) in row.enumerated() where p == "1" { context.fill(Path(CGRect(x:Double(x)*unit,y:Double(y)*unit,width:unit,height:unit)),with:.color(behavior == .concern ? workshopNeedsYou : Color(red:0.85,green:0.72,blue:0.42))) } }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}

// Original BeanieKit display glyphs. Process-scoped CoreText registration only;
// the compressed font is embedded so the four-source preview remains self-contained.
enum WorkshopPixelFont {
    static let name: String = {
        guard let compressed = Data(base64Encoded: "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"),
              let raw = try? (compressed as NSData).decompressed(using: .zlib),
              let provider = CGDataProvider(data: raw as CFData), let font = CGFont(provider),
              font.postScriptName as String? == "BeaniePixel-Regular",
              CTFontManagerRegisterGraphicsFont(font, nil) else { return "Menlo-Regular" }
        return "BeaniePixel-Regular"
    }()
}

struct PixelMotif: View {
    let index: Int
    @Environment(\.workshopMotion) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var hover = false
    private let patterns = [
        ["00100","01110","11111","01110","00100"],
        ["01010","11111","11111","01110","00100"],
        ["11111","10001","10101","10001","11111"],
        ["00100","00110","11111","00110","00100"]
    ]
    var body: some View {
        Canvas { context, size in
            let unit = floor(min(size.width, size.height) / 5)
            let colors = [Color(red: 0.85, green: 0.72, blue: 0.42), Color(red: 0.90, green: 0.59, blue: 0.49), Color(red: 0.40, green: 0.79, blue: 0.74), Color(red: 0.72, green: 0.63, blue: 0.88)]
            for (y, row) in patterns[index % 4].enumerated() {
                for (x, pixel) in row.enumerated() where pixel == "1" {
                    context.fill(Path(CGRect(x: Double(x) * unit, y: Double(y) * unit, width: unit, height: unit)), with: .color(colors[index % 4]))
                }
            }
        }.rotationEffect(.degrees(hover && motion && !reduced ? 8 : 0)).offset(y: hover && motion && !reduced ? -2 : 0)
            .onHover { hover = $0 }.animation(motion && !reduced ? .easeOut(duration: 0.16) : nil, value: hover)
            .accessibilityHidden(true)
    }
}

struct PixelPanelShape: Shape {
    func path(in rect: CGRect) -> Path {
        let x = rect.maxX, y = rect.maxY, a = 4.0, b = 8.0
        let points = [CGPoint(x: b, y: 0), CGPoint(x: x-b, y: 0), CGPoint(x: x-b, y: a), CGPoint(x: x-a, y: a), CGPoint(x: x-a, y: b), CGPoint(x: x, y: b), CGPoint(x: x, y: y-b), CGPoint(x: x-a, y: y-b), CGPoint(x: x-a, y: y-a), CGPoint(x: x-b, y: y-a), CGPoint(x: x-b, y: y), CGPoint(x: b, y: y), CGPoint(x: b, y: y-a), CGPoint(x: a, y: y-a), CGPoint(x: a, y: y-b), CGPoint(x: 0, y: y-b), CGPoint(x: 0, y: b), CGPoint(x: a, y: b), CGPoint(x: a, y: a), CGPoint(x: b, y: a)]
        var path = Path(); path.addLines(points); path.closeSubpath(); return path
    }
}
