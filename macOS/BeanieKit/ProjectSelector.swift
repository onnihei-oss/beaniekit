import SwiftUI
import AppKit
import BeanieKitCore

struct ProjectSelector: View {
    @EnvironmentObject private var settings: WorkspaceSettings
    let openDetails: () -> Void
    @State private var showingNew=false
    @State private var pending: WorkspaceProject?
    @State private var name=""
    @State private var goal=""
    @State private var folder=""
    @State private var draftID=UUID()
    var body: some View {
        Menu {
            Button("Earlier workspace · retained history") {Task {await settings.switchProject(nil)}}
                .accessibilityIdentifier("project.earlier")
            ForEach(settings.projectCatalog.projects) {project in
                Button(settings.projectCatalog.displayName(for:project)) {Task {await settings.switchProject(project.id)}}
                    .accessibilityIdentifier("project.option."+project.id.uuidString)
            }
            Divider()
            Button("New project…") {showingNew=true}.accessibilityIdentifier("project.new")
            Button("Project brief & saved work…",action:openDetails).accessibilityIdentifier("project.details")
        } label: {
            HStack(spacing:6) {
                Image(systemName:"folder")
                Text("Project: "+settings.currentProjectTitle).lineLimit(1)
            }.frame(maxWidth:230)
        }.accessibilityLabel("Project: "+settings.currentProjectTitle)
            .accessibilityIdentifier("project.selector").disabled(settings.switchingProject)
            .sheet(isPresented:$showingNew,onDismiss:{
                guard let project=pending else {return};pending=nil
                Task {await settings.switchProject(project.id,adding:project)}
            }) {
                NewWorkspaceProject(name:$name,goal:$goal,folder:$folder,id:draftID) {project in
                    pending=project;showingNew=false
                }
            }
    }
}

private struct NewWorkspaceProject: View {
    @Binding var name:String
    @Binding var goal:String
    @Binding var folder:String
    let id:UUID
    let save:(WorkspaceProject)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var error=""
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("New project").font(WorkshopType.title)
            Text("Choose an existing or empty folder. Your brief, plans and agent work will have their own project history.").font(WorkshopType.body)
            TextField("Project name",text:$name).autocorrectionDisabled(true).workshopField().accessibilityIdentifier("project.name")
            Text("What are you making?").font(WorkshopType.heading)
            TextEditor(text:$goal).frame(height:100).padding(6).background(WorkshopTheme.surface).accessibilityIdentifier("project.goal")
            HStack {
                Text(folder.isEmpty ? "Choose the project folder" : folder).font(WorkshopType.caption).lineLimit(3).textSelection(.enabled).accessibilityIdentifier("project.folder")
                Spacer()
                Button("Choose folder…") {if let value=chooseDirectory() {folder=value}}.accessibilityIdentifier("project.choose")
            }
            Text("The folder reference stays local. Choosing it does not scan or copy files. Individual file selections and model runs still require their own review. Unrun task text is kept only during this app session; save a work record for durable planning.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
            if !error.isEmpty {Text(error).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("project.createError")}
            HStack {
                Button("Cancel") {dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Create and select project") {
                    do {save(try WorkspaceProject(id:id,name:name,goal:goal,folder:folder))}
                    catch {self.error=error.localizedDescription}
                }.workshopPrimary().accessibilityIdentifier("project.create").disabled(name.isEmpty || goal.isEmpty || folder.isEmpty)
            }
        }.padding(24).frame(width:660)
    }
}
