import XCTest
import CSQLite
@testable import BeanieKitCore

final class RoundtableSessionTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("Roundtable fixture with spaces \(UUID().uuidString)")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        return root
    }
    private let preview = #"{"mode":"quick","calls":5,"roles":[],"note":"offline preview"}"#
    private func sql(_ root: URL, _ query: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, query, nil, nil, nil), SQLITE_OK)
    }
    func testSaveAndReopenAcrossStoreInstancesWithUnicodeAndLiteralText() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        var draft = RoundtableSession()
        draft.title = "BeanieKit 🧶 'planning'"; draft.notes = "Decision: local sessions first.\n$(touch never)"
        draft.updateInputs(prompt: "What next? ää 日本語", mode: "deep", objective: "review")
        try draft.recordPreview(preview)
        let saved = try await RoundtableStore(root: root).save(draft)
        let reopened = try await RoundtableStore(root: root).load(draft.id)
        XCTAssertEqual(saved, reopened); XCTAssertEqual(reopened.revision, 1)
        let files = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("local-data/roundtable").path)
        XCTAssertEqual(files, ["sessions.sqlite"])
        let data = try JSONEncoder().encode(saved)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("approval")); XCTAssertFalse(text.contains("credential"))
    }
    func testUpdateRetainsIdentityAndCreationDateAndListsNewestFirst() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        var first = try await store.save(RoundtableSession())
        let second = try await store.save(RoundtableSession())
        first.title = "Updated"
        let updated = try await store.save(first)
        XCTAssertEqual(updated.id, first.id); XCTAssertEqual(updated.createdAt, first.createdAt)
        XCTAssertEqual(updated.revision, 2)
        let rows = try await store.list()
        XCTAssertEqual(rows.map(\.id), [first.id, second.id]); XCTAssertEqual(rows.first?.title, "Updated")
    }
    func testStaleSaveRejectedWithoutOverwritingNewerSession() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let old = try await store.save(RoundtableSession())
        var edit = old; edit.notes = "Keep newer decision"
        let newer = try await store.save(edit)
        do { _ = try await RoundtableStore(root: root).save(old); XCTFail("Stale save accepted") } catch {}
        let loaded = try await store.load(old.id); XCTAssertEqual(loaded, newer)
    }
    func testDuplicateInsertAndMissingLoadAreErrors() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root); let draft = RoundtableSession()
        _ = try await store.save(draft)
        do { _ = try await store.save(draft); XCTFail("Duplicate accepted") } catch {}
        do { _ = try await store.load(UUID()); XCTFail("Missing load accepted") } catch {}
        let list = try await store.list(); XCTAssertEqual(list.count, 1)
    }
    func testInputEditsInvalidateSnapshotButNotesDoNot() throws {
        var draft = RoundtableSession(); try draft.recordPreview(preview)
        draft.notes = "Keep roster"; draft.title = "Title"
        XCTAssertNotNil(draft.previewJSON)
        draft.updateInputs(prompt: draft.prompt, mode: draft.mode, objective: draft.objective)
        XCTAssertNotNil(draft.previewJSON)
        draft.updateInputs(prompt: "Different question", mode: "quick", objective: "plan")
        XCTAssertNil(draft.previewJSON)
        XCTAssertThrowsError(try draft.recordPreview("not JSON")); XCTAssertNil(draft.previewJSON)
    }
    func testInvalidAndOversizedDraftsDoNotCreateDatabase() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        var draft = RoundtableSession(); draft.title = "   "
        do { _ = try await store.save(draft); XCTFail("Invalid title accepted") } catch {}
        draft.title = "Valid"; draft.notes = String(repeating: "x", count: 524_289)
        do { _ = try await store.save(draft); XCTFail("Oversized notes accepted") } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("local-data").path))
    }
    @MainActor func testEscapedPayloadSizeRejectedWithoutLosingDraftOrSavedRecord() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        library.editNotes(String(repeating: "\u{0001}", count: 400_000))
        let oversized = library.draft
        await library.save()
        XCTAssertFalse(library.error.isEmpty); XCTAssertFalse(library.isSaved)
        XCTAssertEqual(library.draft, oversized)
        let store = RoundtableStore(root: root)
        let empty = try await store.list(); XCTAssertTrue(empty.isEmpty)
        library.editNotes("Original decision"); await library.save()
        let saved = library.draft
        library.editNotes(oversized.notes); let edited = library.draft
        await library.save()
        XCTAssertFalse(library.error.isEmpty); XCTAssertEqual(library.draft, edited)
        XCTAssertTrue(library.hasUnsavedChanges)
        let loaded = try await store.load(saved.id); XCTAssertEqual(loaded, saved)
    }
    func testFutureDatabaseVersionRejectedWithoutDataChanges() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root); _ = try await store.save(RoundtableSession())
        try sql(root, "PRAGMA user_version=99")
        let file = root.appendingPathComponent("local-data/roundtable/sessions.sqlite")
        let before = try Data(contentsOf: file)
        do { _ = try await store.list(); XCTFail("Future version accepted") } catch {}
        XCTAssertEqual(try Data(contentsOf: file), before)
    }
    func testCorruptPayloadIsReportedAndNotOverwritten() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root); let saved = try await store.save(RoundtableSession())
        try sql(root, "UPDATE sessions SET payload=x'7b' WHERE id='\(saved.id.uuidString)'")
        let file = root.appendingPathComponent("local-data/roundtable/sessions.sqlite")
        let before = try Data(contentsOf: file)
        do { _ = try await store.list(); XCTFail("Corrupt row hidden") } catch {}
        do { _ = try await store.load(saved.id); XCTFail("Corrupt row accepted") } catch {}
        XCTAssertEqual(try Data(contentsOf: file), before)
    }
    func testUnrecognizedAndCorruptDatabasesAreKept() async throws {
        for contents in ["not a database", ""] {
            let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
            let folder = root.appendingPathComponent("local-data/roundtable")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("sessions.sqlite")
            if contents.isEmpty { try sql(root, "CREATE TABLE unrelated (value TEXT)") }
            else { try Data(contents.utf8).write(to: file) }
            let before = try Data(contentsOf: file)
            do { _ = try await RoundtableStore(root: root).list(); XCTFail("Unknown database adopted") } catch {}
            XCTAssertEqual(try Data(contentsOf: file), before)
        }
    }
    func testRedirectedDirectoriesAndDatabaseSidecarsRejected() async throws {
        for component in ["local-data", "local-data/roundtable", "local-data/roundtable/sessions.sqlite", "local-data/roundtable/sessions.sqlite-journal"] {
            let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
            let target = root.appendingPathComponent(component)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: target, withDestinationURL: root.appendingPathComponent("missing"))
            do { _ = try await RoundtableStore(root: root).list(); XCTFail("Redirect accepted: \(component)") } catch {}
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("missing").path))
        }
    }
    func testFutureSessionPayloadAndMismatchedMetadataAreRejected() async throws {
        for mutation in ["payloadVersion", "revision"] {
            let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
            let store = RoundtableStore(root: root); let saved = try await store.save(RoundtableSession())
            var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as! [String: Any]
            json[mutation] = 99
            let payload = try JSONSerialization.data(withJSONObject: json)
            let hex = payload.map { String(format: "%02x", $0) }.joined()
            try sql(root, "UPDATE sessions SET payload=x'\(hex)'")
            let file = root.appendingPathComponent("local-data/roundtable/sessions.sqlite")
            let before = try Data(contentsOf: file)
            do { _ = try await store.load(saved.id); XCTFail("Unsupported payload accepted") } catch {}
            XCTAssertEqual(try Data(contentsOf: file), before)
        }
    }
    @MainActor func testLibraryConflictRetainsEditsAndCanSaveAsNew() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let first = RoundtableLibrary(root: root); let second = RoundtableLibrary(root: root)
        await first.save(); let id = first.draft.id
        await second.open(id)
        first.editNotes("First writer"); await first.save()
        second.editNotes("Second writer"); let pending = second.draft
        await second.save()
        XCTAssertFalse(second.error.isEmpty); XCTAssertEqual(second.draft, pending)
        XCTAssertTrue(second.hasUnsavedChanges)
        await second.save(asNew: true)
        XCTAssertTrue(second.error.isEmpty, second.error)
        XCTAssertNotEqual(second.draft.id, id); XCTAssertEqual(second.draft.notes, "Second writer")
        let original = try await RoundtableStore(root: root).load(id)
        XCTAssertEqual(original.notes, "First writer")
    }
    func testHardlinkedDatabaseRejected() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root); _ = try await store.list()
        let file = root.appendingPathComponent("local-data/roundtable/sessions.sqlite")
        try FileManager.default.linkItem(at: file, to: root.appendingPathComponent("linked.sqlite"))
        do { _ = try await store.list(); XCTFail("Hardlink accepted") } catch {}
    }
    @MainActor func testLibrarySaveReopenNewAndSaveCopy() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        XCTAssertFalse(library.hasUnsavedChanges)
        library.editTitle("Planning fixture"); library.editNotes("A local decision")
        let submitted = library.draft; library.recordPreview(preview, for: submitted)
        XCTAssertTrue(library.hasUnsavedChanges)
        await library.save(); XCTAssertTrue(library.error.isEmpty, library.error)
        let saved = library.draft
        XCTAssertFalse(library.hasUnsavedChanges)
        await library.save(asNew: true); XCTAssertNotEqual(library.draft.id, saved.id)
        XCTAssertEqual(library.history.count, 2)
        library.newSession(); XCTAssertNil(library.preview); XCTAssertFalse(library.hasUnsavedChanges)
        await library.open(saved.id); XCTAssertEqual(library.draft, saved); XCTAssertNotNil(library.preview)
        XCTAssertFalse(library.hasUnsavedChanges)
        let fresh = RoundtableLibrary(root: root); await fresh.refresh(); await fresh.open(saved.id)
        XCTAssertEqual(fresh.draft, saved)
    }
    @MainActor func testLibraryRejectsStalePreviewAndPreservesDraftOnOpenOrSaveFailure() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root); let submitted = library.draft
        library.editInputs(prompt: "A changed question", mode: "deep", objective: "plan")
        library.recordPreview(preview, for: submitted); XCTAssertNil(library.preview)
        let draft = library.draft
        await library.open(UUID()); XCTAssertEqual(library.draft, draft); XCTAssertFalse(library.error.isEmpty)
        library.editTitle(" "); let invalid = library.draft
        await library.save(); XCTAssertEqual(library.draft, invalid); XCTAssertFalse(library.error.isEmpty)
    }
    func testWorkspaceIsolationAndLocalPermissions() async throws {
        let root = try fixture(); let other = try fixture()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: other) }
        _ = try await RoundtableStore(root: root).save(RoundtableSession())
        let empty = try await RoundtableStore(root: other).list(); XCTAssertTrue(empty.isEmpty)
        for (relative, expected) in [("local-data", 0o700), ("local-data/roundtable", 0o700), ("local-data/roundtable/sessions.sqlite", 0o600)] {
            let attrs = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(relative).path)
            XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, expected)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("local-config").path))
    }
}
