import SwiftUI
import AppKit

@main struct ButlerContactChecks {
    @MainActor static func main() {
        _ = NSApplication.shared
        var checks=0,maximumStep=0.0,maximumTipStep=0.0
        func check(_ value:Bool,_ message:String) {precondition(value,message);checks+=1}
        func distance(_ a:CGPoint,_ b:CGPoint)->Double {hypot(a.x-b.x,a.y-b.y)}
        let rest=ButlerContactState(frame:0)
        check(EnvironmentValues().butlerSpriteVersion==5,"Current fixed-source flag selects renderer5")
        func geometry(_ s:ButlerContactState) {
            check(abs(distance(s.arm.shoulder,s.arm.elbow)-80)<1e-9,"Upper arm cannot stretch")
            check(abs(distance(s.arm.elbow,s.arm.wrist)-70)<1e-9,"Forearm cannot stretch")
            check(s.bends.count==3 && s.bends.allSatisfy {(0...1).contains($0)},"Three bounded finger joints")
            for (index,finger) in s.fingers.enumerated() {
                let vertices=finger.proximal+finger.distal+finger.proximalInset+finger.distalInset+[finger.tip,finger.joint,finger.base]
                check(vertices.allSatisfy {$0.x.isFinite && $0.y.isFinite},"Drawn joint geometry is finite")
                check(abs(distance(finger.base,finger.joint)-distance(rest.fingers[index].base,rest.fingers[index].joint))<1e-8,"Finger proximal length is stable")
            }
        }
        for duration in [1.8,2.6] {
            var previous=rest
            var tipMin=Double.infinity,tipMax=0.0
            for tick in 0...Int(duration*240) {
                let phase=Double(tick)/240,s=ButlerContactState(phase:phase,duration:duration)
                geometry(s)
                maximumStep=max(maximumStep,distance(previous.arm.wrist,s.arm.wrist))
                for (a,b) in zip(previous.fingers,s.fingers) {maximumTipStep=max(maximumTipStep,distance(a.tip,b.tip))}
                if phase>=ButlerContactState.entry(duration:duration),phase<duration-ButlerContactState.leave(duration:duration) {
                    check(s.arm.elbow.y+17<352,"Contact bearing fits above the bust crop")
                    for f in s.fingers {
                        check((118...162).contains(f.tip.x) && (232...283).contains(f.tip.y),"Actual fingertips remain around the lower outer beard, clear of glasses")
                        check((f.proximal+f.distal).allSatisfy {$0.y>228 && $0.y<290},"Whole contact digits stay below the moustache and above collar")
                    }
                    tipMin=min(tipMin,s.fingers[0].tip.y);tipMax=max(tipMax,s.fingers[0].tip.y)
                }
                previous=s
            }
            check(previous==rest,"Full cycle reaches exact canonical rest")
            check(tipMax-tipMin>7,"Contact has a real stroke, visible beyond simple tip shortening")
            for boundary in [0,ButlerContactState.entry(duration:duration),duration-ButlerContactState.leave(duration:duration),duration] {
                let a=ButlerContactState(phase:max(0,boundary-1e-7),duration:duration)
                let b=ButlerContactState(phase:boundary+1e-7,duration:duration)
                check(distance(a.arm.wrist,b.arm.wrist)<0.001,"Continuous wrist at contact/return boundaries")
                check(zip(a.fingers,b.fingers).allSatisfy {distance($0.tip,$1.tip)<0.001},"Continuous fingertip geometry at clip boundaries")
            }
        }
        let start=Date(timeIntervalSinceReferenceDate:1000)
        func date(_ t:Double)->Date {start.addingTimeInterval(t)}
        func input(_ behavior:ButlerBehavior,enabled:Bool=true,gesture:ButlerGesture?=nil)->ButlerMotionInput {ButlerMotionInput(enabled:enabled,behavior:behavior,gesture:gesture,riggedScratch:true)}
        func state(_ sample:ButlerMotionSample)->ButlerContactState {
            guard let pose=sample.pose,pose.kind == .scratch else{return rest}
            return pose.armPhase.map {ButlerContactState(phase:$0,duration:pose.armDuration,returning:pose.armReturn)} ?? ButlerContactState(frame:pose.frame)
        }
        func manual()->ButlerPlayback {
            var p=ButlerPlayback();p.update(input(.idle),at:date(-0.01));p.update(input(.idle,gesture:ButlerGesture(kind:.scratch,started:start)),at:start);return p
        }
        for phase in [0.10,0.30,0.58,0.70,0.85,1.20,1.67] {
            var p=manual();let exact=state(p.sample(at:date(phase)))
            p.update(input(.celebrate),at:date(phase))
            check(state(p.sample(at:date(phase)))==exact,"Ordinary interruption freezes wrist AND phased digits exactly")
            for tick in 0...96 {geometry(state(p.sample(at:date(phase+Double(tick)/240))))}
            check(state(p.sample(at:date(phase+0.4)))==rest,"Bounded withdrawal finishes within400ms")
            var hard=manual();hard.update(input(.idle,enabled:false),at:date(phase))
            check(state(hard.sample(at:date(phase)))==rest,"Motion/reduced/inactive hard gate resets immediately")
            hard.update(input(.idle,gesture:ButlerGesture(kind:.scratch,started:start)),at:date(phase+0.01))
            check(state(hard.sample(at:date(phase+0.1)))==rest,"Old manual event never replays on reactivation")
        }
        for invalid in [Double.nan,.infinity,-1] {
            check(ButlerContactState(phase:invalid,duration:1.8)==rest,"Invalid phase fails to rest")
            check(ButlerContactState(phase:0.1,duration:invalid)==rest,"Invalid duration fails to rest")
            check(ButlerContactState(phase:0.1,duration:1.8,returning:invalid)==rest,"Invalid withdrawal fails to rest")
        }
        FileHandle.standardError.write(Data("Measured240Hz wrist/tip: \(maximumStep)/\(maximumTipStep)\n".utf8))
        check(maximumStep<4 && maximumTipStep<7,"No hidden position jump in dense240Hz samples")
        print("PASS: \(checks) renderer5 drawn-finger/contact/interruption/hard-gate checks; max240Hz wrist/tip steps \(maximumStep)/\(maximumTipStep)")
    }
}
