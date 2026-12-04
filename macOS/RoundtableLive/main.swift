import Foundation
import BeanieKitCore

// roundtable-live: a build-time live check and benchmark runner for the v2 table.
// It prints summaries only: never prompts, replies or keys. Every paid call goes through BudgetGuardClient.

struct CLIError: Error { var message: String }

struct Options {
    var command = ""
    var values: [String: String] = [:]
    init(_ args: [String]) throws {
        guard let first = args.first, !first.hasPrefix("--") else { throw CLIError(message: usage) }
        command = first
        var i = 1
        while i < args.count {
            if ["--print-setup", "--pilot", "--no-fetch", "--no-budget", "--remeasure", "--refetch", "--rerun-changed"].contains(args[i]) { values[String(args[i].dropFirst(2))] = "1"; i += 1; continue }
            guard args[i].hasPrefix("--"), i + 1 < args.count, !args[i + 1].hasPrefix("--") else {
                throw CLIError(message: "Option \(args[i]) needs a value.\n" + usage)
            }
            values[String(args[i].dropFirst(2))] = args[i + 1]; i += 2
        }
    }
    func need(_ key: String) throws -> String {
        guard let value = values[key], !value.isEmpty else { throw CLIError(message: "Missing --\(key).\n" + usage) }
        return value
    }
}

let usage = """
Usage:
  roundtable-live run --workspace <repo root> (--tier fast|balanced|deep|private | --setup-file <TableSetup.json>) --mode plan|review|brainstorm|research|decide
      --brief-file <path> --out <run.json> [--project general|game|threeD|business|images|video|audio|web]
      --budget-file <json> [--inject-error <callIndex>:<code>[:<retryAfterSeconds>]]
      [--code-folder <folder> [--code-full <label,label>]] (folder code context: the app's own walk and pack; every call carries it)
  roundtable-live code-pack --code-folder <folder> [--code-full <label,label>] --out <pack.txt>
      (no model call, nothing saved: writes the exact code-context text a run would send, and prints what was left out)
  roundtable-live print-setup --tier fast|balanced|deep|private --mode plan|review|brainstorm|research|decide [--project ...]
      (prints a preset's TableSetup JSON; `run ... --print-setup` is equivalent)
  roundtable-live resume --workspace <repo root> --run <runID> --session <sessionID> --choice wait|drop|swap:<provider>:<model> --out <run.json>
      --budget-file <json> [--inject-error ...]
  roundtable-live bench --workspace <repo root> --tasks <folder of T*.json> --arms <arms.json> --out <dir>
      [--only T06,T02,T13] [--pilot] (--budget-file <json> | --no-budget) [--no-fetch] [--rerun-changed]
      (runs every task x arm, resumable; prints a worst-case preflight first; --pilot picks the tasks marked pilot, --only overrides it;
       --no-fetch skips URL checks; --rerun-changed reruns pairs whose task file or arm config changed since they ran)
  roundtable-live bench --workspace <repo root> --tasks <folder> --arms <arms.json> --out <dir> --remeasure [--refetch] [--no-fetch]
      (no model calls: recomputes flaws, constraints, words and citations from the stored documents; stored fetch results are reused unless --refetch)
  --budget-file is required for run and resume (bench: --budget-file or an explicit --no-budget): a JSON budget (maxClaude, maxCodex, maxOpenRouterUSD) that caps every call.
"""

func registryURL() -> URL {
    FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/BeanieKit/roundtable-registry.sqlite")
}

func wrap(_ base: any TableCalling, _ options: Options) throws -> any TableCalling {
    // No paid call is made without a spend cap: the budget file is mandatory.
    let budget = try options.need("budget-file")
    var client: any TableCalling = BudgetGuardClient(wrapping: base, budgetFile: URL(fileURLWithPath: budget))
    if let injected = options.values["inject-error"] {
        guard let faulty = FaultInjectingClient.parse(injected, wrapping: client) else {
            throw CLIError(message: "--inject-error must look like 3:quotaOrBilling or 3:rateLimited:30.")
        }
        client = faulty
    }
    return client
}

