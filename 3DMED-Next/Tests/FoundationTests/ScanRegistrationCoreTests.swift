import XCTest
import Core

/// Registrazioni confermate nel caso: persistenza, invalidazione transitiva, blocco export.
final class ScanRegistrationCoreTests: XCTestCase {
    private let mesh = Mesh(vertices: [.zero, .init(1,0,0), .init(0,1,0)], triangles: [.init(0,1,2)])

    /// Upper IOS registered on the CBCT, bite scan registered on the upper IOS, one wax-up.
    private func fixture() throws -> (store: CaseStore, ios: UUID, bite: UUID, wax: UUID, guide: UUID) {
        var c = Case(); let volume = Volume(); c.volume = volume
        let ios = Scan(geometry: .init(mesh: mesh), name: "Superiore", kind: .intraoral)
        let bite = Scan(geometry: .init(mesh: mesh), name: "Morso", kind: .intraoral)
        let wax = Scan(geometry: .init(mesh: mesh), name: "Ceratura", kind: .dentalProposal, referenceScanID: ios.id)
        let implant = Implant(geometry: .init(mesh: mesh), diameterMM: 4, lengthMM: 10)
        let guide = Guide(geometry: .init(mesh: mesh), implantIDs: [implant.id], state: .current)
        c.scans = [ios, bite, wax]; c.implants = [implant]; c.guides = [guide]
        c.scanRegistrations = [record(ios.id, volume.id), record(bite.id, volume.id, on: ios.id)]
        return (try CaseStore(c), ios.id, bite.id, wax.id, guide.id)
    }
    private func record(_ scan: UUID, _ volume: UUID, on reference: UUID? = nil, rms: Double = 0.1) -> ScanRegistration {
        ScanRegistration(scanID: scan, volumeID: volume, target: reference == nil ? .volume : .scan, targetID: reference,
                         rmsMM: rms, medianMM: 0.08, p95MM: 0.2, maxMM: 0.4, overlap: 0.9, sampleCount: 1200, uncertaintyMM: 0.3)
    }
    private func states(_ s: CaseStore) -> [UUID: BuildState] {
        Dictionary(uniqueKeysWithValues: (s.value.scanRegistrations ?? []).map { ($0.scanID, $0.state) })
    }

