import SwiftUI
import AppKit

/// Immutable, registered production artwork. Original kit art is a separate resource.
enum ButlerSpriteAssets {
    struct Sheet {
        let frames:[CGImage]
        let offsets:[CGPoint]
        let scales:[Double]
        let topGutter:Int
    }
    private static func load(_ name:String,count:Int,offsets:[CGPoint],width:Int=1448,height:Int=1086,columns:Int=4,scales:[Double]?=nil,indices:[Int]?=nil,topGutter:Int=0)->Sheet? {
        #if UI_WORKER_STANDALONE
        let bundle:Bundle?=Bundle.main
        #else
        let bundle=WorkshopAssets.bundle
        #endif
        guard let url=bundle?.url(forResource:name,withExtension:"png"),let image=NSImage(contentsOf:url),
              let pixels=image.cgImage(forProposedRect:nil,context:nil,hints:nil),pixels.width == width,pixels.height == height,
              offsets.count == count,scales == nil || scales?.count == count else {return nil}
        let cell=width/columns
        guard topGutter>=0,topGutter<cell else {return nil}
        let selected=indices ?? Array(0..<count)
        guard selected.count==count,selected.allSatisfy({$0>=0 && $0<columns*(height/cell)}) else {return nil}
        var frames:[CGImage]=[]
        for index in selected {
            guard let frame=pixels.cropping(to:CGRect(x:(index%columns)*cell,y:(index/columns)*cell+topGutter,width:cell,height:cell-topGutter)) else {return nil}
            frames.append(frame)
        }
        return Sheet(frames:frames,offsets:offsets,scales:scales ?? Array(repeating:1,count:count),topGutter:topGutter)
    }
    static let thinking=load("ButlerThinking-v2",count:12,offsets:[CGPoint(x:0,y:0),CGPoint(x:5.75,y:-0.5),CGPoint(x:10.5,y:-0.5),CGPoint(x:5,y:-0.25),CGPoint(x:1.5,y:2.5),CGPoint(x:5,y:2.25),CGPoint(x:10,y:2.5),CGPoint(x:4.75,y:2.25),CGPoint(x:1.5,y:1.5),CGPoint(x:5.5,y:1.5),CGPoint(x:8,y:1.5),CGPoint(x:3.5,y:1.5)])
    // The lower wave rows do not form a valid grid. Use only the four inspected
    // top-row poses, then play them backwards to return to rest.
    static let wave=load("ButlerWave-v2",count:4,offsets:[CGPoint(x:2.25,y:1.5),CGPoint(x:3.5,y:1.75),CGPoint(x:5.5,y:1.75),CGPoint(x:4,y:1.5)])
    static let legacyGreeting:Sheet? = {
        // Measured cyan-eye centres in the four 627px cells. Scale and translate
        // the complete bust to the same lenses as the 362px thinking/rest art.
        let eyes:[(Double,Double,Double)]=[(293.5,437,317.5),(288,430,317.5),(296.5,440.5,304),(289,431.5,304)]
        let scales=eyes.map { (84.5/362)/(($0.1-$0.0)/627) }
        let offsets=zip(eyes,scales).map { eye,scale in
            CGPoint(x:(158/362-(eye.0/627-0.5)*scale-0.5)*362,y:(179/362-(eye.2/627-0.5)*scale-0.5)*362)
        }
        return load("ButlerGreeting-v3",count:4,offsets:offsets,width:1254,height:1254,columns:2,scales:scales)
    }()
    // Only the four inspected middle-row cells are accepted. Other generated
    // cells include clipped forearms and must never be exposed by this renderer.
    // Exclude the three atlas-gutter rows containing debris from the row above.
    // Restore that space in layout, preserving every character pixel/anchor.
    // One transform preserves the stable body; no per-pose resizing or masks.
    static let greetingV4=load("ButlerGreeting-v4",count:4,
        offsets:Array(repeating:CGPoint(x:2.3988,y:1.6633),count:4),
        scales:Array(repeating:84.5/86.5,count:4),indices:[4,5,6,7],topGutter:3)
    static func greeting(version:Int)->Sheet? {version>=3 ? greetingV4 : legacyGreeting}
    static func available(version:Int)->Bool {thinking != nil && wave != nil && greeting(version:version) != nil}
    static var available:Bool {available(version:3)}
}
struct ButlerSpritePortrait:View {
    @Environment(\.butlerSpriteVersion) private var artworkVersion
    let expression:ButlerExpression
    let behavior:ButlerBehavior
    let blink:Bool,glance:Int
    let waving:Bool,scratching:Bool
    let phase:Double,duration:Double,time:Double,nod:Double
    var pose: ButlerPose? = nil
    private func art(_ sheet:ButlerSpriteAssets.Sheet,_ index:Int)->some View {
        GeometryReader { bounds in
            VStack(spacing:0) {
                Color.clear.frame(height:Double(sheet.topGutter)/362*bounds.size.height)
                Image(decorative:sheet.frames[index],scale:1).resizable().interpolation(.none).scaledToFit()
                    .frame(width:bounds.size.width,height:Double(362-sheet.topGutter)/362*bounds.size.height)
            }.frame(width:bounds.size.width,height:bounds.size.height)
                .scaleEffect(sheet.scales[index])
                .offset(x:sheet.offsets[index].x/362*bounds.size.width,y:sheet.offsets[index].y/362*bounds.size.height)
        }
    }
    var body:some View {
        if let still=ButlerSpriteAssets.thinking {
            let sample=ButlerClipSample(phase:phase,duration:duration,active:waving || scratching)
            let posed = pose != nil || sample.active
            let resolvedWave = pose.map { $0.kind == .wave } ?? waving
            let resolvedFrame = pose?.frame ?? (waving ? sample.waveFrame : sample.thinkingFrame)
            let greeting=ButlerSpriteAssets.greeting(version:artworkVersion)
            let heldGreeting=resolvedWave && posed && resolvedFrame>=4 && greeting != nil
            let sheet=heldGreeting ? greeting! : resolvedWave ? ButlerSpriteAssets.wave ?? still : still
            let index=heldGreeting ? resolvedFrame-4 : resolvedWave ? min(3,resolvedFrame) : resolvedFrame
            ZStack {
                // Each pose is a complete, attached character. Registration keeps
                // the lenses aligned without cutting or rotating pieces of his head.
                #if !UI_WORKER_STANDALONE || UI_WORKER_ART_V6
                if artworkVersion>=6 && (!resolvedWave || resolvedFrame==0) {
                    let attached=resolvedWave ? ButlerAttachedState(frame:0) : pose?.armPhase.map {ButlerAttachedState(phase:$0,duration:pose?.armDuration ?? duration,returning:pose?.armReturn)} ?? (pose == nil && sample.active ? ButlerAttachedState(phase:phase,duration:duration):ButlerAttachedState(frame:posed ? resolvedFrame : 0))
                    ButlerAttachedPortrait(image:still.frames[0],state:attached)
                } else {
                    version5Art(still:still,posed:posed,resolvedWave:resolvedWave,resolvedFrame:resolvedFrame,sample:sample,sheet:sheet,index:index,heldGreeting:heldGreeting)
                }
                #else
                version5Art(still:still,posed:posed,resolvedWave:resolvedWave,resolvedFrame:resolvedFrame,sample:sample,sheet:sheet,index:index,heldGreeting:heldGreeting)
                #endif
                ButlerFace(expression:expression,blink:blink,glance:glance,centers:[0.437,0.670])
                if behavior != .idle && behavior != .rest { ButlerEmote(behavior:behavior,phase:time) }
            }.rotationEffect(.degrees(nod*3),anchor:UnitPoint(x:0.52,y:0.78)).offset(y:nod)
        }
    }
    @ViewBuilder private func version5Art(still:ButlerSpriteAssets.Sheet,posed:Bool,resolvedWave:Bool,resolvedFrame:Int,sample:ButlerClipSample,sheet:ButlerSpriteAssets.Sheet,index:Int,heldGreeting:Bool)->some View {
                #if !UI_WORKER_STANDALONE || UI_WORKER_ART_V5 || UI_WORKER_ART_V6
                if artworkVersion>=5 && !resolvedWave {
                    let contact=pose?.armPhase.map {ButlerContactState(phase:$0,duration:pose?.armDuration ?? duration,returning:pose?.armReturn)} ?? (pose == nil && sample.active ? ButlerContactState(phase:phase,duration:duration):ButlerContactState(frame:posed ? resolvedFrame : 0))
                    if contact.arm.isRest {art(still,0)} else {
                        ButlerArmRig(state:contact.arm,front:false)
                        art(still,0)
                        ButlerContactRig(contact:contact,front:true)
                    }
                } else {
                    version4Art(still:still,posed:posed,resolvedWave:resolvedWave,resolvedFrame:resolvedFrame,sample:sample,sheet:sheet,index:index,heldGreeting:heldGreeting)
                }
                #else
                version4Art(still:still,posed:posed,resolvedWave:resolvedWave,resolvedFrame:resolvedFrame,sample:sample,sheet:sheet,index:index,heldGreeting:heldGreeting)
                #endif
    }
    @ViewBuilder private func version4Art(still:ButlerSpriteAssets.Sheet,posed:Bool,resolvedWave:Bool,resolvedFrame:Int,sample:ButlerClipSample,sheet:ButlerSpriteAssets.Sheet,index:Int,heldGreeting:Bool)->some View {
                #if !UI_WORKER_STANDALONE || UI_WORKER_ART_V4 || UI_WORKER_ART_V5 || UI_WORKER_ART_V6
                if artworkVersion>=4 && !resolvedWave {
                    let arm=pose?.armPhase.map {ButlerArmRigState(phase:$0,duration:pose?.armDuration ?? duration,returning:pose?.armReturn)} ?? (pose == nil && sample.active ? ButlerArmRigState(phase:phase,duration:duration):ButlerArmRigState(frame:posed ? resolvedFrame : 0))
                    if arm.isRest {art(still,0)} else {
                        ButlerArmRig(state:arm,front:false)
                        art(still,0)
                        ButlerArmRig(state:arm,front:true)
                    }
                } else {
                    art(posed && (heldGreeting || index != 0) ? sheet : still,posed ? index : 0)
                }
                #else
                art(posed && (heldGreeting || index != 0) ? sheet : still,posed ? index : 0)
                #endif
    }
}