func summary(_ run: TableRun, seconds: Double) -> String {
    var perProvider: [String: Int] = [:]
    for call in run.calls { perProvider[call.provider.rawValue, default: 0] += 1 }
    let calls = perProvider.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
    let tokens = run.calls.compactMap(\.tokens).reduce(0, +)
    let cost = run.calls.compactMap(\.costUSD).reduce(0, +)
    var line = "state=\(run.state.rawValue) calls=\(run.calls.count) (\(calls.isEmpty ? "none" : calls)) tokens=\(tokens) "
        + String(format: "cost=$%.4f seconds=%.1f", cost, seconds)
    if let pause = run.pause {
        line += " paused=\(pause.model)/\(pause.code)/\(pause.stage.rawValue) canDrop=\(pause.canDropSeat)"
        if let retry = pause.retryAfterSeconds { line += " retryAfter=\(retry)s" }
    } else if run.state != .complete, let error = run.error {
        line += " error=" + String(error.prefix(240)).replacingOccurrences(of: "\n", with: " ")
    }
    return line
}

func finish(_ run: TableRun, out: String, seconds: Double) throws -> Int32 {
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
    try encoder.encode(run).write(to: URL(fileURLWithPath: out), options: .atomic)
    try Data(TableRender.markdown(run).utf8).write(to: URL(fileURLWithPath: out + ".md"), options: .atomic)
    print("session=\(run.sessionID.uuidString) run=\(run.runID.uuidString)")
    print(summary(run, seconds: seconds))
    return run.state == .complete || run.state == .paused ? 0 : 1
}

let keychain = OpenRouterKeychain(interactive: false)

func makeClient(root: URL, registry: ModelRegistry, options: Options) throws -> any TableCalling {
    let executables = LiveExecutables.discover()
    // The key's remaining credit and monthly usage are kept in the registry for the monthly guard in preflight.
    let onKeyStatus: @Sendable (Double?, Double?) -> Void = { limit, usage in
        Task { try? await registry.recordKeyStatus(limitRemainingUSD: limit, usageMonthlyUSD: usage) }
    }
    return try wrap(TableCallClient(root: root, claude: executables.claude, codex: executables.codex, secrets: keychain, registry: registry,
                                    onKeyStatus: onKeyStatus), options)
}

/// Exits 1 before any call when an OpenRouter seat is present and the key cannot be read without a prompt.
func checkKey(_ setup: TableSetup) { checkKey(seats: setup.allSeats) }

func checkKey(seats: [TableSeat]) {
    guard seats.contains(where: { $0.provider == .openrouter }) else { return }
    // The legacy login keychain can still show an access dialog even with
    // kSecUseAuthenticationUIFail; never wait on it unattended.
    let done = DispatchSemaphore(value: 0)
    final class Box: @unchecked Sendable { var status: KeyStatus = .otherError(-1) }
    let box = Box()
    DispatchQueue.global().async { box.status = keychain.openRouterKeyStatus(); done.signal() }
    guard done.wait(timeout: .now() + 10) == .success else {
        FileHandle.standardError.write(Data(("roundtable-live: the Keychain did not answer within 10 s. " + OpenRouterKeyGuidance.message + " No calls were made.\n").utf8))
        exit(1)
    }
    switch box.status {
    case .found: return
    case .needsApproval:
        FileHandle.standardError.write(Data(("roundtable-live: " + OpenRouterKeyGuidance.message + "\n").utf8))
    case .notFound:
        FileHandle.standardError.write(Data("roundtable-live: OpenRouter key not found in Keychain. No calls were made.\n".utf8))
    case .otherError(let code):
        FileHandle.standardError.write(Data("roundtable-live: Keychain read failed (OSStatus \(code)). No calls were made.\n".utf8))
    }
    exit(1)
}

func presetSetup(_ options: Options, registry: ModelRegistry) async throws -> TableSetup {
    guard let tier = TableTier(rawValue: try options.need("tier")) else { throw CLIError(message: "Unknown --tier.") }
    guard let mode = TableMode(rawValue: try options.need("mode")) else { throw CLIError(message: "Unknown --mode.") }
    guard let project = ProjectKind(rawValue: options.values["project"] ?? "general") else { throw CLIError(message: "Unknown --project.") }
    let snapshot = try await registry.snapshot()
    let local = tier == .private ? await LocalAIAdapter().readiness().models : []
    return try TablePresets.setup(tier: tier, mode: mode, project: project, registry: snapshot, local: local)
}

