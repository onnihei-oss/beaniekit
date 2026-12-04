import SwiftUI

/// Version4 articulated pixel limb over the unchanged canonical resting PNG.
struct ButlerArmRigState:Equatable {
    let shoulder=CGPoint(x:130,y:299)
    let upper:Double,fore:Double,handAngle:Double,curl:Double
    var isRest:Bool {abs(upper-Double.pi/2)<1e-12 && abs(fore-Double.pi/2)<1e-12 && curl==0}
    var elbow:CGPoint {CGPoint(x:shoulder.x+80*cos(upper),y:shoulder.y+80*sin(upper))}
    var wrist:CGPoint {CGPoint(x:elbow.x+70*cos(fore),y:elbow.y+70*sin(fore))}
    init(upper:Double,fore:Double,hand:Double,curl:Double) {
        self.upper=upper*Double.pi/180;self.fore=fore*Double.pi/180;handAngle=hand*Double.pi/180;self.curl=curl
    }
    static func entry(duration:Double)->Double {min(duration*0.32,duration>2.2 ? 0.7:0.58)}
    static func leave(duration:Double)->Double {min(duration*0.28,duration>2.2 ? 0.6:0.5)}
    static func reviewPhases(duration:Double)->[Double] {
        guard duration.isFinite,duration>0.8 else{return [0]}
        let e=entry(duration:duration),l=leave(duration:duration),span=duration-e-l
        return [0,0.2,0.4,0.65,0.85].map{$0*e}+[e]+[0.125,0.25,0.375,0.5,0.625,0.75,0.875,1].map{e+$0*span}+[0.15,0.35,0.6,0.8,1].map{duration-l+$0*l}
    }
    init(frame:Int) {
        let phases=[0.0,0.24,0.36,0.52,0.62,0.72,0.84,1.0,1.42,1.55,1.70,1.80]
        self.init(phase:phases[min(11,max(0,frame))],duration:1.8)
    }
    init(phase:Double,duration:Double,returning:Double?=nil) {
        guard phase.isFinite,duration.isFinite,duration>0.8,phase>=0,phase<duration,
              returning.map({$0.isFinite && $0>=0 && $0<=1}) ?? true else {self.init(frame:0);return}
        let entry=Self.entry(duration:duration),leave=Self.leave(duration:duration)
        let raised:Double,curl:Double
        if phase<entry {raised=ButlerCurve.ease(phase/entry);curl=0}
        else if phase>=duration-leave {raised=1-ButlerCurve.ease((phase-duration+leave)/leave);curl=0}
        else {raised=1;let t=(phase-entry)/(duration-entry-leave);curl=(1-cos(t*Double.pi*2*(duration>2.2 ? 3:2)))/2}
        let lowering=returning.map {1-ButlerCurve.ease($0)} ?? 1
        let lift=max(0,min(1,raised))*lowering
        let foreLift=1-pow(1-lift,3)
        self.init(upper:90+66*lift*lift*lift,fore:90-122*foreLift,hand:-28+2*curl*lowering,curl:curl*lowering)
    }
}

struct ButlerArmRig:View {
    let state:ButlerArmRigState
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
            let hand=length+3
            // Rounded back of hand. Distal digits stay broad and segmented,
            // rather than reducing to separate round white knuckles at dock size.
            handPanel([(hand,-12),(hand+7,-16),(hand+20,-15),(hand+26,-8),(hand+26,9),(hand+19,15),(hand+5,16),(hand,9)],outline)
            handPanel([(hand+3,-10),(hand+9,-13),(hand+18,-12),(hand+22,-6),(hand+22,7),(hand+17,11),(hand+7,12),(hand+3,7)],cream)
            handPanel([(hand+5,-9),(hand+10,-12),(hand+17,-11),(hand+20,-6),(hand+18,-1),(hand+7,2)],ivory)
            handPanel([(hand+6,8),(hand+18,5),(hand+21,6),(hand+17,11),(hand+7,12)],shadow)
            for finger in 0..<3 {
                let y = -14.0+Double(finger)*9
                let bend=state.curl*(3+Double(finger)*0.75)
                let x=hand+20-Double(finger)
                handPanel([(x,y),(x+14-bend,y),(x+19-bend,y+3),(x+18-bend,y+8),(x+14-bend,y+10),(x+2,y+10),(x,y+7)],outline)
                handPanel([(x+2,y+2),(x+13-bend,y+2),(x+16-bend,y+4),(x+15-bend,y+7),(x+12-bend,y+8),(x+3,y+8),(x+2,y+6)],cream)
                handPanel([(x+3,y+2),(x+12-bend,y+2),(x+14-bend,y+4),(x+3,y+4)],ivory)
                handPanel([(x+7,y+1),(x+9,y+2),(x+8,y+9),(x+6,y+8)],brass)
            }
            // Opposed thumb, with one brass hinge and a single readable end cap.
            handPanel([(hand+1,6),(hand+11,4),(hand+21,9),(hand+20,16),(hand+11,21),(hand+4,19),(hand,13)],outline)
            handPanel([(hand+4,8),(hand+10,7),(hand+17,11),(hand+17,14),(hand+10,18),(hand+6,16),(hand+3,12)],cream)
            handPanel([(hand+5,8),(hand+10,8),(hand+14,10),(hand+11,13),(hand+5,12)],ivory)
            handPanel([(hand+10,7),(hand+13,8),(hand+9,18),(hand+7,16)],brass)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
