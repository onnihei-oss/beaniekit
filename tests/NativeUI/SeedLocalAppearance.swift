import Foundation
import BeanieKitCore
import SQLite3

/// Disposable metadata only. No stage/build/model operation or artifact fixture.
@main struct SeedLocalAppearance {
    static let id = UUID(uuidString: "11111111-1111-4111-8111-111111111141")!
    static func main() async throws {
        guard CommandLine.arguments.count == 3 else { throw SessionStoreError.invalid("Exact fixture path and seed/check action required") }
        let root = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
        guard root.lastPathComponent == "xcode fixture workspace", root.deletingLastPathComponent().lastPathComponent.hasPrefix("beaniekit-creative-ui."), ["/private/tmp/", "/tmp/"].contains(where: { root.path.hasPrefix($0) }) else {
            throw SessionStoreError.invalid("Only the generated creative fixture is allowed")
        }
        let store = RoundtableStore(root: root), snapshot = root.appendingPathComponent("local-appearance-parent-fixture.json")
        if ["seed", "seed-fail", "seed-build", "seed-build-fail"].contains(CommandLine.arguments[2]) {
            let existing = try await store.uiWorkerJobs(); guard existing.isEmpty else { throw SessionStoreError.invalid("Fresh fixture required") }
            let style = UIWorkerStyle(headline: "Local lab baseline", subtitle: "Compare without another model run.", layout: "split", density: "compact", accent: "teal", butlerSize: 64)
            let payload: [String:Any] = ["id":id.uuidString,"revision":0,"updatedAt":0,"brief":"PRIVATE_FIXED_SEED_BRIEF",
                "model":["provider":"codex","model":"gpt-local-style-fixture","source":"METADATA FIXTURE ONLY"],
                "state":"awaitingBuild","sources":Dictionary(uniqueKeysWithValues:UIWorkerContract.sources.map {($0,String(repeating:"a",count:64))}),
                "response":"PRIVATE_FIXED_SEED_RESPONSE","style":try JSONSerialization.jsonObject(with:JSONEncoder().encode(style)),
                "manifestHash":String(repeating:"b",count:64),"message":"Metadata fixture only. No model reply, patch, artifact or build exists."]
            let draft = try JSONDecoder().decode(UIWorkerJob.self,from:JSONSerialization.data(withJSONObject:payload))
            let saved = try await store.saveUIWorkerJob(draft)
            try JSONEncoder().encode(saved).write(to:snapshot,options:.withoutOverwriting)
            if CommandLine.arguments[2].hasPrefix("seed-build") {
                var edited = style; edited.headline = "Your own pixel workshop"; edited.layout = "stacked"; edited.accent = "brass"
                let variant = try UIAppearanceVariant(parent: UIAppearanceParent(job: saved), style: edited)
                _ = try await store.saveUIAppearanceVariant(variant)
                try JSONEncoder().encode(variant).write(to: root.appendingPathComponent("local-appearance-variant-fixture.json"), options: .withoutOverwriting)
                if CommandLine.arguments[2] == "seed-build-fail" {
                    var db: OpaquePointer?
                    guard sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db) == SQLITE_OK else { throw SessionStoreError.invalid("Fixture SQLite unavailable") }
                    defer { sqlite3_close(db) }
                    let sql = "CREATE TABLE ui_appearance_build_format (id INTEGER PRIMARY KEY CHECK(id=1),version INTEGER NOT NULL); INSERT INTO ui_appearance_build_format VALUES (1,1); CREATE TABLE ui_appearance_builds (id TEXT PRIMARY KEY NOT NULL,variant_id TEXT NOT NULL,revision INTEGER NOT NULL,payload BLOB NOT NULL); CREATE TRIGGER fail_local_build BEFORE UPDATE ON ui_appearance_builds BEGIN SELECT RAISE(ABORT,'fixture local build save rejected'); END"
                    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw SessionStoreError.invalid("Fixture build failure setup failed") }
                }
            }
            if CommandLine.arguments[2] == "seed-fail" {
                // A real SQLite rejection in this disposable database only.
                var db: OpaquePointer?
                guard sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db) == SQLITE_OK else { throw SessionStoreError.invalid("Fixture SQLite unavailable") }
                defer { sqlite3_close(db) }
                let sql = "CREATE TABLE ui_appearance_variant_format (id INTEGER PRIMARY KEY CHECK(id=1),version INTEGER NOT NULL); INSERT INTO ui_appearance_variant_format VALUES (1,1); CREATE TABLE ui_appearance_variants (id TEXT PRIMARY KEY NOT NULL,parent_id TEXT NOT NULL,payload BLOB NOT NULL); CREATE TRIGGER fail_variant BEFORE INSERT ON ui_appearance_variants BEGIN SELECT RAISE(ABORT,'fixture local save rejected'); END"
                guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw SessionStoreError.invalid("Fixture failure setup failed") }
            }
            print("PASS: one saved metadata-only parent; no model/backend/artifacts")
        } else if ["check", "check-fail"].contains(CommandLine.arguments[2]) {
            let expected = try JSONDecoder().decode(UIWorkerJob.self,from:Data(contentsOf:snapshot))
            let jobs = try await store.uiWorkerJobs(), variants = try await store.uiAppearanceVariants()
            let expectedVariants = CommandLine.arguments[2] == "check-fail" ? variants.isEmpty : variants.count == 1 && variants[0].parent.matches(expected) && variants[0].style.headline == "A brighter pixel workshop" && variants[0].style.accent == "brass" && variants[0].style.layout == "stacked"
            guard jobs == [expected], expectedVariants,
                  !FileManager.default.fileExists(atPath:root.appendingPathComponent("local-data/ui-worker").path),
                  !FileManager.default.fileExists(atPath:root.appendingPathComponent("local-data/roundtable/team-turns").path) else {
                throw SessionStoreError.invalid("Local variant UI changed its parent, saved wrong data or created execution artifacts")
            }
            print("PASS: exact parent unchanged; \(variants.count) owner variants after native lifecycle check; no model, compiler or execution artifacts")
        } else if ["check-build", "check-build-fail", "check-build-cancel"].contains(CommandLine.arguments[2]) {
            let expected = try JSONDecoder().decode(UIWorkerJob.self,from:Data(contentsOf:snapshot))
            let variant = try JSONDecoder().decode(UIAppearanceVariant.self,from:Data(contentsOf:root.appendingPathComponent("local-appearance-variant-fixture.json")))
            let parents = try await store.uiWorkerJobs(), variants = try await store.uiAppearanceVariants(), attempts = try await store.uiAppearanceBuilds()
            guard parents == [expected], variants == [variant], attempts.allSatisfy({$0.variant == variant}),
                  !FileManager.default.fileExists(atPath:root.appendingPathComponent("local-data/roundtable/team-turns").path) else { throw SessionStoreError.invalid("Local build changed original provenance or created model execution artifacts") }
            if CommandLine.arguments[2] == "check-build" {
                guard attempts.count == 2, attempts.allSatisfy({$0.state == "built"}) else { throw SessionStoreError.invalid("Two actual compiled local previews required") }
                for attempt in attempts { _ = try UIAppearanceBuildEvidence.check(root: root, attempt: attempt, compiled: true) }
            } else {
                let state = CommandLine.arguments[2] == "check-build-fail" ? "awaitingBuild" : "cancelled"
                guard attempts.count == 1, attempts[0].state == state,
                      !FileManager.default.fileExists(atPath:root.appendingPathComponent(attempts[0].folder + "/build-receipt.json").path) else { throw SessionStoreError.invalid("Unexpected local failure/cancel evidence") }
            }
            print("PASS: original parent and variant unchanged; \(attempts.count) actual local build records checked after native Quit/reopen; no model calls or restored approvals")
        } else { throw SessionStoreError.invalid("Unknown fixture action") }
    }
}
