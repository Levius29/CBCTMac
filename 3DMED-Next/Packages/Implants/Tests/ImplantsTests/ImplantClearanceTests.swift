import XCTest
import Core
@testable import Implants

final class ImplantClearanceTests: XCTestCase {
    private typealias C = ImplantClearance

    private func report(_ c: Case, _ catalog: ImplantCatalog, implant: Int = 0) throws -> C.Report {
        try C.report(for: c.implants[implant].id, in: c, catalog: catalog)
    }
    private func measurement(_ outcome: C.Outcome?, file: StaticString = #filePath, line: UInt = #line) throws -> C.Measurement {
        guard case .measured(let m)? = outcome else { XCTFail("Atteso misurato, ottenuto \(String(describing: outcome))", file: file, line: line); throw CancellationError() }
        return m
    }
    private func distance(_ a: LPSPoint, _ b: LPSPoint) -> Double {
        ((a.x-b.x)*(a.x-b.x) + (a.y-b.y)*(a.y-b.y) + (a.z-b.z)*(a.z-b.z)).squareRoot()
    }

    // MARK: Impianti

    func testParallelImplantsGiveSurfaceGapAndItsEndpoints() throws {
        let (c, catalog) = try caseWithImplants([.identity, .init(translation: .init(6.75, 0, 0))])
        let r = try report(c, catalog)
        let m = try measurement(r.items(.implant).first?.outcome)
        XCTAssertEqual(m.surfaceMM, 3, accuracy: 1e-9)
        XCTAssertFalse(m.overlaps)
        XCTAssertEqual(m.implantPointLPS.x, 1.875, accuracy: 1e-9)
        XCTAssertEqual(m.targetPointLPS.x, 4.875, accuracy: 1e-9)
        XCTAssertEqual(m.targetPointLPS.z, 0, accuracy: 1e-9)
        XCTAssertEqual(r.items(.implant).first?.target.objectID, c.implants[1].id)
    }
    func testCoincidentImplantsOverlap() throws {
        let (c, catalog) = try caseWithImplants([.identity, .identity])
        let m = try measurement(report(c, catalog).items(.implant).first?.outcome)
        XCTAssertTrue(m.surfacesMeet); XCTAssertTrue(m.overlaps); XCTAssertEqual(m.surfaceMM, 0)
    }
    func testCrossingImplantsWithoutVerticesInsideEachOther() throws {
        // Assi perpendicolari che si incrociano a metà lunghezza.
        let half = 0.5.squareRoot()
        let crossed = RigidTransform(translation: .init(-5, 0, 5), qy: half, qw: half)
        let (c, catalog) = try caseWithImplants([.identity, crossed])
        XCTAssertTrue(try measurement(report(c, catalog).items(.implant).first?.outcome).surfacesMeet)
    }
    func testOnlyImplantHasNoOtherImplantRatherThanUnknown() throws {
        let (c, catalog) = try caseWithImplants([.identity])
        XCTAssertEqual(try report(c, catalog).summary(.implant), .noObjects)
    }
    func testDistanceDoesNotDependOnWhereTheCaseSitsInSpace() throws {
        let a = try ImplantPlanning.pose(at: .init(1, 2, 3), jaw: .mandible, tilt: 0.3, azimuth: 1.1, roll: 0.2)
        let b = try ImplantPlanning.pose(at: .init(8, 3, 4), jaw: .mandible, tilt: 0.2, azimuth: 4, roll: 0.9)
        let (near, catalog) = try caseWithImplants([a, b])
        var moved = near
        for i in moved.implants.indices {
            let t = near.implants[i].geometry.transform.translation
            moved.implants[i].geometry.transform.translation = .init(t.x + 10_000, t.y - 7_000, t.z + 5_000)
        }
        let m0 = try measurement(report(near, catalog).items(.implant).first?.outcome)
        let m1 = try measurement(report(moved, catalog).items(.implant).first?.outcome)
        XCTAssertGreaterThan(m0.surfaceMM, 0)
        XCTAssertEqual(m0.surfaceMM, m1.surfaceMM, accuracy: 1e-8)
        XCTAssertEqual(m0.surfaceMM, distance(m0.implantPointLPS, m0.targetPointLPS), accuracy: 1e-9)
    }
    func testReportStatesHowMuchTheFacetedEnvelopeCanOverstateADistance() throws {
        // Ruotati di mezzo lato: si fronteggiano due facce piane, il caso peggiore.
        let half = Double.pi / 64
        let turned = RigidTransform(translation: .init(6.75, 0, 0), qz: sin(half / 2), qw: cos(half / 2))
        let base = RigidTransform(qz: sin(half / 2), qw: cos(half / 2))
        let (c, catalog) = try caseWithImplants([base, turned])
        let r = try report(c, catalog)
        let excess = try measurement(r.items(.implant).first?.outcome).surfaceMM - 3
        XCTAssertGreaterThan(excess, 0.001)
        XCTAssertLessThanOrEqual(excess, 2 * r.facetingBoundMM + 1e-9)
        XCTAssertLessThan(r.facetingBoundMM, 0.01)
    }

