import XCTest
@testable import BeanieKitCore

final class QuitPolicyTests: XCTestCase {
    func testAsksOnlyWhenDirtyAndNotYetAnswered() {
        XCTAssertEqual(RoundtableQuitPolicy.step(hasUnsavedEdits: true, alreadyAnswered: false), .ask)
        XCTAssertEqual(RoundtableQuitPolicy.step(hasUnsavedEdits: true, alreadyAnswered: true), .proceed)
        XCTAssertEqual(RoundtableQuitPolicy.step(hasUnsavedEdits: false, alreadyAnswered: false), .proceed)
        XCTAssertEqual(RoundtableQuitPolicy.step(hasUnsavedEdits: false, alreadyAnswered: true), .proceed)
    }

    func testChoicesDecideWhetherTheQuitContinues() {
        XCTAssertTrue(RoundtableQuitPolicy.continuesQuit(after: .save, saved: true))
        XCTAssertFalse(RoundtableQuitPolicy.continuesQuit(after: .save, saved: false), "a failed save cancels the quit")
        XCTAssertTrue(RoundtableQuitPolicy.continuesQuit(after: .dontSave, saved: false))
        XCTAssertFalse(RoundtableQuitPolicy.continuesQuit(after: .cancel, saved: true))
    }
}

final class EngineDriftTests: XCTestCase {
    private let a = String(repeating: "a", count: 40)
    private let b = String(repeating: "b", count: 40)
    private var folders: [URL] = []

    override func tearDown() {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders = []
        super.tearDown()
    }

    private func checkout(head: String, refs: [String: String] = [:], packed: String? = nil) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("drift-" + UUID().uuidString)
        folders.append(root)
        let git = root.appendingPathComponent(".git")
        try FileManager.default.createDirectory(at: git, withIntermediateDirectories: true)
        try head.write(to: git.appendingPathComponent("HEAD"), atomically: true, encoding: .utf8)
        for (ref, value) in refs {
            let file = git.appendingPathComponent(ref)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (value + "\n").write(to: file, atomically: true, encoding: .utf8)
        }
        if let packed { try packed.write(to: git.appendingPathComponent("packed-refs"), atomically: true, encoding: .utf8) }
        return root
    }

    func testReadsLooseRefPackedRefAndDetachedHead() throws {
        XCTAssertEqual(EngineDrift.currentCommit(root: try checkout(head: "ref: refs/heads/main\n", refs: ["refs/heads/main": a])), a)
        let packed = "# pack-refs with: peeled\n\(b) refs/heads/other\n\(a) refs/heads/main\n^\(b)\n"
        XCTAssertEqual(EngineDrift.currentCommit(root: try checkout(head: "ref: refs/heads/main\n", packed: packed)), a)
        XCTAssertEqual(EngineDrift.currentCommit(root: try checkout(head: a + "\n")), a)
    }

    func testUnreadableHeadsGiveNil() throws {
        XCTAssertNil(EngineDrift.currentCommit(root: try checkout(head: "ref: refs/heads/missing\n")))
        XCTAssertNil(EngineDrift.currentCommit(root: try checkout(head: "ref: ../../etc/passwd\n")))
        XCTAssertNil(EngineDrift.currentCommit(root: try checkout(head: "not a commit")))
    }

    func testWorktreeGitFileAndMissingGitAreSkipped() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("drift-" + UUID().uuidString)
        folders.append(root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        XCTAssertNil(EngineDrift.currentCommit(root: root))
        try "gitdir: /elsewhere/.git/worktrees/x\n".write(to: root.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
        XCTAssertNil(EngineDrift.currentCommit(root: root))
        XCTAssertNil(EngineDrift.notice(builtCommit: a, root: root))
    }

    func testNoticeOnlyWhenTheCommitsDiffer() throws {
        let root = try checkout(head: "ref: refs/heads/main\n", refs: ["refs/heads/main": b])
        XCTAssertEqual(EngineDrift.notice(builtCommit: a, root: root), EngineDrift.message)
        XCTAssertNil(EngineDrift.notice(builtCommit: b, root: root))
        XCTAssertNil(EngineDrift.notice(builtCommit: b.uppercased() + "\n", root: root))
        XCTAssertNil(EngineDrift.notice(builtCommit: nil, root: root), "a swift run build has no recorded commit")
        XCTAssertNil(EngineDrift.notice(builtCommit: "", root: root))
        XCTAssertNil(EngineDrift.notice(builtCommit: "garbage", root: root))
    }
}
