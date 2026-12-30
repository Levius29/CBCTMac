import XCTest
import Core
@testable import Guide

final class GuideTests: XCTestCase {
    private func fixture(tilted: Bool = false) throws -> (CaseStore,GuideAlignment,GuideParameters) {
        // Only IOS contains a support surface. CBCT is merely the reference.
        let mesh=Mesh(vertices:[.init(-5,-5,0),.init(5,-5,0),.init(5,5,0),.init(-5,5,0)],
                      triangles:[Triangle(0,1,2),Triangle(0,2,3)])
        let scan=Scan(geometry:Object3D(mesh:mesh))
        let angle=tilted ? 5*Double.pi/6 : Double.pi
        let implant=Implant(geometry:Object3D(transform:RigidTransform(translation:.init(0,0,-2),
            qy:sin(angle/2),qw:cos(angle/2))),diameterMM:4,lengthMM:10)
        var c=Case();c.volume=Volume();c.scans=[scan];c.implants=[implant]
        let store=try CaseStore(c), confirmation=try GuideAlignment.confirm(in:store,scanID:scan.id)
        let sleeve=SleeveDimensions(implantID:implant.id,diameterMM:3.2,heightMM:3,
             offsetMM:tilted ? 4.8 : 3.2,drillPassageDiameterMM:1.2,wallMM:1,seatThicknessMM:1)
        let parameters=GuideParameters(supportFaces:[0,1],insertionDirection:.init(0,0,1),
            thicknessMM:2.6,clearanceMM:0.2,blockoutMM:0,resolutionMM:0.16,sleeves:[sleeve])
        return (store,confirmation,parameters)
    }
    func testAxisAndDepthVerticalAndTilted() throws {
        for tilted in [false,true] {
            var (store,confirmation,parameters)=try fixture(tilted:tilted)
            let build=try GuideBuilder.rebuild(in:&store,alignment:confirmation,parameters:parameters)
            let s=try XCTUnwrap(build.sleeves.first), implant=store.value.implants[0]
            let platform=implant.geometry.transform.translation
            let apex=implant.geometry.transform.applying(to:LPSPoint(0,0,1))
            XCTAssertEqual(s.axisTowardCoronal.x,platform.x-apex.x,accuracy:1e-9)
            XCTAssertEqual(s.axisTowardCoronal.y,platform.y-apex.y,accuracy:1e-9)
            XCTAssertEqual(s.axisTowardCoronal.z,platform.z-apex.z,accuracy:1e-9)
            for (a,b,axis) in [(s.apicalFaceLPS.x,platform.x,s.axisTowardCoronal.x),
                                (s.apicalFaceLPS.y,platform.y,s.axisTowardCoronal.y),
                                (s.apicalFaceLPS.z,platform.z,s.axisTowardCoronal.z)] {
                XCTAssertEqual(a-b,axis*parameters.sleeves[0].offsetMM,accuracy:1e-9)
            }
            for (a,b,axis) in [(s.coronalFaceLPS.x,s.apicalFaceLPS.x,s.axisTowardCoronal.x),
                                (s.coronalFaceLPS.y,s.apicalFaceLPS.y,s.axisTowardCoronal.y),
                                (s.coronalFaceLPS.z,s.apicalFaceLPS.z,s.axisTowardCoronal.z)] {
                XCTAssertEqual(a-b,axis*parameters.sleeves[0].heightMM,accuracy:1e-9)
            }
            // Rebuild also checks the actual sampled seat, shoulder and bore before commit.
            let mesh=try store.exportMesh(for:build.guideID)
            try GuideTopology.validate(mesh)
            let data=try GuideBuilder.experimentalSTL(in:store,build:build,alignment:confirmation,parameters:parameters)
            let stl=try XCTUnwrap(String(data:data,encoding:.utf8))
            XCTAssertEqual(stl.components(separatedBy:"facet normal").count-1,mesh.triangles.count)
            XCTAssertEqual(stl.components(separatedBy:"vertex ").count-1,mesh.triangles.count*3)
        }
    }
    func testFailClosedAfterChangeAndWithoutConfirmation() throws {
        var (store,confirmation,parameters)=try fixture()
        XCTAssertThrowsError(try GuideBuilder.rebuild(in:&store,alignment:nil,parameters:parameters))
        let build=try GuideBuilder.rebuild(in:&store,alignment:confirmation,parameters:parameters)
        XCTAssertThrowsError(try GuideBuilder.experimentalSTL(in:store,build:build,alignment:nil,parameters:parameters))
        try store.edit { $0.scans[0].geometry.transform.translation.x += 1 }
        XCTAssertThrowsError(try GuideBuilder.experimentalSTL(in:store,build:build,alignment:confirmation,parameters:parameters))
        store.undo()
        try store.edit { $0.implants[0].lengthMM += 1 }
        XCTAssertEqual(store.value.guides[0].state,.needsRebuild)
        XCTAssertThrowsError(try GuideBuilder.experimentalSTL(in:store,build:build,alignment:confirmation,parameters:parameters))
        store.undo()
        try GuideBuilder.invalidate(in:&store,guideID:build.guideID)
        XCTAssertThrowsError(try GuideBuilder.experimentalSTL(in:store,build:build,alignment:confirmation,parameters:parameters))
    }
    func testPreviewDoesNotPublishOrExport() throws {
        let (store,alignment,parameters)=try fixture()
        let original=store.value
        let result=try GuideBuilder.preview(in:original,alignment:alignment,parameters:parameters)
        XCTAssertEqual(store.value,original)
        XCTAssertTrue(store.value.guides.isEmpty)
        let mesh=try XCTUnwrap(result.geometry.mesh)
        try GuideTopology.validate(mesh)
        XCTAssertThrowsError(try store.exportMesh(for:result.geometry.id))
        XCTAssertThrowsError(try GuideBuilder.preview(in:original,alignment:nil,parameters:parameters))
    }
    func testRejectOpenSurface() {
        let m=Mesh(vertices:[.init(0,0,0),.init(1,0,0),.init(0,1,0)],triangles:[Triangle(0,1,2)])
        XCTAssertThrowsError(try GuideTopology.validate(m))
    }
}
