import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

private let dark=Color(red:0.13,green:0.18,blue:0.21)
@MainActor private func portrait(_ sample:ButlerMotionSample,size:Double=320,background:Color=dark)->some View {
    ButlerSpritePortrait(expression:.thinking,behavior:.idle,blink:false,glance:0,waving:false,scratching:false,
                         phase:0,duration:2.4,time:0,nod:sample.nod,pose:sample.pose)
        .frame(width:size,height:size).background(background)
}
@MainActor private func manual(_ kind:ButlerGesture.Kind = .scratch)->ButlerPlayback {
    let start=Date(timeIntervalSinceReferenceDate:1000)
    var p=ButlerPlayback();p.update(ButlerMotionInput(enabled:true,behavior:.idle,gesture:nil,riggedScratch:true,attachedScratch:true),at:start.addingTimeInterval(-0.01))
    p.update(ButlerMotionInput(enabled:true,behavior:.idle,gesture:ButlerGesture(kind:kind,started:start),riggedScratch:true,attachedScratch:true),at:start)
    return p
}
struct AttachmentGrid:View {
    let phases:[Double],title:String
    let returningAt:Double?
    let greeting:Bool
    let background:Color
    init(phases:[Double],title:String,returningAt:Double?=nil,greeting:Bool=false,background:Color=dark) {self.phases=phases;self.title=title;self.returningAt=returningAt;self.greeting=greeting;self.background=background}
    @MainActor private func sample(_ phase:Double)->ButlerMotionSample {
        var p=manual(greeting ? .wave:.scratch)
        if let at=returningAt {p.update(ButlerMotionInput(enabled:true,behavior:.celebrate,gesture:nil,riggedScratch:true,attachedScratch:true),at:Date(timeIntervalSinceReferenceDate:1000+at))}
        return p.sample(at:Date(timeIntervalSinceReferenceDate:1000+phase))
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text(title).font(.system(size:20,weight:.bold,design:.monospaced)).foregroundStyle(.white)
            LazyVGrid(columns:Array(repeating:GridItem(.fixed(336)),count:4),spacing:14) {
                ForEach(phases,id:\.self) {phase in
                    let sample=sample(phase)
                    VStack {
                        portrait(sample,background:background)
                        HStack {portrait(sample,size:56,background:background);portrait(sample,size:80,background:background);Text(String(format:"%.4fs",phase)).font(.system(size:12,design:.monospaced)).foregroundStyle(.white)}
                    }.padding(4).background(dark)
                }
            }
        }.padding(20).background(Color(red:0.08,green:0.11,blue:0.13))
    }
}
@main struct AttachmentAudit {
    @MainActor static func main() throws {
        _=NSApplication.shared
        let folder=URL(fileURLWithPath:CommandLine.arguments[1]);try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        func write<V:View>(_ view:V,_ name:String) throws {
            let r=ImageRenderer(content:view);r.scale=1
            guard let cg=r.cgImage,let png=NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]) else {fatalError("Native attachment render failed")}
            try png.write(to:folder.appendingPathComponent(name),options:.withoutOverwriting)
        }
        let phases=[0.0,0.0001,0.01,0.05,0.1,0.2,0.35,0.5,0.65,0.85,1.1,1.4,1.65,1.8,2.0,2.1,2.25,2.35,2.3999,2.4]
        try write(AttachmentGrid(phases:phases,title:"RENDERER6 / ATTACHED ENTRY, CONTACT AND RETURN / 2.4s"),"scratch.png")
        try write(AttachmentGrid(phases:[0,0.0001,0.01,0.05,2.35,2.39,2.3999,2.4],title:"RENDERER6 / REST JOIN / CONTRASTING BACKGROUND",background:Color(red:0.82,green:0.69,blue:0.52)),"rest-joins-light.png")
        try write(AttachmentGrid(phases:[0,0.0001,0.01,0.05,2.35,2.39,2.3999,2.4],title:"RENDERER6 / REST JOIN / TRANSPARENT",background:.clear),"rest-joins-transparent.png")
        try write(AttachmentGrid(phases:[0,0.1,0.2,0.3,0.42,0.54,1.39,1.5,1.65,1.799,1.8,1.9],title:"RENDERER6 / NEW REST ↔ EXISTING WHOLE GREETING POSES",greeting:true),"greeting-joins.png")
        try write(portrait(.rest,background:.clear),"transparent-rest.png")
        try write(portrait(manual().sample(at:Date(timeIntervalSinceReferenceDate:1001.1)),background:.clear),"transparent-contact.png")
        try write(ButlerSpritePortrait(expression:.thinking,behavior:.idle,blink:false,glance:0,waving:false,scratching:false,phase:0,duration:1.8,time:0,nod:0)
            .environment(\.butlerSpriteVersion,5).frame(width:320,height:320),"historical5-rest.png")
        func pixels<V:View>(_ view:V)->[UInt8] {
            let renderer=ImageRenderer(content:view);renderer.scale=1
            guard let cg=renderer.cgImage,cg.width==320,cg.height==320 else {fatalError("Exact pixel dimensions required")}
            var bytes=[UInt8](repeating:0,count:320*320*4)
            bytes.withUnsafeMutableBytes {buffer in
                let c=CGContext(data:buffer.baseAddress,width:320,height:320,bitsPerComponent:8,bytesPerRow:320*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
                c.draw(cg,in:CGRect(x:0,y:0,width:320,height:320))
            }
            return bytes
        }
        let rest=pixels(portrait(.rest,background:.clear))
        var joins:[String:Int]=[:]
        for phase in [0.0001,0.01,2.3999,2.4] {
            let actual=pixels(portrait(manual().sample(at:Date(timeIntervalSinceReferenceDate:1000+phase)),background:.clear))
            let count=stride(from:0,to:rest.count,by:4).filter {i in rest[i..<i+4] != actual[i..<i+4]}.count
            joins[String(format:"%.4f",phase)]=count
            precondition(count==0,"Actual near-zero/end composite must not switch a replacement patch")
        }
        let transparent=stride(from:3,to:rest.count,by:4).filter {rest[$0]==0}.count
        let opaque=stride(from:3,to:rest.count,by:4).filter {rest[$0]==255}.count
        precondition(transparent>0 && opaque>0,"Own resting portrait must preserve genuine transparency")
        try JSONSerialization.data(withJSONObject:["result":"PASS","exact320pxCompositeJoinDifferences":joins,"transparentPixels":transparent,"opaquePixels":opaque,"scope":"Actual shared native renderer pixels; not owner animation acceptance or displayed frame pacing"],options:[.prettyPrinted,.sortedKeys])
            .write(to:folder.appendingPathComponent("composite-joins.json"),options:.withoutOverwriting)
        for phase in [0.1,0.35,0.65,1.1,1.7,2.1,2.35] {
            try write(AttachmentGrid(phases:[phase,phase+0.05,phase+0.15,phase+0.3,phase+0.45,phase+0.6,phase+0.65,phase+0.7],title:String(format:"RENDERER6 / FROZEN INTERRUPTION AT %.2fs / ≤650ms RETURN",phase),returningAt:phase),String(format:"withdrawal-%.2f.png",phase))
        }
        let start=Date(timeIntervalSinceReferenceDate:1000)
        for mode in ["scratch","thinking","greeting"] {
            let count=mode=="thinking" ? 120:mode=="scratch" ? 96:72
            let url=folder.appendingPathComponent(mode+".gif")
            guard let d=CGImageDestinationCreateWithURL(url as CFURL,UTType.gif.identifier as CFString,count,nil) else {fatalError("Clip destination failed")}
            CGImageDestinationSetProperties(d,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
            var p=manual(mode=="greeting" ? .wave:.scratch)
            if mode=="thinking" {p=ButlerPlayback();p.update(ButlerMotionInput(enabled:true,behavior:.thinking,gesture:nil,riggedScratch:true,attachedScratch:true),at:start)}
            for i in 0..<count {
                let sample=p.sample(at:start.addingTimeInterval(Double(i)/30))
                let renderer=ImageRenderer(content:portrait(sample).padding(16).background(dark))
                guard let cg=renderer.cgImage else {fatalError("Actual controller frame failed")}
                // GIF stores centiseconds: 3/3/4 matches three30Hz samples per100ms.
                let delay:Double=i%3==2 ? 0.04:0.03
                CGImageDestinationAddImage(d,cg,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:delay]] as CFDictionary)
            }
            guard CGImageDestinationFinalize(d) else {fatalError("Clip finalization failed")}
        }
        print("PASS: actual renderer6 rest/entry/contact/greeting joins, seven frozen withdrawals, three30Hz-sampled shared-controller GIFs. Not a displayed-fps or owner aesthetic-acceptance test.")
    }
}
