import XCTest
import Core
@testable import Registration

/// Proposal → confirmation → undo on the shared CaseStore. Replaces the former four-vertex fixture,
/// which had fewer constraints than degrees of freedom and is now rightly refused.
final class PreviewTests: XCTestCase {
    static let scanMesh=SyntheticArch().mesh(above:0.5,rings:10,sectors:14)
    static let targetMesh=SyntheticArch().mesh()
    private let known=RigidTransform(axis:.init(0,1,0.3),degrees:12,translation:.init(5,6,7))
    private var options: RegistrationOptions { var o=RegistrationOptions(); o.sampleLimit=500; o.restarts=2; return o }
    private var marks: [LPSPoint] { [0.03,0.3,0.6,0.97].map { Self.scanMesh.vertices[Int($0*Double(Self.scanMesh.vertices.count))] } }

    private func prepare(_ store: CaseStore,_ scan: Scan,_ anchor: RegistrationAnchor, pose: RigidTransform) throws -> RegistrationPreview {
        try .prepare(store:store,scan:scan,anchor:anchor,sourceLandmarks:marks,
                     targetLandmarksLPS:marks.map { pose.applying(to:$0)+LPSPoint(0.3,-0.2,0.2) },
                     vertices:Set(Self.scanMesh.vertices.indices),options:options)
    }
    private func toothStore() throws -> (CaseStore,SegmentedStructure) {
        let tooth=SegmentedStructure(geometry:.init(mesh:Self.targetMesh,transform:known),label:.tooth)
        var c=Core.Case(); c.volume=Volume(); c.segmentedStructures=[tooth]
        return (try CaseStore(c),tooth)
    }
    func testConfirmWritesPoseAndRecordInOneUndoableStep() throws {
        var (store,tooth)=try toothStore()
        let scan=Scan(geometry:.init(mesh:Self.scanMesh),kind:.intraoral), before=store.value
        let preview=try prepare(store,scan,.surface(tooth.id),pose:known)
        XCTAssertEqual(store.value,before,"l'anteprima non scrive nulla")
        try preview.confirm(in:&store)
        let saved=try XCTUnwrap(store.value.scans.first)
        XCTAssertEqual(saved.geometry.mesh,Self.scanMesh,"la mesh originale non cambia")
        XCTAssertLessThan(poseError(saved.geometry.transform,known,on:Self.scanMesh),0.1,"limite: le due mesh hanno faccette diverse, freccia di circa 0,08 mm")
        let record=try XCTUnwrap(store.value.scanRegistrations?.first)
        XCTAssertEqual(record.target,.surface); XCTAssertEqual(record.targetID,tooth.id); XCTAssertLessThan(record.rmsMM,0.05)
        XCTAssertTrue(store.value.isRegistered(scanID:scan.id))
        XCTAssertEqual(try CaseJSON.decode(CaseJSON.encode(store.value)),store.value)
        XCTAssertThrowsError(try preview.confirm(in:&store)) { XCTAssertEqual($0 as? RegistrationFailure,.stalePreview) }
        let after=store.value
        store.undo(); XCTAssertEqual(store.value,before); XCTAssertFalse(store.canUndo)
        store.redo(); XCTAssertEqual(store.value,after)
    }
    func testOnlyRelevantEditsDiscardTheProposal() throws {
        var (store,tooth)=try toothStore()
        let preview=try prepare(store,Scan(geometry:.init(mesh:Self.scanMesh)),.surface(tooth.id),pose:known)
        try store.edit { $0.name="Nome nuovo" }
        XCTAssertTrue(preview.isCurrent(in:store))
        try store.edit { $0.segmentedStructures[0].geometry.transform.translation.x += 1 }
        XCTAssertThrowsError(try preview.confirm(in:&store)) { XCTAssertEqual($0 as? RegistrationFailure,.stalePreview) }
    }
    func testScanToScanNeedsARegisteredReferenceAndFollowsItsInvalidation() throws {
        var (store,tooth)=try toothStore()
        let upper=Scan(geometry:.init(mesh:Self.scanMesh),name:"IOS",kind:.intraoral)
        try store.edit { $0.scans=[upper] }
        // Second scan of the same arch, exported in a different frame.
        let shift=RigidTransform(axis:.init(1,0,0),degrees:-20,translation:.init(-9,2,4))
        let second=Scan(geometry:.init(mesh:Self.scanMesh.moved(shift)),name:"Seconda IOS",kind:.intraoral)
        let pose=known.composed(with:shift.inverted)
        let points=marks.map { shift.applying(to:$0) }
        func link(_ s: CaseStore) throws -> RegistrationPreview {
            try .prepare(store:s,scan:second,anchor:.scan(upper.id),sourceLandmarks:points,
                         targetLandmarksLPS:points.map { pose.applying(to:$0)+LPSPoint(-0.2,0.2,0.3) },
                         vertices:Set(Self.scanMesh.vertices.indices),options:options)
        }
        XCTAssertThrowsError(try link(store)) { XCTAssertEqual($0 as? RegistrationFailure,.referenceNotRegistered) }
        try prepare(store,upper,.surface(tooth.id),pose:known).confirm(in:&store)
        try link(store).confirm(in:&store)
        let stored=try XCTUnwrap(store.value.scans.first { $0.id == second.id })
        XCTAssertLessThan(poseError(stored.geometry.transform,pose,on:stored.geometry.mesh!),0.1)
        XCTAssertTrue(store.value.isRegistered(scanID:second.id))
        try store.edit { $0.scans[0].geometry.transform.translation.z += 0.5 }
        XCTAssertFalse(store.value.isRegistered(scanID:second.id))
        XCTAssertThrowsError(try store.exportMesh(for:second.id))
    }
    func testDentalProposalFollowsItsScan() throws {
        var (store,tooth)=try toothStore()
        let ios=Scan(geometry:.init(mesh:Self.scanMesh),kind:.intraoral)
        let wax=Scan(geometry:.init(mesh:Self.scanMesh),kind:.dentalProposal,referenceScanID:ios.id)
        try store.edit { $0.scans=[ios,wax] }
        try prepare(store,ios,.surface(tooth.id),pose:known).confirm(in:&store)
        XCTAssertEqual(store.value.scans[0].geometry.transform,store.value.scans[1].geometry.transform)
        XCTAssertNoThrow(try store.exportMesh(for:wax.id))
    }
    func testUnreliableFitCannotBeConfirmed() throws {
        // One flat patch: an excellent residual with three free motions.
        let flat=Mesh(vertices:(0..<100).map { .init(Double($0%10),Double($0/10),0) },
                      triangles:(0..<81).flatMap { k -> [Triangle] in let p=k/9*10+k%9; return [.init(p,p+1,p+10),.init(p+1,p+11,p+10)] })
        var c=Core.Case(); c.volume=Volume(); c.segmentedStructures=[.init(geometry:.init(mesh:flat),label:.tooth)]
        var store=try CaseStore(c)
        let preview=try RegistrationPreview.prepare(store:store,scan:.init(geometry:.init(mesh:flat)),anchor:.surface(c.segmentedStructures[0].id),
            sourceLandmarks:[.zero,.init(9,0,0),.init(0,9,0)],targetLandmarksLPS:[.zero,.init(9,0,0),.init(0,9,0)],
            vertices:Set(flat.vertices.indices),options:options)
        XCTAssertLessThan(preview.report.overlapDistribution.maxMM,1e-6)
        XCTAssertThrowsError(try preview.confirm(in:&store)) { XCTAssertEqual($0 as? RegistrationFailure,.unreliable) }
        XCTAssertTrue(store.value.scans.isEmpty)
    }
    func testPreviewNeedsAVolume() throws {
        XCTAssertThrowsError(try prepare(CaseStore(),Scan(geometry:.init(mesh:Self.scanMesh)),.volume(ArchSampler(arch:.init())),pose:known)) {
            XCTAssertEqual($0 as? RegistrationFailure,.missingVolume)
        }
    }
}
