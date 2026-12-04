import XCTest
@testable import BeanieKitCore

final class TableMoneyTests: XCTestCase {
    private let rate = EuroRate(eurPerUSD: 0.92, date: "2026-11-20")

    private func ecb(usd: String, date: String = "2026-11-20") -> Data {
        Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <gesmes:Envelope xmlns:gesmes="http://www.gesmes.org/xml/2002-08-01" xmlns="http://www.ecb.int/vocabulary/2002-08-01/eurofxref">
          <gesmes:subject>Reference rates</gesmes:subject>
          <Cube><Cube time='\(date)'>
            <Cube currency='USD' rate='\(usd)'/><Cube currency='JPY' rate='170.12'/>
          </Cube></Cube>
        </gesmes:Envelope>
        """.utf8)
    }

    func testParsesTheECBDocument() throws {
        let parsed = try XCTUnwrap(EuroRate.parseECB(ecb(usd: "1.0800")))
        XCTAssertEqual(parsed.date, "2026-11-20")
        XCTAssertEqual(parsed.eurPerUSD, 1 / 1.08, accuracy: 1e-9)
    }

    func testRejectsOutOfRangeAndBadDocuments() {
        XCTAssertNil(EuroRate.parseECB(ecb(usd: "0.5")))
        XCTAssertNil(EuroRate.parseECB(ecb(usd: "3.0")))
        XCTAssertNil(EuroRate.parseECB(ecb(usd: "1.08", date: "yesterday")))
        XCTAssertNil(EuroRate.parseECB(Data("not xml".utf8)))
        XCTAssertNil(EuroRate.parseECB(Data("<a><Cube time='2026-11-20'/></a>".utf8)))
    }

    func testFormatting() {
        XCTAssertEqual(TableMoney.text(usd: 0, rate: rate), "€0.00")
        XCTAssertEqual(TableMoney.text(usd: 0.0045, rate: rate), "€0.0041 ($0.0045)")
        XCTAssertEqual(TableMoney.text(usd: 0.06, rate: rate), "€0.06 ($0.06)")
        XCTAssertEqual(TableMoney.text(usd: 1.5, rate: rate), "€1.38 ($1.50)")
        XCTAssertEqual(TableMoney.text(usd: 0.0045, rate: nil), "$0.0045")
        XCTAssertEqual(TableMoney.text(usd: 1.5, rate: nil), "$1.50")
        XCTAssertEqual(TableMoney.perMillion(promptUSD: 2, completionUSD: 10, rate: rate), "€1.84 in, €9.20 out per million tokens ($2.00, $10.00)")
        XCTAssertEqual(TableMoney.rateNote(rate), "Euro amounts use the ECB rate of 2026-11-20.")
    }

    private struct FakeFetcher: EuroRateFetching {
        var data: Data?
        func fetchECBDaily() async throws -> Data {
            guard let data else { throw SessionStoreError.invalid("offline") }
            return data
        }
    }

    func testCacheRoundTripAndRefreshRules() async throws {
        let registry = try TableFixture.makeRegistry()
        let none = await registry.cachedEuroRate()
        XCTAssertNil(none)
        let now = EuroRate.parseDate("2026-11-23")!
        let first = await registry.refreshEuroRate(using: FakeFetcher(data: ecb(usd: "1.1000")), now: now)
        XCTAssertEqual(first?.date, "2026-11-20")
        let cached = await registry.cachedEuroRate()
        XCTAssertEqual(cached, first)
        let kept = await registry.refreshEuroRate(using: FakeFetcher(data: ecb(usd: "1.2000", date: "2026-11-23")), now: now)
        XCTAssertEqual(kept, first)
        let later = now.addingTimeInterval(10 * 86_400)
        let failed = await registry.refreshEuroRate(using: FakeFetcher(data: nil), now: later)
        XCTAssertEqual(failed, first)
        let bad = await registry.refreshEuroRate(using: FakeFetcher(data: ecb(usd: "9.0")), now: later)
        XCTAssertEqual(bad, first)
        let fresh = await registry.refreshEuroRate(using: FakeFetcher(data: ecb(usd: "1.2000", date: "2026-12-01")), now: later)
        XCTAssertEqual(fresh?.date, "2026-12-01")
        let stored = await registry.cachedEuroRate()
        XCTAssertEqual(stored, fresh)
    }

    func testOnlyTheECBHostIsAllowed() throws {
        XCTAssertEqual(try ECBRateFetcher.checkedURL().host, "www.ecb.europa.eu")
    }
}
