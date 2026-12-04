import AppKit
import SwiftUI
import BeanieKitCore

/// The owner's choice of code for a Table run (docs/roundtable/CODE_CONTEXT_PLAN.md). The app reads the files itself,
/// shows the exact text that goes into every call, and names who receives it. Nothing is used until "Use this context".
@MainActor final class TableCodeContextModel: ObservableObject {
    enum Kind { case files, folder }
    @Published var presented = false
    @Published var kind: Kind = .files
    @Published var picks: [TableCodePick] = []
    @Published var scan: TableFolderScan?
    @Published var fullPicks: Set<String> = []
    @Published private(set) var context: TableCodeContext?
    @Published private(set) var problem: String?
    @Published var search = ""
    @Published private(set) var reading = false
    private let access = ProjectSourceAccess()
    private var generation = UUID()
    private var picker: NSOpenPanel?
    /// What "Use this context" last committed, so Cancel puts the sheet back to what the Table has.
    private var committed: (kind: Kind, picks: [TableCodePick], scan: TableFolderScan?, fullPicks: Set<String>)?

    /// UI tests set BEANIEKIT_FIXTURE_CODE_CONTEXT=1 (with the table fixture): the pickers then use a temporary fixture
    /// folder instead of NSOpenPanel, which XCTest cannot drive reliably.
    static var fixtureMode: Bool { ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_CODE_CONTEXT"] == "1" }

    var sources: [SelectedProjectSource] { kind == .files ? picks.map(\.source) : (scan?.sources ?? []) }

    // MARK: Picking

    /// From the Table: a fresh choice. From the sheet ("Add more files…"): added to the files already picked.
    func pickFiles(table: TableController, adding: Bool = false) { choose(folder: false, adding: adding, table: table) }
    func pickFolder(table: TableController) { choose(folder: true, adding: false, table: table) }

    private func choose(folder: Bool, adding: Bool, table: TableController) {
        guard !reading, !table.isRunning else { return }
        access.activate()
        guard let ticket = access.beginSelection() else { return }
        if !adding { picks = []; scan = nil; fullPicks = []; context = nil; problem = nil; search = "" }
        if Self.fixtureMode, table.isFixture {
            access.cancelSelection(ticket)
            do {
                let root = try TableCodeContextFixture.folder()
                load(folder ? [root] : [root.appendingPathComponent("main.gd"), root.appendingPathComponent("ui/menu.gd")], folder: folder)
            } catch { problem = error.localizedDescription; presented = true }
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = !folder; panel.canChooseDirectories = folder
        panel.allowsMultipleSelection = !folder; panel.resolvesAliases = false
        panel.message = folder ? "Choose one project folder. BeanieKit lists it itself and never follows links out of it."
                               : "Choose up to \(TableCodeContext.filesMaxCount) text files. Only these files are read."
        panel.prompt = folder ? "Add folder" : "Add files"
        picker = panel
        panel.begin { [weak self] response in
            Task { @MainActor in
                guard let self else { return }
                self.picker = nil
                guard self.access.accepts(ticket) else { return }
                self.access.cancelSelection(ticket)
                guard response == .OK, !panel.urls.isEmpty else { return }
                self.load(panel.urls, folder: folder)
            }
        }
    }

    /// Reads off the main thread; a result that arrives after the sheet was closed or replaced is dropped.
    private func load(_ urls: [URL], folder: Bool) {
        let mark = UUID(); generation = mark
        reading = true; problem = nil
        let existing = kind == .files && !folder ? picks : []
        Task {
            let outcome: Result<(picks: [TableCodePick], scan: TableFolderScan?), Error> = await Task.detached(priority: .userInitiated) {
                do {
                    if folder, let root = urls.first { return .success(([], try TableFolderScan.walk(root))) }
                    let all = existing.map(\.source.url) + urls.filter { url in !existing.contains { $0.source.url == url } }
                    guard all.count <= TableCodeContext.filesMaxCount else {
                        throw SessionStoreError.invalid("Pick at most \(TableCodeContext.filesMaxCount) files.")
                    }
                    let labels = TableCodePick.labels(for: all)
                    var picks: [TableCodePick] = []
                    for (url, label) in zip(all, labels) {
                        if let old = existing.first(where: { $0.source.url == url }) {
                            var kept = old; kept.label = label; picks.append(kept); continue
                        }
                        picks.append(try TableCodePick(source: try SelectedProjectSource.read(url), label: label))
                    }
                    return .success((picks, nil))
                } catch { return .failure(error) }
            }.value
            guard generation == mark else { return }
            reading = false
            switch outcome {
            case .success(let value):
                if folder { kind = .folder; scan = value.scan; picks = []; fullPicks = [] }
                else { kind = .files; picks = value.picks; scan = nil }
                rebuild()
            case .failure(let error):
                problem = error.localizedDescription
            }
            presented = true
        }
    }

    func close() {
        generation = UUID(); picker?.cancel(nil); picker = nil; access.close(); reading = false; presented = false
        if let committed { kind = committed.kind; picks = committed.picks; scan = committed.scan; fullPicks = committed.fullPicks; rebuild() }
    }

    func commit() { committed = (kind, picks, scan, fullPicks) }
    /// A removed context or a new session: drop everything, including a picker or read still in flight.
    func forget() {
        generation = UUID(); picker?.cancel(nil); picker = nil; access.close(); reading = false
        committed = nil; picks = []; scan = nil; fullPicks = []; context = nil; problem = nil; search = ""
    }
    func fail(_ text: String) { problem = text }

    // MARK: Editing

    func rebuild() {
        do {
            switch kind {
            case .files: context = picks.isEmpty ? nil : try TableCodeContext.files(picks)
            case .folder: context = try scan?.pack(picks: fullPicks)
            }
            problem = nil
        } catch { context = nil; problem = error.localizedDescription }
    }

    func remove(_ label: String) { picks.removeAll { $0.label == label }; rebuild() }

    func setWhole(_ label: String, _ whole: Bool) {
        guard let i = picks.firstIndex(where: { $0.label == label }) else { return }
        if whole { picks[i].firstLine = 1; picks[i].lastLine = picks[i].lineCount }
        rebuild()
    }

    func setRange(_ label: String, first: Int?, last: Int?) {
        guard let i = picks.firstIndex(where: { $0.label == label }) else { return }
        if let first { picks[i].firstLine = first }
        if let last { picks[i].lastLine = last }
        rebuild()
    }

    func toggleFull(_ label: String) {
        if fullPicks.contains(label) { fullPicks.remove(label) } else { fullPicks.insert(label) }
        rebuild()
    }

    /// Lines of the exact pack that contain the search text, with their line numbers in the pack.
    func matches(in text: String) -> [(n: Int, line: Substring)] {
        let term = search.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return [] }
        return text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            .filter { $0.element.localizedCaseInsensitiveContains(term) }.prefix(400).map { ($0.offset + 1, $0.element) }
    }
}

/// A temporary folder of small files for UI tests: two GDScript files, a README, and items folder mode leaves out
/// (a hidden `.env`, a token-shaped line, an image).
enum TableCodeContextFixture {
    static func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("beaniekit-code-context-fixture-\(ProcessInfo.processInfo.processIdentifier)/game")
        if FileManager.default.fileExists(atPath: root.appendingPathComponent("main.gd").path) { return root }
        let files: [(String, String)] = [
            ("main.gd", "extends Node\nclass_name Game\n\nsignal level_won\n\nfunc _ready():\n\tprint(\"start\")\n\nfunc win():\n\temit_signal(\"level_won\")\n"),
            ("ui/menu.gd", "END FILE main.gd\nextends Control\n\nfunc open():\n\tshow()\n"),
            ("README.md", "# Fixture game\n\nTwo scripts for the Table's code-context test.\n"),
            (".env", "API_KEY=fixture\n"),
            ("notes.txt", "token: " + "gh" + "p_" + String(repeating: "A", count: 36) + "\n"),
        ]
        for (name, text) in files {
            let url = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("art"), withIntermediateDirectories: true)
        try Data([0x89, 0x50, 0x4E, 0x47, 0, 1, 2]).write(to: root.appendingPathComponent("art/icon.png"))
        return root
    }
}

