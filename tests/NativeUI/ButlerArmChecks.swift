import SwiftUI
import AppKit

@main struct ButlerArmChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        var checks=0
        func check(_ value:Bool,_ message:String) {precondition(value,message);checks+=1}
        func input(_ behavior:ButlerBehavior,enabled:Bool=true,gesture:ButlerGesture?=nil)->ButlerMotionInput {
            ButlerMotionInput(enabled:enabled,behavior:behavior,gesture:gesture,riggedScratch:true)
        }
        func arm(_ sample:ButlerMotionSample)->ButlerArmRigState {
            guard let pose=sample.pose,pose.kind == .scratch else{return ButlerArmRigState(frame:0)}
            return pose.armPhase.map {ButlerArmRigState(phase:$0,duration:pose.armDuration,returning:pose.armReturn)} ?? ButlerArmRigState(frame:pose.frame)
        }
        let start=Date(timeIntervalSinceReferenceDate:1000)
        func date(_ time:Double)->Date {start.addingTimeInterval(time)}
        func manual()->ButlerPlayback {
            var p=ButlerPlayback();p.update(input(.idle),at:date(-0.01))
            p.update(input(.idle,gesture:ButlerGesture(kind:.scratch,started:start)),at:start);return p
        }
        func distance(_ a:CGPoint,_ b:CGPoint)->Double {hypot(a.x-b.x,a.y-b.y)}
        func same(_ a:ButlerArmRigState,_ b:ButlerArmRigState)->Bool {
            distance(a.elbow,b.elbow)<1e-9 && distance(a.wrist,b.wrist)<1e-9 && abs(a.handAngle-b.handAngle)<1e-9 && abs(a.curl-b.curl)<1e-9
        }
        func geometry(_ state:ButlerArmRigState) {
            check([state.elbow.x,state.elbow.y,state.wrist.x,state.wrist.y,state.handAngle,state.curl].allSatisfy(\.isFinite),"Finite actual rig geometry")
            check(abs(distance(state.shoulder,state.elbow)-80)<1e-9,"Upper-arm length never stretches")
            check(abs(distance(state.elbow,state.wrist)-70)<1e-9,"Forearm length never stretches")
            check((0...1).contains(state.curl),"Finger articulation is bounded")
        }
        let rest=ButlerArmRigState(frame:0)
        var maximumStep=0.0
        for duration in [1.8,2.6] {
            var previous=rest
            for tick in 0...Int(duration*240) {
                let next=ButlerArmRigState(phase:Double(tick)/240,duration:duration)
                geometry(next);if Double(tick)/240>=ButlerArmRigState.entry(duration:duration) && Double(tick)/240<duration-ButlerArmRigState.leave(duration:duration) {check(next.elbow.y+17<352,"Contact elbow hub fits completely inside portrait with margin")};maximumStep=max(maximumStep,distance(previous.wrist,next.wrist));previous=next
            }
            check(same(previous,rest),"Full cycle ends at exact rest")
            for boundary in [0.0,ButlerArmRigState.entry(duration:duration),duration-ButlerArmRigState.leave(duration:duration),duration] {
                let left=ButlerArmRigState(phase:boundary-1e-7,duration:duration)
                let right=ButlerArmRigState(phase:boundary+1e-7,duration:duration)
                check(distance(left.wrist,right.wrist)<0.001,"No geometric jump at rise/contact/release/rest boundary")
            }
        }
        for phase in [0.10,0.30,0.70,1.20,1.67] {
            var p=manual();let before=p.sample(at:date(phase));p.update(input(.celebrate),at:date(phase))
            check(same(arm(before),arm(p.sample(at:date(phase)))),"Interruption freezes exact current arm, including legacy frame0")
            for step in 0...96 {geometry(arm(p.sample(at:date(phase+Double(step)/240))))}
            check(same(arm(p.sample(at:date(phase+0.4))),rest),"Every interruption returns to rest within400ms")
        }
        for gate in [0.10,0.70,1.67] {
            var p=manual();p.update(input(.idle,enabled:false),at:date(gate))
            check(same(arm(p.sample(at:date(gate))),rest),"Hard motion gate resets immediately")
            p.update(input(.idle,gesture:ButlerGesture(kind:.scratch,started:start)),at:date(gate+0.01))
            check(same(arm(p.sample(at:date(gate+0.1))),rest),"Reactivation consumes old manual gesture")
        }
        var automatic = ButlerPlayback()
        automatic.update(input(.thinking), at: start)
        let thinking = automatic.sample(at: date(0.7))
        check(thinking.pose?.armPhase != nil && thinking.pose?.armDuration == 2.6, "Automatic thinking uses continuous 2.6s arm clip")
        automatic.update(input(.celebrate), at: date(0.7))
        check(same(arm(thinking), arm(automatic.sample(at: date(0.7)))), "Real status change preserves exact continuous thinking pose")
        check(same(arm(automatic.sample(at: date(1.1))), rest), "Status-change return reaches exact rest")
        var legacy = ButlerPlayback()
        legacy.update(ButlerMotionInput(enabled:true,behavior:.thinking,gesture:nil), at:start)
        check(legacy.sample(at:date(0.7)).pose?.armPhase == nil, "Historical default never opts into renderer4 arm")
        for invalid in [Double.nan,.infinity,-1] {
            check(same(ButlerArmRigState(phase:invalid,duration:1.8),rest),"Invalid phase rests")
            check(same(ButlerArmRigState(phase:0.1,duration:invalid),rest),"Invalid duration rests")
            check(same(ButlerArmRigState(phase:0.1,duration:1.8,returning:invalid),rest),"Invalid withdrawal rests")
        }
        print("PASS: \(checks) renderer4 geometry, interruption and motion-gate checks; max wrist step at 240Hz = \(maximumStep)")
    }
}
