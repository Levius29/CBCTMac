import XCTest
import Foundation
import Core
@testable import FaceScan

final class FaceCompletionTests: XCTestCase {
    private let cloud = [LPSPoint(0,0,0),LPSPoint(7,0,0),LPSPoint(0,9,0),
                         LPSPoint(0,0,11),LPSPoint(8,3,5),LPSPoint(-4,7,3)]
    func testICPRecoversRotationAndTranslation() throws {
        let t=RigidTransform(translation:.init(0.7,-0.4,0.3),qz:sin(0.04),qw:cos(0.04))
        var o=ICPOptions(); o.retainedFraction=1
        let fit=try FaceICP.refine(source:cloud,targetLPS:cloud.map { t.applying(to:$0) },initial:.identity,options:o)
        XCTAssertTrue(fit.converged)
        XCTAssertLessThan(fit.rmsMM,1e-8)
        XCTAssertEqual(fit.overlap,1)
        for x in cloud {
            let a=fit.transform.applying(to:x), b=t.applying(to:x)
            XCTAssertEqual(a.x,b.x,accuracy:1e-8)
            XCTAssertEqual(a.y,b.y,accuracy:1e-8)
            XCTAssertEqual(a.z,b.z,accuracy:1e-8)
        }
    }
    func testICPRejectsNoOverlapAndCollinearity() throws {
        XCTAssertThrowsError(try FaceICP.refine(source:cloud,targetLPS:cloud.map { LPSPoint($0.x+100,$0.y,$0.z) },initial:.identity))
        let line=(0..<4).map { LPSPoint(Double($0),0,0) }
        XCTAssertThrowsError(try FaceICP.refine(source:line,targetLPS:line,initial:.identity))
    }
    func testChainedICPUsesRefinedOralPose() throws {
        let mesh=Mesh(vertices:cloud,triangles:[Triangle(0,1,2)])
        let face=Scan(geometry:Object3D(mesh:mesh),name:"Face"), ios=Scan(geometry:Object3D(mesh:mesh),name:"IOS")
        let volume=Volume()
        let a=RigidTransform(translation:.init(8,-5,2),qz:sin(0.05),qw:cos(0.05))
        let b=RigidTransform(translation:.init(1,2,1),qx:sin(0.03),qw:cos(0.03))
        let cbct=cloud.map { a.applying(to:$0) }, oralFace=cloud.map { b.applying(to:$0) }
        let noisyAnchors=zip(cloud,cbct).map { x,y in LandmarkPair(source:x,target:LPSPoint(y.x+0.2,y.y,y.z)) }
        let facialAnchors=zip(cloud,oralFace).map { x,y in LandmarkPair(source:x,target:y) }
        var o=ICPOptions(); o.retainedFraction=1
        let fit=try FaceRegistration.proposeRefined(face:face,intraoral:ios,volume:volume,
            intraoralToLPS:noisyAnchors,faceToIntraoral:facialAnchors,oralRegion:cloud,volumeRegionLPS:cbct,
            faceRegion:cloud,oralFaceRegion:oralFace,options:o)
        var value=Case(); value.volume=volume; value.scans=[face,ios]
        var store=try CaseStore(value)
        XCTAssertThrowsError(try fit.apply(to:&store,maximumLandmarkResidualMM:0.01,maximumICPRMSMM:0.01))
        XCTAssertEqual(store.value,value)
        try fit.apply(to:&store,maximumLandmarkResidualMM:0.3,maximumICPRMSMM:0.01)
        let actual=store.value.scans[0].geometry.transform.applying(to:cloud[4])
        let expected=a.applying(to:b.applying(to:cloud[4]))
        XCTAssertEqual(actual.x,expected.x,accuracy:1e-7)
        XCTAssertEqual(actual.y,expected.y,accuracy:1e-7)
        XCTAssertEqual(actual.z,expected.z,accuracy:1e-7)
        store.undo(); XCTAssertEqual(store.value,value)
    }
    func testAssetRoundTripAndScenePayload() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let png=try XCTUnwrap(Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGO805PHwMDAxMDAwMDAAAAWoAHaRHXaBgAAAABJRU5ErkJggg=="))
        let mesh=Mesh(vertices:cloud,triangles:[Triangle(0,1,2),Triangle(0,2,3)])
        let face=TexturedFace(mesh:mesh,coordinates:[UV(0,0),UV(1,0),UV(0,1),UV(0.5,0.5)],
            uvTriangles:[Triangle(0,1,2),Triangle(3,2,1)],materialNames:["skin","skin"],textures:["skin":png])
        var store=try CaseStore()
        let id=try FaceAssetStore.insert(face,name:"Face",into:&store,directory:dir)
        try store.edit { $0.scans[0].geometry.transform=RigidTransform(translation:.init(5,6,7)) }
        let saved=try CaseJSON.decode(CaseJSON.encode(store.value))
        let scan=try XCTUnwrap(saved.scans.first)
        let asset=try FaceAssetStore.load(for:scan,from:dir)
        XCTAssertEqual(asset.scanID,id); XCTAssertEqual(asset.textures["skin"],png)
        let ios=Scan(geometry:Object3D(mesh:mesh),name:"IOS")
        let tooth=Tooth(geometry:Object3D(mesh:mesh,transform:.init(translation:.init(1,2,3))),fdi:11)
        var layers=FaceLayers(); try layers.setOpacity(0.2,for:.face)
        let scene=try FaceScenePreparation.prepare(asset:asset,face:scan,intraoral:ios,proposedTeeth:[tooth],layers:layers)
        XCTAssertEqual(scene.face.count,1)
        XCTAssertEqual(scene.face[0].triangleCorners[0].positionLPS,LPSPoint(5,6,7))
        XCTAssertEqual(scene.face[0].triangleCorners[3].uv,UV(0.5,0.5))
        XCTAssertEqual(scene.face[0].opacity,0.2)
        XCTAssertEqual(scene.proposedTeeth[0].transform,tooth.geometry.transform)
        XCTAssertEqual(scene.proposedTeeth[0].opacity,1)
        XCTAssertThrowsError(try FaceAssetStore.save(asset,to:dir))
        var wrong=scan; wrong.localAsset="../escape.faceasset"
        XCTAssertThrowsError(try FaceAssetStore.load(for:wrong,from:dir))
    }
}
