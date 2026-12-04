import AppKit
import Foundation
@MainActor enum BrokerChecks {
    static func run() async {
        let helper=URL(fileURLWithPath:__HELPER__),document=URL(fileURLWithPath:__DOCUMENT__),scheme=URL(string:"beaniekit-private-fixture://known/control")!
        let config=NSWorkspace.OpenConfiguration();config.activates=false;config.allowsRunningApplicationSubstitution=false
        var results:[String:Bool]=["helperMetadataReadable":FileManager.default.isReadableFile(atPath:helper.appendingPathComponent("Contents/Info.plist").path)]
        results["applicationRejected"]=await withCheckedContinuation { continuation in
            NSWorkspace.shared.openApplication(at:helper,configuration:config) { running,error in continuation.resume(returning:running==nil && error != nil) }
        }
        results["schemeRejected"]=await withCheckedContinuation { continuation in
            NSWorkspace.shared.open([scheme],withApplicationAt:helper,configuration:config) { running,error in continuation.resume(returning:running==nil && error != nil) }
        }
        results["documentRejected"]=await withCheckedContinuation { continuation in
            NSWorkspace.shared.open([document],withApplicationAt:helper,configuration:config) { running,error in continuation.resume(returning:running==nil && error != nil) }
        }
        results["genericApplicationRejected"] = !NSWorkspace.shared.open(helper)
        let data=try! JSONSerialization.data(withJSONObject:results,options:.sortedKeys)
        try? data.write(to:URL(fileURLWithPath:__RESULT__))
        print("BROKER_FACTS "+String(decoding:data,as:UTF8.self));fflush(stdout)
    }
}
