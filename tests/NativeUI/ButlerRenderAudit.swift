import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

private let auditRendererVersion:Int = 3

/// Export actual shared-controller frames; this is not a displayed-fps test.
@MainActor func writeGreetingClip(_ url:URL) throws {
    let count=48
    guard let destination=CGImageDestinationCreateWithURL(url as CFURL,UTType.gif.identifier as CFString,count,nil) else {fatalError("GIF destination failed")}
    CGImageDestinationSetProperties(destination,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
    let start=Date(timeIntervalSinceReferenceDate:1000)
    var playback=ButlerPlayback()
    playback.update(ButlerMotionInput(enabled:true,behavior:.idle,gesture:nil),at:start)
    let gesture=ButlerGesture(kind:.wave,started:start.addingTimeInterval(0.001))
    playback.update(ButlerMotionInput(enabled:true,behavior:.idle,gesture:gesture),at:gesture.started)
    for i in 0..<count {
        let sample=playback.sample(at:start.addingTimeInterval(Double(i)/20))
        let renderer=ImageRenderer(content:ButlerSpritePortrait(expression:.happy,behavior:.idle,blink:false,glance:0,waving:false,scratching:false,phase:0,duration:1.8,time:0,nod:sample.nod,pose:sample.pose)
            .environment(\.butlerSpriteVersion,auditRendererVersion).frame(width:320,height:320).padding(16).background(Color(red:0.13,green:0.18,blue:0.21)))
        guard let image=renderer.cgImage else {fatalError("GIF frame failed")}
        CGImageDestinationAddImage(destination,image,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:0.05,kCGImagePropertyGIFUnclampedDelayTime:0.05]] as CFDictionary)
    }
    guard CGImageDestinationFinalize(destination) else {fatalError("GIF finalization failed")}
}

