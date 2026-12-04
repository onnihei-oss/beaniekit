import SwiftUI
import BeanieKitCore

struct ProjectsView:View {
    @ObservedObject var library:RoundtableLibrary
    let root:URL,openRoundtable:()->Void
    let openAppearance:(ProjectBuildReference)async throws->Void
    let currentAppearanceBrief:()->String
    let useAppearanceBrief:(ProjectAppearanceBrief,String)async throws->Void
    let currentSourceDraft:()->SourcePatchDraftSnapshot
    let useSourceBrief:(ProjectSourceBrief,SourcePatchDraftSnapshot)async throws->Void
    var fixedProfile: ProjectProfile? = nil
    @State private var profiles:[ProjectProfile]=[]
    @State private var selection="beaniekit"
    @Binding var task:String
    @State private var error=""
    @State private var reviewError=""
    @State private var review:ProjectStarterReview?
    @State private var context:ProjectContext?
    @State private var contextInvalid=false
    private var profile:ProjectProfile? {profiles.first {$0.id==selection}}
    private var starterError:String? {
        guard let profile,!task.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return nil}
        do {_ = try ProjectStarter(profile:profile,task:task,context:context);return nil}
        catch {return error.localizedDescription}
    }
    private var locked:Bool {library.busy || library.liveWorkPending}
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:22) {
                Heading(title:fixedProfile?.title ?? "Earlier workspace",subtitle:"Project brief, memory and saved work.")
                Text(fixedProfile == nil ? "Choose an earlier context preset and one task. Review the exact question, then create a separate saved session." : "Describe one task in this project. Review the exact question, then create a separate saved session.").foregroundStyle(WorkshopTheme.secondary)
                if !error.isEmpty {Text(error).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("projects.error")}
                if !library.error.isEmpty {Text(library.error).foregroundStyle(BKColor.state(.failed))}
                if profiles.isEmpty {Text("No usable project profiles loaded.");Button("Reload profiles") {load()}}
                else {
                    if fixedProfile == nil {Picker("Earlier context preset",selection:$selection) {ForEach(profiles) {Text($0.title).tag($0.id)}}.accessibilityIdentifier("projects.profile")}
                    if let profile {
                        GroupBox("PROJECT FOCUS") {
                            VStack(alignment:.leading,spacing:12) {
                                Text(profile.description).font(WorkshopType.heading)
                                Text("Acceptance gate: \(profile.reviewGate)").fixedSize(horizontal:false,vertical:true)
                                DisclosureGroup("Declared tool and skill preferences") {
                                    VStack(alignment:.leading,spacing:8) {
                                        Text("Skills: \(profile.skills.joined(separator:", "))")
                                        Text("Connections: \(profile.mcp.joined(separator:", "))")
                                        Text("Tools: \(profile.cli.joined(separator:", "))")
                                        Text("Preferences only. Nothing here checks, connects, installs or activates a tool.").foregroundStyle(WorkshopTheme.secondary)
                                    }.font(WorkshopType.caption).padding(.top,8)
                                }.padding(.leading,20)
                            }.frame(maxWidth:.infinity,alignment:.leading).padding(.top,8)
                        }
                        ProjectMemoryPanel(profile:profile,root:root,context:$context,contextInvalid:$contextInvalid).id(profile.id)
                        ProjectWorkPanel(library:library,openRoundtable:openRoundtable,profile:profile,root:root,openAppearance:openAppearance,currentAppearanceBrief:currentAppearanceBrief,useAppearanceBrief:useAppearanceBrief,currentSourceDraft:currentSourceDraft,useSourceBrief:useSourceBrief).id(root.path + ":" + profile.id)
                        Text("What would you like to work on?").font(WorkshopType.heading)
                        TextEditor(text:$task).frame(height:100).padding(8).background(WorkshopTheme.surface).accessibilityIdentifier("projects.task")
                        Text(starterError ?? "One task at a time · kept during this app session · no project files are read").font(WorkshopType.caption).foregroundStyle(starterError == nil ? WorkshopTheme.secondary : BKColor.state(.failed)).accessibilityIdentifier("projects.starterHint")
                        Button("Review new Roundtable…") {
                            do {reviewError="";review=ProjectStarterReview(starter:try ProjectStarter(profile:profile,task:task,context:context),draft:library.draft,unsaved:library.hasUnsavedChanges)}
                            catch {self.error=error.localizedDescription}
                        }.workshopPrimary().disabled(locked || contextInvalid || (try? ProjectStarter(profile:profile,task:task,context:context)) == nil).accessibilityIdentifier("projects.review")
                    }
                }
                GroupBox("YOUR TEAM, YOUR APPROVAL") {
                    Text("Your current team choices and mode carry into the new session. Existing saved sessions stay available on Dashboard. Quick starters include only explicitly selected project memory. A work record can separately review selected source excerpts before creating its own session. New sessions start without other replies, notes, local briefs or run permission. Review the model team and approve each run separately.").fixedSize(horizontal:false,vertical:true).padding(.top,8)
                }
            }.padding(28).frame(maxWidth:1100,alignment:.leading).frame(maxWidth:.infinity)
        }.accessibilityIdentifier("projects.contents").task {load()}
            .onChange(of:selection) {context=nil;contextInvalid=false}
            .sheet(item:$review) { item in
                VStack(alignment:.leading,spacing:16) {
                    Text("New \(item.starter.profile.title) Roundtable").font(WorkshopType.title)
                    ScrollView {Text(item.starter.question).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}.accessibilityIdentifier("projects.reviewQuestion")
                    Text("Creates and saves one separate session locally. No model call or project file access.").font(WorkshopType.caption)
                    if item.starter.context != nil {Text("Selected memory is saved inside this question and can be sent to every model you later approve for this session. Saving grants no run permission.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("projects.contextNotice")}
                    if !reviewError.isEmpty {Text(reviewError).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("projects.reviewError")}
                    if library.draft != item.draft {Text("The current Roundtable changed. Cancel and review this starter again.").foregroundStyle(BKColor.state(.needsYou))}
                    if item.unsaved {Text("Your current draft has unsaved edits. Cancel and save it first to keep those edits. Creating this session replaces the current draft.").foregroundStyle(BKColor.state(.needsYou)).accessibilityIdentifier("projects.unsavedWarning")}
                    HStack {
                        Button("Cancel",role:.cancel) {review=nil}.keyboardShortcut(.cancelAction).accessibilityIdentifier("projects.cancel")
                        Spacer()
                        Button(item.unsaved ? "Create session and discard draft edits" : "Create saved session") {
                            reviewError=""
                            Task {if await library.createProjectSession(item.starter,replacing:item.draft) {review=nil;openRoundtable()}else {reviewError=library.error}}
                        }.workshopPrimary().disabled(locked || library.draft != item.draft).accessibilityIdentifier("projects.create")
                    }
                }.padding(24).frame(width:680,height:520)
            }
    }
    private func load() {do {profiles=try fixedProfile.map {[$0]} ?? ProjectProfiles.load(root:root);if let fixedProfile {selection=fixedProfile.id};error=""}catch {self.error=error.localizedDescription}}
}
private struct ProjectStarterReview:Identifiable {let id=UUID();let starter:ProjectStarter;let draft:RoundtableSession;let unsaved:Bool}