    // MARK: Anatomia

    func testMissingAnatomyIsUndeterminableNotClear() throws {
        let (c, catalog) = try caseWithImplants([.identity])
        let r = try report(c, catalog)
        for category in [C.Category.nerve, .tooth, .bone] {
            XCTAssertEqual(r.summary(category), .undeterminable([.noStructure]), "\(category)")
        }
    }
    func testSegmentedCanalCountsAsNerve() throws {
        var (c, catalog) = try caseWithImplants([.identity])
        let canal = SegmentedStructure(geometry: .init(mesh: Shape.box(from: .init(-10, -1, 12), to: .init(10, 1, 14))), label: .nerve)
        c.segmentedStructures = [canal]
        let r = try report(c, catalog)
        let m = try measurement(r.items(.nerve).first?.outcome)
        XCTAssertEqual(m.surfaceMM, 2, accuracy: 1e-9)
        XCTAssertEqual(m.targetPointLPS.z, 12, accuracy: 1e-9)
        XCTAssertEqual(r.items(.nerve).first?.target.objectID, canal.id)
    }
    func testOpenOrAbsentMeshIsNeverMeasured() throws {
        var (c, catalog) = try caseWithImplants([.identity])
        let canal = Shape.box(from: .init(-10, -1, 12), to: .init(10, 1, 14))
        c.nerves = [Nerve(geometry: .init(mesh: Shape.open(canal)))]
        XCTAssertEqual(try report(c, catalog).summary(.nerve), .undeterminable([.openSurface]))
        c.nerves = [Nerve()]
        XCTAssertEqual(try report(c, catalog).summary(.nerve), .undeterminable([.missingMesh]))
        c.nerves = [Nerve(geometry: .init(mesh: Mesh(vertices: [.zero], triangles: [])))]
        XCTAssertEqual(try report(c, catalog).summary(.nerve), .undeterminable([.missingMesh]))
    }
    func testPartialAnatomyDeclaresWhatWasNotMeasured() throws {
        var (c, catalog) = try caseWithImplants([.identity])
        let canal = Shape.box(from: .init(-10, -1, 12), to: .init(10, 1, 14))
        c.nerves = [Nerve(geometry: .init(mesh: canal)), Nerve(geometry: .init(mesh: Shape.open(canal)))]
        guard case .measured(let nearest, let missing) = try report(c, catalog).summary(.nerve) else { return XCTFail() }
        XCTAssertEqual(nearest.target.objectID, c.nerves[0].id)
        XCTAssertEqual(missing, [.openSurface])
    }
    /// Dentro il canale, lontano dalle sue pareti: conta più di un altro canale sfiorato da fuori.
    func testInterferenceIsReportedBeforeANearerStructure() throws {
        var (c, catalog) = try caseWithImplants([.identity])
        let around = Nerve(geometry: .init(mesh: Shape.box(from: .init(-20, -20, -20), to: .init(20, 20, 30))))
        let beside = Nerve(geometry: .init(mesh: Shape.box(from: .init(-1, -1, 10.5), to: .init(1, 1, 12))))
        for nerves in [[around, beside], [beside, around]] {
            c.nerves = nerves
            guard case .measured(let nearest, _) = try report(c, catalog).summary(.nerve) else { return XCTFail() }
            XCTAssertEqual(nearest.target.objectID, around.id)
        }
    }
    func testTracedNerveIsReportedAsALineNotAsTheCanalWall() throws {
        var (c, catalog) = try caseWithImplants([.identity])
        c.nerves = [Nerve(geometry: .init(transform: .init(translation: .init(0, 0, 13))),
                          points: [.init(-10, 0, 0), .init(0, 0, 0), .init(10, 0, 0)])]
        let r = try report(c, catalog)
        guard case .tracedLineOnly(let m)? = r.items(.nerve).first?.outcome else { return XCTFail() }
        XCTAssertEqual(m.surfaceMM, 3, accuracy: 1e-9)
        XCTAssertEqual(r.summary(.nerve), .undeterminable([.tracedLineOnly]))
        XCTAssertNil(ImplantSurfaceDistance.toNerve(c.implants[0], c.nerves[0]))
        // Un punto solo, o punti coincidenti, non descrivono un decorso.
        c.nerves[0].points = [.zero, .zero]
        XCTAssertEqual(try report(c, catalog).summary(.nerve), .undeterminable([.missingMesh]))
    }
    func testImplantInsideBoneMeasuresTheNearestBoneSurface() throws {
        var (c, catalog) = try caseWithImplants([.identity])
        let box = Shape.box(from: .init(-10, -10, -4), to: .init(10, 10, 15))
        for mesh in [box, Shape.reversed(box)] {
            c.segmentedStructures = [SegmentedStructure(geometry: .init(mesh: mesh), label: .bone)]
            let m = try measurement(report(c, catalog).items(.bone).first?.outcome)
            XCTAssertTrue(m.implantInsideTarget); XCTAssertFalse(m.surfacesMeet)
            XCTAssertEqual(m.surfaceMM, 4, accuracy: 1e-9)
        }
    }
    func testImplantEmergingFromBoneMeetsItsSurface() throws {
        var (c, catalog) = try caseWithImplants([.identity])
        c.segmentedStructures = [SegmentedStructure(geometry: .init(mesh: Shape.box(from: .init(-10, -10, 1), to: .init(10, 10, 15))), label: .bone)]
        let m = try measurement(report(c, catalog).items(.bone).first?.outcome)
        XCTAssertTrue(m.surfacesMeet); XCTAssertFalse(m.implantInsideTarget)
    }
    func testSmallIslandInsideTheImplantIsFoundEvenIfTheRestIsFarAway() throws {
        var (c, catalog) = try caseWithImplants([.identity])
        let mesh = Shape.joined(Shape.sphere(center: .init(40, 0, 0), radius: 3), Shape.sphere(center: .init(0, 0, 5), radius: 0.4))
        c.teeth = [Tooth(geometry: .init(mesh: mesh), fdi: 36)]
        let m = try measurement(report(c, catalog).items(.tooth).first?.outcome)
        XCTAssertTrue(m.targetInsideImplant); XCTAssertTrue(m.overlaps); XCTAssertFalse(m.surfacesMeet)
    }
    func testImplantInsideACavityIsNotInsideTheBone() throws {
        var (c, catalog) = try caseWithImplants([.identity])
        let shell = Shape.joined(Shape.box(from: .init(-20, -20, -20), to: .init(20, 20, 30)),
                                 Shape.reversed(Shape.box(from: .init(-6, -6, -6), to: .init(6, 6, 16))))
        c.segmentedStructures = [SegmentedStructure(geometry: .init(mesh: shell), label: .bone)]
        let m = try measurement(report(c, catalog).items(.bone).first?.outcome)
        XCTAssertFalse(m.implantInsideTarget); XCTAssertFalse(m.overlaps)
    }
    func testZeroAreaFacesOfASegmentationDoNotHideTheStructure() throws {
        var (c, catalog) = try caseWithImplants([.identity])
        var mesh = Shape.box(from: .init(-10, -1, 12), to: .init(10, 1, 14))
        // Spezza il lato 0-1 con una faccia piatta: la superficie resta chiusa.
        let mid = mesh.vertices.count
        mesh.vertices.append(.init(0, -1, 12))
        mesh.triangles.removeAll { $0 == Triangle(0, 1, 5) }
        mesh.triangles += [.init(0, 1, mid), .init(0, mid, 5), .init(mid, 1, 5)]
        c.nerves = [Nerve(geometry: .init(mesh: mesh))]
        XCTAssertEqual(try measurement(report(c, catalog).items(.nerve).first?.outcome).surfaceMM, 2, accuracy: 1e-9)
    }

