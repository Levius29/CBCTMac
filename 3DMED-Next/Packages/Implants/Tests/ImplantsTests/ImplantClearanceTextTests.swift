import XCTest
import Core
import Implants

final class ImplantClearanceTextTests: XCTestCase {
    private func line(_ category: ImplantClearance.Category, _ edit: (inout Case) -> Void) throws -> ImplantClearance.Line {
        var (c, catalog) = try caseWithImplants([.identity])
        edit(&c)
        let report = try ImplantClearance.report(for: c.implants[0].id, in: c, catalog: catalog)
        return try XCTUnwrap(report.lines.first { $0.category == category })
    }
    private func canal(from z: Double) -> Mesh { Shape.box(from: .init(-10, -1, z), to: .init(10, 1, z + 2)) }

    func testEveryCategoryAlwaysHasALine() throws {
        let (c, catalog) = try caseWithImplants([.identity])
        let report = try ImplantClearance.report(for: c.implants[0].id, in: c, catalog: catalog)
        XCTAssertEqual(report.lines.map(\.category), ImplantClearance.Category.allCases)
    }
    func testDistanceIsNeverRoundedUp() throws {
        let l = try line(.nerve) { $0.nerves = [Nerve(geometry: .init(mesh: canal(from: 11.999)))] }
        XCTAssertEqual(l.text, "1.99 mm")
        XCTAssertFalse(l.interference)
        XCTAssertEqual(try XCTUnwrap(l.focusLPS).z, 11.999, accuracy: 1e-9)
        XCTAssertEqual(try line(.nerve) { $0.nerves = [Nerve(geometry: .init(mesh: canal(from: 12)))] }.text, "2.00 mm")
    }
    func testOverlapIsAnInterferenceExceptForBone() throws {
        let nerve = try line(.nerve) { $0.nerves = [Nerve(geometry: .init(mesh: canal(from: 9)))] }
        XCTAssertEqual(nerve.text, "contatto o sovrapposizione"); XCTAssertTrue(nerve.interference)
        func bone(_ lo: Double, _ hi: Double) throws -> ImplantClearance.Line {
            try line(.bone) { $0.segmentedStructures = [.init(geometry: .init(mesh: Shape.box(from: .init(-10, -10, lo), to: .init(10, 10, hi))), label: .bone)] }
        }
        XCTAssertEqual(try bone(-4, 15).text, "impianto interno, superficie più vicina a 4.00 mm")
        XCTAssertEqual(try bone(1, 15).text, "l'impianto attraversa la superficie")
        XCTAssertEqual(try bone(13, 15).text, "impianto esterno, a 3.00 mm")
        XCTAssertFalse(try bone(1, 15).interference)
    }
    func testMissingDataSaysWhy() throws {
        XCTAssertEqual(try line(.nerve) { _ in }.text, "non determinabile: nessuna struttura nel caso")
        XCTAssertNil(try line(.nerve) { _ in }.focusLPS)
        XCTAssertEqual(try line(.implant) { _ in }.text, "nessun altro impianto")
        let traced = try line(.nerve) { $0.nerves = [Nerve(points: [.init(-9, 0, 13), .init(9, 0, 13)])] }
        XCTAssertEqual(traced.text, "non determinabile: si conosce solo la linea tracciata, a 3.00 mm")
        let partial = try line(.nerve) { $0.nerves = [Nerve(geometry: .init(mesh: canal(from: 12))), Nerve(geometry: .init(mesh: Shape.open(canal(from: 20))))] }
        XCTAssertEqual(partial.text, "2.00 mm · altre non misurate: superficie aperta")
    }
}
