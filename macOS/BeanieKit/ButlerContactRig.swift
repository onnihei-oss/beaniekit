import SwiftUI

/// Renderer5: a settled beard contact with articulated digits. Renderer4 stays intact.
struct ButlerContactState:Equatable {
    let arm:ButlerArmRigState
    let bends:[Double]
    static func ease(_ t:Double)->Double {let x=max(0,min(1,t));return x*x*x*(10+x*(-15+6*x))}
    static func entry(duration:Double)->Double {ButlerArmRigState.entry(duration:duration)}
    static func leave(duration:Double)->Double {ButlerArmRigState.leave(duration:duration)}
    static func reviewPhases(duration:Double)->[Double] {ButlerArmRigState.reviewPhases(duration:duration)}
    init(frame:Int) {
        let phases=[0.0,0.24,0.36,0.52,0.62,0.72,0.84,1.0,1.42,1.55,1.70,1.80]
        self.init(phase:phases[min(11,max(0,frame))],duration:1.8)
    }
    init(phase:Double,duration:Double,returning:Double?=nil) {
        guard phase.isFinite,duration.isFinite,duration>0.8,phase>=0,phase<duration,
              returning.map({$0.isFinite && $0>=0 && $0<=1}) ?? true else {
            arm=ButlerArmRigState(upper:90,fore:90,hand:90,curl:0);bends=[0,0,0];return
        }
        let entry=Self.entry(duration:duration),leave=Self.leave(duration:duration)
        let raised:Double
        if phase<entry {raised=Self.ease(phase/entry)}
        else if phase>=duration-leave {raised=1-Self.ease((phase-duration+leave)/leave)}
        else {raised=1}
        let lower=returning.map {1-Self.ease($0)} ?? 1
        let lift=raised*lower,foreLift=1-pow(1-lift,3)
        let settle=duration>2.2 ? 0.12:0.07,release=duration>2.2 ? 0.12:0.07
        let active=duration-entry-leave-settle-release
        let t=max(0,min(1,(phase-entry-settle)/active))
        let envelope=Self.ease(t/0.15)*Self.ease((1-t)/0.15)
        let cycle=t*Double.pi*2*(duration>2.2 ? 3:2)
        let curls:[Double]=(0..<3).map {i in
            let stroke=(1-cos(cycle-Double(i)*0.45))/2
            let restingBend=0.16+Double(i)*0.10
            let strength:Double=i==2 ? 0.48:1-restingBend
            return restingBend*foreLift+stroke*envelope*lower*strength
        }
        let wrist=sin(cycle)*envelope*lower
        arm=ButlerArmRigState(upper:90+66*pow(lift,3),fore:90-122*foreLift+0.3*wrist,
                             hand:90-145*foreLift+1.4*wrist,curl:curls[0])
        bends=curls
    }
    /// A joint chain used directly by Canvas, not an approximate contact marker.
    struct Finger:Equatable {
        let base:CGPoint,joint:CGPoint,tip:CGPoint
        let proximal:[CGPoint],distal:[CGPoint],proximalInset:[CGPoint],distalInset:[CGPoint]
    }
    func world(_ p:CGPoint)->CGPoint {
        let x=p.x*1.15,y=p.y*1.15,c=cos(arm.handAngle),s=sin(arm.handAngle)
        return CGPoint(x:arm.wrist.x+x*c-y*s,y:arm.wrist.y+x*s+y*c)
    }
    var fingers:[Finger] {
        (0..<3).map {i in
            let base=CGPoint(x:i==1 ? 22:20,y: -11+Double(i)*10)
            let bend=bends[i],a=bend*24*Double.pi/180,b=bend*38*Double.pi/180
            let l=i==1 ? 13.0:11.0,d=i==1 ? 11.0:i==0 ? 9.0:8.0
            let joint=CGPoint(x:base.x+l*cos(a),y:base.y+l*sin(a))
            let tip=CGPoint(x:joint.x+d*cos(b),y:joint.y+d*sin(b))
            func segment(_ p:CGPoint,_ q:CGPoint,_ width:Double)->[CGPoint] {
                let length=hypot(q.x-p.x,q.y-p.y),ux=(q.x-p.x)/length,uy=(q.y-p.y)/length
                // Short overlaps close the hinge at every flex angle.
                return [(-2.0,-width),(length-1,-width),(length+2,-width/2),(length+2,width/2),(length-1,width),(-2,width)].map {x,y in
                    world(CGPoint(x:p.x+x*ux-y*uy,y:p.y+x*uy+y*ux))
                }
            }
            return Finger(base:world(base),joint:world(joint),tip:world(tip),
                          proximal:segment(base,joint,4.8),distal:segment(joint,tip,4.6),
                          proximalInset:segment(base,joint,2.6),distalInset:segment(joint,tip,2.4))
        }
    }
}

