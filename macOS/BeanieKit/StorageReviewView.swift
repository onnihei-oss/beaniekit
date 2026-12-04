import SwiftUI
import AppKit
import QuickLook
import BeanieKitCore

private struct StorageItem: Decodable, Identifiable {
    let kind: String
    let path: String
    let allocated_bytes: Int64
    let reason: String
    let destination: String?
    let retained_copy: String?
    let recovery_requirement: String?
    let identity: [Int64]?
    let rename_identity: [Int64]?
    let session: String?
    var id: String { path }
}

private struct StorageGroup: Decodable, Identifiable {
    let kind: String
    let count: Int
    let bytes: Int64
    let items: [StorageItem]
    var id: String { kind }
    var title: String {
        switch kind {
        case "duplicate": return "Exact duplicates"
        case "review-media": return "Project review media"
        case "installer": return "Installers to inspect"
        case "recording": return "Recordings"
        case "archive": return "Archives in Downloads"
        case "nested-duplicate": return "Nested copies · inspect dependencies"
        default: return "Documents to organise"
        }
    }
}

private struct FilingSuggestion: Decodable, Identifiable {
    let path: String
    let suggested_destination: String
    var id: String { path }
}

private struct FilingAdvice: Decodable {
    let status: String
    let reviewed: Int
    let suggestions: [FilingSuggestion]
    let detail: String?
}

private struct StorageReport: Decodable {
    let groups: [StorageGroup]
    let available_bytes: Int64?
    let error_count: Int
    let warnings: [String]
    let advice: FilingAdvice?
    let roots: [String]
    let cutoff: String?
    let projects: [String: [String: Int]]
}

private struct FolderSuggestion: Decodable {
    let source: String
    let suggested_destination: String?
}

private struct DocumentMove: Decodable, Identifiable {
    let id: Int
    let source: String
    let destination: String
    let can_undo: Bool
}

private struct MoveStatus: Decodable {
    let message: String
    let can_undo: Bool
    let history: [DocumentMove]?
}

struct StorageReviewView: View {
    @Environment(\.bkHosted) private var hosted
    @ObservedObject var plans: GuardianPlanLibrary
    @EnvironmentObject private var settings: WorkspaceSettings
    @State private var scopes: Set<String> = ["Downloads", "Documents", "Code"]
    @State private var age = "before-this-week"
    @State private var comparisons: [String] = []
    @State private var recordings: [String] = []
    @State private var useAI = false
    @State private var report: StorageReport?
    @State private var folderSuggestion: FolderSuggestion?
    @State private var issue = ""
    @State private var recoveryResults: [String: String] = [:]
    @State private var task: Task<Void, Never>?
    @State private var exportFolder: String?
    @State private var previewURL: URL?
    @State private var pendingMove: StorageItem?
    @State private var pendingRename: StorageItem?
    @State private var newFilename = ""
    @State private var undoReview = false
    @State private var moveStatus: MoveStatus?
    @State private var moveHistory: [DocumentMove]?
    @State private var chosenUndo: DocumentMove?
    @State private var search = ""
    @State private var scannedAt: Date?
    private var busy: Bool { task != nil }
    private let home = FileManager.default.homeDirectoryForCurrentUser

    var body: some View {
        if let fixture = ProcessInfo.processInfo.environment["BEANIEKIT_STORAGE_FIXTURE"], !fixture.isEmpty {
            StorageBatchView(mode: .fixture(path: fixture, native: ProcessInfo.processInfo.environment["BEANIEKIT_STORAGE_NATIVE_FIXTURE"] == "1"))
        } else if let reason = GuardianHomeAccess.blockReason(root: settings.root) {
            homeClosed(reason)
        } else {
            standardReview
        }
    }

