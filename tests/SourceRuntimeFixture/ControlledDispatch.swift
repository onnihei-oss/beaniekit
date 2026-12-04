import AppKit
import Foundation
@main struct ControlledDispatch {
    @MainActor static func main(){
        let args=CommandLine.arguments;guard args.count==4,let target=URL(string:args[2]) else {exit(2)}
        let helper=URL(fileURLWithPath:args[1]),config=NSWorkspace.OpenConfiguration();config.activates=false;config.allowsRunningApplicationSubstitution=false
        let timer=Timer.scheduledTimer(withTimeInterval:3,repeats:false){_ in print("CALLBACK_TIMEOUT");exit(3)}
        func done(_ running:NSRunningApplication?,_ error:Error?){print("RESULT app=\(running != nil) error=\(error != nil) pid=\(running?.processIdentifier ?? 0) terminated=\(running?.isTerminated ?? true)");timer.invalidate();CFRunLoopStop(CFRunLoopGetMain())}
        if args[3]=="application" {NSWorkspace.shared.openApplication(at:helper,configuration:config,completionHandler:done)}
        else if args[3]=="open" {NSWorkspace.shared.open([target],withApplicationAt:helper,configuration:config,completionHandler:done)}
        else {print("RESULT accepted=\(NSWorkspace.shared.open(helper))");return}
        CFRunLoopRun()
    }
}
