import SwiftUI
import AppKit

@main struct ButlerAttachmentChecks {
 @MainActor static func main() {
    _=NSApplication.shared
    var checks=0,minimumX=Double.infinity,maximum30HzStep=0.0
    func check(_ value:Bool,_ message:String) {precondition(value,message);checks+=1}
    func distance(_ a:CGPoint,_ b:CGPoint)->Double {Double(hypot(a.x-b.x,a.y-b.y))}
    let rest=ButlerAttachedState(frame:0)
    check(EnvironmentValues().butlerSpriteVersion==6,"Exact current flag selects6")
    check(rest.handOutline.allSatisfy {$0.y>=355},"Entire resting palm/thumb/digits clear the353 crop plus raster margin")
    func geometry(_ s:ButlerAttachedState) {
        check(distance(s.arm.shoulder,CGPoint(x:68,y:300))<1e-9,"Original cyan shoulder socket stays anchored")
        check(distance(s.arm.elbow,CGPoint(x:98,y:325))<1e-9,"Gold elbow cap stays registered")
        check(abs(distance(s.arm.shoulder,s.arm.elbow)-sqrt(1525))<1e-8,"Proximal bone never stretches")
        check(abs(distance(s.arm.elbow,s.arm.wrist)-38)<1e-8,"Forearm never stretches")
        check(s.bends.count==3 && s.bends.allSatisfy {(0...1).contains($0)},"Three bounded joint bends")
        let outline=s.handOutline
        check(outline.allSatisfy {$0.x.isFinite && $0.y.isFinite},"Actual drawn hand polygons stay finite")
        check(outline.allSatisfy {$0.x>=4 && $0.x<=358},"Entire palm/thumb/finger footprint has horizontal raster margin")
        check(outline.allSatisfy {$0.y>225},"Whole moving hand stays clear of lenses/moustache")
        minimumX=min(minimumX,outline.map {Double($0.x)}.min()!)
        for (i,finger) in s.fingers.enumerated() {
            check(abs(distance(finger.base,finger.joint)-distance(rest.fingers[i].base,rest.fingers[i].joint))<1e-8,"Finger segments cannot stretch")
            check(abs(distance(finger.joint,finger.tip)-distance(rest.fingers[i].joint,rest.fingers[i].tip))<1e-8,"Distal segments cannot stretch")
        }
    }
    for duration in [2.4,3.2] {
        check(ButlerAttachedState.reviewPhases(duration:duration).last==duration,"Still inspection endpoint is the exact duration")
        check(ButlerAttachedState(phase:ButlerAttachedState.reviewPhases(duration:duration).last!,duration:duration)==rest,"Stage endpoint has exact own rest geometry")
        for tick in 0...Int(duration*240) {geometry(ButlerAttachedState(phase:Double(tick)/240,duration:duration))}
        var previous=rest
        for tick in 0...Int(duration*30) {
            let s=ButlerAttachedState(phase:Double(tick)/30,duration:duration)
            for (a,b) in zip(previous.handOutline,s.handOutline) {maximum30HzStep=max(maximum30HzStep,distance(a,b))}
            previous=s
        }
        check(previous==rest,"Full new cycle ends at its exact consistent rest")
        for boundary in [0,ButlerAttachedState.entry(duration:duration),duration-ButlerAttachedState.leave(duration:duration),duration] {
            let a=ButlerAttachedState(phase:max(0,boundary-1e-7),duration:duration),b=ButlerAttachedState(phase:boundary+1e-7,duration:duration)
            check(zip(a.handOutline,b.handOutline).allSatisfy {distance($0,$1)<0.001},"No hand geometry jump at clip boundaries")
        }
        for t in stride(from:ButlerAttachedState.entry(duration:duration),to:duration-ButlerAttachedState.leave(duration:duration),by:1.0/240) {
            for f in ButlerAttachedState(phase:t,duration:duration).fingers {
                check((118...165).contains(f.tip.x) && (232...283).contains(f.tip.y),"Contact endpoints remain on lower outer beard")
            }
        }
    }
    let start=Date(timeIntervalSinceReferenceDate:1000)
    func date(_ t:Double)->Date {start.addingTimeInterval(t)}
    func input(_ behavior:ButlerBehavior,enabled:Bool=true,gesture:ButlerGesture?=nil)->ButlerMotionInput {ButlerMotionInput(enabled:enabled,behavior:behavior,gesture:gesture,riggedScratch:true,attachedScratch:true)}
    func manual()->ButlerPlayback {
        var p=ButlerPlayback();p.update(input(.idle),at:date(-0.01));p.update(input(.idle,gesture:ButlerGesture(kind:.scratch,started:start)),at:start);return p
    }
    func state(_ sample:ButlerMotionSample)->ButlerAttachedState {
        guard let p=sample.pose,p.kind == .scratch else{return rest}
        return p.armPhase.map {ButlerAttachedState(phase:$0,duration:p.armDuration,returning:p.armReturn)} ?? ButlerAttachedState(frame:p.frame)
    }
    check(manual().sample(at:date(0.5)).pose?.armDuration==2.4,"New manual scratch gets2.4s only")
    for phase in [0.0001,0.1,0.2,0.35,0.5,0.65,0.85,1.1,1.65,1.8,2.1,2.35,2.3999] {
        var p=manual();let exact=state(p.sample(at:date(phase)))
        p.update(input(.celebrate),at:date(phase))
        check(state(p.sample(at:date(phase)))==exact,"Ordinary change freezes all wrist/finger/layer state")
        for tick in 0...156 {geometry(state(p.sample(at:date(phase+Double(tick)/240))))}
        check(state(p.sample(at:date(phase+0.65001)))==rest,"New withdrawal completes within650ms")
        var hard=manual();hard.update(input(.idle,enabled:false),at:date(phase))
        check(state(hard.sample(at:date(phase)))==rest,"Motion/reduced/inactive gates reach own stable rest immediately")
        hard.update(input(.idle,gesture:ButlerGesture(kind:.scratch,started:start)),at:date(phase+0.01))
        check(state(hard.sample(at:date(phase+0.1)))==rest,"Earlier manual event is consumed on reactivation")
    }
    var automatic=ButlerPlayback();automatic.update(input(.thinking),at:start)
    check(automatic.sample(at:date(1.1)).pose?.armDuration==3.2,"New thinking clip lasts3.2s")
    check(state(automatic.sample(at:date(3.21)))==rest && state(automatic.sample(at:date(5.99)))==rest,"Thinking retains2.8s quiet interval")
    check(automatic.sample(at:date(6.1)).pose?.armDuration==3.2,"Next thinking cycle starts fresh")
    var stale=ButlerPlayback();stale.update(input(.idle),at:date(-0.01));stale.update(input(.idle,gesture:ButlerGesture(kind:.scratch,started:start)),at:date(2.401))
    check(state(stale.sample(at:date(2.5)))==rest,"New2.4s manual expiry refuses stale events")
    var queued=manual();queued.update(input(.idle,gesture:ButlerGesture(kind:.wave,started:date(0.35))),at:date(0.35))
    check(queued.sample(at:date(0.6)).pose?.kind == .scratch,"Queued wave waits for current arm to lower")
    check(queued.sample(at:date(1.1)).pose?.kind == .wave && queued.sample(at:date(1.1)).pose?.armDuration==1.8,"Wave retains1.8s timing after the new return")
    for invalid in [Double.nan,.infinity,-1] {
        check(ButlerAttachedState(phase:invalid,duration:2.4)==rest,"Invalid phase rests")
        check(ButlerAttachedState(phase:0.1,duration:invalid)==rest,"Invalid duration rests")
        check(ButlerAttachedState(phase:0.1,duration:2.4,returning:invalid)==rest,"Invalid return rests")
    }
    check(ButlerAttachedState(phase:0.1,duration:1.8)==rest,"Unrecognized earlier-profile duration cannot become new6 motion")
    check(maximum30HzStep<35,"Actual30Hz hand displacement keeps its measured regression ceiling; not displayed-fps proof")
    print("PASS: \(checks) renderer6 anchors/drawn-polygon/edge/contact/profile/interruption/hard-gate checks; minX\(minimumX), max30Hz vertex step\(maximum30HzStep)")
 }
}