func printSetup(_ options: Options) async throws -> Int32 {
    let registry = try ModelRegistry(fileURL: registryURL())
    let setup = try await presetSetup(options, registry: registry)
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
    print(String(decoding: try encoder.encode(setup), as: UTF8.self))
    return 0
}

func runCommand(_ options: Options) async throws -> Int32 {
    let root = try Workspace.validate(options.need("workspace"))
    if options.values["print-setup"] != nil { return try await printSetup(options) }
    _ = try options.need("budget-file")
    let briefData = try Data(contentsOf: URL(fileURLWithPath: options.need("brief-file")))
    guard briefData.count <= TablePlan.maxQuestionBytes, let brief = String(data: briefData, encoding: .utf8) else {
        throw CLIError(message: "The brief must be UTF-8 text of at most \(TablePlan.maxQuestionBytes) bytes.")
    }
    let out = try options.need("out")

    let store = RoundtableStore(root: root)
    var session = RoundtableSession()
    session.title = "Live check " + ISO8601DateFormatter().string(from: Date())
    session.prompt = brief
    session = try await store.save(session)

    let registry = try ModelRegistry(fileURL: registryURL())
    let models = try await registry.snapshot()
    let setup: TableSetup
    if let file = options.values["setup-file"] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: file)), data.count <= 256 * 1024,
              let decoded = try? JSONDecoder().decode(TableSetup.self, from: data) else {
            throw CLIError(message: "--setup-file must be a readable TableSetup JSON file of at most 256 KB.")
        }
        do { try decoded.validate() } catch { throw CLIError(message: "--setup-file is not a valid table setup: \(error.localizedDescription)") }
        setup = decoded
    } else {
        setup = try await presetSetup(options, registry: registry)
    }
    checkKey(setup)
    let month = (try? await registry.monthToDateOpenRouterUSD()) ?? 0
    var keyLimit: Double?
    if let status = try? await registry.lastKeyStatus(), Date().timeIntervalSince(status.at) < 86_400 { keyLimit = status.limitRemainingUSD }
    let codeContext = try folderPack(options)
    let windows = Dictionary(models.map { ($0.id, $0.contextTokens) }, uniquingKeysWith: { max($0, $1) })
    let estimate = TablePreflight.estimate(setup: setup, registry: models, monthSpentUSD: month, keyLimitRemainingUSD: keyLimit,
                                           contextBytes: codeContext?.byteCount ?? 0)
    print("preflight: " + estimate.line)
    for warning in estimate.warnings { print("preflight warning: " + warning) }

    let plan = try TablePlan(sessionID: session.id, question: brief, setup: setup, codeContext: codeContext, contextWindows: windows)
    print("prompt limit: \(plan.promptLimit) bytes, worst-case edit prompt \(plan.worstCaseEditPromptBytes) bytes")
    let service = TableRoundtableService(store: store, registry: registry, client: try makeClient(root: root, registry: registry, options: options),
                                         costEstimate: TableCostEstimate.closure(registry: models))
    try await service.saveSetup(setup, sessionID: session.id)
    let started = Date()
    let run = await service.start(plan: plan)
    return try finish(run, out: out, seconds: Date().timeIntervalSince(started))
}

/// The folder pack a run would carry, built and written without any model call or session.
func folderPack(_ options: Options) throws -> TableCodeContext? {
    guard let folder = options.values["code-folder"] else { return nil }
    let scan = try TableFolderScan.walk(URL(fileURLWithPath: folder, isDirectory: true))
    let picks = Set((options.values["code-full"] ?? "").split(separator: ",").map { String($0) })
    let unknown = picks.subtracting(scan.files.map(\.label))
    guard unknown.isEmpty else { throw CLIError(message: "--code-full names files the walk did not include: " + unknown.sorted().joined(separator: ", ")) }
    let context = try scan.pack(picks: picks)
    print("code context: \(context.summary), sha256 \(context.textHash), ~\(context.tokenEstimate) tokens per call")
    for item in context.leftOut { print("code context left out: \(item.label): \(item.reason)") }
    if let note = context.walkNote { print("code context: " + note) }
    return context
}

