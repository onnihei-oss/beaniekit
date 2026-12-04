import XCTest
@testable import BeanieKitCore

/// The Private preset picks local models by what this Mac can hold.
final class TablePrivatePresetTests: XCTestCase {
    private let gib = LocalMemoryFit.gib
    private func model(_ name: String, _ bytes: Int64) -> LocalModel {
        LocalModel(name: name, digest: String(repeating: "ab", count: 32), bytes: bytes, localWeights: true)
    }
    private var q35: LocalModel { model("qwen3.5:35b", 21_904_000_000) }
    private var gemma: LocalModel { model("gemma4:26b", 16_150_000_000) }
    private var q9: LocalModel { model("qwen3.5:9b", 7_640_000_000) }

    private func privateSetup(_ local: [LocalModel], fit: LocalMemoryFit?, mode: TableMode = .plan) throws -> TableSetup {
        let setup = try TablePresets.setup(tier: .private, mode: mode, project: .general, registry: ModelRegistry.seedModels,
                                           local: local, seed: 3, fit: fit)
        try setup.validate()
        return setup
    }

    func testBigMacSeatsTheTwoPreferredModelsFromDifferentFamilies() throws {
        let fit = LocalMemoryFit(totalBytes: 36 * gib, workingSetBytes: 28 * gib, freeNowBytes: 30 * gib)
        let setup = try privateSetup([q9, gemma, q35], fit: fit)
        XCTAssertEqual(setup.drafters.map(\.model), ["qwen3.5:35b", "gemma4:26b"])
        XCTAssertFalse(setup.allowSameFamily)
        XCTAssertEqual(setup.editorPool.first?.id, setup.drafters[0].id)
    }

    func testMeasured32GBMacStillSeatsBothLargeModels() throws {
        let fit = LocalMemoryFit(totalBytes: 32 * gib, workingSetBytes: 24_960 * gib / 1000, freeNowBytes: 10 * gib)
        let setup = try privateSetup([q35, gemma, q9], fit: fit)
        XCTAssertEqual(setup.drafters.map(\.model), ["qwen3.5:35b", "gemma4:26b"])
        if case .tight = fit.verdict(weights: q35.bytes) {} else { XCTFail("35b is a warning on this Mac, not a block") }
    }

    func testSmallMacDropsModelsThatAreTooLargeAndUsesOneModelTwice() throws {
        let fit = LocalMemoryFit(totalBytes: 16 * gib, workingSetBytes: 12 * gib, freeNowBytes: 12 * gib)
        let setup = try privateSetup([q35, gemma, q9], fit: fit)
        XCTAssertEqual(setup.drafters.map(\.model), ["qwen3.5:9b", "qwen3.5:9b"])
        XCTAssertNotEqual(setup.drafters[0].id, setup.drafters[1].id)
        XCTAssertTrue(setup.allowSameFamily)
        XCTAssertNotNil(setup.drafters[0].perspective)
        XCTAssertNotEqual(setup.drafters[0].perspective, setup.drafters[1].perspective)
        XCTAssertEqual(setup.editorPool.first?.id, setup.drafters[0].id)
    }

    func testSameFamilyModelsAreAllowedWhenNoOtherFamilyFits() throws {
        let fit = LocalMemoryFit(totalBytes: 36 * gib, workingSetBytes: 28 * gib, freeNowBytes: 30 * gib)
        let setup = try privateSetup([q35, q9], fit: fit)
        XCTAssertEqual(setup.drafters.map(\.model), ["qwen3.5:35b", "qwen3.5:9b"])
        XCTAssertTrue(setup.allowSameFamily)
    }

    func testOtherInstalledModelsFollowThePreferredOnes() throws {
        let fit = LocalMemoryFit(totalBytes: 36 * gib, workingSetBytes: 28 * gib, freeNowBytes: 30 * gib)
        let other = model("llama3.3:8b", 5_000_000_000)
        let setup = try privateSetup([other, q9], fit: fit)
        XCTAssertEqual(setup.drafters.map(\.model), ["qwen3.5:9b", "llama3.3:8b"])
        XCTAssertFalse(setup.allowSameFamily)
    }

    func testNothingFitsNamesTheNeedAndTheLimit() {
        let fit = LocalMemoryFit(totalBytes: 8 * gib, workingSetBytes: 8 * gib, freeNowBytes: 4 * gib)
        XCTAssertThrowsError(try privateSetup([q35, q9], fit: fit)) { error in
            let text = error.localizedDescription
            XCTAssertTrue(text.contains("needs about 10 GB"), text)
            XCTAssertTrue(text.contains("at most 3 GB"), text)
        }
        XCTAssertThrowsError(try privateSetup([], fit: fit))
    }

    func testWithoutAFitTheOldRuleStillApplies() throws {
        let setup = try privateSetup([q35, gemma], fit: nil)
        XCTAssertEqual(setup.drafters.map(\.model), ["qwen3.5:35b", "gemma4:26b"])
        XCTAssertThrowsError(try privateSetup([q35, q9], fit: nil))
    }
}
