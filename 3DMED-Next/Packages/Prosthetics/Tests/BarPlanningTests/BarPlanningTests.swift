import XCTest
import Core
@testable import Prosthetics

final class BarPlanningTests: XCTestCase {
    private func tetra(_ x: Double = 0, _ y: Double = 0, _ z: Double = 0, size: Double = 0.1) -> Mesh {
        Mesh(vertices:[.init(x,y,z),.init(x+size,y,z),.init(x,y+size,z),.init(x,y,z+size)],
             triangles:[.init(0,2,1),.init(0,1,3),.init(1,2,3),.init(2,0,3)])
    }
    private func fixture() throws -> (CaseStore,[BarPlanning.Platform],BarPlanning.Design) {
        var c=Case()
        let points=[LPSPoint(0,0,0),.init(10,-2,0),.init(20,-2,0),.init(30,0,0)]
        var frames:[BarPlanning.Platform]=[]
        for (i,p) in points.enumerated() {
            let implant=Implant(diameterMM:4,lengthMM:10)
            c.implants.append(implant)
            let mua=MUA(geometry:.init(mesh:tetra(),transform:.init(translation:p)),implantID:implant.id,state:.current)
            c.muas.append(mua)
            frames.append(.init(mua:mua,centerLocal:.init(0,0,3),coronalLocal:.init(0,Double(i)*0.04,1)))
        }
        let d=BarPlanning.Design(muaIDs:c.muas.map(\.id),spanWaypoints:[[],[],[]],profile:.round(diameterMM:2))
        return (try CaseStore(c),frames,d)
    }
    func testProfilesAndExactPlatformContact() throws {
        let (store,frames,base)=try fixture()
        for profile in [BarPlanning.Profile.round(diameterMM:2),.oval(widthMM:3,heightMM:2),.rectangular(widthMM:3,heightMM:2)] {
            var d=base; d.profile=profile; d.firstExtensionMM=2; d.lastExtensionMM=4
            d.spanWaypoints[1]=[.init(15,-3,3)]
            let result=try BarPlanning.preview(in:store.value,design:d,platforms:frames)
            let mesh=try XCTUnwrap(result.bar.geometry.mesh)
            XCTAssertTrue(BarPlanning.closed(mesh))
            XCTAssertEqual(result.bar.geometry.transform,.identity)
            for f in frames {
                let p=f.mua.geometry.transform.applying(to:f.centerLocal)
                XCTAssertTrue(mesh.vertices.contains(p))
            }
            XCTAssertEqual(result.boneStatus,.indeterminate)
            XCTAssertEqual(result.bar.muaIDs,base.muaIDs)
        }
    }
    func testTransactionInvalidationAndUndo() throws {
        var (store,frames,d)=try fixture()
        let result=try BarPlanning.rebuild(in:&store,design:d,platforms:frames)
        XCTAssertEqual(store.value.bars.first?.state,.current)
        _=try store.exportMesh(for:result.bar.id)
        try store.edit { $0.muas[0].geometry.transform.translation.x += 1 }
        XCTAssertEqual(store.value.bars.first?.state,.needsRebuild)
        XCTAssertThrowsError(try store.exportMesh(for:result.bar.id))
        XCTAssertThrowsError(try BarPlanning.rebuild(in:&store,id:result.bar.id,design:d,platforms:frames))
        store.undo()
        XCTAssertEqual(store.value.bars.first?.state,.current)
        try store.edit { $0.muas.removeFirst() }
        XCTAssertEqual(store.value.bars.first?.state,.needsRebuild)
        XCTAssertNotNil(store.value.bars.first?.geometry.mesh)
        XCTAssertThrowsError(try BarPlanning.preview(in:store.value,design:d,platforms:frames))
    }
    func testBoneCollisionAndMissingBone() throws {
        let (store,frames,d)=try fixture()
        let result=try BarPlanning.preview(in:store.value,design:d,platforms:frames)
        let mesh=try XCTUnwrap(result.bar.geometry.mesh)
        var c=store.value
        let bone=SegmentedStructure(geometry:.init(mesh:tetra(size:0.1),
            transform:.init(translation:.init(5,-1,4))),label:.bone)
        c.segmentedStructures=[bone]
        XCTAssertEqual(BarPlanning.boneStatus(mesh,in:c),.collision([bone.id]))
        c.segmentedStructures[0].geometry.transform.translation.z=100
        XCTAssertEqual(BarPlanning.boneStatus(mesh,in:c),.noIntersectionDetected)
        c.segmentedStructures[0].geometry.mesh=nil
        XCTAssertEqual(BarPlanning.boneStatus(mesh,in:c),.indeterminate)
    }
    func testRejectMissingAndInvalidDesign() throws {
        let (store,frames,base)=try fixture()
        XCTAssertThrowsError(try BarPlanning.preview(in:store.value,design:base,platforms:Array(frames.dropLast())))
        var d=base; d.firstExtensionMM = -1
        XCTAssertThrowsError(try BarPlanning.preview(in:store.value,design:d,platforms:frames))
    }
}
