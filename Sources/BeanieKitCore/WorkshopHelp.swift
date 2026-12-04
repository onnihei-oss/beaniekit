import Foundation

/// App-authored navigation help. Topics cannot execute work or grant permissions.
public enum WorkshopHelpTopic:String,CaseIterable,Identifiable,Sendable {
    case resume,team,discussion,decision,compare,creative,projects,tools,local
    public var id:String {rawValue}
    public var route:String {
        switch self {case .resume:"Dashboard";case .creative:"Workshop";case .projects:"Projects";case .tools:"Toolbox";default:"The Roundtable"}
    }
    public var title:String {
        switch self {
        case .resume:"Pick up a saved conversation"
        case .team:"Choose your AI team"
        case .discussion:"Let the team discuss ideas"
        case .decision:"Keep a decision and its dissent"
        case .compare:"Compare saved proposals"
        case .creative:"Customize BeanieKit and Harri"
        case .projects:"Plan and review project work"
        case .tools:"Check your tools"
        case .local:"Try an installed local model"
        }
    }
    public var help:String {
        switch self {
        case .resume:"Dashboard lists recent saved Roundtables. Resume opens their saved text; it never restarts a run. Save your current edits before switching."
        case .team:"Use Build your Roundtable to pick providers and models. Auto team can combine different models from one provider. Review the exact team, sharing and limits before approving once."
        case .discussion:"Enable participant replies for independent ideas, one response from each member, critique and a final brief. Shared peer text crosses the selected providers. A failed turn leaves a partial result."
        case .decision:"Capture your choice, reasons, disagreement and next steps. Confirm saves the reviewed record. Export Markdown lets you choose which notes and replies to include."
        case .compare:"Compare proposals from one saved run side by side. The original question and replies stay unchanged; comparing starts no models."
        case .creative:"Prepare a local design reference or review one constrained UI appearance patch. A live worker run and compiling its isolated preview each need their own approval. Nothing is applied automatically."
        case .projects:"Choose a profile and task, select saved memory explicitly and review the full new question. No project files are opened by planning starters. Add work record keeps a chosen saved decision, outcome and acceptance checks together. In saved work, Plan with selected source lets you choose up to two UTF-8 text files, select exact line ranges and review a separate source-based Roundtable. Only reviewed criteria, sharing labels and excerpts are included; local path metadata and private commentary stay out. Selected text is copied verbatim and may contain paths. Reopen shows the historical snapshot without reading the file again. Link an existing built appearance only when you want its files checked. Owner reviews retain reasons, dissent and next steps; changed criteria make old acceptance historical. Records and reviews start no model and grant no run permission."
        case .tools:"Toolbox checks local presence and lists declared integrations. A listed tool still needs a tested connection and any required permission."
        case .local:"Open Local AI readiness to check the existing service and installed weights. A question needs fresh approval; viewing saved local replies never starts a model."
        }
    }
    public static func suggestions(screen:String,query:String)->[Self] {
        let query=query.trimmingCharacters(in:.whitespacesAndNewlines)
        if !query.isEmpty {
            return allCases.filter {($0.title+" "+$0.help+" "+$0.route).range(of:query,options:[.caseInsensitive,.diacriticInsensitive]) != nil}
        }
        let preferred=allCases.filter {$0.route==screen}
        if !preferred.isEmpty {return Array(preferred.prefix(3))}
        if screen=="Storage Guardian" || screen=="Workshop" {return []}
        return [.team,.projects,.creative]
    }
}
