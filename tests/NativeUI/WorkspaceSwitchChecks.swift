import AppKit
import Foundation
import CSQLite
import BeanieKitCore

@main struct WorkspaceSwitchChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let root=URL(fileURLWithPath:CommandLine.arguments[1]).resolvingSymlinksInPath()
        precondition(root.lastPathComponent=="fixture" && root.deletingLastPathComponent().lastPathComponent.hasPrefix("beaniekit-workspace-switch.") && ["/private/tmp/","/tmp/"].contains(where:root.path.hasPrefix))
        let settings=WorkspaceSettings()
        await settings.loadProjectContext()
        precondition(settings.projectContextReady && settings.currentProject==nil,settings.error)
        let a=try WorkspaceProject(name:"Website sample",goal:"Improve a sample website",folder:root.path)
        let b=try WorkspaceProject(name:"Game sample",goal:"Improve a sample game",folder:root.path)
        await settings.switchProject(a.id,adding:a)
        precondition(settings.currentProject==a,settings.error)
        let first=settings.sourcePatchWorker(),library=settings.roundtableLibrary()
        let file=root.appendingPathComponent("sample.swift")
        try Data("let title = \"Good ideas\"\n".utf8).write(to:file)
        let selected=try SelectedProjectSource.read(file)
        try first.select(selected)
        first.review(model:TeamModel(provider:.codex,model:"gpt-switch-fixture",source:"Offline review only"),executable:"/usr/bin/false")
        await first.wait()
        guard let review=first.pending else {fatalError(first.error)}
        let epoch=first.contextEpoch
        let multi=settings.multiFileWorker()!
        multi.editAcceptance("Compile the exact selected snapshot",epoch:multi.epoch)
        multi.saveTask();await multi.wait();precondition(!multi.hasTaskEdits,multi.error)
        var capabilities=WorkCapabilities(projectID:a.id);capabilities.plugins=[.swiftLibrary]
        multi.saveCapabilities(capabilities);await multi.wait();precondition(!multi.unsaved,multi.error)
        try multi.select([WorkSelection(project:a,url:file,id:"f1")],epoch:multi.epoch)
        multi.reviewRun(model:TeamModel(provider:.codex,model:"gpt-switch-fixture",source:"Offline preparation only"),executable:"/usr/bin/false",skillIDs:[])
        await multi.wait();guard let multiReview=multi.pending else {fatalError(multi.error)}
        let multiEpoch=multi.epoch
        await library.save()
        library.editNotes("Keep these project A edits")
        await settings.switchProject(b.id,adding:b)
        precondition(settings.currentProject==a && first.pending?.id==review.id && library.contextActive)
        precondition(settings.error.contains("Save your Roundtable edits"))
        await library.save()
        let dbPath=root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path
        func sql(_ query:String) throws {
            var db:OpaquePointer?
            precondition(sqlite3_open(dbPath,&db)==SQLITE_OK)
            defer {sqlite3_close(db)}
            precondition(sqlite3_exec(db,query,nil,nil,nil)==SQLITE_OK)
        }
        try sql("CREATE TRIGGER reject_switch BEFORE UPDATE ON workspace_projects BEGIN SELECT RAISE(ABORT,'fixture rejection'); END")
        await settings.switchProject(b.id,adding:b)
        precondition(settings.currentProject==a && first.contextActive && library.contextActive)
        precondition(first.pending?.id==review.id && first.source?.hash==selected.hash && first.acceptsContext(epoch))
        precondition(settings.error.contains("fixture rejection"),settings.error)
        precondition(multi.contextActive && multi.pending?.id==multiReview.id && multi.selections.count==1 && multi.epoch==multiEpoch)
        let registry=try await RoundtableStore(root:root).projectCatalog()
        precondition(registry.selectedID==a.id && registry.projects==[a])
        try sql("DROP TRIGGER reject_switch")
        await settings.switchProject(b.id,adding:b)
        precondition(settings.currentProject==b && settings.projectContextReady,settings.error)
        precondition(!first.contextActive && !library.contextActive && first.pending==nil && first.source==nil)
        let second=settings.sourcePatchWorker(),secondLibrary=settings.roundtableLibrary()
        precondition(!multi.contextActive && multi.pending==nil && multi.selections.isEmpty && multi.epoch != multiEpoch)
        multi.approve(multiReview);await multi.wait()
        precondition(second !== first && second.contextActive && second.projectID==b.id)
        first.approve(review);await first.wait()
        precondition(!first.approvedWork && first.jobs.isEmpty,"Old review must not reach the provider")
        await settings.switchProject(a.id)
        precondition(settings.sourcePatchWorker() === first && first.contextActive && !first.acceptsContext(epoch))
        precondition(!second.contextActive && !secondLibrary.contextActive)
        precondition(settings.multiFileWorker() === multi && multi.contextActive)
        let titleBefore=multi.title
        multi.editTitle("LATE OLD EDIT",epoch:multiEpoch);precondition(multi.title==titleBefore)
        multi.approve(multiReview);await multi.wait()
        let none=try await RoundtableStore(root:root,projectID:a.id).workAttempts();precondition(none.isEmpty)
        multi.editTitle("UNSAVED TASK",epoch:multi.epoch)
        await settings.switchProject(b.id);precondition(settings.currentProject==a)
        multi.discardTaskEdits()
        multi.editTools(epoch:multi.epoch) {$0.behavior="Retain this Toolbox draft across navigation"}
        await multi.load();precondition(multi.hasToolEdits && multi.toolDraft.behavior=="Retain this Toolbox draft across navigation")
        await settings.switchProject(b.id);precondition(settings.currentProject==a)
        settings.requestQuit();precondition(!settings.terminating && settings.error.contains("Toolbox"))
        multi.discardToolEdits();precondition(!multi.hasEdits)
        multi.editTools(epoch:multiEpoch) {$0.behavior="LATE OLD TOOL EDIT"};precondition(!multi.hasToolEdits)
        let scopedPath=root.appendingPathComponent("local-data/project-contexts/"+a.id.uuidString+"/roundtable/sessions.sqlite").path
        func scopedSQL(_ query:String) {
            var db:OpaquePointer?;precondition(sqlite3_open(scopedPath,&db)==SQLITE_OK);defer {sqlite3_close(db)}
            precondition(sqlite3_exec(db,query,nil,nil,nil)==SQLITE_OK)
        }
        scopedSQL("CREATE TRIGGER reject_tools BEFORE UPDATE ON work_records WHEN NEW.kind='capabilities' BEGIN SELECT RAISE(ABORT,'tool save fixture rejection'); END")
        multi.editTools(epoch:multi.epoch) {$0.behavior="Exact accepted tools save"}
        multi.saveCapabilities(multi.toolDraft);multi.cancel();await multi.wait()
        precondition(multi.hasUnsavedToolSave && multi.unsaved && multi.toolDraft.behavior=="Exact accepted tools save",multi.error)
        scopedSQL("DROP TRIGGER reject_tools")
        multi.saveResult();await multi.wait()
        precondition(!multi.unsaved && !multi.hasEdits && multi.capabilities.behavior=="Exact accepted tools save",multi.error)
        let reopenedTools=try await RoundtableStore(root:root,projectID:a.id).workCapabilities();precondition(reopenedTools==multi.capabilities)
        print("PASS: actual controller retains Toolbox drafts across load, blocks switch/Quit, rejects stale tool edits and preserves accepted failed tools save through Stop for exact save-only retry and reopen.")
        print("PASS: actual multi-file controller preserves exact pending review/file on failed switch, revokes them on success, rejects old approval and old form epoch after A→B→A, and blocks dirty-task switches. No provider call.")
        // Seed a fixed staged proposal, without a generator/model/command.
        let applyStore=RoundtableStore(root:root,projectID:a.id)
        guard let applyTask=multi.selectedTask else {fatalError("Saved task required")}
        let applyFile=try WorkFile(id:"f1",path:"sample.swift",base:String(contentsOf:file))
        var attempt=try WorkAttempt(projectID:a.id,task:ProjectSourceWork(applyTask),files:[applyFile],skills:[],behavior:multi.capabilities.behavior,capabilitiesRevision:multi.capabilities.revision,model:TeamModel(provider:.codex,model:"gpt-offline-apply",source:"Fixed offline source"))
        attempt=try await applyStore.saveWorkAttempt(attempt)
        let response:[String:Any]=["version":1,"summary":"Fixed approved sample change","files":[["id":"f1","baseSHA256":applyFile.hash,"edits":[["old":"Good ideas","new":"Better ideas"]]]]]
        attempt.response=String(decoding:try JSONSerialization.data(withJSONObject:response),as:UTF8.self);attempt.tokens=80;attempt.state="proposed";attempt=try await applyStore.saveWorkAttempt(attempt)
        attempt.state="staging";attempt=try await applyStore.saveWorkAttempt(attempt);attempt.manifestHash=try WorkBundleFiles.stage(root:root,attempt:attempt);attempt.state="staged";attempt=try await applyStore.saveWorkAttempt(attempt)
        let access=try WorkProjectAccess(project:a,url:root)
        multi.reviewApply(attempt.id,access:access);await multi.wait()
        guard let oldApply=multi.pending else {fatalError(multi.error)}
        await settings.switchProject(b.id);precondition(settings.currentProject==b && multi.pending==nil)
        await settings.switchProject(a.id);precondition(settings.currentProject==a)
        multi.approve(oldApply);await multi.wait()
        let beforeApply=try String(contentsOf:file);precondition(beforeApply==applyFile.base)
        multi.reviewApply(attempt.id,access:access);await multi.wait()
        guard let applyReview=multi.pending else {fatalError(multi.error)}
        scopedSQL("CREATE TRIGGER reject_mutation_terminal BEFORE UPDATE ON work_records WHEN NEW.kind='mutation' AND json_extract(NEW.payload,'$.state')='applied' BEGIN SELECT RAISE(ABORT,'terminal apply fixture rejection'); END")
        multi.approve(applyReview);await multi.wait()
        precondition(multi.unsaved && multi.workPending && !multi.busy,multi.error)
        let afterApply=try String(contentsOf:file);precondition(afterApply=="let title = \"Better ideas\"\n")
        precondition(multi.mutations.first?.state=="applied")
        multi.cancel();await multi.wait();precondition(multi.unsaved)
        let quitSaved=await settings.stopLiveBeforeQuit();precondition(!quitSaved && multi.unsaved)
        await settings.switchProject(b.id);precondition(settings.currentProject==a)
        let ownerEdit="Keep later owner edits\n";try Data(ownerEdit.utf8).write(to:file)
        scopedSQL("DROP TRIGGER reject_mutation_terminal")
        multi.saveResult();await multi.wait()
        precondition(!multi.unsaved && !multi.workPending,multi.error)
        let afterRetry=try String(contentsOf:file);precondition(afterRetry==ownerEdit,"Save-only retry must never reapply")
        let reopenedMutations=try await WorkMutationService(root:root,project:a).history()
        precondition(reopenedMutations.count==1 && reopenedMutations[0].state=="applied")
        print("PASS: actual native controller revokes apply review on project switch, rejects stale approval, retains a failed terminal apply save through Stop and Quit handling, blocks switching, and retries evidence only while preserving later owner edits. Fresh service reopens the exact applied record. No model call.")
        precondition(first.source==nil && first.pending==nil && settings.roundtableLibrary().draft.notes=="Keep these project A edits")
        let restored=WorkspaceSettings();await restored.loadProjectContext()
        precondition(restored.currentProject==a && restored.projectContextReady)
        try first.select(selected)
        let engineEpoch=first.contextEpoch
        let otherEngine=root.deletingLastPathComponent().appendingPathComponent("other-engine")
        for name in Workspace.markers {let p=otherEngine.appendingPathComponent(name);try FileManager.default.createDirectory(at:p.deletingLastPathComponent(),withIntermediateDirectories:true);try Data("Offline engine fixture".utf8).write(to:p)}
        await settings.save(otherEngine.path);await settings.loadProjectContext()
        precondition(settings.root==otherEngine.path && settings.projectContextReady,settings.error)
        precondition(!first.contextActive && first.source==nil && !first.acceptsContext(engineEpoch))
        await settings.save(root.path);await settings.loadProjectContext()
        precondition(settings.currentProject==a && settings.sourcePatchWorker() === first && first.contextActive)
        precondition(first.source==nil && !first.acceptsContext(engineEpoch))
        print("PASS: engine-folder switch and return also revoke selected files/epochs and reactivate only the selected cached context; no global settings changed.")
        print("PASS: actual WorkspaceSettings blocks dirty drafts; rejected registry write resumes the exact source/review/controller; success retires old capabilities, rejects old approval, isolates caches and restores selection. No model/compiler call.")
        try await DecisionWorkControllerChecks.run(root:root,settings:settings)
        try await ResultReviewControllerChecks.run(root:root,settings:settings)
    }
}
