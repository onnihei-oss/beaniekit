import Foundation

public struct UIAppearanceVariantOrigin: Codable, Equatable, Sendable {
    public let id: UUID
    public let sha256: String
    public init(_ variant: UIAppearanceVariant) throws {
        try variant.validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        id = variant.id; sha256 = UIWorkerContract.hash(try encoder.encode(variant))
    }
}

/// Owner-authored build evidence, never a model result or execution permission.
public struct UIAppearanceBuild: Codable, Equatable, Identifiable, Sendable {
    public let version: Int
    public let id: UUID
    public var revision: Int
    public var updatedAt: Date
    public let variant: UIAppearanceVariant
    public let sources: [String:String]
    public var state: String
    public var manifestHash: String?
    public var buildHash: String?
    public var message: String
    public var rendererVersion:Int {UIWorkerContract.rendererVersion(Set(sources.keys)) ?? 0}
    public var folder: String { "local-data/ui-worker/" + id.uuidString }
    public init(variant: UIAppearanceVariant, sources: [String:String]) throws {
        version = 1; id = UUID(); revision = 0; updatedAt = Date()
        self.variant = variant; self.sources = sources; state = "staging"; message = ""
        try validate()
    }
    public func validate() throws {
        try variant.validate()
        func hash(_ text: String) -> Bool { text.utf8.count == 64 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
        guard version == 1, revision >= 0, revision < Int.max,
              updatedAt.timeIntervalSince1970.isFinite,
              [3,4,5,6].contains(rendererVersion), sources.values.allSatisfy(hash),
              ["staging","awaitingBuild","building","built","failed","cancelled","interrupted"].contains(state),
              message.utf8.count <= 1024, manifestHash.map(hash) ?? true, buildHash.map(hash) ?? true,
              !["awaitingBuild","building","built"].contains(state) || manifestHash != nil,
              state != "built" || buildHash != nil,
              try JSONEncoder().encode(self).count <= 12_288 else {
            throw SessionStoreError.invalid("Invalid local appearance build. Existing evidence was kept.")
        }
    }
    func sameOutcome(as other: Self) -> Bool {
        var copy = other; copy.revision = revision; copy.updatedAt = updatedAt
        return copy == self
    }
}

public struct UIAppearanceBuildReview: Identifiable, Sendable {
    public let id = UUID()
    public let attempt: UIAppearanceBuild
    public let kind: String
    public let patch: String
}
public protocol UIAppearanceBuilding: Sendable {
    func perform(root: URL, attempt: UIAppearanceBuild, action: String) async throws -> String
}
public struct UIAppearanceBuildBackend: UIAppearanceBuilding {
    public init() {}
    public func perform(root: URL, attempt: UIAppearanceBuild, action: String) async throws -> String {
        try attempt.validate()
        struct Request: Encodable {
            let id: UUID
            let sources: [String:String]
            let style: UIWorkerStyle
            let ownerVariant: UIAppearanceVariantOrigin
            let manifestHash: String?
        }
        let data = try JSONEncoder().encode(Request(id: attempt.id, sources: attempt.sources,
            style: attempt.variant.style, ownerVariant: UIAppearanceVariantOrigin(attempt.variant), manifestHash: attempt.manifestHash))
        return try await UIWorkerBackend.perform(root: root, id: attempt.id, folder: attempt.folder, action: action, data: data)
    }
}

/// Read-only checks of retained files, distinct from the current in-app renderer.
public enum UIAppearanceBuildEvidence {
    public static func check(root: URL, attempt: UIAppearanceBuild, compiled: Bool) throws -> String {
        try attempt.validate()
        let folder = root.appendingPathComponent(attempt.folder)
        struct Manifest: Decodable {
            let version: Int; let id: UUID; let style: UIWorkerStyle
            let sourceHashes: [String:String]; let files: [String:String]
            let ownerVariant: UIAppearanceVariantOrigin
        }
        let data = try UIWorkerFiles.read(folder.appendingPathComponent("manifest.json"), cap: 16_384)
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        let origin = try UIAppearanceVariantOrigin(attempt.variant)
        guard UIWorkerContract.hash(data) == attempt.manifestHash,
              manifest.version == attempt.rendererVersion, manifest.id == attempt.id, manifest.style == attempt.variant.style,
              manifest.ownerVariant == origin, manifest.sourceHashes == attempt.sources,
              Set(manifest.files.keys) == UIWorkerContract.stagedFiles(version: attempt.rendererVersion) else {
            throw SessionStoreError.invalid("Local patch provenance changed. Nothing was opened or compiled.")
        }
        for (name, hash) in manifest.files {
            guard UIWorkerContract.hash(try UIWorkerFiles.read(folder.appendingPathComponent(name), cap: 4_194_304)) == hash else {
                throw SessionStoreError.invalid("Local patch files changed. Nothing was opened or compiled.")
            }
        }
        if compiled {
            struct Receipt: Decodable {
                let version: Int; let id: UUID; let manifestHash: String
                let ownerVariant: UIAppearanceVariantOrigin; let files: [String:String]; let installed: Bool
            }
            let bytes = try UIWorkerFiles.read(folder.appendingPathComponent("build-receipt.json"), cap: 16_384)
            let receipt = try JSONDecoder().decode(Receipt.self, from: bytes)
            guard UIWorkerContract.hash(bytes) == attempt.buildHash, receipt.version == attempt.rendererVersion,
                  receipt.id == attempt.id, receipt.manifestHash == attempt.manifestHash,
                  receipt.ownerVariant == origin, !receipt.installed,
                  Set(receipt.files.keys) == UIWorkerContract.builtFiles(version: attempt.rendererVersion) else {
                throw SessionStoreError.invalid("Local build receipt changed. Nothing was opened.")
            }
            for (name, hash) in receipt.files {
                guard UIWorkerContract.hash(try UIWorkerFiles.read(folder.appendingPathComponent(name), cap: 16_777_216)) == hash else {
                    throw SessionStoreError.invalid("Local build files changed. Nothing was opened.")
                }
            }
        }
        let patch = try UIWorkerFiles.read(folder.appendingPathComponent("change.patch"), cap: 16_384)
        guard let text = String(data: patch, encoding: .utf8) else { throw SessionStoreError.invalid("Local patch is not readable UTF-8.") }
        return text
    }
}

public actor UIAppearanceBuildService {
    private let root: URL
    private let store: RoundtableStore
    private let backend: any UIAppearanceBuilding
    private var pending: UIAppearanceBuildReview?
    private var active = false
    private var unsaved: UIAppearanceBuild?
    public init(root: URL, backend: any UIAppearanceBuilding = UIAppearanceBuildBackend()) {
        self.root = root; store = RoundtableStore(root: root); self.backend = backend
    }
    public func revoke(_ id: UUID) { if pending?.id == id { pending = nil } }
    public func hasUnsavedResult() -> Bool { unsaved != nil }
    public func attempts() async throws -> [UIAppearanceBuild] {
        if let unsaved { return [unsaved] }
        let values = try await store.uiAppearanceBuilds()
        guard !active else { return values }
        var result: [UIAppearanceBuild] = []
        for var value in values {
            if ["staging","building"].contains(value.state) {
                value.state = "interrupted"; value.message = "Interrupted local work never resumes. Partial files remain; approvals are unavailable."
                value = try await persist(value)
            }
            result.append(value)
        }
        return result
    }
    public func prepareStage(_ id: UUID) async throws -> UIAppearanceBuildReview {
        pending = nil
        guard !active, unsaved == nil, let variant = try await store.uiAppearanceVariants().first(where: { $0.id == id }) else {
            throw SessionStoreError.invalid("Choose a saved local variant and finish current work first.")
        }
        let value = try UIAppearanceBuild(variant: variant, sources: UIWorkerContract.sourceHashes(root: root))
        let review = UIAppearanceBuildReview(attempt: value, kind: "stage", patch: "")
        try Task.checkCancellation(); pending = review; return review
    }
    public func prepareBuild(_ id: UUID) async throws -> UIAppearanceBuildReview {
        pending = nil
        guard !active, unsaved == nil, let value = try await store.uiAppearanceBuilds().first(where: { $0.id == id }), value.state == "awaitingBuild" else {
            throw SessionStoreError.invalid("Choose a staged local patch. No compilation was approved.")
        }
        guard try UIWorkerContract.sourceHashes(root: root) == value.sources else { throw SessionStoreError.invalid("Renderer changed. Existing patch kept; no compilation approved.") }
        let patch = try UIAppearanceBuildEvidence.check(root: root, attempt: value, compiled: false)
        let review = UIAppearanceBuildReview(attempt: value, kind: "build", patch: patch)
        try Task.checkCancellation(); pending = review; return review
    }
    public func execute(_ review: UIAppearanceBuildReview) async throws -> UIAppearanceBuild {
        guard !active, unsaved == nil, let exact = pending, exact.id == review.id else { throw SessionStoreError.invalid("Review this local action again; approval is unavailable.") }
        pending = nil; active = true; defer { active = false }
        try Task.checkCancellation()
        guard try UIWorkerContract.sourceHashes(root: root) == exact.attempt.sources else { throw SessionStoreError.invalid("Renderer changed since review. No action started.") }
        var value = exact.attempt
        if exact.kind == "stage" {
            guard let current = try await store.uiAppearanceVariants().first(where: { $0.id == value.variant.id }), current == value.variant else { throw SessionStoreError.invalid("The reviewed variant changed or is missing. No patch created.") }
        } else {
            guard let current = try await store.uiAppearanceBuilds().first(where: { $0.id == value.id }), current == value, current.state == "awaitingBuild" else { throw SessionStoreError.invalid("The reviewed local patch changed. No compilation started.") }
            _ = try UIAppearanceBuildEvidence.check(root: root, attempt: value, compiled: false)
            value.state = "building"
        }
        try Task.checkCancellation()
        value = try await store.saveUIAppearanceBuild(value)
        do {
            try Task.checkCancellation()
            let hash = try await backend.perform(root: root, attempt: value, action: exact.kind)
            try Task.checkCancellation()
            if exact.kind == "stage" {
                value.manifestHash = hash
                _ = try UIAppearanceBuildEvidence.check(root: root, attempt: value, compiled: false)
                value.state = "awaitingBuild"; value.message = "Owner-edited patch created. Review the actual patch before approving compilation."
            } else {
                value.buildHash = hash
                _ = try UIAppearanceBuildEvidence.check(root: root, attempt: value, compiled: true)
                value.state = "built"; value.message = "Owner-edited native preview compiled in isolation. Visual acceptance pending; nothing applied or installed."
            }
        } catch {
            value.state = Task.isCancelled ? "cancelled" : "failed"
            value.message = Task.isCancelled
                ? "Cancelled. Partial files remain; this attempt will not resume automatically."
                : String(decoding: error.localizedDescription.utf8.prefix(512), as: UTF8.self) + " Partial files remain. No retry is automatic."
        }
        return try await persist(value)
    }
    private func persist(_ value: UIAppearanceBuild) async throws -> UIAppearanceBuild {
        do {
            // Cancellation stops execution, not the terminal evidence checkpoint.
            let store = store
            let saved = try await Task { try await store.saveUIAppearanceBuild(value) }.value
            unsaved = nil; return saved
        } catch {
            unsaved = value
            throw SessionStoreError.invalid("Local build result is unsaved in memory. Retry saving before quitting; the compiler will not rerun.")
        }
    }
    public func retryPersistence() async throws {
        guard !active, let value = unsaved else { return }
        active = true; defer { active = false }
        if let current = try await store.uiAppearanceBuilds().first(where: { $0.id == value.id }), current.revision == value.revision + 1, value.sameOutcome(as: current) {
            unsaved = nil; return
        }
        _ = try await persist(value)
    }
    public func preview(_ id: UUID) async throws -> UIAppearanceBuild {
        guard !active, unsaved == nil, let value = try await store.uiAppearanceBuilds().first(where: { $0.id == id }), value.state == "built" else { throw SessionStoreError.invalid("Compile and save the reviewed local patch first.") }
        _ = try UIAppearanceBuildEvidence.check(root: root, attempt: value, compiled: true)
        try Task.checkCancellation(); return value
    }
}
