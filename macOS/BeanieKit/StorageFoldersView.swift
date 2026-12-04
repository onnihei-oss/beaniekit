import SwiftUI
import AppKit
import BeanieKitCore

/// Read-only folder discovery for ~/Code (guardian/storage_folders.py). It lists folders that look
/// like caches, review output, checkpoints or project copies, with the reasons. Nothing here moves,
/// trashes or deletes anything; "Show in Finder" only reveals the folder.
struct StorageFoldersView: View {
    struct Candidate: Decodable, Identifiable {
        let path: String
        let relative: String
        let group: String
        let bytes: Int64
        let files: Int?
        let newest: String?
        let confidence: String?
        let reasons: [String]?
        let flags: [String]?
        var id: String { path }
    }

    struct Held: Decodable, Identifiable {
        let path: String
        let relative: String
        let group: String
        let bytes: Int64
        let reason: String
        var id: String { path }
    }

    struct Report: Decodable {
        let candidates: [Candidate]
        let held: [Held]
        let totals: [String: Int64]
        let errors: Int
    }

    static let groups: [(key: String, title: String)] = [
        ("cache", "Caches tools rebuild"),
        ("review-output", "Review output"),
        ("checkpoint", "Checkpoints and snapshots"),
        ("project-copy", "Copies of whole projects"),
    ]

    @EnvironmentObject private var settings: WorkspaceSettings
    @State private var report: Report?
    @State private var task: Task<Void, Never>?
    @State private var issue = ""
    @State private var scannedAt: Date?
    private let code = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Code")

    var body: some View {
        GroupBox("Folders in Code") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Finds whole folders that take space: caches tools rebuild, review output, checkpoints and copies of projects. Read only: it lists folders and why they were picked, and moves nothing. Folders with tracked or source files, or with work that exists only there, are never listed.")
                    .font(BKType.small).foregroundStyle(BKColor.ink2)
                HStack {
                    Button("Find large folders in Code") { scan() }
                        .disabled(task != nil)
                        .accessibilityIdentifier("storage.folders.scan")
                    if let task {
                        WorkshopSpinner()
                        Button("Cancel") { task.cancel() }
                    }
                    if let scannedAt {
                        Text("Scanned \(scannedAt.formatted(date: .omitted, time: .shortened))").font(BKType.small)
                    }
                }
                if !issue.isEmpty {
                    Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(BKColor.state(.needsYou))
                        .textSelection(.enabled).accessibilityIdentifier("storage.folders.issue")
                }
                if let report { results(report) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
        .onDisappear { task?.cancel() }
    }

    private func results(_ report: Report) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if report.candidates.isEmpty {
                Text("No large folders matched.").accessibilityIdentifier("storage.folders.none")
            }
            ForEach(Self.groups, id: \.key) { group in
                let rows = report.candidates.filter { $0.group == group.key }
                if !rows.isEmpty {
                    DisclosureGroup("\(group.title) · \(rows.count) · up to \(size(report.totals[group.key] ?? 0))") {
                        ForEach(rows) { row(for: $0) }
                    }
                }
            }
            if !report.held.isEmpty {
                DisclosureGroup("Held back · \(report.held.count)") {
                    ForEach(report.held) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(item.relative) · \(size(item.bytes))").fontWeight(.medium)
                            Text(item.reason).font(BKType.small).foregroundStyle(BKColor.ink2)
                        }.padding(.vertical, 2)
                    }
                }
            }
            if report.errors > 0 {
                Text("\(report.errors) folders or Git checks could not be read; results may be incomplete.")
                    .font(BKType.small).foregroundStyle(BKColor.ink2)
            }
            Text("Sizes are upper bounds: copies on APFS can share space, so removing one may free less.")
                .font(BKType.small).foregroundStyle(BKColor.ink2)
        }
    }

    private func row(for item: Candidate) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(item.relative).fontWeight(.medium)
                Text(size(item.bytes)).foregroundStyle(BKColor.ink2)
                if let confidence = item.confidence { Text(confidence).font(BKType.small).foregroundStyle(BKColor.ink2) }
                Spacer()
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                }.buttonStyle(.link)
            }
            ForEach(item.reasons ?? [], id: \.self) { Text($0).font(BKType.small) }
            if item.flags?.contains("recent") == true {
                Text("Changed in the last two days").font(BKType.small).foregroundStyle(BKColor.state(.needsYou))
            }
        }.padding(.vertical, 2)
        .accessibilityIdentifier("storage.folders.row.\(item.relative)")
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func scan() {
        guard task == nil else { return }
        issue = ""
        let rootPath = settings.root
        let code = code
        task = Task { @MainActor in
            defer { task = nil }
            do {
                let root = try Workspace.validate(rootPath)
                _ = try Workspace.script("guardian/storage_folders.py", inside: root)
                let host = try Workspace.script("scripts/process_host.py", inside: root)
                guard FileManager.default.fileExists(atPath: code.path) else {
                    issue = "There is no Code folder in your home folder."
                    return
                }
                var environment = ProcessInfo.processInfo.environment
                environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
                environment["PYTHONDONTWRITEBYTECODE"] = "1"
                environment["PYTHONNOUSERSITE"] = "1"
                environment.removeValue(forKey: "PYTHONPATH")
                environment.removeValue(forKey: "PYTHONSTARTUP")
                let request = ProcessRequest(executable: PythonRuntime.executable,
                    arguments: PythonRuntime.standard + [host.path, "guardian/storage_folders.py", "--root", code.path, "--json"],
                    directory: root, environment: environment, timeout: 1800,
                    outputLimit: 33_554_432, isolatedProcessGroup: true, stdoutOnly: true)
                let result = await ScriptRunner.run(request)
                guard !Task.isCancelled, result.status != .cancelled else {
                    issue = "Folder scan cancelled."
                    return
                }
                guard result.status == .succeeded, !result.truncated else {
                    issue = result.status == .timedOut ? "The folder scan took too long and was stopped." : "The folder scan failed."
                    return
                }
                report = try JSONDecoder().decode(Report.self, from: Data(result.output.utf8))
                scannedAt = Date()
            } catch {
                issue = error.localizedDescription
            }
        }
    }
}
