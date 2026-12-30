import XCTest
import Core

final class CaseTests: XCTestCase {
    private func fixture() -> Case {
        let mesh = Mesh(vertices: [.zero, .init(1,0,0), .init(0,1,0)], triangles: [.init(0,1,2)])
        let i = Implant(geometry: .init(mesh: mesh), diameterMM: 4, lengthMM: 10)
        let m = MUA(geometry: .init(mesh: mesh), implantID: i.id, state: .current)
        let b = Bar(geometry: .init(mesh: mesh), muaIDs: [m.id], state: .current)
        let g = Guide(geometry: .init(mesh: mesh), implantIDs: [i.id], state: .current)
        var c = Case(); c.volume = Volume(); c.implants = [i]; c.muas = [m]; c.bars = [b]; c.guides = [g]; return c
    }
    func testSaveLoadAndStableIDs() throws {
        let c = fixture(); let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try CaseJSON.save(c, to: url); XCTAssertEqual(try CaseJSON.load(from: url), c)
    }
    func testSchemaRejected() throws {
        let data = Data("{\"schemaVersion\":999}".utf8)
        XCTAssertThrowsError(try CaseJSON.decode(data)) { XCTAssertEqual($0 as? CaseError, .unsupportedVersion(999)) }
    }
    func testImplantInvalidatesAllDescendantsAndBlocksExport() throws {
        let c = fixture(); var s = try CaseStore(c)
        try s.edit { $0.implants[0].lengthMM = 12 }
        XCTAssertEqual(s.value.muas[0].state, .needsRebuild); XCTAssertEqual(s.value.bars[0].state, .needsRebuild); XCTAssertEqual(s.value.guides[0].state, .needsRebuild)
        for id in [c.muas[0].id, c.bars[0].id, c.guides[0].id] { XCTAssertThrowsError(try s.exportMesh(for: id)) }
        XCTAssertNoThrow(try s.exportMesh(for: c.implants[0].id))
    }
    func testMUAOnlyInvalidatesBar() throws {
        var s = try CaseStore(fixture()); try s.edit { $0.muas[0].geometry.transform.translation.x = 2 }
        XCTAssertEqual(s.value.bars[0].state, .needsRebuild); XCTAssertEqual(s.value.guides[0].state, .current)
    }
    func testDeletionInvalidatesReferences() throws {
        var s = try CaseStore(fixture()); try s.edit { $0.implants.removeAll() }
        XCTAssertEqual(s.value.muas[0].state, .needsRebuild); XCTAssertEqual(s.value.bars[0].state, .needsRebuild); XCTAssertEqual(s.value.guides[0].state, .needsRebuild)
        XCTAssertNoThrow(try s.value.validate())
    }
    func testUndoRedoRestoresEntireTransaction() throws {
        let c = fixture(); var s = try CaseStore(c); try s.edit { $0.implants[0].lengthMM = 11 }; let edited = s.value
        s.undo(); XCTAssertEqual(s.value, c); XCTAssertFalse(s.canUndo); XCTAssertTrue(s.canRedo)
        s.redo(); XCTAssertEqual(s.value, edited); s.undo(); try s.edit { $0.name = "Altro" }; XCTAssertFalse(s.canRedo)
    }
    func testInvalidEditIsAtomic() throws {
        let c = fixture(); var s = try CaseStore(c); XCTAssertThrowsError(try s.edit { $0.implants[0].lengthMM = -1 })
        XCTAssertEqual(s.value, c); XCTAssertFalse(s.canUndo)
    }
    func testExportTransformsToLPS() throws {
        var c = fixture(); c.implants[0].geometry.transform.translation = .init(5, 6, 7)
        XCTAssertEqual(try CaseStore(c).exportMesh(for: c.implants[0].id).vertices[0], .init(5,6,7))
    }
    func testRebuildInOrder() throws {
        var s = try CaseStore(fixture()); try s.edit { $0.implants[0].diameterMM = 5 }
        try s.edit { $0.muas[0].state = .current }; XCTAssertEqual(s.value.bars[0].state, .needsRebuild)
        try s.edit { $0.bars[0].state = .current }; XCTAssertNoThrow(try s.exportMesh(for: s.value.bars[0].id))
    }
}
