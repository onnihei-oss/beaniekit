import SwiftUI
import BeanieKitCore

struct DashboardView:View {
    @ObservedObject var library:RoundtableLibrary
    let openRoundtable:()->Void,openCreative:()->Void,openToolbox:()->Void
    @State private var pending:SessionSummary?
    private var locked:Bool { library.busy || library.liveWorkPending }
    private func resume(_ session:SessionSummary) {
        if library.hasUnsavedChanges { pending=session }
        else { load(session) }
    }
    private func load(_ session:SessionSummary) {
        Task {
            await library.open(session.id)
            if library.draft.id == session.id && library.error.isEmpty { openRoundtable() }
        }
    }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:24) {
                HStack(spacing:24) {
                    PixelNavigationIcon(glyph:.dashboard,framed:false).frame(width:128,height:128)
                    VStack(alignment:.leading,spacing:12) {
                        WorkshopEyebrow(text:"BEANIEKIT / YOUR AI WORKSHOP")
                        Text("Good ideas start here.").font(WorkshopType.display)
                        Text("Pick up a conversation, bring a team together, and choose what to build next.")
                            .foregroundStyle(WorkshopTheme.secondary).fixedSize(horizontal:false,vertical:true)
                        HStack { Button("Continue Roundtable",action:openRoundtable).workshopPrimary().accessibilityIdentifier("dashboard.roundtable")
                            Button("Customize BeanieKit",action:openCreative).accessibilityIdentifier("dashboard.creative") }
                    }
                }.padding(24).frame(maxWidth:.infinity,alignment:.leading).background { PixelPanelShape().fill(WorkshopTheme.surface) }
                if library.liveRunning {
                    GroupBox("YOUR ROUNDTABLE IS WORKING") {
                        VStack(alignment:.leading,spacing:12) {
                            Text("Your approved team keeps working when you change screens. You can stop it at any time.")
                            if let run=library.liveProgress {Text("\(run.callsStarted) / \(run.maxCalls) turns started · \(run.reportedTokens) reported tokens").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)}
                            HStack {
                                Button("Back to Roundtable",action:openRoundtable)
                                Button("Stop Roundtable run") {library.cancelLive()}.accessibilityIdentifier("dashboard.stop")
                            }
                        }.padding(.top,8).frame(maxWidth:.infinity,alignment:.leading)
                    }.accessibilityIdentifier("dashboard.activeRun")
                }
                GroupBox("PICK UP WHERE YOU LEFT OFF") {
                    VStack(alignment:.leading,spacing:14) {
                        HStack {
                            Text("Saved locally · opening never starts a model").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                            Spacer();Button("Refresh") { Task { await library.refresh() } }.disabled(locked).accessibilityIdentifier("dashboard.refresh")
                        }
                        if !library.error.isEmpty { Text(library.error).foregroundStyle(.orange).accessibilityIdentifier("dashboard.error") }
                        if library.history.isEmpty { Text(library.busy ? "Reading saved sessions…" : "Your first saved Roundtable will appear here.").foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("dashboard.empty") }
                        ForEach(Array(library.history.prefix(5))) { session in
                            HStack(spacing:16) {
                                PixelNavigationIcon(glyph:.roundtable).frame(width:36,height:36)
                                VStack(alignment:.leading,spacing:4) {
                                    Text(session.title).font(WorkshopType.heading).lineLimit(2)
                                    Text(session.updatedAt.formatted(date:.abbreviated,time:.shortened)).font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                                }
                                Spacer()
                                Button("Resume") { resume(session) }.disabled(locked).accessibilityLabel("Resume \(session.title)").accessibilityIdentifier("dashboard.resume.\(session.id.uuidString)")
                            }.padding(.vertical,4)
                        }
                        if library.hasUnsavedChanges { Text("Your current draft has unsaved changes. Resuming another session asks before replacing it.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.brass) }
                    }.padding(.top,8)
                }
                HStack(alignment:.top,spacing:18) {
                    GroupBox("MAKE BEANIEKIT YOURS") {
                        VStack(alignment:.leading,spacing:12) {
                            Text("Shape the UI and Harri, review a design kit, or prepare an isolated native preview.").fixedSize(horizontal:false,vertical:true)
                            Button("Open " + Destination.workshop.shownTitle,action:openCreative)
                        }.padding(.top,8).frame(maxWidth:.infinity,alignment:.leading)
                    }
                    GroupBox("KNOW YOUR TOOLS") {
                        VStack(alignment:.leading,spacing:12) {
                            Text("Check which tools are present. Presence is separate from a tested connection or permission.").fixedSize(horizontal:false,vertical:true)
                            Button("Open Toolbox",action:openToolbox)
                        }.padding(.top,8).frame(maxWidth:.infinity,alignment:.leading)
                    }
                }
                Text("You stay in control. Model runs need a fresh review and approval; Guardian moves only files you select to the Trash, with Undo.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
            }.padding(28).frame(maxWidth:1200,alignment:.leading).frame(maxWidth:.infinity)
        }.accessibilityIdentifier("dashboard.contents").task { await library.refresh() }
            .alert("Replace the unsaved draft?",isPresented:Binding(get:{pending != nil},set:{if !$0 {pending=nil}})) {
                Button("Keep editing",role:.cancel) { pending=nil }
                Button("Open saved session",role:.destructive) { if let selected=pending {pending=nil;load(selected)} }
            } message: { Text("Save your current Roundtable first if you want to keep its edits. Opening this saved session starts no models.") }
    }
}
