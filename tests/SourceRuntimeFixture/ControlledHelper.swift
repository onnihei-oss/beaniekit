import AppKit
import Foundation
@MainActor final class FixtureDelegate:NSObject,NSApplicationDelegate {
    func record(_ text:String) {
        let path="__COUNTER__"
        guard let handle=FileHandle(forWritingAtPath:path) else {return};defer{try? handle.close()}
        _=try? handle.seekToEnd();try? handle.write(contentsOf:Data((text+"\n").utf8));try? handle.synchronize()
    }
    func applicationDidFinishLaunching(_ note:Notification){record("launch:\(getpid())");Timer.scheduledTimer(withTimeInterval:35,repeats:false){_ in NSApp.terminate(nil)};Timer.scheduledTimer(withTimeInterval:0.05,repeats:true){_ in if (try? String(contentsOfFile:"__COUNTER__.stop",encoding:.utf8))==String(getpid()){NSApp.terminate(nil)}}}
    func applicationWillTerminate(_ notification:Notification){record("terminated:\(getpid())")}
    func application(_ application:NSApplication,open urls:[URL]){record("open:"+(urls.first?.isFileURL == true ? "file":"scheme"))}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows:Bool)->Bool{record("reopen");return true}
}
@main struct ControlledHelper {
    @MainActor static func main(){let app=NSApplication.shared;app.setActivationPolicy(.accessory);let delegate=FixtureDelegate();app.delegate=delegate;app.run();withExtendedLifetime(delegate){}}
}