struct ReviewGrid: View {
    let wave: Bool
    let samples: [Double]
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(wave ? "PRODUCTION GREETING / 1.8 SECONDS" : "PRODUCTION BEARD SCRATCH / 1.8 SECONDS").font(.system(size: 22, weight: .bold, design: .monospaced)).foregroundStyle(.white)
            LazyVGrid(columns: Array(repeating:GridItem(.fixed(245)),count:4), spacing:20) {
                ForEach(samples.indices,id: \.self) { index in
                    VStack(spacing: 6) {
                        ButlerSpritePortrait(expression:wave ? .happy : .thinking, behavior:.idle,blink:false,glance:0,waving:wave,scratching:!wave,phase:samples[index],duration:1.8,time:0,nod:0).environment(\.butlerSpriteVersion,auditRendererVersion).frame(width:225,height:225)
                        Text(String(format:"%.3f s",samples[index])).font(.system(size:15,design:.monospaced)).foregroundStyle(.white)
                    }.padding(10).background(Color(red:0.13,green:0.18,blue:0.21))
                }
            }
        }.padding(24).background(Color(red:0.08,green:0.11,blue:0.13))
    }
}
struct StatusTransitionGrid: View {
    private let samples = [0.65,0.7,0.74,0.80,0.88,0.96,1.04,1.08]
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("PRODUCTION CONTROLLER / WORKING → SUCCESS").font(.system(size:22,weight:.bold,design:.monospaced)).foregroundStyle(.white)
            Text("Face/status change at 0.700 s; the same complete hand pose lowers before rest.").font(.system(size:15,design:.monospaced)).foregroundStyle(.white)
            LazyVGrid(columns:Array(repeating:GridItem(.fixed(245)),count:4),spacing:20) {
                ForEach(samples.indices,id:\.self) { index in
                    let phase = samples[index]
                    let state = ButlerStatusTransition(elapsed:phase,riggedScratch:auditRendererVersion>=4)
                    VStack(spacing:6) {
                        ButlerSpritePortrait(expression:state.expression,behavior:state.behavior,blink:false,glance:0,waving:false,scratching:false,
                                             phase:0,duration:1.8,time:0,nod:state.performance.nod,pose:state.performance.pose).environment(\.butlerSpriteVersion,auditRendererVersion).frame(width:225,height:225)
                        Text(String(format:"%.3f s / %@",phase,state.expression.title)).font(.system(size:14,design:.monospaced)).foregroundStyle(.white)
                        ButlerSpritePortrait(expression:state.expression,behavior:.idle,blink:false,glance:0,waving:false,scratching:false,
                                             phase:0,duration:1.8,time:0,nod:state.performance.nod,pose:state.performance.pose).environment(\.butlerSpriteVersion,auditRendererVersion).frame(width:56,height:56)
                    }.padding(10).background(Color(red:0.13,green:0.18,blue:0.21))
                }
            }
        }.padding(24).background(Color(red:0.08,green:0.11,blue:0.13))
    }
}
struct GreetingScaleGrid: View {
    let samples=[0.30,0.42,0.54,0.66,0.78,0.90,1.02,1.39]
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("PRODUCTION WAVE / 320px STAGE + 56px DOCK").font(.system(size:20,weight:.bold,design:.monospaced)).foregroundStyle(.white)
            LazyVGrid(columns:Array(repeating:GridItem(.fixed(340)),count:4),spacing:16) {
                ForEach(samples.indices,id:\.self) { i in
                    VStack {
                        ButlerSpritePortrait(expression:.happy,behavior:.idle,blink:false,glance:0,waving:true,scratching:false,phase:samples[i],duration:1.8,time:0,nod:0).environment(\.butlerSpriteVersion,auditRendererVersion).frame(width:320,height:320)
                        ButlerSpritePortrait(expression:.happy,behavior:.idle,blink:false,glance:0,waving:true,scratching:false,phase:samples[i],duration:1.8,time:0,nod:0).environment(\.butlerSpriteVersion,auditRendererVersion).frame(width:56,height:56)
                        Text(String(format:"%.2f s",samples[i])).foregroundStyle(.white)
                    }.padding(8).background(Color(red:0.13,green:0.18,blue:0.21))
                }
            }
        }.padding(24).background(Color(red:0.08,green:0.11,blue:0.13))
    }
}
struct ScratchScaleGrid: View {
    let samples=[0.374,0.576,0.69,0.77,0.87,0.98,1.10,1.475]
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("PRODUCTION CONTACT / 320px STAGE + 80px + 56px").font(.system(size:20,weight:.bold,design:.monospaced)).foregroundStyle(.white)
            LazyVGrid(columns:Array(repeating:GridItem(.fixed(340)),count:4),spacing:16) {
                ForEach(samples.indices,id:\.self) { i in
                    VStack {
                        ButlerSpritePortrait(expression:.thinking,behavior:.idle,blink:false,glance:0,waving:false,scratching:true,phase:samples[i],duration:1.8,time:0,nod:0).environment(\.butlerSpriteVersion,auditRendererVersion).frame(width:320,height:320)
                        ButlerSpritePortrait(expression:.thinking,behavior:.idle,blink:false,glance:0,waving:false,scratching:true,phase:samples[i],duration:1.8,time:0,nod:0).environment(\.butlerSpriteVersion,auditRendererVersion).frame(width:56,height:56)
                        ButlerSpritePortrait(expression:.thinking,behavior:.idle,blink:false,glance:0,waving:false,scratching:true,phase:samples[i],duration:1.8,time:0,nod:0).environment(\.butlerSpriteVersion,auditRendererVersion).frame(width:80,height:80)
                        Text(String(format:"%.2f s",samples[i])).foregroundStyle(.white)
                    }.padding(8).background(Color(red:0.13,green:0.18,blue:0.21))
                }
            }
        }.padding(24).background(Color(red:0.08,green:0.11,blue:0.13))
    }
}
@main struct RenderAudit {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        guard CommandLine.arguments.count == 2, ButlerSpriteAssets.available else { fatalError("Exact output folder and all production artwork required") }
        let folder=URL(fileURLWithPath:CommandLine.arguments[1]);guard !FileManager.default.fileExists(atPath:folder.path) else {fatalError("Output folder must be new")}
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        for wave in [true,false] {
            let times=wave ? [0,0.10,0.20,0.30,0.42,0.54,0.66,0.78,0.90,1.02,1.39,1.50,1.65,1.799] : ButlerClipSample.scratchReviewPhases(duration:1.8)
            let renderer=ImageRenderer(content:ReviewGrid(wave:wave,samples:times));renderer.scale=1
            guard let image=renderer.nsImage,let tiff=image.tiffRepresentation,let rep=NSBitmapImageRep(data:tiff),let png=rep.representation(using:.png,properties:[:]) else {fatalError("Native render failed")}
            try png.write(to:folder.appendingPathComponent(wave ? "greeting.png" : "scratch.png"),options:.withoutOverwriting)
        }
        let transition=ImageRenderer(content:StatusTransitionGrid());transition.scale=1
        guard let image=transition.nsImage,let tiff=image.tiffRepresentation,let rep=NSBitmapImageRep(data:tiff),let png=rep.representation(using:.png,properties:[:]) else {fatalError("Transition render failed")}
        try png.write(to:folder.appendingPathComponent("working-to-success.png"),options:.withoutOverwriting)
        let scales=ImageRenderer(content:GreetingScaleGrid());scales.scale=1
        guard let scaleImage=scales.cgImage,let scalePNG=NSBitmapImageRep(cgImage:scaleImage).representation(using:.png,properties:[:]) else {fatalError("Scale render failed")}
        try scalePNG.write(to:folder.appendingPathComponent("greeting-scales.png"),options:.withoutOverwriting)
        let scratchScales=ImageRenderer(content:ScratchScaleGrid());scratchScales.scale=1
        guard let scratchImage=scratchScales.cgImage,let scratchPNG=NSBitmapImageRep(cgImage:scratchImage).representation(using:.png,properties:[:]) else {fatalError("Scratch scale render failed")}
        try scratchPNG.write(to:folder.appendingPathComponent("scratch-scales.png"),options:.withoutOverwriting)
        // Verify that the renderer exposes only the four inspected uncropped cells.
        guard let accepted=ButlerSpriteAssets.greetingV4,
              let url=Bundle.main.url(forResource:"ButlerGreeting-v4",withExtension:"png"),
              let sheet=NSImage(contentsOf:url)?.cgImage(forProposedRect:nil,context:nil,hints:nil),accepted.frames.count==4,accepted.topGutter==3 else {fatalError("Accepted artwork unavailable")}
        for i in 0..<4 {
            let expected=sheet.cropping(to:CGRect(x:i*362,y:365,width:362,height:359))!
            let a=NSBitmapImageRep(cgImage:accepted.frames[i]),b=NSBitmapImageRep(cgImage:expected)
            guard a.representation(using:.png,properties:[:])==b.representation(using:.png,properties:[:]) else {fatalError("Uninspected cell was selected")}
        }
        try Data("PASS: exactly middle-row cells4,5,6,7 with 3px top atlas gutter excluded; every remaining source pixel retained byte-for-byte, restored 3px layout space; no clipped entry/return cells selected.\n".utf8).write(to:folder.appendingPathComponent("selected-cell-check.txt"),options:.withoutOverwriting)
        try writeGreetingClip(folder.appendingPathComponent("rendered-greeting.gif"))
        for automatic in [false,true] {
            let count=automatic ? 72 : 48
            let url=folder.appendingPathComponent(automatic ? "automatic-thinking.gif" : "manual-scratch.gif")
            guard let destination=CGImageDestinationCreateWithURL(url as CFURL,UTType.gif.identifier as CFString,count,nil) else {fatalError("GIF failed")}
            CGImageDestinationSetProperties(destination,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
            let start=Date(timeIntervalSinceReferenceDate:1000)
            var playback=ButlerPlayback()
            playback.update(ButlerMotionInput(enabled:true,behavior:automatic ? .thinking : .idle,gesture:nil,riggedScratch:auditRendererVersion>=4),at:start)
            if !automatic {
                let gesture=ButlerGesture(kind:.scratch,started:start.addingTimeInterval(0.001))
                playback.update(ButlerMotionInput(enabled:true,behavior:.idle,gesture:gesture,riggedScratch:auditRendererVersion>=4),at:gesture.started)
            }
            for i in 0..<count {
                let sample=playback.sample(at:start.addingTimeInterval(Double(i)/20))
                let view=ButlerSpritePortrait(expression:.thinking,behavior:.idle,blink:false,glance:0,waving:false,scratching:false,
                                             phase:0,duration:1.8,time:0,nod:sample.nod,pose:sample.pose)
                    .environment(\.butlerSpriteVersion,auditRendererVersion).frame(width:320,height:320).padding(16).background(Color(red:0.13,green:0.18,blue:0.21))
                let frame=ImageRenderer(content:view)
                guard let image=frame.cgImage else {fatalError("Frame failed")}
                CGImageDestinationAddImage(destination,image,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:0.05]] as CFDictionary)
            }
            guard CGImageDestinationFinalize(destination) else {fatalError("GIF finish failed")}
        }
        var milliseconds:[Double]=[]
        for index in 0..<120 {
            let started=DispatchTime.now().uptimeNanoseconds
            try autoreleasepool {
                let phase=Double(index)/120*1.8
                let state=ButlerStatusTransition(elapsed:phase,riggedScratch:auditRendererVersion>=4)
                let renderer=ImageRenderer(content:ButlerSpritePortrait(expression:state.expression,behavior:state.behavior,blink:false,glance:0,waving:false,scratching:false,phase:0,duration:1.8,time:0,nod:state.performance.nod,pose:state.performance.pose).environment(\.butlerSpriteVersion,auditRendererVersion).frame(width:320,height:320))
                guard let pixels=renderer.cgImage,pixels.width==320,pixels.height==320 else {throw CocoaError(.coderInvalidValue)}
            }
            milliseconds.append(Double(DispatchTime.now().uptimeNanoseconds-started)/1_000_000)
        }
        let sorted=milliseconds.sorted()
        let result:[String:Any]=["rendererVersion":auditRendererVersion,"samples":120,"renderPixels":320,"meanMilliseconds":milliseconds.reduce(0,+)/120,"p95Milliseconds":sorted[113],"maximumMilliseconds":sorted.last!,"scope":"Offscreen production controller plus SwiftUI renderer only; not whole-window energy, lifecycle or displayed frame pacing"]
        try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("render-performance.json"),options:.withoutOverwriting)
        print("PASS: four native production-renderer contact sheets, selected-cell verification and 120 offscreen frame renders; no screenshot or model call")
    }
}