func codePackCommand(_ options: Options) throws -> Int32 {
    _ = try options.need("code-folder")
    guard let context = try folderPack(options) else { return 1 }
    try Data(context.text.utf8).write(to: URL(fileURLWithPath: try options.need("out")), options: .atomic)
    return 0
}

func parseChoice(_ text: String, registry: ModelRegistry) async throws -> TableResumeChoice {
    switch text {
    case "wait": return .wait
    case "drop": return .dropSeat
    default:
        let parts = text.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, parts[0] == "swap", let provider = TableProvider(rawValue: parts[1]), !parts[2].isEmpty else {
            throw CLIError(message: "--choice must be wait, drop or swap:<provider>:<model>.")
        }
        let model = parts[2]
        switch provider {
        case .ollama:
            guard let installed = await LocalAIAdapter().readiness().models.first(where: { $0.name == model && $0.localWeights }) else {
                throw CLIError(message: "That local model is not installed with local weights.")
            }
            return .swap(TableSeat(provider: .ollama, model: model, digest: installed.digest, bytes: installed.bytes))
        case .openrouter:
            guard await registry.allowlisted(model) else { throw CLIError(message: "That OpenRouter model is not on the allowlist.") }
            let known = try await registry.model(model)
            return .swap(TableSeat(provider: .openrouter, model: model, family: known?.family, strength: known?.strength))
        case .claude, .codex:
            return .swap(TableSeat(provider: provider, model: model))
        }
    }
}

func resumeCommand(_ options: Options) async throws -> Int32 {
    _ = try options.need("budget-file")
    let root = try Workspace.validate(options.need("workspace"))
    guard let runID = UUID(uuidString: try options.need("run")), let sessionID = UUID(uuidString: try options.need("session")) else {
        throw CLIError(message: "--run and --session must be UUIDs.")
    }
    let out = try options.need("out")
    let store = RoundtableStore(root: root)
    let registry = try ModelRegistry(fileURL: registryURL())
    let models = try await registry.snapshot()
    let service = TableRoundtableService(store: store, registry: registry, client: try makeClient(root: root, registry: registry, options: options),
                                         costEstimate: TableCostEstimate.closure(registry: models))
    guard let earlier = try await service.runs(sessionID: sessionID).first(where: { $0.runID == runID }) else {
        throw CLIError(message: "No such run in that session.")
    }
    let choice = try await parseChoice(options.need("choice"), registry: registry)
    let plan = try TablePlan(sessionID: sessionID, question: earlier.question, setup: earlier.setup, resume: earlier, choice: choice,
                         codeContext: earlier.codeContext)
    let started = Date()
    let run = await service.resume(plan: plan)
    return try finish(run, out: out, seconds: Date().timeIntervalSince(started))
}

