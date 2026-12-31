import XCTest
import Core
import Implants

final class ImplantArticleTests: XCTestCase {
    private typealias P = ImplantPlanning
    private let pose = try! ImplantPlanning.pose(at: .init(10, -5, 20), jaw: .mandible, tilt: 0.4, azimuth: 0.8, roll: 0.7)

    /// Impianto con MUA, barra e dima aggiornati, più un secondo impianto con la sua dima.
    private func planned() throws -> (CaseStore, ImplantCatalog) {
        var (c, catalog) = try caseWithImplants([pose, .identity])
        let mesh = Shape.box(from: .zero, to: .init(1, 1, 1))
        let m = MUA(geometry: .init(mesh: mesh), implantID: c.implants[0].id, state: .current)
        c.muas = [m]
        c.bars = [Bar(geometry: .init(mesh: mesh), muaIDs: [m.id], state: .current)]
        c.guides = c.implants.map { Guide(geometry: .init(mesh: mesh), implantIDs: [$0.id], state: .current) }
        return (try CaseStore(c), catalog)
    }

    func testChangingSizeAcrossConnectionsKeepsThePlan() throws {
        var (s, catalog) = try planned()
        let before = s.value, id = before.implants[0].id
        // Il MultiNeO 3,5 esiste solo CHC: senza consenso esplicito la connessione non cambia.
        XCTAssertThrowsError(try P.replaceArticle(id, with: "ABT-1920", catalog: catalog, store: &s)) {
            XCTAssertEqual($0 as? ImplantPlanningError, .connectionChangeNotConfirmed)
        }
        XCTAssertEqual(s.value, before)
        try P.replaceArticle(id, with: "ABT-1920", allowConnectionChange: true, catalog: catalog, store: &s)
        let i = s.value.implants[0]
        XCTAssertEqual(i.id, id)
        XCTAssertEqual(i.geometry.transform, pose)
        XCTAssertEqual([i.diameterMM, i.lengthMM], [3.5, 10])
        XCTAssertEqual(P.envelopeStatus(of: i, catalog: catalog), .current)
        XCTAssertEqual(s.value.implants[1], before.implants[1])
        XCTAssertEqual(s.value.muas[0].state, .needsRebuild)
        XCTAssertEqual(s.value.bars[0].state, .needsRebuild)
        XCTAssertEqual(s.value.guides.map(\.state), [.needsRebuild, .current])
        let reopened = try CaseJSON.decode(CaseJSON.encode(s.value))
        XCTAssertEqual(reopened, s.value)
        s.undo(); XCTAssertEqual(s.value, before)
        s.redo(); XCTAssertEqual(s.value, reopened)
    }
    func testSameConnectionNeedsNoConfirmation() throws {
        var (s, catalog) = try planned()
        try P.replaceArticle(s.value.implants[0].id, with: "ABT-1951", catalog: catalog, store: &s)
        XCTAssertEqual(s.value.implants[0].lengthMM, 11.5)
        XCTAssertThrowsError(try P.replaceArticle(s.value.implants[0].id, with: "NEO-140.943", allowConnectionChange: true, catalog: catalog, store: &s))
    }
    func testArticleCanBeAssignedToAnImplantWithoutOne() throws {
        var (s, catalog) = try planned()
        try s.edit { $0.implants[0].catalogSKU = nil }
        let id = s.value.implants[0].id
        XCTAssertThrowsError(try P.replaceArticle(id, with: "ABT-1930", catalog: catalog, store: &s))
        try P.replaceArticle(id, with: "ABT-1930", allowConnectionChange: true, catalog: catalog, store: &s)
        XCTAssertEqual(s.value.implants[0].geometry.transform, pose)
    }
    func testEnvelopeSavedWithOldCatalogDimensionsIsFlaggedAndRebuilt() throws {
        var (s, catalog) = try planned()
        let id = s.value.implants[0].id, correct = s.value.implants[0]
        try s.edit { $0.implants[0].geometry.mesh?.vertices[0].x += 0.02 }
        XCTAssertEqual(P.envelopeStatus(of: s.value.implants[0], catalog: catalog), .outdated)
        try P.rebuildEnvelope(id, catalog: catalog, store: &s)
        XCTAssertEqual(s.value.implants[0], correct)
        try s.edit { $0.implants[0].catalogSKU = "ignoto" }
        XCTAssertEqual(P.envelopeStatus(of: s.value.implants[0], catalog: catalog), .unknownArticle)
        XCTAssertThrowsError(try P.rebuildEnvelope(id, catalog: catalog, store: &s))
    }
    func testDependentsAreFollowedDownToTheBar() throws {
        let (s, _) = try planned()
        let c = s.value
        let all = ImplantDependents(of: [c.implants[0].id], in: c)
        XCTAssertEqual(all.muaIDs, [c.muas[0].id]); XCTAssertEqual(all.barIDs, [c.bars[0].id]); XCTAssertEqual(all.guideIDs, [c.guides[0].id])
        XCTAssertFalse(all.isEmpty)
        let second = ImplantDependents(of: [c.implants[1].id], in: c)
        XCTAssertEqual(second.muaIDs, []); XCTAssertEqual(second.barIDs, []); XCTAssertEqual(second.guideIDs, [c.guides[1].id])
    }

    // MARK: Scelta dell'articolo

    func testLinesListOnlyWhatCanBePlaced() throws {
        let catalog = try ImplantCatalog.bundled()
        let lines = ImplantArticles.lines(in: catalog)
        XCTAssertEqual(Set(lines).count, lines.count)
        XCTAssertTrue(lines.contains(.init(manufacturer: "Alpha-Bio Tec.", family: "MultiNeO", connection: "CS", surface: nil)))
        XCTAssertFalse(lines.contains { $0.family == "Helix GM" }, "Senza quote esterne non c'è involucro")
        XCTAssertEqual(lines.first, ImplantLine(try catalog.entry(sku: "ABT-1938")), "Ordine del catalogo")
    }
    func testSizesAreRealCombinationsOnly() throws {
        let catalog = try ImplantCatalog.bundled()
        let cs = ImplantLine(try catalog.entry(sku: "ABT-1930"))
        XCTAssertEqual(ImplantArticles.diameters(of: cs, in: catalog), [3.75, 4.2, 5])
        XCTAssertEqual(ImplantArticles.lengths(of: cs, diameterMM: 5, in: catalog), [8, 10, 11.5, 13])
        XCTAssertEqual(ImplantArticles.articles(of: cs, diameterMM: 5, lengthMM: 13, in: catalog).map(\.sku), ["ABT-1953"])
        XCTAssertTrue(ImplantArticles.articles(of: cs, diameterMM: 5, lengthMM: 16, in: catalog).isEmpty)
        XCTAssertTrue(ImplantArticles.lengths(of: cs, diameterMM: 3.5, in: catalog).isEmpty)
    }
}
