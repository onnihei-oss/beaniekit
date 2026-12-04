import Foundation
import BeanieKitCore
import CSQLite
import Darwin

enum SourcePatchFixture {
    static let base = "import SwiftUI\r\nstruct Sample: View {\r\n    var body: some View { Text(\"Good ideas\") }\r\n}\r\n"
    static let brief = "Describe the change you want in the selected project file, including what should stay working."
    static func acceptsBrief(_ value:String)->Bool {
        if value==brief {return true}
        let choices=[("Project A website","Improve a sample website using reviewed changes."),("Project B game","Improve a sample game using reviewed changes.")]
        return choices.contains {name,goal in
            guard let project=try? WorkspaceProject(name:name,goal:goal,folder:"/fixture") else {return false}
            return project.sourceTask==value
        }
    }
    static let model = TeamModel(provider: .codex, model: "gpt-source-fixture", source: "Fixed source worker fixture; no account, model, process or network call")
    static let catalog = TeamCatalog(models: [model], note: "Fixed source worker fixture. No accounts or models contacted.")
}
struct SourcePatchFixtureClient: SourcePatchGenerating {
    func generate(_ review: SourcePatchReview, deadline: ExecutionDeadline) async throws -> TeamTurnReply {
        guard review.job.model == SourcePatchFixture.model, review.job.base == SourcePatchFixture.base,
              SourcePatchFixture.acceptsBrief(review.job.brief), review.prompt == SourcePatchContract.prompt(review.job) else {
            throw SessionStoreError.invalid("Fixed source fixture refuses any other input. No provider fallback exists.")
        }
        if ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_SOURCE_DELAY"] == "1" { try await Task.sleep(for: .seconds(12)) }
        if ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_SOURCE_SAVE_FAILURE"] == "1" {
            let root = try sourceFixtureRoot()
            var db: OpaquePointer?
            guard sqlite3_open_v2(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw SessionStoreError.invalid("Fixture database unavailable") }
            defer { sqlite3_close(db) }
            guard sqlite3_exec(db, "CREATE TRIGGER fail_source_result BEFORE UPDATE ON source_patch_jobs WHEN json_extract(NEW.payload,'$.state')='awaitingReview' BEGIN SELECT RAISE(ABORT,'fixture source result rejection'); END", nil, nil, nil) == SQLITE_OK else { throw SessionStoreError.invalid("Fixture rejection unavailable") }
        }
        let data = try JSONSerialization.data(withJSONObject: ["version": 1, "baseSHA256": review.job.baseHash, "summary": "Give the workshop a clearer, warmer headline.", "edits": [["old": "Good ideas", "new": "Bright ideas start here."]]])
        print("SOURCE PATCH FIXTURE: one fixed code edit; no model, process or network")
        return TeamTurnReply(text: String(decoding: data, as: UTF8.self), reportedModel: "gpt-source-fixture", tokens: 42)
    }
}

private func sourceFixtureRoot() throws -> URL {
    guard let value = ProcessInfo.processInfo.environment["BEANIEKIT_ROOT"] else { throw SessionStoreError.invalid("No fixture root") }
    let root = URL(fileURLWithPath: value)
    guard root.lastPathComponent == "xcode fixture workspace", root.deletingLastPathComponent().lastPathComponent.hasPrefix("beaniekit-creative-ui."), ["/private/tmp/", "/tmp/"].contains(where: { root.path.hasPrefix($0) }) else { throw SessionStoreError.invalid("Only generated source fixtures may be changed") }
    return root
}
func repairSourceResultFixture(root: URL) throws {
    guard ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_SOURCE_SAVE_FAILURE"] == "1" else { return }
    let expected = try sourceFixtureRoot()
    var actualInfo = stat(), expectedInfo = stat()
    guard stat(root.path, &actualInfo) == 0, stat(expected.path, &expectedInfo) == 0,
          actualInfo.st_mode & S_IFMT == S_IFDIR, actualInfo.st_uid == geteuid(),
          actualInfo.st_dev == expectedInfo.st_dev, actualInfo.st_ino == expectedInfo.st_ino else {
        throw SessionStoreError.invalid("Source fixture root changed")
    }
    var db: OpaquePointer?
    guard sqlite3_open_v2(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw SessionStoreError.invalid("Fixture database unavailable") }
    defer { sqlite3_close(db) }
    guard sqlite3_exec(db, "DROP TRIGGER fail_source_result", nil, nil, nil) == SQLITE_OK else { throw SessionStoreError.invalid("Fixture repair failed") }
}

struct SourcePreviewFixtureCompiler: SourcePreviewCompiling {
    func compile(root: URL, attempt: SourcePreviewBuild, deadline: ExecutionDeadline) async throws -> String {
        let hash = try await SourcePreviewCompiler().compile(root: root, attempt: attempt, deadline: deadline)
        if ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_BUILD_SAVE_FAILURE"] == "1" {
            _ = try sourceFixtureRoot()
            var db: OpaquePointer?;guard sqlite3_open_v2(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path,&db,SQLITE_OPEN_READWRITE,nil)==SQLITE_OK else { throw SessionStoreError.invalid("Fixture database unavailable") };defer { sqlite3_close(db) }
            guard sqlite3_exec(db,"CREATE TRIGGER fail_source_build BEFORE UPDATE ON source_preview_builds WHEN json_extract(NEW.payload,'$.state')='built' BEGIN SELECT RAISE(ABORT,'fixture built result rejection'); END",nil,nil,nil)==SQLITE_OK else { throw SessionStoreError.invalid("Fixture rejection unavailable") }
        }
        return hash
    }
}
func repairSourceBuildFixture(root: URL) throws {
    guard ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_BUILD_SAVE_FAILURE"] == "1" else { return }
    let expected = try sourceFixtureRoot();var a=stat(),b=stat()
    guard stat(root.path,&a)==0,stat(expected.path,&b)==0,a.st_mode & S_IFMT == S_IFDIR,a.st_uid==geteuid(),a.st_dev==b.st_dev,a.st_ino==b.st_ino else { throw SessionStoreError.invalid("Source build fixture changed") }
    var db:OpaquePointer?;guard sqlite3_open_v2(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path,&db,SQLITE_OPEN_READWRITE,nil)==SQLITE_OK else {throw SessionStoreError.invalid("Fixture database unavailable")};defer { sqlite3_close(db) }
    guard sqlite3_exec(db,"DROP TRIGGER fail_source_build",nil,nil,nil)==SQLITE_OK else {throw SessionStoreError.invalid("Fixture repair failed")}
}
