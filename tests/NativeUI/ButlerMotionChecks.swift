import Foundation

// Compiles the actual shared renderer, not duplicated animation equations.
@main struct ButlerMotionChecks {
 static func main() {
  var checks=0
  func check(_ value:Bool,_ reason:String) {precondition(value,reason);checks += 1}
  for duration in [1.8,2.6] {
   for time in [-1.0,0,duration/2,duration,duration+1,Double.nan] {
    let still=ButlerClipSample(phase:time,duration:duration,active:false)
    check(!still.active && still.thinkingFrame==0 && still.waveFrame==0,"Motion off always returns exact rest")
   }
   var rise:[Int]=[]
   for tick in 0...Int(duration*240) {
    let time=Double(tick)/240,sample=ButlerClipSample(phase:time,duration:duration,active:true)
    check((0...11).contains(sample.thinkingFrame),"Only inspected thinking frames")
    check((0...7).contains(sample.waveFrame),"Only inspected entry and greeting cells")
    if time<0.36 {rise.append(sample.thinkingFrame)}
    if time>=duration {check(!sample.active && sample.thinkingFrame==0 && sample.waveFrame==0,"Gestures expire without stale pose")}
   }
   check(rise==rise.sorted(),"Arm lifts in order")
   check(ButlerClipSample(phase:0,duration:duration,active:true).thinkingFrame==0,"Start at rest")
   check(ButlerClipSample(phase:duration-0.001,duration:duration,active:true).waveFrame==0,"Wave lowers before expiry")
   check(Set([0.4,0.56,0.72,0.88].map {ButlerClipSample(phase:$0,duration:duration,active:true).waveFrame}) == Set(4...7),"Greeting cycles through all four matching wrist poses")
   var wrist:[Int]=[]
   for tick in 0..<240 {
    let time=0.36+Double(tick)/240
    if time>=duration-0.42 {break}
    let frame=ButlerClipSample(phase:time,duration:duration,active:true).waveFrame
    if let last=wrist.last {check(abs(last-frame)<=1,"Wrist passes through centre, including each cycle seam")}
    if wrist.last != frame {wrist.append(frame)}
   }
   check(Array(wrist.prefix(7))==[4,5,6,7,6,5,4],"One complete outward/inward/return cycle is actually reachable")
   let entry=ButlerClipSample.scratchEntry(duration:duration),lower=ButlerClipSample.scratchReturn(duration:duration)
   var contact:[Int]=[],withdrawal:[Int]=[]
   for tick in 0..<Int(duration*240) {
    let time=Double(tick)/240,frame=ButlerClipSample(phase:time,duration:duration,active:true).thinkingFrame
    if time>=entry && time<duration-lower,contact.last != frame {contact.append(frame)}
    if time>=duration-lower,withdrawal.last != frame {withdrawal.append(frame)}
   }
   check(contact==ButlerClipSample.scratchContacts(duration:duration),"Every authored contact holds at 240 Hz; no sine-quantization skips")
   check(withdrawal==[8,9,10,0],"Hand lowers through the missing chin pose and ends in exact rest, without frame 11 redraw")
   let phases=ButlerClipSample.scratchReviewPhases(duration:duration)
   check(phases==phases.sorted(),"Still review follows the production timeline")
   check(phases.map {ButlerClipSample(phase:$0,duration:duration,active:true).thinkingFrame} == [0,1,2,3]+contact+[8,9,10,0,0],"Stage inspects every actual entry, contact and withdrawal")
   check(ButlerClipSample(phase:entry,duration:duration,active:true).thinkingFrame==7,"Matching entry-to-beard join")
   check(ButlerClipSample(phase:duration-lower,duration:duration,active:true).thinkingFrame==8,"Withdrawal boundary starts at chin")
   check(ButlerClipSample(phase:duration-0.001,duration:duration,active:true).thinkingFrame==0,"Scratch reaches canonical rest before expiry")
  }
  for duration in [Double.nan,Double.infinity,-1,0,0.8] {
   let sample=ButlerClipSample(phase:0,duration:duration,active:true)
   check(!sample.active && sample.thinkingFrame==0 && sample.waveFrame==0,"Invalid duration fails still")
   check(ButlerClipSample.scratchReviewPhases(duration:duration)==[0],"Invalid review duration is still")
  }
  for duration in [0.801,1.0,1.8,2.6] {
   for phase in ButlerClipSample.scratchReviewPhases(duration:duration) {
    check((0...10).contains(ButlerClipSample(phase:phase,duration:duration,active:true).thinkingFrame),"Short valid clips stay in inspected cells")
   }
  }
  let start=Date(timeIntervalSinceReferenceDate:1000)
  func at(_ seconds:Double)->Date {start.addingTimeInterval(seconds)}
  func input(_ behavior:ButlerBehavior,enabled:Bool=true,gesture:ButlerGesture?=nil)->ButlerMotionInput {
   ButlerMotionInput(enabled:enabled,behavior:behavior,gesture:gesture)
  }
  func resting(_ sample:ButlerMotionSample)->Bool {(sample.pose == nil || sample.pose?.frame == 0) && sample.nod == 0}
  // Interrupt at every sampled entry/contact/lower pose. Returning from a low
  // entry must never first jump up to the beard or the held greeting.
  for kind in [ButlerGesture.Kind.scratch,.wave] {
   for tick in 1..<216 {
    let elapsed=Double(tick)/120
    for behavior in [ButlerBehavior.awaiting,.celebrate,.concern,.rest] {
     var controller=ButlerPlayback();controller.update(input(.idle),at:start)
     let gesture=ButlerGesture(kind:kind,started:at(0.01))
     controller.update(input(.idle,gesture:gesture),at:at(0.01))
     let interrupted=at(elapsed+0.01),before=controller.sample(at:interrupted)
     controller.update(input(behavior),at:interrupted)
     let first=controller.sample(at:interrupted)
     check(first.pose==before.pose || resting(before) && resting(first),"Status change starts from the current complete-character pose")
     if let pose=before.pose,pose.frame>0 && pose.frame<=3 {
      for step in 0...48 {
       let next=controller.sample(at:interrupted.addingTimeInterval(Double(step)/120))
       check(next.pose == nil || (next.pose?.kind==kind && next.pose!.frame<=pose.frame),"Low entry returns without raising the hand")
      }
     }
     check(resting(controller.sample(at:interrupted.addingTimeInterval(0.4))),"Every ordinary return finishes within 400 ms")
    }
   }
  }
  for kind in [ButlerGesture.Kind.wave,.scratch,.nod] {
   var controller=ButlerPlayback();let gesture=ButlerGesture(kind:kind,started:at(0.01))
   controller.update(input(.idle),at:start);controller.update(input(.idle,gesture:gesture),at:at(0.01))
   check(!resting(controller.sample(at:at(0.5))),"Manual gesture becomes visible")
   controller.update(input(.idle,enabled:false,gesture:gesture),at:at(0.5))
   check(resting(controller.sample(at:at(0.5))),"Motion gate resets immediately")
   controller.update(input(.idle,gesture:gesture),at:at(0.51))
   check(resting(controller.sample(at:at(0.6))),"Reactivation consumes the previous manual event")
   controller=ButlerPlayback();controller.update(input(.idle,gesture:gesture),at:at(0.6))
   check(resting(controller.sample(at:at(0.7))),"Remount does not replay a recent manual gesture")
  }
  var controller=ButlerPlayback();controller.update(input(.thinking),at:start)
  let contact=controller.sample(at:at(0.7));check(contact.pose?.kind == .scratch && contact.pose!.frame>=4,"Automatic work begins from rest into scratch")
  let wave=ButlerGesture(kind:.wave,started:at(0.7))
  controller.update(input(.thinking,gesture:wave),at:at(0.7))
  check(controller.sample(at:at(0.7)).pose==contact.pose,"Manual gesture first lowers automatic scratch")
  check(controller.sample(at:at(1.08)).pose?.kind == .wave && controller.sample(at:at(1.08)).pose?.frame == 0,"Queued greeting starts at rest")
  check(controller.sample(at:at(1.5)).pose?.kind == .wave,"Greeting owns the arm even during working state")
  controller.update(input(.thinking),at:at(1.5))
  check(resting(controller.sample(at:at(1.876))),"Removed gesture joins new automatic cycle at rest rather than its old contact phase")
  check(controller.sample(at:at(2.2)).pose?.kind == .scratch,"Automatic thinking resumes after withdrawal")
  controller=ButlerPlayback();controller.update(input(.thinking),at:start)
  controller.update(input(.celebrate),at:at(0.7))
  for tick in 1...30 {controller.update(input(tick%2 == 0 ? .awaiting : .concern),at:at(0.7+Double(tick)/100))}
  check(resting(controller.sample(at:at(1.1))),"Rapid status updates cannot perpetually restart the same withdrawal")
  controller=ButlerPlayback();controller.update(input(.idle),at:start)
  let firstWave=ButlerGesture(kind:.wave,started:at(0.01));controller.update(input(.idle,gesture:firstWave),at:at(0.01))
  for tick in 0...30 {controller.update(input(.idle,gesture:firstWave),at:at(0.1+Double(tick)/100))}
  check(resting(controller.sample(at:at(1.82))),"Repeated identical input never restarts a gesture")
  controller.update(input(.thinking),at:Date(timeIntervalSinceReferenceDate:.nan))
  check(resting(controller.sample(at:at(2))),"Invalid clock resets safely")
  for tick in 0...1000 {
   let phase=Double(tick)/100
   let old=ButlerCurve.glance(phase),next=ButlerCurve.glance(phase+0.01)
   check(abs(old-next)<=1,"Gaze crosses center rather than wrapping between sides")
  }
  for time in [Double.nan,.infinity,-1] {check(ButlerCurve.glance(time)==0,"Invalid gaze clock rests centrally")}
  for progress in [0.0,0.25,0.5,0.75,1] {check((0...1).contains(ButlerCurve.nod(progress)),"Acknowledgement stays bounded")}
  let working=ButlerStatusTransition(elapsed:0.699),success=ButlerStatusTransition(elapsed:0.7)
  check(working.behavior == .thinking && working.expression == .thinking,"Preview starts in simulated work")
  check(success.behavior == .celebrate && success.expression == .delighted,"Status/face change immediately, not after arm return")
  check(working.performance.pose == success.performance.pose,"Preview hand is continuous through status change")
  check(resting(ButlerStatusTransition(elapsed:1.1).performance),"Status preview reaches exact rest")
  check(ButlerStatusTransition(elapsed:1.08).artworkPose == 0,"Post-withdrawal accessible pose reports actual rest rather than the unrelated scratch timeline")
  print("PASS: \(checks) inspected-pose playback, expiry and motion-gating checks against shared renderer")
 }
}
