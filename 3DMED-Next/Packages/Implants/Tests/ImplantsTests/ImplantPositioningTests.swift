import XCTest
import Core
import Implants

final class ImplantPositioningTests: XCTestCase {
    private typealias P = ImplantPlanning
    private let tilted = try! ImplantPlanning.pose(at: .init(10, -5, 20), jaw: .mandible, tilt: 0.4, azimuth: 0.8, roll: 0.7)

    private func store(_ poses: [RigidTransform]) throws -> CaseStore { try CaseStore(caseWithImplants(poses).0) }
    private func assertEqual(_ a: LPSPoint, _ b: LPSPoint, _ accuracy: Double = 1e-9, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.z, b.z, accuracy: accuracy, file: file, line: line)
    }
    private func radial(_ i: Implant) -> LPSPoint {
        let p = i.geometry.transform.applying(to: .init(1, 0, 0)), o = i.geometry.transform.translation
        return .init(p.x - o.x, p.y - o.y, p.z - o.z)
    }
    private func dot(_ a: LPSPoint, _ b: LPSPoint) -> Double { a.x*b.x + a.y*b.y + a.z*b.z }

    // MARK: Asse

    func testChangingAxisKeepsThePlatform() throws {
        var s = try store([tilted])
        let id = s.value.implants[0].id
        try P.setAxis([id], direction: .init(0, 3, -4), store: &s)
        assertEqual(P.axis(of: s.value.implants[0]), .init(0, 0.6, -0.8))
        XCTAssertEqual(s.value.implants[0].geometry.transform.translation, tilted.translation)
    }
    func testChangingAxisCanKeepTheApexInstead() throws {
        var s = try store([tilted])
        let apex = P.apex(of: s.value.implants[0])
        try P.setAxis([s.value.implants[0].id], direction: .init(0, 0, -1), keeping: .apex, store: &s)
        assertEqual(P.apex(of: s.value.implants[0]), apex)
        assertEqual(P.axis(of: s.value.implants[0]), .init(0, 0, -1))
    }
    func testChangingAxisDoesNotSpinTheConnection() throws {
        // Ruotare attorno alla perpendicolare comune lascia fermo ciò che le è parallelo.
        var s = try store([.identity])
        let id = s.value.implants[0].id
        try P.setAxis([id], direction: .init(0, sin(0.5), cos(0.5)), store: &s)
        assertEqual(radial(s.value.implants[0]), .init(1, 0, 0))
        let after = s.value.implants[0]
        try P.setAxis([id], direction: .init(0, 0, 1), store: &s)
        assertEqual(radial(s.value.implants[0]), .init(1, 0, 0))
        XCTAssertNotEqual(after, s.value.implants[0])
    }
    func testOppositeAxisIsReachedWithoutDegenerating() throws {
        for pose in [RigidTransform.identity, tilted] {
            var s = try store([pose])
            let axis = P.axis(of: s.value.implants[0])
            try P.setAxis([s.value.implants[0].id], direction: .init(-axis.x, -axis.y, -axis.z), store: &s)
            assertEqual(P.axis(of: s.value.implants[0]), .init(-axis.x, -axis.y, -axis.z))
            // E quasi opposto, dove la formula breve perde cifre.
            try P.setAxis([s.value.implants[0].id], direction: .init(axis.x + 1e-9, axis.y, axis.z), store: &s)
            assertEqual(P.axis(of: s.value.implants[0]), axis, 1e-8)
        }
    }
    func testSameAxisIsNotAnEdit() throws {
        var s = try store([tilted])
        let axis = P.axis(of: s.value.implants[0])
        try P.setAxis([s.value.implants[0].id], direction: axis, store: &s)
        try P.advance([s.value.implants[0].id], byMM: 0, store: &s)
        XCTAssertFalse(s.canUndo)
    }
    func testAimingTheApexAtAPoint() throws {
        var s = try store([.identity])
        let id = s.value.implants[0].id
        try P.aimApex(id, at: .init(30, 0, 40), store: &s)
        assertEqual(P.axis(of: s.value.implants[0]), .init(0.6, 0, 0.8))
        assertEqual(s.value.implants[0].geometry.transform.translation, .zero)
        XCTAssertThrowsError(try P.aimApex(id, at: .zero, store: &s))
        XCTAssertThrowsError(try P.setAxis([id], direction: .init(.nan, 0, 1), store: &s))
        XCTAssertThrowsError(try P.setAxis([id], direction: .zero, store: &s))
    }

    // MARK: Profondità, spostamento, rollio

    func testDepthFollowsTheImplantAxis() throws {
        var s = try store([tilted])
        let before = s.value.implants[0], axis = P.axis(of: before)
        try P.advance([before.id], byMM: 1.5, store: &s)
        let t = before.geometry.transform.translation
        assertEqual(s.value.implants[0].geometry.transform.translation, .init(t.x + 1.5*axis.x, t.y + 1.5*axis.y, t.z + 1.5*axis.z))
        assertEqual(P.axis(of: s.value.implants[0]), axis)
        XCTAssertThrowsError(try P.advance([before.id], byMM: .infinity, store: &s))
    }
    func testRollIsReadAndSetAgainstADirection() throws {
        var s = try store([tilted])
        let id = s.value.implants[0].id, outward = LPSPoint(0, -1, 0)
        try P.setRoll(id, degrees: 35, relativeTo: outward, store: &s)
        XCTAssertEqual(try XCTUnwrap(P.rollDegrees(of: s.value.implants[0], relativeTo: outward)), 35, accuracy: 1e-9)
        assertEqual(P.axis(of: s.value.implants[0]), P.axis(of: try store([tilted]).value.implants[0]))
        try P.rotate(id, radians: -.pi / 3, store: &s)
        XCTAssertEqual(try XCTUnwrap(P.rollDegrees(of: s.value.implants[0], relativeTo: outward)), -25, accuracy: 1e-9)
        XCTAssertNil(P.rollDegrees(of: s.value.implants[0], relativeTo: P.axis(of: s.value.implants[0])))
    }
    func testManySmallMovesKeepAValidRotation() throws {
        var s = try store([tilted])
        let id = s.value.implants[0].id
        for i in 0..<2_000 {
            try P.rotate(id, radians: 0.3, store: &s)
            try P.setAxis([id], direction: .init(sin(Double(i)), 0.5, -1.2), store: &s)
        }
        let t = s.value.implants[0].geometry.transform
        XCTAssertEqual(t.qx*t.qx + t.qy*t.qy + t.qz*t.qz + t.qw*t.qw, 1, accuracy: 1e-13)
    }

    // MARK: Inclinazione letta nelle viste

    func testInclinationMatchesThePairOfSectionsAndRoundTrips() throws {
        let frame = try XCTUnwrap(ImplantReferenceFrame(along: .init(1, 1, 0), outward: .init(1, -1, 0)))
        for jaw in ImplantJaw.allCases {
            let wanted = ImplantInclination(alongDegrees: 12, outwardDegrees: -20)
            let axis = try P.axis(for: wanted, jaw: jaw, in: frame)
            XCTAssertEqual(axis.z > 0, jaw == .maxilla)
            let read = try XCTUnwrap(P.inclination(of: axis, in: frame))
            XCTAssertEqual(read.alongDegrees, 12, accuracy: 1e-10)
            XCTAssertEqual(read.outwardDegrees, -20, accuracy: 1e-10)
        }
        XCTAssertNil(P.inclination(of: .init(1, 0, 0), in: frame))
        XCTAssertThrowsError(try P.axis(for: .init(alongDegrees: 90, outwardDegrees: 0), jaw: .maxilla, in: frame))
    }
    func testReferenceFrameRefusesDirectionsThatAreNotHorizontalAndPerpendicular() {
        XCTAssertNil(ImplantReferenceFrame(along: .init(1, 0, 0.2), outward: .init(0, -1, 0)))
        XCTAssertNil(ImplantReferenceFrame(along: .init(1, 0, 0), outward: .init(1, 0.1, 0)))
        XCTAssertNil(ImplantReferenceFrame(along: .zero, outward: .init(1, 0, 0)))
    }

    // MARK: Più impianti

    func testParallelisingAGroupIsOneUndoStepAndNeverFlipsAnImplant() throws {
        let lower = try P.pose(at: .init(20, 0, 0), jaw: .mandible, tilt: 0.3, azimuth: 2, roll: 0)
        let upper = try P.pose(at: .init(0, 0, 40), jaw: .maxilla, tilt: 0.2, azimuth: 1, roll: 0)
        var s = try store([tilted, lower, upper])
        let before = s.value, ids = before.implants.map(\.id)
        try P.align([ids[1], ids[2]], to: ids[0], store: &s)
        let axis = P.axis(of: before.implants[0])
        assertEqual(P.axis(of: s.value.implants[1]), axis)
        assertEqual(P.axis(of: s.value.implants[2]), .init(-axis.x, -axis.y, -axis.z))
        XCTAssertEqual(s.value.implants[0], before.implants[0])
        s.undo(); XCTAssertEqual(s.value, before); XCTAssertFalse(s.canUndo)
    }
    func testDivergenceAndSpacingOfEveryPair() throws {
        let leaning = try P.pose(at: .init(9, 0, 0), jaw: .maxilla, tilt: .pi / 6, azimuth: 0, roll: 1)
        let lower = try P.initialPose(at: .init(0, 0, -10), jaw: .mandible)
        let s = try store([.identity, leaning, lower])
        let pairs = P.pairs(in: s.value)
        XCTAssertEqual(pairs.count, 3)
        XCTAssertEqual(pairs[0].divergenceDegrees, 30, accuracy: 1e-10)
        XCTAssertEqual(pairs[0].platformDistanceMM, 9, accuracy: 1e-12)
        XCTAssertEqual(pairs[0].apexDistanceMM, hypot(14, 10 - 10 * cos(Double.pi / 6)), accuracy: 1e-9)
        XCTAssertFalse(pairs[0].opposed)
        XCTAssertEqual(pairs[1].divergenceDegrees, 180, accuracy: 1e-10)
        XCTAssertTrue(pairs[1].opposed)
        XCTAssertEqual(P.pairs(in: s.value, among: [s.value.implants[0].id]).count, 0)
    }
    func testGroupMoveAndRemovalAreAtomic() throws {
        var s = try store([.identity, .init(translation: .init(9, 0, 0)), .init(translation: .init(18, 0, 0))])
        let before = s.value, ids = before.implants.map(\.id)
        try P.translate([ids[0], ids[2]], by: .init(1, 2, 3), store: &s)
        XCTAssertEqual(s.value.implants.map(\.geometry.transform.translation), [.init(1, 2, 3), .init(9, 0, 0), .init(19, 2, 3)])
        s.undo(); XCTAssertEqual(s.value, before)
        XCTAssertThrowsError(try P.translate([ids[0], UUID()], by: .init(1, 0, 0), store: &s))
        XCTAssertEqual(s.value, before)
        try P.remove([ids[0], ids[2]], store: &s)
        XCTAssertEqual(s.value.implants.map(\.id), [ids[1]])
        s.undo(); XCTAssertEqual(s.value, before)
    }
    func testPlacingSeveralImplantsIsAllOrNothing() throws {
        let catalog = try ImplantCatalog.bundled()
        var s = try CaseStore()
        let good = [ImplantPlacement(sku: "ABT-1930", pose: .identity), .init(sku: "ABT-1940", pose: tilted)]
        let ids = try P.add(good, catalog: catalog, store: &s)
        XCTAssertEqual(s.value.implants.map(\.id), ids)
        XCTAssertEqual(s.value.implants.map(\.catalogSKU), ["ABT-1930", "ABT-1940"])
        s.undo(); XCTAssertTrue(s.value.implants.isEmpty); XCTAssertFalse(s.canUndo)
        XCTAssertThrowsError(try P.add(good + [.init(sku: "ignoto", pose: .identity)], catalog: catalog, store: &s))
        XCTAssertTrue(s.value.implants.isEmpty)
    }
    func testDuplicateIsParallelAndIndependent() throws {
        var s = try store([tilted])
        let original = s.value.implants[0]
        let copy = try P.duplicate(original.id, at: .init(1, 2, 3), store: &s)
        XCTAssertNotEqual(copy, original.id)
        XCTAssertEqual(P.pairs(in: s.value)[0].divergenceDegrees, 0, accuracy: 1e-7)
        try P.translate([copy], by: .init(1, 0, 0), store: &s)
        XCTAssertEqual(s.value.implants[0], original)
        XCTAssertEqual(s.value.implants[1].geometry.transform.translation, .init(2, 2, 3))
    }
}