    /// Shown instead of the home-folder review in test and fixture workspaces; it runs nothing.
    @ViewBuilder private func homeClosed(_ reason: String) -> some View {
        if hosted {
            VStack(alignment: .leading, spacing: 12) {
                BKStatePanel(signal: nil, headline: "Storage review", happened: reason,
                             kept: "In your own workspace, Storage review looks at ~/Downloads, ~/Documents and ~/Code.",
                             happenedID: "storage.homeClosed")
                    .frame(maxWidth: 640, alignment: .leading)
            }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
        VStack(alignment: .leading, spacing: 12) {
            Text("Storage review").font(WorkshopType.heading)
            Text(reason).accessibilityIdentifier("storage.homeClosed")
            Text("In your own workspace, Storage review looks at ~/Downloads, ~/Documents and ~/Code.")
                .font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var standardReview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Storage review").font(WorkshopType.heading)
                Text("Find duplicate downloads, old project previews and documents to organise.")
                    .foregroundStyle(BKColor.ink2)
                GroupBox("Folders to inspect") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(["Downloads", "Documents", "Code"], id: \.self) { scope in
                            Toggle(isOn: Binding(get: { scopes.contains(scope) }, set: { selected in
                                if selected { scopes.insert(scope) } else { scopes.remove(scope) }
                                invalidate()
                            })) {
                                Text(GuardianHomeAccess.display(home.appendingPathComponent(scope).path)).textSelection(.enabled)
                            }
                        }
                        Button("Add duplicate comparison folder…") { chooseComparison() }
                            .disabled(!scopes.contains("Downloads"))
                        ForEach(comparisons, id: \.self) { path in
                            HStack {
                                Text(GuardianHomeAccess.display(path)).font(BKType.small).textSelection(.enabled)
                                Button("Remove folder") {
                                    comparisons.removeAll { $0 == path }
                                    invalidate()
                                }.accessibilityLabel("Remove comparison folder \(path)")
                            }
                        }
                        Button("Add recordings folder…") { chooseRecordings() }
                        ForEach(recordings, id: \.self) { path in
                            HStack {
                                Text(GuardianHomeAccess.display(path)).font(BKType.small).textSelection(.enabled)
                                Button("Remove folder") {
                                    recordings.removeAll { $0 == path }
                                    invalidate()
                                }.accessibilityLabel("Remove recordings folder \(path)")
                            }
                        }
                        Text("Videos older than a day in these folders can be selected for cleanup.")
                            .font(BKType.small).foregroundStyle(BKColor.ink2)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                }.disabled(busy)
                Picker("Project review files", selection: $age) {
                    Text("Older than today").tag("before-today")
                    Text("Older than this week").tag("before-this-week")
                    Text("Older than this month").tag("before-this-month")
                    Text("All eligible review files").tag("all")
                    Text("Skip project review files").tag("skip")
                }.disabled(busy || !scopes.contains("Code"))
                    .onChange(of: age) { _, _ in invalidate() }
                Button("Choose project review folder…") {
                    if let url = panel("Choose a review export folder inside Code") {
                        exportFolder = url.path
                        invalidate()
                    }
                }.disabled(busy || !scopes.contains("Code") || age == "skip")
                if let exportFolder {
                    HStack {
                        Text(GuardianHomeAccess.display(exportFolder)).font(BKType.small)
                        Button("Clear") { self.exportFolder = nil; invalidate() }.disabled(busy)
                    }
                }
                cleanupBox
                StorageFoldersView()
                Toggle("Suggest document folders with local Qwen 3.5 9B", isOn: $useAI)
                    .disabled(busy || !scopes.isSuperset(of: ["Downloads", "Documents"]))
                    .onChange(of: useAI) { _, _ in invalidate() }
                Text("AI uses filenames and folder names through Ollama on this Mac. Review suggestions before organising files.")
                    .font(BKType.small).foregroundStyle(BKColor.ink2)
                HStack {
                    Button(busy ? "Scanning…" : "Scan selected folders") { scan() }
                        .workshopPrimary().disabled(busy || scopes.isEmpty)
                        .accessibilityIdentifier("storage.scan")
                    if busy {
                        WorkshopSpinner()
                        Button("Cancel") { task?.cancel() }
                    }
                    Spacer()
                    Button("Suggest a folder name…") { chooseFolder() }.disabled(busy)
                }
                Text("Review results in Finder. Eligible documents can be moved individually with Undo from this screen.")
                    .font(BKType.small).foregroundStyle(WorkshopTheme.brass)
                if let moveStatus, !moveStatus.message.isEmpty {
                    Text(moveStatus.message).textSelection(.enabled)
                    if moveStatus.can_undo {
                        Button("Undo last move…") { chosenUndo = nil; undoReview = true }.disabled(busy)
                    }
                }
                Button("Document move history") { run(["--move-history"], folder: false, move: true) }
                    .disabled(busy)
                if let moveHistory {
                    if moveHistory.isEmpty { Text("No document moves awaiting recovery.").font(BKType.small) }
                    ForEach(moveHistory) { entry in
                        HStack {
                            Text("\(entry.source) → \(entry.destination)").font(BKType.small)
                            Button("Undo…") { chosenUndo = entry; undoReview = true }
                                .disabled(busy || !entry.can_undo)
                        }
                    }
                }
                if !issue.isEmpty { Text(issue).foregroundStyle(BKColor.state(.failed)).textSelection(.enabled) }
                if let suggestion = folderSuggestion {
                    GroupBox("Folder name suggestion") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(suggestion.source).textSelection(.enabled)
                            Text(suggestion.suggested_destination ?? "The model suggested keeping the current location and name.")
                                .textSelection(.enabled)
                            Button("Show folder in Finder") { reveal(suggestion.source) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if let report {
                    results(report)
                }
            }.padding(20)
        }
        .onAppear { run(["--move-status"], folder: false, move: true) }
        .onDisappear { task?.cancel() }
        .quickLookPreview($previewURL)
        .alert("Move this document?", isPresented: Binding(
            get: { pendingMove != nil }, set: { if !$0 { pendingMove = nil } }
        ), presenting: pendingMove) { item in
            Button(item.identity == nil ? "Create folder and move" : "Move document") {
                guard let destination = item.destination, let identity = item.identity ?? item.rename_identity,
                      let encoded = try? JSONEncoder().encode(identity) else { return }
                let command = item.identity == nil ? "--move-create" : "--move"
                run([command, item.path, destination, String(decoding: encoded, as: UTF8.self)],
                    folder: false, move: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text("\(item.path) → \(item.destination ?? "")")
        }
        .alert("Rename document?", isPresented: Binding(
            get: { pendingRename != nil }, set: { if !$0 { pendingRename = nil } }
        ), presenting: pendingRename) { item in
            TextField("New filename including extension", text: $newFilename)
            Button("Rename") {
                guard let identity = item.rename_identity, let encoded = try? JSONEncoder().encode(identity),
                      !newFilename.contains("/"), newFilename != ".", newFilename != ".." else { return }
                let target = URL(fileURLWithPath: item.path).deletingLastPathComponent()
                    .appendingPathComponent(newFilename).path
                run(["--rename-document", item.path, target, String(decoding: encoded, as: UTF8.self)],
                    folder: false, move: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(item.path)
        }
        .alert("Undo document move?", isPresented: $undoReview) {
            Button("Restore original location") {
                let args = chosenUndo.map { ["--undo-move-id", String($0.id)] } ?? ["--undo-move"]
                run(args, folder: false, move: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(chosenUndo.map { "\($0.destination) → \($0.source)" } ?? moveStatus?.message ?? "")
        }
    }

    private var cleanupBox: some View {
        GroupBox("Cleanup") {
            Group {
                if scopes.contains("Downloads") {
                    let kept: [String] = ["Documents", "Code"].filter { scopes.contains($0) }.sorted()
                    let export: String? = (scopes.contains("Code") && age != "skip") ? exportFolder : nil
                    let identity: String = (kept + ["|"] + comparisons + ["|", age, export ?? "", "|"] + recordings)
                        .joined(separator: "\n")
                    StorageBatchView(mode: .home(scopes: kept, compare: comparisons, age: age,
                                                 exportFolder: export, recordings: recordings))
                        .id(identity)
                } else {
                    Text("Select Downloads to clean up files.").foregroundStyle(BKColor.ink2)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    private func results(_ report: StorageReport) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let scannedAt { Text("Scanned \(scannedAt.formatted(date: .omitted, time: .shortened))").font(BKType.small) }
            DisclosureGroup("Scan coverage") {
                ForEach(report.roots, id: \.self) { Text($0).font(BKType.small) }
                Text("Every project follows the same rules: tracked files, source files and protected folders are never offered.").font(BKType.small)
                if let cutoff = report.cutoff { Text("Review cutoff: \(cutoff)").font(BKType.small) }
                ForEach(report.projects.keys.sorted(), id: \.self) { project in
                    let counts = report.projects[project, default: [:]]
                    Text(project).fontWeight(.medium)
                    Text(counts.keys.sorted().map { "\($0): \(counts[$0, default: 0])" }.joined(separator: " · "))
                        .font(BKType.small)
                }
            }
            if let available = report.available_bytes {
                Text("\(size(available)) available on the scan volume").font(.headline)
            }
            Text("Sizes show allocated bytes in matching files. APFS shared blocks, snapshots and Trash affect space recovered.")
                .font(BKType.small).foregroundStyle(BKColor.ink2)
            TextField("Filter results by filename or path", text: $search)
            ForEach(report.groups) { group in
                DisclosureGroup {
                    let items = group.items.filter { search.isEmpty || $0.path.localizedCaseInsensitiveContains(search) }
                    LazyVStack(alignment: .leading, spacing: 12) {
                        let sessions = Dictionary(grouping: items) { $0.session ?? "" }
                        ForEach(sessions.keys.sorted(), id: \.self) { session in
                            if !session.isEmpty {
                                Text(session).font(WorkshopType.heading).accessibilityAddTraits(.isHeader)
                            }
                            ForEach(sessions[session, default: []]) { item in
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(URL(fileURLWithPath: item.path).lastPathComponent).fontWeight(.medium)
                                        Spacer()
                                        Text(size(item.allocated_bytes)).foregroundStyle(BKColor.ink2)
                                    }
                                    Text(item.path).font(BKType.small).textSelection(.enabled)
                                    Text(item.reason).font(BKType.small).foregroundStyle(BKColor.ink2)
                                    if let recovery = item.recovery_requirement {
                                        Text(recovery).font(BKType.small).foregroundStyle(BKColor.ink2)
                                    }
                                    if let target = item.destination {
                                        Text("Suggested location — \(target)").font(BKType.small).textSelection(.enabled)
                                    }
                                    if let keeper = item.retained_copy {
                                        Text("Retained copy — \(keeper)").font(BKType.small).textSelection(.enabled)
                                    }
                                    if let result = recoveryResults[item.path] {
                                        Text(result).font(BKType.small).textSelection(.enabled)
                                    }
                                    HStack {
                                        Button("Show in Finder") { reveal(item.path) }
                                        if item.kind == "review-media" {
                                            Button("Quick Look") { previewURL = URL(fileURLWithPath: item.path) }
                                        }
                                        if item.recovery_requirement != nil {
                                            Button("Check saved recovery") { checkRecovery(item) }
                                                .disabled(busy || !plans.ready)
                                        }
                                        if item.rename_identity != nil {
                                            Button("Rename…") {
                                                newFilename = URL(fileURLWithPath: item.path).lastPathComponent
                                                pendingRename = item
                                            }.disabled(busy)
                                        }
                                        if item.rename_identity != nil, item.destination != nil {
                                            Button(item.identity == nil ? "Create folder and move…" : "Review move…") {
                                                pendingMove = item
                                            }.disabled(busy)
                                        }
                                        if let keeper = item.retained_copy {
                                            Button("Show retained copy") { reveal(keeper) }
                                        }
                                    }.controlSize(.small)
                                }
                                Divider()
                            }
                        }
                        if items.isEmpty { Text("No matches in the displayed results.").foregroundStyle(BKColor.ink2) }
                    }.padding(.top, 8)
                } label: {
                    Text("\(group.title) · \(group.count) · \(size(group.bytes))").fontWeight(.medium)
                }
            }
            if let advice = report.advice {
                GroupBox("Local AI suggestions") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Status — \(advice.status) · \(advice.reviewed) filenames reviewed")
                        if let detail = advice.detail { Text(detail).foregroundStyle(BKColor.state(.needsYou)) }
                        ForEach(advice.suggestions) { suggestion in
                            Text("\(suggestion.path) → \(suggestion.suggested_destination)").textSelection(.enabled)
                            Button("Show original") { reveal(suggestion.path) }
                        }
                        if advice.suggestions.isEmpty { Text("No filing suggestions are available for this scan.") }
                    }.font(BKType.small).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if report.error_count > 0 {
                DisclosureGroup("\(report.error_count) scan issues · results may be incomplete") {
                    ForEach(report.warnings, id: \.self) { Text($0).font(BKType.small).textSelection(.enabled) }
                }.foregroundStyle(BKColor.state(.needsYou))
            }
        }
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private func checkRecovery(_ item: StorageItem) {
        guard !busy else { return }
        let path = item.path
        guard let restore = plans.restores.first(where: { job in
            guard job.state == .verified, let source = job.details?.source else { return false }
            let root = URL(fileURLWithPath: source.originalSource)
            return source.files.contains { root.appendingPathComponent($0.relativePath).path == path }
        }) else {
            recoveryResults[path] = "No saved verified restore covers this file."
            return
        }
        let root = settings.root
        recoveryResults.removeValue(forKey: path)
        task = Task { @MainActor in
            defer { task = nil }
            do {
                let request = try GuardianRestoreWorker.originalRecoveryRequest(root: root, job: restore,
                                                                                originalPath: path)
                let result = await ScriptRunner.run(request)
                try Task.checkCancellation()
                let verified = try GuardianRestoreWorker.originalRecoveryProof(result, job: restore, originalPath: path)
                let now = Date()
                if let deadline = restore.archiveGraceDeadline(configuredDays: verified.graceDays, now: now) {
                    recoveryResults[path] = now < deadline
                        ? "Recovery matched. Grace period ends \(deadline.formatted(date: .abbreviated, time: .shortened))."
                        : "Recovery matched and the grace period elapsed. Cleanup requires separate review."
                } else {
                    recoveryResults[path] = "Recovery matched. Cleanup is blocked until the grace policy and verification time are available."
                }
            } catch is CancellationError {
                recoveryResults[path] = "Recovery verification did not complete."
            } catch {
                recoveryResults[path] = error.localizedDescription
            }
        }
    }

    private func invalidate() {
        report = nil
        recoveryResults.removeAll()
        scannedAt = nil
        issue = ""
        if !scopes.isSuperset(of: ["Downloads", "Documents"]) { useAI = false }
        if !scopes.contains("Downloads") { comparisons = [] }
    }

    private func panel(_ title: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = home
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func chooseComparison() {
        if let url = panel("Choose a local comparison folder inside your home folder") {
            guard !comparisons.contains(url.path) else { return }
            comparisons.append(url.path)
            invalidate()
        }
    }

    private func chooseRecordings() {
        if let url = panel("Choose a folder that holds recordings to clean up") {
            guard !recordings.contains(url.path) else { return }
            recordings.append(url.path)
            invalidate()
        }
    }

    private func chooseFolder() {
        guard let url = panel("Choose a document folder directly inside Downloads or Documents") else { return }
        run(["--folder", url.path], folder: true)
    }

    private func scan() {
        var args = scopes.sorted().flatMap { ["--scope", $0] } + ["--age", age]
        for path in comparisons { args += ["--compare", path] }
        if useAI { args.append("--ai") }
        if let exportFolder, scopes.contains("Code"), age != "skip" {
            args += ["--export-folder", exportFolder]
        }
        report = nil
        recoveryResults.removeAll()
        run(args, folder: false)
    }

    private func run(_ arguments: [String], folder: Bool, move: Bool = false) {
        guard !busy else { return }
        issue = ""
        folderSuggestion = nil
        let rootPath = settings.root
        task = Task { @MainActor in
            defer { task = nil }
            do {
                let root = try Workspace.validate(rootPath)
                _ = try Workspace.script("guardian/storage_review.py", inside: root)
                let host = try Workspace.script("scripts/process_host.py", inside: root)
                var environment = ProcessInfo.processInfo.environment
                environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
                environment["PYTHONDONTWRITEBYTECODE"] = "1"
                environment["PYTHONNOUSERSITE"] = "1"
                environment.removeValue(forKey: "PYTHONPATH")
                environment.removeValue(forKey: "PYTHONSTARTUP")
                let request = ProcessRequest(executable: PythonRuntime.executable,
                    arguments: PythonRuntime.standard + [host.path, "guardian/storage_review.py"] + arguments,
                    directory: root, environment: environment, timeout: 900,
                    outputLimit: 33_554_432, isolatedProcessGroup: true, stdoutOnly: true)
                let result = await ScriptRunner.run(request)
                guard !Task.isCancelled, result.status != .cancelled else {
                    issue = "Scan cancelled."
                    return
                }
                guard result.status == .succeeded, !result.truncated else {
                    issue = result.displayText
                    return
                }
                let data = Data(result.output.utf8)
                if move {
                    let status = try JSONDecoder().decode(MoveStatus.self, from: data)
                    if let history = status.history {
                        moveHistory = history
                        return
                    }
                    moveStatus = status
                    if arguments != ["--move-status"] {
                        moveHistory = nil
                        report = nil
                        scannedAt = nil
                    }
                } else if folder {
                    folderSuggestion = try JSONDecoder().decode(FolderSuggestion.self, from: data)
                } else {
                    report = try JSONDecoder().decode(StorageReport.self, from: data)
                    scannedAt = Date()
                }
            } catch {
                issue = error.localizedDescription
            }
        }
    }
}

private struct StorageBatchView: View {
    enum Mode: Equatable {
        case fixture(path: String, native: Bool)
        case home(scopes: [String], compare: [String], age: String, exportFolder: String?, recordings: [String])
    }

    struct KindTotal: Decodable {
        let count: Int
        let bytes: Int64
    }

    static let kindOrder = ["duplicate", "review-media", "recording", "installer", "archive"]

    static func kindName(_ kind: String?) -> String? {
        switch kind {
        case "duplicate": return "Duplicate"
        case "review-media": return "Review export"
        case "recording": return "Recording"
        case "installer": return "Installer"
        case "archive": return "Archive"
        case let other?: return other
        case nil: return nil
        }
    }

    struct Item: Decodable, Identifiable {
        let source: String
        let kind: String?
        let keeper: String?
        let phase: String?
        let detail: String?
        let token: String?
        let bytes: Int64?
        let trash_path: String?
        let selected: Bool?

        enum CodingKeys: String, CodingKey {
            case source, kind, keeper, phase, detail, bytes, trash_path, selected
            case token = "id"
        }

        var id: String { source }
    }

    struct RunSummary: Decodable, Identifiable {
        let run: String
        let created: Double?
        let count: Int
        let recoverable: Int
        var id: String { run }
    }

    /// The selection lives in the worker's journal, so a cleanup has no file-count limit. Replies to
    /// `page`, `pick` and `select` carry its totals.
    struct Reply: Decodable {
        let run: String?
        let items: [Item]?
        let error: String?
        let runs: [RunSummary]?
        let total: Int?
        let offset: Int?
        let total_bytes: Int64?
        let unreadable: Int?
        let warnings: [String]?
        let kinds: [String: KindTotal]?
        let cutoff: String?
        let selected_count: Int?
        let selected_bytes: Int64?
        let selected_unique: Int?
        let done: Int?
    }

    @EnvironmentObject private var settings: WorkspaceSettings
    @State private var kindFilter = "all"
    @State private var activeKind = "all"
    @State private var review: Reply?
    @State private var history: Reply?
    @State private var runs: [RunSummary] = []
    @State private var query = ""
    @State private var pageQuery = ""
    @State private var undoToken: String?
    @State private var selectedCount = 0
    @State private var selectedBytes: Int64 = 0
    @State private var uniqueSelected = 0
    @State private var pageSelected: Set<String> = []
    @State private var applyTotal = 0
    @State private var moved: Int?
    @State private var task: Task<Void, Never>?
    @State private var message = ""
    @State private var confirming = false
    @State private var confirmingUndo = false
    let mode: Mode

    private var isHome: Bool {
        if case .home = mode { return true }
        return false
    }

    private var native: Bool {
        if case .fixture(_, let native) = mode { return native }
        return false
    }

    private var kindArg: [String] { kindFilter == "all" ? [] : [kindFilter] }

    private func formattedCutoff(_ raw: String) -> String {
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let day = ISO8601DateFormatter()
        day.formatOptions = [.withFullDate]
        if let date = plain.date(from: raw) ?? fractional.date(from: raw) ?? day.date(from: raw) {
            return date.formatted(date: .abbreviated, time: .omitted)
        }
        return raw
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        Group {
            if isHome {
                content
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Storage review fixture").font(WorkshopType.heading)
                        content
                    }.padding(20)
                }
            }
        }
        .onAppear { run(["history"]) }
        .onDisappear { task?.cancel() }
        .confirmationDialog(isHome
                            ? "Move \(selectedCount) selected files (\(size(selectedBytes))) to the macOS Trash?"
                            : "Move \(selectedCount) selected files to \(native ? "macOS Trash" : "simulated Trash")?",
                            isPresented: $confirming) {
            Button("Move selected files") {
                if let runID = review?.run { run(["apply", runID]) }
            }
        } message: {
            if isHome {
                if uniqueSelected > 0 {
                    Text("\(uniqueSelected) of these files have no other copy. After you empty the Trash they cannot be restored. Until then you can undo from Cleanup history.")
                } else {
                    Text("Each retained copy is checked again before its duplicate is moved. You can undo from Cleanup history until you empty the Trash.")
                }
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            if isHome {
                Text("Finds files you can remove: exact copies in Downloads, old review exports in Code projects, videos in your recordings folders, and installers and archives in Downloads. Selected files move to the macOS Trash and can be restored from Cleanup history. Space is freed only when you empty the Trash yourself.")
                    .foregroundStyle(BKColor.ink2)
            } else {
                Text(native ? "Moves use macOS Trash for this disposable fixture." : "Moves use the fixture’s simulated Trash folder.").foregroundStyle(BKColor.ink2)
            }
            HStack {
                Button("Refresh history") { run(["history"]) }.disabled(task != nil)
                Button(isHome ? "Find files to clean up" : "Scan duplicates") { run(["scan"]) }
                    .accessibilityIdentifier("storage.fixture.scan")
                    .disabled(task != nil)
                if let task {
                    WorkshopSpinner()
                    if let moved, applyTotal > 0 {
                        Text("Moved \(moved) of \(applyTotal)").font(BKType.small).monospacedDigit()
                            .accessibilityIdentifier("storage.fixture.progress")
                    }
                    Button("Cancel") { task.cancel() }
                }
            }
            // Problems show right under the buttons; below a long receipt they went unseen.
            if !message.isEmpty {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(BKColor.state(.needsYou)).textSelection(.enabled)
                    .accessibilityIdentifier("storage.fixture.message")
            }
            if let review {
                if let runID = review.run {
                    if isHome, let kinds = review.kinds {
                        let present = Self.kindOrder.filter { kinds[$0] != nil }
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(present, id: \.self) { kind in
                                if let entry = kinds[kind] {
                                    Text("\(Self.kindName(kind) ?? kind): \(entry.count) files · \(size(entry.bytes))")
                                        .font(BKType.small)
                                }
                            }
                        }
                        if let cutoff = review.cutoff {
                            Text("Review exports older than \(formattedCutoff(cutoff))")
                                .font(BKType.small).foregroundStyle(BKColor.ink2)
                        }
                        Picker("Show", selection: $kindFilter) {
                            Text("All").tag("all")
                            ForEach(present, id: \.self) { kind in
                                Text(Self.kindName(kind) ?? kind).tag(kind)
                            }
                        }.pickerStyle(.menu).disabled(task != nil)
                            .onChange(of: kindFilter) { _, newValue in
                                if newValue != activeKind, let runID = review.run {
                                    run(["page", runID, "0", query] + kindArg)
                                }
                            }
                    }
                    HStack {
                        TextField(isHome ? "Find file by path" : "Find duplicate by path", text: $query)
                            .onSubmit { run(["page", runID, "0", query] + kindArg) }
                        Button("Find") { run(["page", runID, "0", query] + kindArg) }
                    }.disabled(task != nil)
                    let offset = review.offset ?? 0
                    let count = review.items?.count ?? 0
                    let total = review.total ?? count
                    if let totalBytes = review.total_bytes {
                        Text("\(total) \(isHome ? "files" : "duplicates") · \(size(totalBytes))").font(.headline)
                    }
                    HStack {
                        Text(count > 0 ? "\(offset + 1)–\(offset + count) of \(total)" : "No matches")
                        Button("Previous") { run(["page", runID, String(max(0, offset - 100)), pageQuery] + kindArg) }
                            .disabled(offset == 0)
                        Button("Next") { run(["page", runID, String(offset + count), pageQuery] + kindArg) }
                            .disabled(offset + count >= total)
                    }.disabled(task != nil)
                }
                if let unreadable = review.unreadable, unreadable > 0 {
                    Text("\(unreadable) items could not be read and were left out.").font(BKType.small)
                    ForEach(Array((review.warnings ?? []).prefix(3)), id: \.self) { warning in
                        Text(warning).font(BKType.small).foregroundStyle(BKColor.ink2).textSelection(.enabled)
                    }
                }
                if review.run == nil, review.items?.isEmpty == true {
                    Text(isHome ? "Nothing to clean up was found." : "No eligible duplicates in this fixture.")
                }
                if let runID = review.run, !(review.items ?? []).isEmpty {
                    HStack {
                        Button("Select all") { run(["select", runID, "add", pageQuery] + kindArg) }
                            .accessibilityIdentifier("storage.fixture.selectall")
                        Button("Select page") {
                            run(["pick", runID, "add"] + (review.items ?? []).compactMap(\.token))
                        }
                        Button("Clear selection") { run(["select", runID, "remove", ""]) }
                            .disabled(selectedCount == 0)
                    }.disabled(task != nil)
                }
                // The review button and selection status sit above the list so a long list never hides them.
                Button("Review \(selectedCount) selected files…") { confirming = true }
                    .disabled(selectedCount == 0 || task != nil)
                    .accessibilityIdentifier("storage.fixture.review")
                let selectionTotal = review.total ?? (review.items?.count ?? 0)
                Text(selectedCount == 0
                     ? "0 of \(selectionTotal) selected"
                     : "\(selectedCount) of \(selectionTotal) selected · \(size(selectedBytes))")
                    .font(BKType.small).foregroundStyle(BKColor.ink2)
                    .accessibilityIdentifier("storage.fixture.selected")
                ForEach(review.items ?? []) { item in
                    if let token = item.token, let runID = review.run {
                        Toggle(isOn: Binding(get: { pageSelected.contains(token) }, set: { enabled in
                            run(["pick", runID, enabled ? "add" : "remove", token])
                        })) {
                            VStack(alignment: .leading) {
                                HStack {
                                    Text(URL(fileURLWithPath: item.source).lastPathComponent)
                                    if let bytes = item.bytes {
                                        Text(size(bytes)).foregroundStyle(BKColor.ink2)
                                    }
                                }
                                if let name = Self.kindName(item.kind) {
                                    Text(name).font(BKType.small).foregroundStyle(BKColor.ink2)
                                }
                                Text(item.source).font(BKType.small)
                                if let keeper = item.keeper {
                                    Text("Keep \(keeper)").font(BKType.small).foregroundStyle(BKColor.ink2)
                                } else if let kind = item.kind, kind != "duplicate" {
                                    Text("No other copy").font(BKType.small).foregroundStyle(BKColor.ink2)
                                }
                            }
                        }.disabled(task != nil)
                        .accessibilityIdentifier("storage.fixture.select.\(URL(fileURLWithPath: item.source).lastPathComponent)")
                    }
                }
            }
            if !runs.isEmpty {
                Menu("Cleanup history") {
                    ForEach(Array(runs.enumerated()), id: \.element.id) { index, entry in
                        let date = entry.created.map {
                            Date(timeIntervalSince1970: $0).formatted(date: .abbreviated, time: .shortened)
                        } ?? "Run \(runs.count - index)"
                        Button("\(date) · \(entry.recoverable) of \(entry.count) recoverable") {
                            run(["receipt", entry.run])
                        }
                    }
                }.disabled(task != nil)
            }
            if let history, let runID = history.run {
                GroupBox("Cleanup receipt") {
                    VStack(alignment: .leading, spacing: 6) {
                        let trashed = (history.items ?? []).filter { $0.phase == "trashed" }
                        if !trashed.isEmpty, trashed.contains(where: { $0.bytes != nil }) {
                            Text("Moved to Trash: \(size(trashed.reduce(0) { $0 + ($1.bytes ?? 0) })) in \(trashed.count) files")
                                .fontWeight(.medium)
                        }
                        ForEach(history.items ?? []) { item in
                            let filename = URL(fileURLWithPath: item.source).lastPathComponent
                            Text("\(filename) · \(item.phase ?? "")")
                                .accessibilityIdentifier("storage.fixture.receipt.\(filename)")
                            if let name = Self.kindName(item.kind) {
                                Text(name).font(BKType.small).foregroundStyle(BKColor.ink2)
                            }
                            if isHome, let status = statusText(item.phase) {
                                Text(status).font(BKType.small).foregroundStyle(BKColor.ink2)
                            }
                            if canUndo(item), let token = item.token {
                                Button("Undo \(filename)…") {
                                    undoToken = token
                                    confirmingUndo = true
                                }.disabled(task != nil)
                            }
                            if let detail = item.detail, !detail.isEmpty {
                                Text(detail).font(BKType.small).foregroundStyle(BKColor.ink2)
                            }
                        }
                        Button("Undo cleanup…") {
                            undoToken = nil
                            confirmingUndo = true
                        }.disabled(task != nil || !(history.items ?? []).contains(where: canUndo))
                            .accessibilityIdentifier("storage.fixture.undo")
                            .confirmationDialog("Restore files to their original locations?",
                                                isPresented: $confirmingUndo) {
                                Button("Restore files") {
                                    run(["undo", runID] + (undoToken.map { [$0] } ?? []))
                                }
                            }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func statusText(_ phase: String?) -> String? {
        switch phase ?? "" {
        case "trashed": return "In Trash. Undo is available until the Trash is emptied."
        case "at-original": return "Back in its original place."
        case "staged": return "Held in BeanieKit's recovery folder, not yet in Trash."
        case "skipped": return "Left untouched."
        case "trashing", "moving", "restoring", "restoring-trash", "needs-review":
            return "Needs review. Use Undo to check and restore it."
        default: return nil
        }
    }

    private func canUndo(_ item: Item) -> Bool {
        ["moving", "staged", "trashing", "trashed", "restoring", "restoring-trash", "needs-review"]
            .contains(item.phase ?? "")
    }

    private func request(_ arguments: [String]) throws -> ProcessRequest {
        let root = try Workspace.validate(settings.root)
        let script = "guardian/storage_batch_cli.py"
        _ = try Workspace.script(script, inside: root)
        let host = try Workspace.script("scripts/process_host.py", inside: root)
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("PYTHON") }
        environment["PYTHONNOUSERSITE"] = "1"
        var leading = PythonRuntime.isolated + [host.path, script]
        var timeout: TimeInterval = 90
        switch mode {
        case .fixture(let path, let native):
            leading += (native ? ["--native-fixture"] : []) + [path]
        case .home(let scopes, let compare, let age, let exportFolder, let recordings):
            var dict: [String: Any] = ["scopes": scopes, "compare": compare, "age": age,
                                       "recordings": recordings]
            if let exportFolder { dict["export_folder"] = exportFolder }
            let options = try JSONSerialization.data(withJSONObject: dict)
            leading += ["--home", String(decoding: options, as: UTF8.self)]
            // A cleanup has no file-count limit, so an apply may take long; Cancel stays available.
            timeout = arguments.first == "apply" ? 6 * 3600 : 900
        }
        return ProcessRequest(executable: PythonRuntime.executable,
            arguments: leading + arguments,
            directory: root, environment: environment, timeout: timeout, isolatedProcessGroup: true, stdoutOnly: true)
    }

    /// Reads the journal once a second while an apply runs. A failed read only hides the count.
    private func watchProgress(_ runID: String) -> Task<Void, Never> {
        Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let request = try? request(["progress", runID]) else { return }
                let result = await ScriptRunner.run(request)
                if let reply = try? JSONDecoder().decode(Reply.self, from: Data(result.output.utf8)),
                   result.status == .succeeded, let done = reply.done {
                    moved = done
                }
            }
        }
    }

    private func adopt(_ reply: Reply) {
        if let count = reply.selected_count { selectedCount = count }
        if let bytes = reply.selected_bytes { selectedBytes = bytes }
        if let unique = reply.selected_unique { uniqueSelected = unique }
    }

    private func run(_ arguments: [String]) {
        guard task == nil else { return }
        message = ""
        let command = arguments.first
        if command == "apply" {
            applyTotal = selectedCount
            moved = 0
        }
        task = Task { @MainActor in
            defer { task = nil }
            var watcher: Task<Void, Never>?
            defer { watcher?.cancel(); moved = nil }
            do {
                let request = try request(arguments)
                if command == "apply", arguments.count > 1 { watcher = watchProgress(arguments[1]) }
                let result = await ScriptRunner.run(request)
                if Task.isCancelled || result.status == .cancelled {
                    message = "Cancelled. Reopen cleanup history to check completed items."
                    return
                }
                let reply = try? JSONDecoder().decode(Reply.self, from: Data(result.output.utf8))
                guard let reply, result.status == .succeeded, !result.truncated else {
                    message = reply?.error ?? "The fixture worker could not complete the operation."
                    return
                }
                if command == "scan" {
                    adopt(reply)
                    pageSelected = []
                    query = ""
                    pageQuery = ""
                    kindFilter = "all"
                    activeKind = "all"
                    review = reply
                } else if command == "pick" || command == "select" {
                    adopt(reply)
                    let tokens = command == "pick" ? Set(arguments.dropFirst(3))
                        : Set((review?.items ?? []).compactMap(\.token))
                    if arguments[2] == "add" {
                        pageSelected.formUnion(tokens)
                    } else if command == "select" && arguments[3].isEmpty && arguments.count == 4 {
                        pageSelected = []
                    } else {
                        pageSelected.subtract(tokens)
                    }
                } else if command == "page" {
                    adopt(reply)
                    pageSelected = Set((reply.items ?? []).filter { $0.selected == true }.compactMap(\.token))
                    pageQuery = arguments[3]
                    activeKind = arguments.count > 4 ? arguments[4] : "all"
                    // Page replies may omit scan-level fields; keep the ones from the scan.
                    if let old = review, reply.kinds == nil {
                        review = Reply(run: reply.run, items: reply.items,
                                       error: reply.error, runs: reply.runs, total: reply.total,
                                       offset: reply.offset, total_bytes: reply.total_bytes,
                                       unreadable: reply.unreadable ?? old.unreadable,
                                       warnings: reply.warnings ?? old.warnings,
                                       kinds: old.kinds, cutoff: reply.cutoff ?? old.cutoff,
                                       selected_count: reply.selected_count, selected_bytes: reply.selected_bytes,
                                       selected_unique: reply.selected_unique, done: nil)
                    } else {
                        review = reply
                    }
                } else {
                    if let summaries = reply.runs { runs = summaries }
                    history = reply
                    if isHome, command == "apply" || command == "undo" {
                        // Counts only, and only when the owner switched cleanup notices on (M7).
                        let phases = (reply.items ?? []).map { $0.phase ?? "" }
                        let undo = command == "undo"
                        let done = phases.filter { $0 == (undo ? "at-original" : "trashed") }.count
                        let failed = phases.filter { ["needs-review", "moving", "staged", "trashing", "restoring", "restoring-trash"].contains($0) }.count
                        BKNotices.post([ActivityNotifier.cleanup(undo: undo, done: done, failed: failed)])
                    }
                    if command == "apply" {
                        review = nil
                        selectedCount = 0
                        selectedBytes = 0
                        uniqueSelected = 0
                        pageSelected = []
                    }
                }
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