    // MARK: Identità e uso

    func testEnvelopeDifferentFromTheCatalogIsNotMeasured() throws {
        var (c, catalog) = try caseWithImplants([.identity, .init(translation: .init(8, 0, 0))])
        c.implants[1].geometry.mesh = Shape.box(from: .zero, to: .init(1, 1, 1))
        XCTAssertEqual(try report(c, catalog).summary(.implant), .undeterminable([.unverifiedEnvelope]))
        XCTAssertEqual(try report(c, catalog, implant: 1).summary(.implant), .undeterminable([.unverifiedEnvelope]))
        c.implants[1].geometry.mesh = nil
        XCTAssertEqual(try report(c, catalog, implant: 1).summary(.nerve), .undeterminable([.unverifiedEnvelope]))
        c.implants[1].catalogSKU = nil
        XCTAssertEqual(try report(c, catalog).summary(.implant), .undeterminable([.unverifiedEnvelope]))
    }
    func testUnknownImplantThrows() throws {
        let (c, catalog) = try caseWithImplants([.identity])
        XCTAssertThrowsError(try C.report(for: UUID(), in: c, catalog: catalog)) { XCTAssertEqual($0 as? ImplantPlanningError, .missingImplant) }
    }
    func testCancelledMeasurementStops() async throws {
        var (c, catalog) = try caseWithImplants([.identity])
        c.nerves = [Nerve(geometry: .init(mesh: Shape.sphere(center: .init(0, 0, 40), radius: 5, rings: 60, sides: 120)))]
        let id = c.implants[0].id, snapshot = c
        let task = Task.detached { () -> C.Report in
            while !Task.isCancelled { await Task.yield() }
            return try C.report(for: id, in: snapshot, catalog: catalog)
        }
        task.cancel()
        do { _ = try await task.value; XCTFail("Attesa cancellazione") } catch { XCTAssertTrue(error is CancellationError) }
    }
    func testEngineFollowsEditsAndMatchesTheDirectMeasure() async throws {
        var (c, catalog) = try caseWithImplants([.identity])
        c.nerves = [Nerve(geometry: .init(mesh: Shape.box(from: .init(-10, -1, 12), to: .init(10, 1, 14))))]
        let engine = ImplantClearanceEngine(), id = c.implants[0].id
        let first = try await engine.report(for: id, in: c, catalog: catalog)
        XCTAssertEqual(first, try report(c, catalog))
        c.nerves[0].geometry.transform.translation.z = 3
        c.implants[0].geometry.transform.translation.z = 1
        let second = try await engine.report(for: id, in: c, catalog: catalog)
        XCTAssertEqual(try measurement(second.items(.nerve).first?.outcome).surfaceMM, 4, accuracy: 1e-9)
        c.nerves = []
        let third = try await engine.report(for: id, in: c, catalog: catalog)
        XCTAssertEqual(third.summary(.nerve), .undeterminable([.noStructure]))
    }
    func testInputsChangeOnlyWithWhatIsMeasured() throws {
        var (c, _) = try caseWithImplants([.identity])
        let before = C.Inputs(c)
        c.name = "Altro nome"; c.guides = [Guide(implantIDs: [])]
        XCTAssertEqual(C.Inputs(c), before)
        c.implants[0].geometry.transform.translation.x = 1
        XCTAssertNotEqual(C.Inputs(c), before)
    }

