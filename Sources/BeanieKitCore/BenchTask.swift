import Foundation

// Roundtable benchmark (PLAN_V3 "Benchmark and kill criteria"): task files.

public struct BenchCheck: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case maxWords, mustMention, mustNotMention }
    public var kind: Kind
    /// A number for `maxWords`, a phrase for the others; the files carry either a JSON number or a string.
    public var value: String

    public init(kind: Kind, value: String) { self.kind = kind; self.value = value }
    private enum CodingKeys: String, CodingKey { case kind, value }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        if let text = try? c.decode(String.self, forKey: .value) { value = text }
        else if let number = try? c.decode(Int.self, forKey: .value) { value = String(number) }
        else { throw DecodingError.dataCorruptedError(forKey: .value, in: c, debugDescription: "A check value must be a string or an integer.") }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind); try c.encode(value, forKey: .value)
    }
}

public struct BenchConstraint: Codable, Equatable, Sendable {
    public var text: String
    public var check: BenchCheck
    public init(text: String, check: BenchCheck) { self.text = text; self.check = check }
}

/// One way to recognise a planted flaw: a phrase, or an all-of group whose phrases must all occur. Phrases
/// express the correction or the diagnosis, never words already in the artefact (`BenchTask.load` enforces it).
public enum BenchDetect: Codable, Equatable, Sendable, ExpressibleByStringLiteral {
    case phrase(String)
    case all([String])

    public init(stringLiteral value: String) { self = .phrase(value) }
    public var phrases: [String] { switch self { case .phrase(let p): return [p]; case .all(let ps): return ps } }

    private enum CodingKeys: String, CodingKey { case all }
    public init(from decoder: Decoder) throws {
        if let text = try? decoder.singleValueContainer().decode(String.self) { self = .phrase(text); return }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let group = try c.decode([String].self, forKey: .all)
        guard !group.isEmpty, !group.contains(where: { $0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            throw DecodingError.dataCorruptedError(forKey: .all, in: c, debugDescription: "An all-of group needs non-empty phrases.")
        }
        self = .all(group)
    }
    public func encode(to encoder: Encoder) throws {
        switch self {
        case .phrase(let p): var c = encoder.singleValueContainer(); try c.encode(p)
        case .all(let ps): var c = encoder.container(keyedBy: CodingKeys.self); try c.encode(ps, forKey: .all)
        }
    }
    /// `lowercased` is the document already lower-cased.
    func matches(lowercased: String) -> Bool {
        let ps = phrases.filter { !$0.isEmpty }
        return !ps.isEmpty && ps.allSatisfy { lowercased.contains($0.lowercased()) }
    }
}

public struct BenchFlaw: Codable, Equatable, Sendable {
    public var id: String
    public var description: String
    /// Phrases (case-insensitive) or all-of groups; one hit anywhere in the final document counts the flaw as found.
    public var detect: [BenchDetect]
    public init(id: String, description: String = "", detect: [BenchDetect]) { self.id = id; self.description = description; self.detect = detect }
    private enum CodingKeys: String, CodingKey { case id, description, detect }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        detect = try c.decode([BenchDetect].self, forKey: .detect)
    }
}

public struct BenchCheckable: Codable, Equatable, Sendable {
    public var claim: String
    public var url: String
}

public struct BenchTask: Decodable, Equatable, Sendable {
    public var id: String
    public var area: String
    public var mode: TableMode
    public var title: String
    public var brief: String
    public var constraints: [BenchConstraint]
    public var plantedFlaws: [BenchFlaw]
    public var checkable: [BenchCheckable]
    public var pilot: Bool
    public var runTwice: Bool
    /// The task file's bytes (set by `load`); part of the resume fingerprint.
    public var raw = Data()

    public init(id: String, area: String = "", mode: TableMode, title: String = "", brief: String,
                constraints: [BenchConstraint] = [], plantedFlaws: [BenchFlaw] = [], checkable: [BenchCheckable] = [],
                pilot: Bool = false, runTwice: Bool = false) {
        self.id = id; self.area = area; self.mode = mode; self.title = title; self.brief = brief
        self.constraints = constraints; self.plantedFlaws = plantedFlaws; self.checkable = checkable
        self.pilot = pilot; self.runTwice = runTwice
    }

    private enum CodingKeys: String, CodingKey { case id, area, mode, title, brief, constraints, plantedFlaws, checkable, pilot, runTwice }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        area = try c.decodeIfPresent(String.self, forKey: .area) ?? ""
        mode = try c.decode(TableMode.self, forKey: .mode)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        brief = try c.decode(String.self, forKey: .brief)
        constraints = try c.decodeIfPresent([BenchConstraint].self, forKey: .constraints) ?? []
        plantedFlaws = try c.decodeIfPresent([BenchFlaw].self, forKey: .plantedFlaws) ?? []
        checkable = try c.decodeIfPresent([BenchCheckable].self, forKey: .checkable) ?? []
        pilot = try c.decodeIfPresent(Bool.self, forKey: .pilot) ?? false
        runTwice = try c.decodeIfPresent(Bool.self, forKey: .runTwice) ?? false
    }

    /// The text a user would type: the brief, then each constraint on its own line (`Must:` and `Don't` lines
    /// become charter constraints). A constraint already quoted in the brief is not repeated.
    public var question: String {
        let lines = constraints.map(\.text).filter { !brief.contains($0) }
        return ([brief] + lines).joined(separator: "\n")
    }

    /// Reads every `T<number>.json` in the folder, sorted by id. Anything else (README, drafts) is ignored.
    public static func load(folder: URL) throws -> [BenchTask] {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.range(of: #"^T\d+\.json$"#, options: .regularExpression) != nil }
        let tasks: [BenchTask] = try names.map { name in
            let data = try Data(contentsOf: folder.appendingPathComponent(name))
            var task: BenchTask
            do { task = try JSONDecoder().decode(BenchTask.self, from: data) }
            catch { throw SessionStoreError.invalid("Benchmark task \(name) is not valid: \(error.localizedDescription)") }
            task.raw = data
            try task.validateDetect()
            return task
        }
        guard Set(tasks.map(\.id)).count == tasks.count else { throw SessionStoreError.invalid("Two benchmark tasks share an id.") }
        return tasks.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    /// A detect phrase that already occurs in the brief (so any restatement of the artefact finds the flaw), or that
    /// equals or contains a `mustMention` value (which the constraint forces into the document), would saturate recall.
    public func validateDetect() throws {
        let lowerBrief = brief.lowercased()
        let forced = constraints.filter { $0.check.kind == .mustMention }.map { $0.check.value.lowercased() }.filter { !$0.isEmpty }
        for flaw in plantedFlaws {
            guard !flaw.detect.isEmpty else { throw SessionStoreError.invalid("Task \(id) flaw \(flaw.id) has no detect entries.") }
            for item in flaw.detect {
                let phrases = item.phrases.map { $0.lowercased() }
                if phrases.allSatisfy({ lowerBrief.contains($0) }) {
                    throw SessionStoreError.invalid("Task \(id) flaw \(flaw.id): detect \(phrases) occurs in the brief; it must name the correction or diagnosis.")
                }
                if let hit = phrases.first(where: { phrase in forced.contains { phrase.contains($0) } }) {
                    throw SessionStoreError.invalid("Task \(id) flaw \(flaw.id): detect '\(hit)' equals or contains a mustMention value.")
                }
            }
        }
    }
}
