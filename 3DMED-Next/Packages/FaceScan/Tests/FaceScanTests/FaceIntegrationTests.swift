import Foundation
import XCTest
import Core
@testable import FaceScan

final class FaceIntegrationTests: XCTestCase {
    let points=[LPSPoint(0,0,0),LPSPoint(10,0,0),LPSPoint(0,12,0),LPSPoint(2,3,7)]
    func testRegistrationProvenanceProposalAndInvalidation() throws {
        let mesh=Mesh(vertices:points,triangles:[Triangle(0,1,2),Triangle(0,2,3)])
        let face=Scan(geometry:Object3D(mesh:mesh),name:"Face",kind:.facial)
        let ios=Scan(geometry:Object3D(mesh:mesh),name:"IOS",kind:.intraoral)
        let wax=Scan(geometry:Object3D(mesh:mesh),name:"Wax-up",kind:.dentalProposal,referenceScanID:ios.id)
        let volume=Volume()
        var c=Case();c.volume=volume;c.scans=[face,ios,wax]
        var store=try CaseStore(c)
        XCTAssertThrowsError(try store.exportMesh(for:face.id))
        XCTAssertThrowsError(try store.exportMesh(for:wax.id))
        let oral=RigidTransform(translation:.init(5,6,7),qz:sin(0.1),qw:cos(0.1))
        let facial=RigidTransform(translation:.init(3,-1,2))
        let proposal=try FaceRegistration.propose(face:face,intraoral:ios,volume:volume,
            intraoralToLPS:points.map { LandmarkPair(source:$0,target:oral.applying(to:$0)) },
            faceToIntraoral:points.map { LandmarkPair(source:$0,target:facial.applying(to:$0)) })
        try proposal.apply(to:&store,maximumResidualMM:1e-8)
        let accepted=store.value
        XCTAssertEqual(accepted.faceAlignment?.faceID,face.id)
        XCTAssertEqual(accepted.faceAlignment?.intraoralID,ios.id)
        XCTAssertEqual(accepted.faceAlignment?.volumeID,volume.id)
        XCTAssertEqual(accepted.scans[1].geometry.transform,accepted.scans[2].geometry.transform)
        let exported=try store.exportMesh(for:wax.id)
        XCTAssertEqual(exported.vertices[0].x,5,accuracy:1e-8)
        XCTAssertEqual(try CaseJSON.decode(CaseJSON.encode(accepted)),accepted)
        try store.edit{$0.scans[1].name="Edited IOS"}
        XCTAssertNil(store.value.faceAlignment)
        XCTAssertThrowsError(try store.exportMesh(for:wax.id))
        store.undo();XCTAssertEqual(store.value,accepted)
        store.redo();XCTAssertNil(store.value.faceAlignment)
        store.undo()
        try store.edit{$0.volume=Volume()}
        XCTAssertNil(store.value.faceAlignment)
        XCTAssertThrowsError(try store.exportMesh(for:face.id))
    }
    func testLegacySchemaOneUnchanged() throws {
        var c=Case();c.scans=[Scan(geometry:Object3D(mesh:Mesh(vertices:points,triangles:[Triangle(0,1,2)])))]
        let data=try CaseJSON.encode(c)
        let value=try CaseJSON.decode(data)
        XCTAssertNil(value.faceAlignment)
        XCTAssertNil(value.scans[0].kind)
        XCTAssertNil(value.scans[0].referenceScanID)
        XCTAssertEqual(value,c)
        XCTAssertNoThrow(try CaseStore(value).exportMesh(for:c.scans[0].id))
    }
    func testDentalOBJAndSTL() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:dir)}
        let obj=dir.appendingPathComponent("ios.obj")
        try "v 0 0 0\nv 1 0 0\nv 0 1 0\nf -3 -2 -1\n".write(to:obj,atomically:true,encoding:.utf8)
        let o=try DentalMeshImport.load(obj,millimetresPerUnit:10)
        XCTAssertEqual(o.vertices[1],LPSPoint(10,0,0))
        let stl=dir.appendingPathComponent("wax.stl")
        try "solid test\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\nendloop\nendfacet\nendsolid test\n".write(to:stl,atomically:true,encoding:.utf8)
        XCTAssertEqual(try DentalMeshImport.load(stl,millimetresPerUnit:10),o)
        var bytes=Data(repeating:0,count:80)
        func word(_ v:UInt32) {var x=v.littleEndian;withUnsafeBytes(of:&x){bytes.append(contentsOf:$0)}}
        word(1);for x in [Float](arrayLiteral:0,0,1,0,0,0,1,0,0,0,1,0) {word(x.bitPattern)}
        bytes.append(contentsOf:[0,0]);try bytes.write(to:stl)
        XCTAssertEqual(try DentalMeshImport.load(stl,millimetresPerUnit:10),o)
        XCTAssertThrowsError(try DentalMeshImport.load(stl,millimetresPerUnit:0))
    }
}