    // MARK: Nucleo numerico

    func testTriangleDistanceAgainstSampling() throws {
        var rng = SeededGenerator(state: 7)
        let steps = 12
        func random() -> V3 { .init(.random(in: -1...1, using: &rng), .random(in: -1...1, using: &rng), .random(in: -1...1, using: &rng)) }
        func samples(_ t: SurfaceTriangle) -> [V3] {
            (0...steps).flatMap { i in (0...(steps - i)).map { j -> V3 in
                let u = Double(i) / Double(steps), v = Double(j) / Double(steps)
                return t.a + (t.b - t.a) * u + (t.c - t.a) * v
            } }
        }
        func offPlaneOrOutside(_ p: V3, _ t: SurfaceTriangle) -> Double { nearestPoints(.init(a: p, b: p, c: p), t).distance }
        var crossings = 0
        for _ in 0..<120 {
            let a = SurfaceTriangle(a: random(), b: random(), c: random())
            let shift = V3(.random(in: 0...1.5, using: &rng), 0, 0)
            let b = SurfaceTriangle(a: random() + shift, b: random() + shift, c: random() + shift)
            let r = nearestPoints(a, b)
            let sb = samples(b)
            var reference = Double.infinity
            for p in samples(a) { for q in sb { reference = min(reference, length(p - q)) } }
            // Le coppie di campioni sono punti veri: mai sotto il minimo; e il passo limita quanto stanno sopra.
            XCTAssertLessThanOrEqual(r.distance, reference + 1e-12)
            XCTAssertLessThanOrEqual(reference - r.distance, 2 * 3.5 / Double(steps))
            XCTAssertEqual(length(r.first - r.second), r.distance, accuracy: 1e-9)
            XCTAssertLessThan(offPlaneOrOutside(r.first, a), 1e-9)
            XCTAssertLessThan(offPlaneOrOutside(r.second, b), 1e-9)
            if r.distance == 0 { crossings += 1 }
        }
        XCTAssertGreaterThan(crossings, 5)
    }
    func testIndexedSearchEqualsExhaustiveSearch() throws {
        var rng = SeededGenerator(state: 21)
        for _ in 0..<6 {
            func offset() -> Double { .random(in: -6...6, using: &rng) }
            let a = try SurfaceIndex(closed: .init(mesh: Shape.sphere(center: .init(offset(), offset(), offset()), radius: 2, rings: 6, sides: 8)))
            let b = try SurfaceIndex(closed: .init(mesh: Shape.sphere(center: .init(offset() + 9, offset(), offset()), radius: 3, rings: 6, sides: 8)))
            var expected = Double.infinity
            for s in a.triangles { for t in b.triangles { expected = min(expected, nearestPoints(s, t).distance) } }
            XCTAssertEqual(try a.nearest(to: b).distance, expected, accuracy: 1e-12)
        }
    }
    /// Forme irregolari: molte coppie di rami hanno limiti vicini al minimo, dove un taglio sbagliato si vede.
    func testIndexedSearchEqualsExhaustiveSearchOnScatteredSolids() throws {
        var rng = SeededGenerator(state: 99)
        func scattered(_ shift: Double) throws -> SurfaceIndex {
            var mesh = Mesh(vertices: [], triangles: [])
            for _ in 0..<10 {
                func at() -> Double { .random(in: -10...10, using: &rng) }
                func side() -> Double { .random(in: 0.2...2, using: &rng) }
                let p = LPSPoint(at() + shift, at(), at())
                mesh = Shape.joined(mesh, Shape.box(from: p, to: .init(p.x + side(), p.y + side(), p.z + side())))
            }
            return try SurfaceIndex(closed: .init(mesh: mesh))
        }
        for _ in 0..<25 {
            let a = try scattered(0), b = try scattered(12)
            var expected = Double.infinity
            for s in a.triangles { for t in b.triangles { expected = min(expected, nearestPoints(s, t).distance) } }
            XCTAssertEqual(try a.nearest(to: b).distance, expected, accuracy: 1e-12)
        }
    }
}
