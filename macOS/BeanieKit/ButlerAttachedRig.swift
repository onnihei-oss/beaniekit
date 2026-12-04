import SwiftUI
import AppKit
struct ButlerAttachedArmState:Equatable {
    let shoulder=CGPoint(x:68,y:300)
    let upper:Double,fore:Double,handAngle:Double,curl:Double
    static let shoulderAngle=atan2(25.0,30.0)*180/Double.pi
    static let upperLength=sqrt(1525.0)
    var isRest:Bool {abs(upper-Self.shoulderAngle*Double.pi/180)<1e-12 && abs(fore-114*Double.pi/180)<1e-12 && curl==0}
    var elbow:CGPoint {CGPoint(x:shoulder.x+Self.upperLength*cos(upper),y:shoulder.y+Self.upperLength*sin(upper))}
    var wrist:CGPoint {CGPoint(x:elbow.x+38*cos(fore),y:elbow.y+38*sin(fore))}
    init(upper:Double,fore:Double,hand:Double,curl:Double) {self.upper=upper*Double.pi/180;self.fore=fore*Double.pi/180;handAngle=hand*Double.pi/180;self.curl=curl}
}

/// Renderer6: fixed canonical shoulder/elbow and an always-present replacement forearm.
/// Historical renderer1–5 sources and rest poses remain separate.
struct ButlerAttachedState:Equatable {
    static let manualDuration=2.4,thinkingDuration=3.2
    let arm:ButlerAttachedArmState
    let bends:[Double]
    static func ease(_ t:Double)->Double {let x=max(0,min(1,t));return x*x*x*(10+x*(-15+6*x))}
    static func entry(duration:Double)->Double {duration>2.8 ? 0.95:0.85}
    static func leave(duration:Double)->Double {duration>2.8 ? 0.85:0.75}
    static func reviewPhases(duration:Double)->[Double] {
        let e=entry(duration:duration),l=leave(duration:duration),span=duration-e-l
        return [0,0.01,0.05,0.1,0.2,0.35,0.5,0.65].filter {$0<e}+[e]+[0.2,0.4,0.6,0.8,1].map {e+$0*span}+[0.2,0.4,0.6,0.8,0.95,1].map {duration-l+$0*l}
    }
    init(frame:Int) {
        let phases=[0.0,0.25,0.45,0.60,0.85,1.0,1.2,1.4,1.65,1.9,2.2,2.4]
        self.init(phase:phases[min(11,max(0,frame))],duration:Self.manualDuration)
    }
    init(phase:Double,duration:Double,returning:Double?=nil) {
        guard phase.isFinite,duration.isFinite,[Self.manualDuration,Self.thinkingDuration].contains(duration),phase>=0,phase<duration,
              returning.map({$0.isFinite && $0>=0 && $0<=1}) ?? true else {
            arm=ButlerAttachedArmState(upper:ButlerAttachedArmState.shoulderAngle,fore:114,hand:90,curl:0);bends=[0,0,0];return
        }
        let entry=Self.entry(duration:duration),leave=Self.leave(duration:duration)
        let raised:Double
        if phase<entry {raised=Self.ease(phase/entry)}
        else if phase>=duration-leave {raised=1-Self.ease((phase-duration+leave)/leave)}
        else {raised=1}
        let lower=returning.map {1-Self.ease($0)} ?? 1
        let lift=raised*lower,foreLift=lift
        let settle=duration>2.8 ? 0.12:0.07,release=duration>2.8 ? 0.12:0.07
        let active=duration-entry-leave-settle-release
        let t=max(0,min(1,(phase-entry-settle)/active))
        let envelope=Self.ease(t/0.15)*Self.ease((1-t)/0.15)
        let cycle=t*Double.pi*2*(duration>2.8 ? 3:2)
        let curls:[Double]=(0..<3).map {i in
            let stroke=(1-cos(cycle-Double(i)*0.45))/2
            let restingBend=0.16+Double(i)*0.10
            let strength:Double=i==2 ? 0.48:1-restingBend
            return restingBend*foreLift+stroke*envelope*lower*strength
        }
        let wrist=sin(cycle)*envelope*lower
        arm=ButlerAttachedArmState(upper:ButlerAttachedArmState.shoulderAngle,fore:114+186*foreLift+0.3*wrist,
                             hand:90+215*foreLift+1.4*wrist,curl:curls[0])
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
    static let palmOutline:[CGPoint]=[(-4.0,-10.0),(5,-16),(18,-15),(26,-8),(26,10),(18,17),(4,16),(-4,8)].map {CGPoint(x:$0.0,y:$0.1)}
    static let thumbOutline:[CGPoint]=[(2.0,8.0),(11,7),(22,15),(25,24),(20,28),(12,25),(4,18)].map {CGPoint(x:$0.0,y:$0.1)}
    var handOutline:[CGPoint] {fingers.flatMap {$0.proximal+$0.distal}+(Self.palmOutline+Self.thumbOutline).map {world($0)}}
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

struct ButlerAttachedRig:View {
    let contact:ButlerAttachedState
    private var state:ButlerAttachedArmState {contact.arm}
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
            func panel(_ points:[(Double,Double)],_ color:Color) {polygon(points.map {p($0.0,$0.1*(front ? 0.65:1))},color)}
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
            // Keep the canonical gold elbow cap in the portrait layer.
            // Substantial rounded cuff and a visible gold rim on both sides.
            panel([(length-12,-15),(length-8,-18),(length+2,-17),(length+7,-11),(length+7,11),(length+2,17),(length-9,18),(length-13,12)],outline)
            panel([(length-9,-13),(length-6,-15),(length,-14),(length+3,-9),(length+3,9),(length,13),(length-7,14),(length-10,10)],brass)
            panel([(length-8,-12),(length-5,-14),(length-1,-13),(length+1,-8),(length-5,-7)],gold)
            panel([(length-7,8),(length+1,5),(length+3,9),(length,13),(length-7,14),(length-10,10)],Color(red:0.52,green:0.31,blue:0.04))
            panel([(length-7,-2),(length-3,-3),(length-2,2),(length-6,3)],outline)
            panel([(length-5,-1),(length-3,-1),(length-3,1),(length-5,1)],gold)
            // A broad palm overlaps the cuff even at the fully turned wrist.
            polygon(ButlerAttachedState.palmOutline.map {contact.world($0)},outline)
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
            polygon(ButlerAttachedState.thumbOutline.map {contact.world($0)},outline)
            handPanel([(length+5,10),(length+10,10),(length+19,17),(length+21,23),(length+18,25),(length+13,22),(length+7,17)],cream)
            handPanel([(length+7,11),(length+10,11),(length+17,17),(length+18,20),(length+12,19)],ivory)
            handPanel([(length+11,12),(length+14,14),(length+10,21),(length+8,18)],brass)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Remove only the old lower limb from the BODY image. Moving geometry and
/// transparency are never erased together, and no background color is painted.
struct ButlerAttachedPortrait:View {
    let image:CGImage
    let state:ButlerAttachedState
    private func original()->some View {Image(decorative:image,scale:1).resizable().interpolation(.none).scaledToFit()}
    private func cap(_ rect:CGRect)->some View {
        original().mask {GeometryReader {g in
            Path(ellipseIn:CGRect(x:rect.minX/362*g.size.width,y:rect.minY/362*g.size.height,width:rect.width/362*g.size.width,height:rect.height/362*g.size.height)).fill(.white)
        }}
    }
    var body:some View {
        ZStack {
            ButlerAttachedRig(contact:state,front:false)
            original().mask {GeometryReader {g in
                Path {p in
                    p.addRect(CGRect(origin:.zero,size:g.size))
                    let points=[CGPoint(x:43,y:310),CGPoint(x:72,y:307),CGPoint(x:101,y:313),CGPoint(x:105,y:353),CGPoint(x:43,y:353)]
                    p.move(to:CGPoint(x:points[0].x/362*g.size.width,y:points[0].y/362*g.size.height))
                    for point in points.dropFirst() {p.addLine(to:CGPoint(x:point.x/362*g.size.width,y:point.y/362*g.size.height))}
                    p.closeSubpath()
                }.fill(.white,style:FillStyle(eoFill:true))
            }}
            // The moving forearm crosses in front of the shoulder socket.
            cap(CGRect(x:54,y:286,width:28,height:28))
            ButlerAttachedRig(contact:state,front:true)
            cap(CGRect(x:86,y:314,width:25,height:25))
        }
    }
}