    func testRegistrationSurvivesSaveAndReopen() throws {
        let f = try fixture()
        let reopened = try CaseJSON.decode(CaseJSON.encode(f.store.value))
        XCTAssertEqual(reopened, f.store.value)
        XCTAssertTrue(reopened.isRegistered(scanID: f.ios))
    }
    func testCaseWithoutRegistrationsKeepsItsJSONShape() throws {
        var c = Case(); c.scans = [Scan(geometry: .init(mesh: mesh))]
        let json = String(decoding: try CaseJSON.encode(c), as: UTF8.self)
        XCTAssertFalse(json.contains("scanRegistrations"))
        XCTAssertNil(try CaseJSON.decode(Data(json.utf8)).scanRegistrations)
        // A legacy scan without a role was exportable before this field existed.
        XCTAssertNoThrow(try CaseStore(c).exportMesh(for: c.scans[0].id))
    }
    func testMovingTheReferenceMarksEveryDependentStale() throws {
        var f = try fixture()
        try f.store.edit { $0.scans[0].geometry.transform.translation.x = 3 }
        XCTAssertEqual(states(f.store), [f.ios: .needsRebuild, f.bite: .needsRebuild])
        XCTAssertEqual(f.store.value.guides[0].state, .needsRebuild)
        for id in [f.ios, f.bite, f.wax] { XCTAssertThrowsError(try f.store.exportMesh(for: id)) }
    }
    func testMovingTheDependentLeavesTheReferenceCurrent() throws {
        var f = try fixture()
        try f.store.edit { $0.scans[1].geometry.transform.translation.x = 3 }
        XCTAssertEqual(states(f.store), [f.ios: .current, f.bite: .needsRebuild])
    }
    func testVolumeChangeMarksEveryRegistrationStale() throws {
        var f = try fixture()
        try f.store.edit { $0.volume = Volume() }
        XCTAssertEqual(states(f.store), [f.ios: .needsRebuild, f.bite: .needsRebuild])
    }
    func testChangedTargetSurfaceMarksRegistrationStale() throws {
        var f = try fixture()
        let tooth = SegmentedStructure(geometry: .init(mesh: mesh), label: .tooth), volume = try XCTUnwrap(f.store.value.volume)
        try f.store.edit {
            $0.segmentedStructures = [tooth]
            $0.scanRegistrations = [ScanRegistration(scanID: f.ios, volumeID: volume.id, target: .surface, targetID: tooth.id,
                rmsMM: 0.1, medianMM: 0.1, p95MM: 0.2, maxMM: 0.3, overlap: 1, sampleCount: 100, uncertaintyMM: 0.3)]
        }
        XCTAssertEqual(states(f.store), [f.ios: .current])
        try f.store.edit { $0.segmentedStructures.removeAll() }
        XCTAssertEqual(states(f.store), [f.ios: .needsRebuild])
    }
    func testRenamingDoesNotInvalidate() throws {
        var f = try fixture()
        try f.store.edit { $0.name = "Altro"; $0.scans[0].name = "Arcata superiore" }
        XCTAssertEqual(states(f.store), [f.ios: .current, f.bite: .current])
        XCTAssertEqual(f.store.value.guides[0].state, .current)
    }
    func testUndoRestoresTheConfirmedRegistration() throws {
        var f = try fixture(); let before = f.store.value
        try f.store.edit { $0.scans[0].geometry.transform.translation.x = 3 }
        let after = f.store.value
        f.store.undo(); XCTAssertEqual(f.store.value, before); XCTAssertNoThrow(try f.store.exportMesh(for: f.ios))
        f.store.redo(); XCTAssertEqual(f.store.value, after)
    }
    func testNewConfirmationInTheSameEditIsCurrentAndInvalidatesOnlyDependents() throws {
        var f = try fixture(); let volume = try XCTUnwrap(f.store.value.volume)
        try f.store.edit {
            $0.scans[0].geometry.transform.translation.x = 1
            $0.scans[2].geometry.transform.translation.x = 1
            $0.scanRegistrations?.removeAll { $0.scanID == f.ios }
            $0.scanRegistrations?.append(record(f.ios, volume.id, rms: 0.05))
        }
        XCTAssertEqual(states(f.store), [f.ios: .current, f.bite: .needsRebuild])
        XCTAssertEqual(f.store.value.guides[0].state, .needsRebuild)
        XCTAssertNoThrow(try f.store.exportMesh(for: f.ios))
        XCTAssertNoThrow(try f.store.exportMesh(for: f.wax), "la ceratura segue la posa della IOS registrata")
    }
    func testDeletingTheReferenceKeepsAStaleRecord() throws {
        var f = try fixture()
        try f.store.edit { c in c.scans.removeAll { $0.id == f.ios || $0.referenceScanID == f.ios } }
        XCTAssertEqual(states(f.store), [f.bite: .needsRebuild], "il record della scansione eliminata non resta orfano")
        XCTAssertNoThrow(try CaseJSON.decode(CaseJSON.encode(f.store.value)))
    }
    func testInvalidRecordsAreRejected() throws {
        let f = try fixture(); let volume = try XCTUnwrap(f.store.value.volume)
        func rejects(_ records: [ScanRegistration], _ why: String) {
            var c = f.store.value; c.scanRegistrations = records
            XCTAssertThrowsError(try c.validate(), why)
        }
        rejects([record(f.ios, volume.id), record(f.ios, volume.id)], "due registrazioni per la stessa scansione")
        rejects([record(f.ios, UUID())], "volume diverso da quello del caso")
        rejects([record(f.ios, volume.id, on: f.ios)], "scansione riferita a se stessa")
        rejects([record(f.ios, volume.id, on: f.bite), record(f.bite, volume.id, on: f.ios)], "riferimento circolare")
        rejects([record(f.bite, volume.id, on: f.ios)], "riferimento non registrato")
        rejects([record(f.ios, volume.id, rms: .nan)], "residuo non finito")
        rejects([record(UUID(), volume.id)], "scansione inesistente")
    }
    func testDuplicatedScanIsRejectedWithoutTrapping() throws {
        var f = try fixture(); let before = f.store.value
        XCTAssertThrowsError(try f.store.edit { $0.scans.append($0.scans[0]) })
        XCTAssertEqual(f.store.value, before)
    }
    func testStaleRecordCannotBeRelabelledAndDoesNotKeepInvalidatingGuides() throws {
        var f = try fixture()
        try f.store.edit { $0.scans[0].geometry.transform.translation.x = 3 }
        try f.store.edit { $0.guides[0].state = .current }
        XCTAssertEqual(f.store.value.guides[0].state, .current)
        try f.store.edit { $0.scans[0].geometry.transform.translation.x = 0 }
        XCTAssertEqual(states(f.store)[f.ios], .needsRebuild, "tornare alla posa precedente a mano non equivale a confermarla")
    }
}
