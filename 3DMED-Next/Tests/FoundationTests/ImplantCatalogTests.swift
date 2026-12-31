import Foundation
import XCTest
import Implants

final class ImplantCatalogTests: XCTestCase {
    func testBundledCatalogAndSource() throws {
        let c = try ImplantCatalog.bundled()
        XCTAssertEqual(c.entries.count, 310)
        XCTAssertEqual(Set(c.entries.map(\.sku)).count, 310)
        XCTAssertEqual(c.entries.filter { $0.connection == "CS" }.count, 40)
        XCTAssertEqual(c.entries.filter { $0.connection == "CHC" }.count, 25)
        XCTAssertEqual(c.entries.filter { $0.connection == "GM" }.count, 164)
        XCTAssertTrue(c.entries.allSatisfy { !$0.diameter.source.isEmpty && !$0.length.source.isEmpty })
        let a = try c.entry(sku: "ABT-1948")
        XCTAssertEqual(a.diameter.mm, 4.2)
        XCTAssertEqual(a.length.mm, 8)
        XCTAssertEqual(a.apicalOuterDiameter?.mm, 3.5)
        XCTAssertEqual(a.dimensions["D"]?.mm, 3.1)
        XCTAssertEqual(a.coronalOuterDiameter?.mm, 4.2)
        XCTAssertEqual(try c.entry(sku: "ABT-1940").apicalOuterDiameter?.mm, 3.3)
    }
    func testNoInventedCombinations() throws {
        let c = try ImplantCatalog.bundled()
        XCTAssertTrue(c.matching(manufacturer: "Alpha-Bio Tec.", family: "MultiNeO",
            connection: "CS", diameterMM: 5, lengthMM: 16).isEmpty)
        XCTAssertTrue(c.matching(manufacturer: "Alpha-Bio Tec.", family: "MultiNeO",
            connection: "CHC", diameterMM: 3.75).isEmpty)
        XCTAssertTrue(c.matching(manufacturer: "Neodent", family: "Helix GM",
            connection: "GM", diameterMM: 6, lengthMM: 18).isEmpty)
        XCTAssertEqual(try c.alternatives(to: "ABT-1930").count, 14)
        XCTAssertEqual(try c.alternatives(to: "ABT-1900").count, 10)
        XCTAssertEqual(try c.alternatives(to: "NEO-140.943").count, 38)
        XCTAssertThrowsError(try c.entry(sku: "unknown"))
    }
    func testGeometryAvailability() throws {
        let c = try ImplantCatalog.bundled()
        XCTAssertTrue(try c.nominalEnvelopeEntry(sku: "ABT-1958").hasNominalEnvelope)
        XCTAssertEqual(c.entries.filter(\.hasNominalEnvelope).count, 62)
        let neo = try c.entry(sku: "NEO-109.1009")
        XCTAssertEqual(neo.diameter.mm, 6)
        XCTAssertEqual(neo.length.mm, 8)
        XCTAssertEqual(neo.missingGeometry.count, 2)
        XCTAssertThrowsError(try c.nominalEnvelopeEntry(sku: neo.sku))
    }
    func testNewLinesAndConnectionDetails() throws {
        let c = try ImplantCatalog.bundled()
        let nina = try c.entry(sku: "ABT-9308")
        XCTAssertEqual(nina.family, "MultiNeO NiNA")
        XCTAssertEqual(nina.connectionDetails?.diameterMM, 2.5)
        XCTAssertEqual(nina.connectionDetails?.hexagonMM, 2.1)
        XCTAssertEqual(nina.connectionDetails?.coneAngleDegrees, 22)
        XCTAssertEqual(nina.connectionDetails?.indexingPositions, 6)
        XCTAssertEqual(nina.connectionDetails?.indexingStatus, "dedotto (esagono)")
        XCTAssertNil(nina.connectionDetails?.depthMM)
        let dfi = try c.entry(sku: "ABT-1828")
        XCTAssertEqual(dfi.dimensions["A"]?.mm, 3.85)
        XCTAssertFalse(dfi.hasNominalEnvelope)
        XCTAssertThrowsError(try c.nominalEnvelopeEntry(sku: dfi.sku))
        let gm = try c.entry(sku: "NEO-140.943")
        XCTAssertEqual(gm.connectionDetails?.coneAngleDegrees, 16)
        XCTAssertNil(gm.connectionDetails?.hexagonMM)
        let narrow = try c.entry(sku: "NEO-140.1063")
        XCTAssertNil(narrow.connectionDetails?.diameterMM)
        XCTAssertNil(narrow.connectionDetails?.indexingPositions)
        XCTAssertEqual(c.entries.first?.sku, "ABT-1938")
    }
    func testInvalidCatalog() throws {
        let invalid = Data(#"{"schemaVersion":2,"entries":[],"sources":[],"pending":[]}"#.utf8)
        XCTAssertThrowsError(try ImplantCatalog(data: invalid))
    }
}
