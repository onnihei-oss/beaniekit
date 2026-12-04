import SwiftUI
import AppKit
import BeanieKitCore

struct WorkCapabilitiesView:View {
    @ObservedObject var worker:MultiFileLibrary
    @State private var candidate:WorkSkill?
    @State private var error=""
    @State private var choosing=false
    var body:some View {
        let draft=worker.toolDraft,token=worker.epoch
        GroupBox("Project skills, behavior and local plugins") {
            VStack(alignment:.leading,spacing:12) {
                Text("Changes stay in "+worker.project.name+". They do not change Claude/Codex settings. Skills are plain instructions; every model run shows its chosen snapshots. Local plugins expose fixed checks, each behind its own approval.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                Group {
                    Text("Agent behavior").font(WorkshopType.heading)
                    TextEditor(text:Binding(get:{worker.toolDraft.behavior},set:{value in worker.editTools(epoch:token) {$0.behavior=value}})).frame(height:90).accessibilityIdentifier("tools.behavior")
                    HStack {
                        Menu("Add bundled skill…") {ForEach(WorkSkill.bundledIDs,id:\.self) {id in Button(id.replacingOccurrences(of:"-",with:" ")) {do {candidate=try WorkSkill.bundled(root:worker.root,id:id)} catch {self.error=error.localizedDescription}}}}
                        Button("Add implementation starter pack") {
                            do {
                                let added=try ["multi-file-implementation","build-evidence-review"].map {try WorkSkill.bundled(root:worker.root,id:$0)}
                                worker.editTools(epoch:token) {value in for skill in added where !value.skills.contains(where:{$0.id==skill.id}) {value.skills.append(skill)};value.plugins=WorkPlugin.allCases}
                            } catch {self.error=error.localizedDescription}
                        }.accessibilityIdentifier("tools.starter")
                        Button("Import instruction skill…") {chooseSkill()}.disabled(choosing).accessibilityIdentifier("tools.import")
                    }
                    ForEach(draft.skills) {skill in
                        HStack {Text(skill.title).font(WorkshopType.heading);Spacer();Button("Inspect") {candidate=skill};Button("Remove from project") {worker.editTools(epoch:token) {$0.skills.removeAll {$0.id==skill.id}}}}.accessibilityIdentifier("tools.skill."+skill.id)
                    }
                    Text("Local plugins · included with BeanieKit").font(WorkshopType.heading)
                    ForEach(WorkPlugin.allCases) {plugin in
                        Toggle(isOn:Binding(get:{worker.toolDraft.plugins.contains(plugin)},set:{on in worker.editTools(epoch:token) {value in if on {if !value.plugins.contains(plugin) {value.plugins.append(plugin)}} else {value.plugins.removeAll {$0==plugin}}}})) {
                            VStack(alignment:.leading) {Text(plugin.title);Text(plugin.detail).font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)}
                        }.accessibilityIdentifier("tools.plugin."+plugin.rawValue)
                    }
                    Text("These are built-in local adapters. Third-party MCP/plugin connections and arbitrary plugin code installation are not implemented here.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.brass)
                    HStack {
                        Button("Save project tools") {worker.saveCapabilities(draft)}.workshopPrimary().accessibilityIdentifier("tools.save")
                        Button("Discard tool edits") {worker.discardToolEdits()}.disabled(!worker.hasToolEdits).accessibilityIdentifier("tools.discard")
                        Text("Saved revision \(worker.capabilities.revision)").font(WorkshopType.caption).accessibilityIdentifier("tools.saved")
                    }
                    if worker.hasToolEdits {Text("Unsaved project tools · Save or Discard before switching projects, quitting or preparing a run.").foregroundStyle(WorkshopTheme.brass).accessibilityIdentifier("tools.dirty")}
                }
                if !error.isEmpty {Text(error).foregroundStyle(BKColor.state(.failed))}
                if !worker.error.isEmpty {Text(worker.error).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("tools.error")}
                if worker.unsaved {Button("Save retained task/tool result") {worker.saveResult()}.accessibilityIdentifier("tools.retrySave")}
                if worker.hasUnsavedToolSave {Button("Discard unsaved tool save") {worker.discardToolSave()}.accessibilityIdentifier("tools.discardSave")}
            }.padding(12).disabled(worker.busy || worker.selecting || choosing)
        }.task {await worker.load()}
            .sheet(item:$candidate) {skill in
                VStack(alignment:.leading,spacing:14) {
                    Text(skill.title).font(WorkshopType.title)
                    Text(skill.source+" · SHA256 "+skill.hash).font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    ScrollView {Text(verbatim:skill.instructions).font(WorkshopType.mono).textSelection(.enabled)}
                    Text("Instruction text only. No scripts, hooks, tools or external connection are installed. It is stored in this project after Save project tools, and shared only when selected in a later approved request.").font(WorkshopType.caption)
                    HStack {Button("Close") {candidate=nil}.keyboardShortcut(.cancelAction);Spacer();Button("Add to project draft") {worker.editTools(epoch:token) {if !$0.skills.contains(where:{$0.id==skill.id}) {$0.skills.append(skill)}};candidate=nil}.disabled(draft.skills.count>=16 || draft.skills.contains(where:{$0.id==skill.id}))}
                }.padding(24).frame(width:720,height:560)
            }
    }
    private func chooseSkill() {
        let panel=NSOpenPanel();panel.canChooseFiles=true;panel.canChooseDirectories=false;panel.allowsMultipleSelection=false;panel.resolvesAliases=false
        panel.message="Choose a plain UTF-8 skill instruction file, up to8KB. Review before adding it to this project. No executable content will run."
        choosing=true;let token=worker.epoch
        panel.begin {result in
            guard result == .OK,let url=panel.url else {choosing=false;return}
            Task {
                defer {choosing=false}
                do {let value=try await Task.detached {try WorkSkill.imported(url)}.value;guard worker.contextActive,worker.epoch==token else {return};candidate=value}
                catch {self.error=error.localizedDescription}
            }
        }
    }
}
