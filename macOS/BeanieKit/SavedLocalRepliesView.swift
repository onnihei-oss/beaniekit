import SwiftUI
import BeanieKitCore

/// A read-only persisted snapshot. It has no controller, transport or approval action.
struct SavedLocalRepliesSheet: View {
    let snapshot: RoundtableSession
    @State private var selected: UUID?
    @Environment(\.dismiss) private var dismiss
    private var replies: [SavedLocalReply] { snapshot.localReplies ?? [] }
    private var record: SavedLocalReply? { replies.first { $0.id == selected } ?? replies.last }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Saved local replies").font(WorkshopType.title)
            Text("Saved planning records from this session. Viewing restores no run approval and does not save current draft edits. Local replies remain separate from cloud councils, comparison, decisions and Markdown export.").font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
            if let record {
                Picker("Saved local reply", selection: Binding(get: { record.id }, set: { selected = $0 })) {
                    ForEach(Array(replies.enumerated()), id: \.element.id) { index, item in
                        Text("\(index + 1) · \(item.modelName) · \(item.completedAt.formatted())").tag(item.id)
                    }
                }.accessibilityIdentifier("local.history.selection")
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(record.reply.outputLimitReached ? "Output limit reached — reply may be incomplete." : "Unverified local planning reply").font(WorkshopType.heading)
                            .accessibilityIdentifier("local.history.state")
                        Text(verbatim: record.reply.text).textSelection(.enabled).accessibilityIdentifier("local.history.reply")
                        Divider()
                        Text("Original question").font(WorkshopType.heading)
                        Text(verbatim: record.question).textSelection(.enabled).accessibilityIdentifier("local.history.question")
                        Text(record.brief.isEmpty ? "No project brief was included." : "Original project brief — unverified owner context").font(WorkshopType.heading)
                        if !record.brief.isEmpty { Text(verbatim: record.brief).textSelection(.enabled).accessibilityIdentifier("local.history.brief") }
                        Text("Model: \(record.modelName)\nDigest: \(record.modelDigest)\nInstalled size at trial: \(record.modelBytes) bytes\nCompleted: \(record.completedAt.formatted())\nReply ID: \(record.id.uuidString)\nOriginal session: \(record.sourceSessionID.uuidString)")
                            .textSelection(.enabled).font(WorkshopType.caption).accessibilityIdentifier("local.history.provenance")
                        Text("Reported input tokens: \(record.reply.promptTokens.map(String.init) ?? "unknown") · output: \(record.reply.outputTokens.map(String.init) ?? "unknown") · \(record.reply.elapsedSeconds, specifier: "%.1f")s\nRequested limits: \(record.maxOutputTokens) output tokens · \(record.contextTokens) context tokens · \(record.timeoutSeconds)s timeout.")
                            .font(WorkshopType.caption).accessibilityIdentifier("local.history.usage")
                        Text("Model output and usage are not independently verified. A copied session retains original reply IDs and provenance. A saved reply grants no execution or reuse permission.").font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.accessibilityIdentifier("local.history.contents")
            } else {
                Text("No saved local replies. After an approved local trial, choose Save reply and session.").accessibilityIdentifier("local.history.empty")
                Spacer()
            }
            HStack { Spacer(); Button("Close saved local replies") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("local.history.close") }
        }.padding(24).frame(width: 780, height: 640)
    }
}