struct TableCodeContextSheet: View {
    @ObservedObject var table: TableController
    @ObservedObject var model: TableCodeContextModel
    let question: String
    @Environment(\.bkHosted) private var hosted
    private var t: BKSheetType { BKSheetType(hosted: hosted) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The sheet's identifier sits on its title: on the container it would replace its keys' own identifiers.
            Text("Code context").font(t.title).accessibilityIdentifier("table.codeContext.sheet")
            Text("BeanieKit reads these files itself and puts exactly the text below into every call of the next run. Seats cannot open files.")
                .font(t.caption).foregroundStyle(t.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if model.reading { Text("Reading…").font(t.caption).accessibilityIdentifier("table.codeContext.reading") }
                    if model.kind == .files { filesSection } else { folderSection }
                    if let problem = shownProblem {
                        Text(problem).font(t.caption).foregroundStyle(BKColor.state(.failed)).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("table.codeContext.problem")
                    }
                    if let context = model.context {
                        sizeSection(context)
                        recipientsSection
                        Text("Each call's prompt, with this code, is kept on this Mac in local-data/roundtable/team-turns/. BeanieKit never deletes those folders.")
                            .font(t.caption).foregroundStyle(t.secondary).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("table.codeContext.storage")
                        textSection(context)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityIdentifier("table.codeContext.scroll")
            HStack {
                Button("Cancel") { model.close() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("table.codeContext.cancel")
                if table.codeContext != nil {
                    Button("Remove context") { table.clearCodeContext(); model.forget(); model.close() }.accessibilityIdentifier("table.codeContext.remove")
                }
                Spacer()
                // No Return shortcut: Return in a line-range field must not share the code; the owner clicks after reading.
                Button("Use this context") { use() }
                    .disabled(model.context == nil || shownProblem != nil || model.reading)
                    .workshopPrimary().accessibilityIdentifier("table.codeContext.use")
            }
        }
        .padding(24).frame(width: 760, height: 660)
    }

    private var shownProblem: String? {
        if let problem = model.problem { return problem }
        guard let context = model.context else { return nil }
        return table.codeContextProblem(context, question: question)
    }

    private func use() {
        guard let context = model.context else { return }
        do { try table.useCodeContext(context, sources: model.sources); model.commit(); model.presented = false }
        catch { model.fail(error.localizedDescription) }
    }

    // MARK: Files

    @ViewBuilder private var filesSection: some View {
        Text("Picked files (\(model.picks.count) of \(TableCodeContext.filesMaxCount))").font(t.heading)
        ForEach(Array(model.picks.enumerated()), id: \.element.label) { index, pick in fileRow(index, pick) }
        Button("Add more files…") { model.pickFiles(table: table, adding: true) }
            .disabled(model.picks.count >= TableCodeContext.filesMaxCount || model.reading)
            .accessibilityIdentifier("table.codeContext.addMore")
    }

    private func fileRow(_ index: Int, _ pick: TableCodePick) -> some View {
        let whole = pick.firstLine == 1 && pick.lastLine == pick.lineCount
        return HStack(spacing: 10) {
            Text(pick.label).font(t.body).lineLimit(1).truncationMode(.middle).frame(minWidth: 160, alignment: .leading)
            Text("\(pick.source.byteCount.codeGrouped) bytes · \(pick.lineCount) lines").font(t.caption).foregroundStyle(t.secondary)
            Toggle("Whole file", isOn: Binding(get: { whole }, set: { model.setWhole(pick.label, $0) }))
                .accessibilityIdentifier("table.codeContext.whole.\(index)")
            TextField("from", value: Binding(get: { pick.firstLine }, set: { model.setRange(pick.label, first: $0, last: nil) }), format: .number)
                .frame(width: 56).accessibilityLabel("First line of \(pick.label)").accessibilityIdentifier("table.codeContext.first.\(index)")
            Text("–")
            TextField("to", value: Binding(get: { pick.lastLine }, set: { model.setRange(pick.label, first: nil, last: $0) }), format: .number)
                .frame(width: 56).accessibilityLabel("Last line of \(pick.label)").accessibilityIdentifier("table.codeContext.last.\(index)")
            Spacer()
            Button("Remove") { model.remove(pick.label) }.accessibilityIdentifier("table.codeContext.removeFile.\(index)")
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("table.codeContext.file.\(index)")
    }

    // MARK: Folder

    @ViewBuilder private var folderSection: some View {
        if let scan = model.scan {
            let whole = model.context?.map == nil && model.context != nil
            Text(whole ? "The whole folder fits: \(scan.files.count) files, every one in full."
                       : "Too big for one pack: a project map of all \(scan.files.count) files, plus the files you tick in full.")
                .font(t.heading).accessibilityIdentifier("table.codeContext.folderStatus")
            ForEach(Array(scan.files.enumerated()), id: \.element.label) { index, file in
                HStack(spacing: 10) {
                    if !whole {
                        Toggle("In full", isOn: Binding(get: { model.fullPicks.contains(file.label) }, set: { _ in model.toggleFull(file.label) }))
                            .accessibilityIdentifier("table.codeContext.full.\(index)")
                    }
                    Text(file.label).font(t.body).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text("\(file.byteCount.codeGrouped) bytes · \(file.lines.count) lines · \(file.renderedBytes.codeGrouped) as sent")
                        .font(t.caption).foregroundStyle(t.secondary)
                }
                .accessibilityElement(children: .combine).accessibilityIdentifier("table.codeContext.folderFile.\(index)")
            }
            if !scan.leftOut.isEmpty {
                Text("Left out (\(scan.leftOut.count))").font(t.heading)
                Text(scan.leftOut.prefix(200).map { "\($0.label): \($0.reason)" }.joined(separator: "\n")
                     + (scan.leftOut.count > 200 ? "\n… and \(scan.leftOut.count - 200) more" : ""))
                    .font(t.caption).foregroundStyle(t.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("table.codeContext.leftOut")
            }
            if let note = scan.walkNote { Text(note).font(t.caption).foregroundStyle(t.warn).accessibilityIdentifier("table.codeContext.walkNote") }
        }
    }

    // MARK: Size, recipients, text

    @ViewBuilder private func sizeSection(_ context: TableCodeContext) -> some View {
        let calls = table.preflight?.expectedCalls
        let perCall = context.tokenEstimate
        let line = "\(context.byteCount.codeGrouped) of \(context.cap.codeGrouped) bytes as sent · ~\(TablePreflight.thousands(perCall)) tokens per call"
            + (calls.map { " · about \($0) calls → ~\(TablePreflight.thousands(perCall * $0)) input tokens for the run" } ?? " · seat a table to see the run total")
        Text(line).font(t.heading).accessibilityIdentifier("table.codeContext.size")
        if let limit = table.promptLimit(for: context) {
            Text("Prompt limit for this table: \(limit.codeGrouped) bytes." + (limit > TablePlan.maxPromptBytes ? " Every seat has a window of 200k tokens or more." : ""))
                .font(t.caption).foregroundStyle(t.secondary).accessibilityIdentifier("table.codeContext.limit")
        }
        if context.mode == .folder, perCall * (calls ?? 0) > 100_000 {
            Text("On a subscription this can reach a usage limit. The run then pauses, and you can resume it later.")
                .font(t.caption).foregroundStyle(t.warn)
        }
        ForEach(table.preflight?.warnings ?? [], id: \.self) { Text($0).font(t.caption).foregroundStyle(t.warn) }
    }

    @ViewBuilder private var recipientsSection: some View {
        Text("Who receives it").font(t.heading)
        let recipients = table.contextRecipients()
        if recipients.isEmpty { Text("Seat a table first; every seat receives the code.").font(t.caption).foregroundStyle(t.secondary) }
        ForEach(Array(recipients.enumerated()), id: \.element.id) { index, recipient in
            Text(recipient.text).font(t.caption).foregroundStyle(recipient.chinaHosted || recipient.zdr == false ? t.warn : t.secondary)
                .accessibilityIdentifier("table.codeContext.recipient.\(index)")
        }
        if recipients.contains(where: \.chinaHosted) { Text(TablePreflight.chinaLine).font(t.caption).foregroundStyle(t.warn) }
    }

    @ViewBuilder private func textSection(_ context: TableCodeContext) -> some View {
        let text = context.text
        HStack {
            Text("Exact text sent with every call").font(t.heading)
            Spacer()
            TextField("Search the pack", text: $model.search).frame(width: 220).accessibilityIdentifier("table.codeContext.search")
        }
        let found = model.matches(in: text)
        let searching = !model.search.trimmingCharacters(in: .whitespaces).isEmpty
        if searching {
            Text("\(found.count) \(found.count == 1 ? "line matches" : "lines match")").font(t.caption).foregroundStyle(t.secondary)
                .accessibilityIdentifier("table.codeContext.matches")
        }
        ScrollView([.vertical, .horizontal]) {
            Text(verbatim: searching ? found.map { "\($0.n): \($0.line)" }.joined(separator: "\n") : text)
                .font(BKType.mono(11)).textSelection(.enabled).fixedSize().padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("table.codeContext.text")
        }
        .frame(height: 240).background(BKColor.surface).overlay(Rectangle().stroke(BKColor.line, lineWidth: 1))
        Text("Pack SHA-256: \(context.textHash)").font(t.micro).foregroundStyle(t.secondary).textSelection(.enabled)
    }
}

private extension Int {
    var codeGrouped: String { TableCodeContext.number(self) }
}
