import XCTest
import CryptoKit
import Darwin
@testable import BeanieKitCore

final class CreativeTests: XCTestCase {
    private let png = Data([137,80,78,71,13,10,26,10,0,1,2,3])
    private func fixture() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Creative fixture \(UUID())")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
    func testCreativeLensesPreserveSelectedModelsIdentitiesReviewersAndPlanningBoundaries() throws {
        for size in 2...4 {
            let models = (0..<size).map { TeamModel(provider: .codex, model: "gpt-fixture-\($0)", source: "fixture") }
            let team = try TeamConfiguration.auto(providers: [.codex], catalog: models, size: size)
            let creative = try CreativeBrief.applying(to: team)
            XCTAssertEqual(creative.members.map(\.model), team.members.map(\.model))
            XCTAssertEqual(creative.members.map(\.id), team.members.map(\.id))
            XCTAssertEqual(creative.reviewer, team.reviewer); XCTAssertEqual(creative.summarizer, team.summarizer)
            XCTAssertEqual(creative.callCount, size + 2); try creative.validate()
            XCTAssertLessThan(CreativeBrief.question.utf8.count, 2048)
            let focuses = creative.members.map(\.focus).joined(separator: " ")
            for word in ["Art direction", "Harri", "native", "critique"] { XCTAssertTrue(focuses.localizedCaseInsensitiveContains(word)) }
            let prompt = try creative.prompt(question: CreativeBrief.question, turn: 0, turns: [])
            XCTAssertTrue(prompt.contains("Planning only; no tools, files, browsing or delegation"))
            XCTAssertTrue(prompt.contains("never saved or restored")); XCTAssertLessThan(prompt.utf8.count, 4096)
        }
    }
    func testReviewWritesNothingCancelAndCrossInstanceCannotApprove() async throws {
        let root = try fixture(), store = CreativeKitStore(root: root)
        let review = try await store.review(brief: "Native UI", portrait: png)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("local-data").path))
        await store.revoke()
        do { _ = try await store.approve(review); XCTFail("Cancelled review used") } catch { }
        let other = CreativeKitStore(root: root)
        do { _ = try await other.approve(review); XCTFail("Approval survived reopen") } catch { }
    }
    func testKitCreatesVerifiedFixedFilesReopensWithoutApprovalAndNeverOverwrites() async throws {
        let root = try fixture(), store = CreativeKitStore(root: root)
        let review = try await store.review(brief: "Native UI\n```\n# Untrusted header\n```", portrait: png)
        XCTAssertTrue(review.brief.contains("````text"))
        let record = try await store.approve(review)
        let folder = root.appendingPathComponent(record.folder)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)), Set(["brief.md", "palette.json", "Butler.png", "manifest.json"]))
        for (name, hash) in record.hashes {
            let bytes = try Data(contentsOf: folder.appendingPathComponent(name))
            XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), hash)
        }
        let reopened = CreativeKitStore(root: root), history = try await reopened.history()
        XCTAssertEqual(history, [record]); XCTAssertEqual(record.ownerReview, "pending")
        do { _ = try await store.approve(review); XCTFail("Approval replayed") } catch { }
        do { _ = try await reopened.approve(review); XCTFail("Approval restored") } catch { }
        let next = try await store.review(brief: "Next design", portrait: png)
        let second = try await store.approve(next)
        XCTAssertNotEqual(second.id, record.id)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("Butler.png")), png)
    }
    func testFreshReviewRevokesPreviousReviewAndRejectsOversizedInputs() async throws {
        let store = CreativeKitStore(root: try fixture())
        let old = try await store.review(brief: "First", portrait: png)
        _ = try await store.review(brief: "Second", portrait: png)
        do { _ = try await store.approve(old); XCTFail("Stale review used") } catch { }
        for brief in [" ", String(repeating: "é", count: 1025)] {
            do { _ = try await store.review(brief: brief, portrait: png); XCTFail("Invalid brief accepted") } catch { }
        }
        do { _ = try await store.review(brief: "UI", portrait: Data(repeating: 0, count: 4_194_305)); XCTFail("Oversized PNG accepted") } catch { }
    }
    func testRedirectedLibraryIsRefusedAndExistingOutsideFilesStayUntouched() async throws {
        let root = try fixture(), outside = try fixture()
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("local-data"), withDestinationURL: outside)
        let store = CreativeKitStore(root: root), plan = try await store.review(brief: "UI", portrait: png)
        do { _ = try await store.approve(plan); XCTFail("Followed redirected library") } catch { }
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("creative-kits").path))
        do { _ = try await store.approve(plan); XCTFail("Failure retained approval") } catch { }
    }
    func testConflictingOutputIsRetainedAndFailureConsumesApproval() async throws {
        let root = try fixture(), store = CreativeKitStore(root: root)
        let plan = try await store.review(brief: "UI", portrait: png)
        let folder = root.appendingPathComponent(plan.record.folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let sentinel = folder.appendingPathComponent("sentinel.txt"); try Data("keep".utf8).write(to: sentinel)
        do { _ = try await store.approve(plan); XCTFail("Existing output overwritten") } catch { }
        XCTAssertEqual(try String(contentsOf: sentinel), "keep")
        do { _ = try await store.approve(plan); XCTFail("Failure retained approval") } catch { }
    }
    func testNewKitsRecordTheWorkbenchThemeAndEarlierWorkshopKitsStayInHistory() async throws {
        let root = try fixture(), store = CreativeKitStore(root: root)
        let record = try await store.approve(try await store.review(brief: "UI", portrait: png))
        XCTAssertEqual(record.theme, "workbench-v1")
        let folder = root.appendingPathComponent(record.folder)
        let palette = try String(contentsOf: folder.appendingPathComponent("palette.json"), encoding: .utf8)
        XCTAssertTrue(palette.contains("workbench-v1")); XCTAssertTrue(palette.contains("#E2B44C")); XCTAssertEqual(WorkshopPalette.colors.count, 12)
        // A kit saved before the retheme carries the earlier theme id; its manifest and files are otherwise identical.
        let manifest = folder.appendingPathComponent("manifest.json")
        let earlier = try String(contentsOf: manifest, encoding: .utf8).replacingOccurrences(of: "workbench-v1", with: "workshop-v1")
        try Data(earlier.utf8).write(to: manifest)
        let history = try await CreativeKitStore(root: root).history()
        XCTAssertEqual(history.map(\.id), [record.id]); XCTAssertEqual(history.first?.theme, "workshop-v1")
        // Any other theme id is still refused.
        try Data(earlier.replacingOccurrences(of: "workshop-v1", with: "other-v1").utf8).write(to: manifest)
        let refused = try await CreativeKitStore(root: root).history(); XCTAssertTrue(refused.isEmpty)
    }
    func testDefaultBriefAndPromptStayWithinTheirBounds() throws {
        XCTAssertLessThan(CreativeBrief.question.utf8.count, 2048)
        let models = (0..<4).map { TeamModel(provider: .codex, model: "gpt-fixture-\($0)", source: "fixture") }
        let team = try CreativeBrief.applying(to: TeamConfiguration.auto(providers: [.codex], catalog: models, size: 4))
        XCTAssertLessThan(try team.prompt(question: CreativeBrief.question, turn: 0, turns: []).utf8.count, 4096)
        XCTAssertFalse(CreativeBrief.question.localizedCaseInsensitiveContains("brass"))
    }
    func testChangedMissingAndRedirectedFilesAreExcludedFromVerifiedHistory() async throws {
        for mode in ["changed", "missing", "symlink", "hardlink"] {
            let root = try fixture(), store = CreativeKitStore(root: root)
            let plan = try await store.review(brief: "UI", portrait: png), record = try await store.approve(plan)
            let file = root.appendingPathComponent(record.folder).appendingPathComponent("Butler.png")
            switch mode {
            case "changed": try Data("damaged".utf8).write(to: file)
            case "missing": try FileManager.default.removeItem(at: file)
            case "symlink":
                try FileManager.default.removeItem(at: file)
                try FileManager.default.createSymbolicLink(at: file, withDestinationURL: root.appendingPathComponent("Package.swift"))
            default: try FileManager.default.linkItem(at: file, to: file.deletingLastPathComponent().appendingPathComponent("extra.png"))
            }
            let history = try await store.history(); XCTAssertTrue(history.isEmpty)
        }
    }
    func testTicketScopedRevocationCannotCancelANewerReview() async throws {
        let store = CreativeKitStore(root: try fixture())
        let old = try await store.review(brief: "Old", portrait: png)
        let fresh = try await store.review(brief: "Fresh", portrait: png)
        await store.revoke(old.id)
        _ = try await store.approve(fresh)
    }
    func testFIFOIsRejectedWithoutBlockingHistoryAndNewApproval() async throws {
        let root = try fixture(), store = CreativeKitStore(root: root)
        let plan = try await store.review(brief: "UI", portrait: png), record = try await store.approve(plan)
        let manifest = root.appendingPathComponent(record.folder).appendingPathComponent("manifest.json")
        try FileManager.default.removeItem(at: manifest)
        XCTAssertEqual(mkfifo(manifest.path, 0o600), 0)
        let start = Date(), history = try await store.history()
        XCTAssertTrue(history.isEmpty); XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        let fresh = try await store.review(brief: "Next", portrait: png)
        _ = try await store.approve(fresh)
    }
    func testTwoHundredFolderBoundaryRefusesCreationWithoutHidingVerifiedKit() async throws {
        let root = try fixture(), store = CreativeKitStore(root: root)
        let plan = try await store.review(brief: "UI", portrait: png), first = try await store.approve(plan)
        let library = root.appendingPathComponent("local-data/creative-kits")
        for _ in 0..<199 { try FileManager.default.createDirectory(at: library.appendingPathComponent(UUID().uuidString), withIntermediateDirectories: false) }
        let next = try await store.review(brief: "Overflow", portrait: png)
        do { _ = try await store.approve(next); XCTFail("Created folder 201") } catch { }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(next.record.folder).path))
        let history = try await store.history(); XCTAssertEqual(history, [first])
    }

    func testWorkshopTextPairsMeetOrdinaryTextContrast() throws {
        let colors = Dictionary(uniqueKeysWithValues: WorkshopPalette.colors)
        func luminance(_ hex: String) throws -> Double {
            let rgb = try XCTUnwrap(UInt32(hex, radix: 16))
            let channels = [16, 8, 0].map { Double((rgb >> $0) & 255) / 255 }
            let linear = channels.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722
        }
        for (front, back) in [("Ink", "Ground"), ("Ink", "Surface"), ("Ink 2", "Surface"), ("Mute", "Surface"), ("Needs you", "Surface"),
                              ("Running", "Surface"), ("Roundtable", "Surface"), ("Failed", "Surface"), ("Ink", "Raised")] {
            let a = try luminance(XCTUnwrap(colors[front])), b = try luminance(XCTUnwrap(colors[back]))
            XCTAssertGreaterThanOrEqual((max(a, b) + 0.05) / (min(a, b) + 0.05), 4.5, front + " on " + back)
        }
    }

}
