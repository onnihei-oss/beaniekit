import Foundation

/// In-app Mac notifications (M7 phase 1). Each kind is opt-in and off by default. A notice carries only fixed
/// words and counts: never a prompt, title, reply, path or file name.
public enum NotificationKind: String, CaseIterable, Codable, Sendable {
    case runFinished, approvalWaiting, cleanupFinished, checkFinished

    public var defaultsKey: String { "bk.notify." + rawValue }
    public var settingsLabel: String {
        switch self {
        case .runFinished: return "Runs finished or failed"
        case .approvalWaiting: return "Approval waiting"
        case .cleanupFinished: return "Cleanup finished"
        case .checkFinished: return "Long checks finished"
        }
    }
    public var settingsHelp: String {
        switch self {
        case .runFinished: return "Roundtable, Table and Work runs that end, with success or failure only."
        case .approvalWaiting: return "A run that waits for your review or approval."
        case .cleanupFinished: return "A Storage review move or undo, with the file count."
        case .checkFinished: return "Builds, checks and Guardian copy or restore jobs."
        }
    }

    /// The kinds switched on in these defaults.
    public static func enabled(in defaults: UserDefaults = .standard) -> Set<NotificationKind> {
        Set(allCases.filter { defaults.bool(forKey: $0.defaultsKey) })
    }
}

/// One notification: fixed title and body text, and an identifier that makes a repeat replace the earlier one.
public struct ActivityNotice: Equatable, Sendable {
    public let kind: NotificationKind
    public let id: String
    public let title: String
    public let body: String
}

public enum ActivityNotifier {
    /// Notices for status changes between two reads of the activity feed. `previous` is nil for the first read
    /// after launch or a project switch, which is only a baseline and never notifies.
    public static func notices(previous: [ActivityRow]?, current: [ActivityRow],
                               enabled: Set<NotificationKind>) -> [ActivityNotice] {
        guard let previous, !enabled.isEmpty else { return [] }
        let before = Dictionary(previous.map { ($0.id, $0.status) }, uniquingKeysWith: { first, _ in first })
        var notices: [ActivityNotice] = []
        for row in current {
            guard let old = before[row.id], old != row.status, let notice = notice(for: row, from: old),
                  enabled.contains(notice.kind) else { continue }
            notices.append(notice)
        }
        return notices
    }

    static func notice(for row: ActivityRow, from old: ActivityRow.Status) -> ActivityNotice? {
        let id = "bk." + row.kind.rawValue + "." + row.status.rawValue
        if row.status == .needsYou {
            return ActivityNotice(kind: .approvalWaiting, id: id, title: "BeanieKit needs you",
                                  body: name(row.kind) + " is waiting for your review.")
        }
        guard old == .running || old == .queued, [.done, .failed, .stopped].contains(row.status) else { return nil }
        let outcome = row.status == .done ? "finished" : row.status == .failed ? "failed" : "stopped"
        switch row.kind {
        case .classicRun, .tableRun, .workProposal, .projectTask, .request:
            return ActivityNotice(kind: .runFinished, id: id, title: "BeanieKit", body: name(row.kind) + " " + outcome + ".")
        case .workCheck, .workApply, .guardianCopy, .guardianRestore:
            return ActivityNotice(kind: .checkFinished, id: id, title: "BeanieKit", body: name(row.kind) + " " + outcome + ".")
        }
    }

    /// The Storage review notice after a move or undo; counts only.
    public static func cleanup(undo: Bool, done: Int, failed: Int) -> ActivityNotice {
        let verb = undo ? "restored" : "moved to the Trash"
        let files = done == 1 ? "1 file" : "\(done) files"
        let problems = failed == 0 ? "" : failed == 1 ? " 1 needs review." : " \(failed) need review."
        return ActivityNotice(kind: .cleanupFinished, id: "bk.cleanup." + (undo ? "undo" : "apply"),
                              title: "Storage review", body: "Cleanup finished: \(files) \(verb)." + problems)
    }

    static func name(_ kind: ActivityRow.Kind) -> String {
        switch kind {
        case .classicRun: return "A Roundtable run"
        case .tableRun: return "A Table run"
        case .request: return "A request"
        case .workProposal, .projectTask: return "A Work run"
        case .workCheck: return "A Work check"
        case .workApply: return "A Work apply"
        case .guardianCopy: return "A Guardian copy"
        case .guardianRestore: return "A Guardian restore"
        }
    }
}