func benchCommand(_ options: Options) async throws -> Int32 {
    // Budget: --budget-file or an explicit --no-budget is enforced below; --remeasure makes no calls.
    // The documented command says `--workspace .`; the workspace check wants an absolute path.
    let root = try Workspace.validate(URL(fileURLWithPath: try options.need("workspace")).standardizedFileURL.path)
    let tasksURL = URL(fileURLWithPath: try options.need("tasks")), armsURL = URL(fileURLWithPath: try options.need("arms"))
    let out = URL(fileURLWithPath: try options.need("out"))
    var tasks = try BenchTask.load(folder: tasksURL)
    if let only = options.values["only"] {
        let ids = Set(only.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() })
        let known = Set(tasks.map(\.id))
        guard !ids.isEmpty, ids.isSubset(of: known) else {
            throw CLIError(message: "--only names unknown tasks: " + ids.subtracting(known).sorted().joined(separator: ", "))
        }
        tasks = tasks.filter { ids.contains($0.id) }
    } else if options.values["pilot"] != nil {
        tasks = tasks.filter(\.pilot)
    }
    guard !tasks.isEmpty else { throw CLIError(message: "No tasks selected.") }
    let arms = try BenchArmsFile.load(armsURL)
    let fetcher: (any BenchFetching)? = options.values["no-fetch"] != nil ? nil : BenchURLFetcher()
    let progress: @Sendable (String) -> Void = { print($0); fflush(stdout) }

    if options.values["remeasure"] != nil {
        // No model call and no Keychain: documents on disk are measured again; fetch results come from the cache unless --refetch.
        struct NoCalls: TableCalling {
            func call(_ request: TableCallRequest) async throws -> TableCallReply { throw TableCallError(code: "offline", message: "remeasure makes no model calls") }
        }
        let store = RoundtableStore(root: root)
        let service = TableRoundtableService(store: store, registry: nil, client: NoCalls())
        let runner = BenchRunner(tasks: tasks, arms: arms, out: out, store: store, service: service, client: NoCalls(), fetcher: fetcher,
                                 presets: { _, _ in throw CLIError(message: "remeasure builds no table") },
                                 refetch: options.values["refetch"] != nil, progress: progress)
        let summary = try await runner.remeasure()
        print("summary: " + summary.line)
        print("results: \(out.appendingPathComponent("RESULTS.md").path)")
        return 0
    }

    guard options.values["budget-file"] != nil || options.values["no-budget"] != nil else {
        throw CLIError(message: "bench needs --budget-file <json> to cap calls and OpenRouter dollars, or an explicit --no-budget.\n" + usage)
    }
    let registry = try ModelRegistry(fileURL: registryURL())
    let models = try await registry.snapshot()
    let presets: @Sendable (TableTier, TableMode) async throws -> TableSetup = { tier, mode in
        try TablePresets.setup(tier: tier, mode: mode, project: .general, registry: models, local: [])
    }
    print(try await BenchPreflight.estimate(tasks: tasks, arms: arms, registry: models, presets: presets).text)
    // The Keychain is only touched when an arm seats an OpenRouter model (named, or inside a preset).
    var seats = arms.arms.flatMap(\.namedModels).map { TableSeat(provider: $0.provider, model: $0.model) }
    for arm in arms.arms where arm.kind != .fuse && !arm.isDirect {
        if let setup = try await arm.setup(mode: tasks[0].mode, presets: presets) { seats += setup.allSeats }
    }
    checkKey(seats: seats)

    let store = RoundtableStore(root: root)
    let client = try makeClient(root: root, registry: registry, options: options)
    let service = TableRoundtableService(store: store, registry: registry, client: client, costEstimate: TableCostEstimate.closure(registry: models))
    let runner = BenchRunner(tasks: tasks, arms: arms, out: out, store: store, service: service, client: client, fetcher: fetcher,
                             presets: presets, rerunChanged: options.values["rerun-changed"] != nil, progress: progress)
    print("bench: \(tasks.count) tasks x \(arms.arms.count) arms -> \(out.path)")
    let summary = try await runner.run()
    print("summary: " + summary.line)
    print("results: \(out.appendingPathComponent("RESULTS.md").path)")
    print("blind pack: \(out.appendingPathComponent("blind-pairs.md").path) (do not open blind-key.json before judging)")
    return summary.budgetExhausted || !summary.failed.isEmpty ? 1 : 0
}

do {
    let options = try Options(Array(CommandLine.arguments.dropFirst()))
    switch options.command {
    case "print-setup": exit(try await printSetup(Options(Array(CommandLine.arguments.dropFirst()))))
    case "code-pack": exit(try codePackCommand(options))
    case "run": exit(try await runCommand(options))
    case "resume": exit(try await resumeCommand(options))
    case "bench": exit(try await benchCommand(options))
    default: throw CLIError(message: usage)
    }
} catch let error as CLIError {
    FileHandle.standardError.write(Data((error.message + "\n").utf8)); exit(2)
} catch {
    // Store and plan errors are written by this project in plain words; provider text never reaches here.
    FileHandle.standardError.write(Data(("roundtable-live: " + error.localizedDescription + "\n").utf8)); exit(1)
}