struct ButlerContactRig:View {
    let contact:ButlerContactState
    private var state:ButlerArmRigState {contact.arm}
    let front:Bool
    var body:some View {
        Canvas { context,size in
            context.scaleBy(x:size.width/362,y:size.height/362)
            context.clip(to:Path(CGRect(x:0,y:0,width:362,height:353)))
            let outline=Color(red:0.055,green:0.055,blue:0.07)
            let shadow=Color(red:0.50,green:0.43,blue:0.29)
            let cream=Color(red:0.91,green:0.85,blue:0.72)
            let ivory=Color(red:0.99,green:0.96,blue:0.86)
            let brass=Color(red:0.87,green:0.57,blue:0.06)
            let gold=Color(red:1,green:0.78,blue:0.17)
            let cyan=Color(red:0.04,green:0.75,blue:0.83)
            // Scan-converted two-unit cells produce crisp stepped edges even
            // when the articulated polygons rotate between screen samples.
            func polygon(_ points:[CGPoint],_ color:Color) {
                guard let low=points.map(\.y).min(),let high=points.map(\.y).max() else{return}
                let first=Int(floor(low/2)),last=Int(ceil(high/2))
                guard last>=first else{return}
                var pixels=Path()
                for row in first...last {
                    let y=Double(row*2)+1
                    var crossings:[Double]=[]
                    for i in points.indices {
                        let a=points[i],b=points[(i+1)%points.count]
                        if (a.y<=y && b.y>y)||(b.y<=y && a.y>y) {crossings.append(a.x+(y-a.y)*(b.x-a.x)/(b.y-a.y))}
                    }
                    crossings.sort()
                    for i in stride(from:0,to:crossings.count-1,by:2) {
                        let left=ceil((crossings[i]-1)/2)*2,right=ceil((crossings[i+1]-1)/2)*2
                        if right>left {pixels.addRect(CGRect(x:left,y:Double(row*2),width:right-left,height:2))}
                    }
                }
                context.fill(pixels,with:.color(color))
            }
            func disk(_ center:CGPoint,_ radius:Double,_ color:Color) {
                polygon((0..<16).map {i in let t=Double(i)/16*Double.pi*2;return CGPoint(x:center.x+cos(t)*radius,y:center.y+sin(t)*radius)},color)
            }
            let a=front ? state.elbow : state.shoulder,b=front ? state.wrist : state.elbow
            let length=hypot(b.x-a.x,b.y-a.y),u=CGPoint(x:(b.x-a.x)/length,y:(b.y-a.y)/length)
            func p(_ x:Double,_ y:Double)->CGPoint {CGPoint(x:a.x+x*u.x-y*u.y,y:a.y+x*u.y+y*u.x)}
            func panel(_ points:[(Double,Double)],_ color:Color) {polygon(points.map {p($0.0,$0.1)},color)}
            func handPanel(_ points:[(Double,Double)],_ color:Color) {
                let u=CGPoint(x:cos(state.handAngle),y:sin(state.handAngle))
                polygon(points.map {point in let x=(point.0-length)*1.15,y=point.1*1.15;return CGPoint(x:state.wrist.x+x*u.x-y*u.y,y:state.wrist.y+x*u.y+y*u.x)},color)
            }
            if !front {
                panel([(0,-14),(length,-14),(length,14),(0,14)],outline)
                panel([(0,-10),(length,-10),(length,10),(0,10)],cream)
                panel([(2,-9),(length-4,-9),(length-4,-3),(2,-3)],ivory)
                // The elbow and proximal forearm sit behind the fixed bust.
                // They emerge from the shoulder as the arm lifts; rest is exact.
                return
            }
            // Rounded ivory shell with a broad light plane and an inset lower
            // bevel, matching the existing bust's cream/brass mechanical finish.
            panel([(-10,-11),(-5,-18),(8,-22),(22,-22),(length-13,-17),(length-5,-12),(length-3,10),(length-12,17),(18,22),(3,21),(-8,13)],outline)
            panel([(-6,-9),(-2,-15),(9,-18),(22,-18),(length-14,-14),(length-8,-10),(length-7,8),(length-14,13),(18,18),(4,17),(-4,11)],cream)
            panel([(-3,-10),(3,-14),(13,-17),(26,-16),(length-16,-12),(length-13,-7),(24,-8),(10,-7),(1,-2)],ivory)
            panel([(0,9),(15,12),(length-15,6),(length-8,7),(length-14,13),(18,18),(4,17),(-4,11)],shadow)
            // The exposed elbow is the same brass-ring/cyan-bearing vocabulary
            // as the portrait's shoulder. At rest the whole hub is below the bust.
            disk(state.elbow,17,outline);disk(state.elbow,14,brass);disk(state.elbow,11,gold)
            disk(state.elbow,9,outline);disk(state.elbow,6,cyan)
            disk(CGPoint(x:state.elbow.x-2,y:state.elbow.y-2),3,Color(red:0.34,green:0.95,blue:0.96))
            // Substantial rounded cuff and a visible gold rim on both sides.
            panel([(length-12,-15),(length-8,-18),(length+2,-17),(length+7,-11),(length+7,11),(length+2,17),(length-9,18),(length-13,12)],outline)
            panel([(length-9,-13),(length-6,-15),(length,-14),(length+3,-9),(length+3,9),(length,13),(length-7,14),(length-10,10)],brass)
            panel([(length-8,-12),(length-5,-14),(length-1,-13),(length+1,-8),(length-5,-7)],gold)
            panel([(length-7,8),(length+1,5),(length+3,9),(length,13),(length-7,14),(length-10,10)],Color(red:0.52,green:0.31,blue:0.04))
            panel([(length-7,-2),(length-3,-3),(length-2,2),(length-6,3)],outline)
            panel([(length-5,-1),(length-3,-1),(length-3,1),(length-5,1)],gold)
            // A broad palm overlaps the cuff even at the fully turned wrist.
            handPanel([(length-4,-10),(length+5,-16),(length+18,-15),(length+26,-8),(length+26,10),(length+18,17),(length+4,16),(length-4,8)],outline)
            handPanel([(length-1,-8),(length+6,-13),(length+17,-12),(length+22,-6),(length+22,8),(length+16,13),(length+5,12),(length-1,6)],cream)
            handPanel([(length+1,-8),(length+7,-12),(length+16,-11),(length+20,-6),(length+17,-1),(length+3,2)],ivory)
            handPanel([(length+3,8),(length+18,5),(length+21,7),(length+16,13),(length+5,12)],shadow)
            // Both the renderer and contact checks consume these exact joint polygons.
            for finger in contact.fingers {
                polygon(finger.proximal,outline);polygon(finger.distal,outline)
                polygon(finger.proximalInset,cream);polygon(finger.distalInset,ivory)
                disk(finger.joint,2,brass)
            }
            // Opposed thumb remains visibly separate from the three contact digits.
            handPanel([(length+2,8),(length+11,7),(length+22,15),(length+25,24),(length+20,28),(length+12,25),(length+4,18)],outline)
            handPanel([(length+5,10),(length+10,10),(length+19,17),(length+21,23),(length+18,25),(length+13,22),(length+7,17)],cream)
            handPanel([(length+7,11),(length+10,11),(length+17,17),(length+18,20),(length+12,19)],ivory)
            handPanel([(length+11,12),(length+14,14),(length+10,21),(length+8,18)],brass)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
