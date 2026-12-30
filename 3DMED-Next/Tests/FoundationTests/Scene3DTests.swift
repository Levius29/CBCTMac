#if os(macOS)
import XCTest
import Foundation
import Core
import Scene3D
import Metal
import simd

final class Scene3DTests:XCTestCase {
    private func renderer()throws->SceneRenderer {
        guard let d=MTLCreateSystemDefaultDevice() else{throw XCTSkip("Metal GPU unavailable")}
        return try SceneRenderer(device:d)
    }
    // A 10 mm thick bone slab along the anterior/posterior ray. No patient data.
    private func phantom(_ r:SceneRenderer,size:Int=64,extent:Double=40)throws {
        let d=MTLTextureDescriptor();d.textureType = .type3D;d.pixelFormat = .r16Float
        d.width=size;d.height=size;d.depth=size;d.storageMode=r.device.hasUnifiedMemory ? .shared:.managed;d.usage = .shaderRead
        let t=try XCTUnwrap(r.device.makeTexture(descriptor:d))
        let step=extent/Double(size)
        let half=extent/2
        var plane=[UInt16](repeating:0,count:size*size)
        for y in 0..<size {
            let mm = -half+(Double(y)+0.5)*step
            if abs(mm)<5 {for x in 0..<size {plane[y*size+x]=Float16(1).bitPattern}}
        }
        for z in 0..<size {
            plane.withUnsafeBytes{b in t.replace(region:MTLRegionMake3D(0,0,z,size,size,1),mipmapLevel:0,slice:0,withBytes:b.baseAddress!,bytesPerRow:size*2,bytesPerImage:size*size*2)}
        }
        try r.setVolume(.init(texture:t,corner:.init(-half,-half,-half),xCorner:.init(half,-half,-half),yCorner:.init(-half,half,-half),zCorner:.init(-half,-half,half),minimumSpacingMM:step))
        r.threshold=0.5;r.preset(.anterior)
    }
    private func implant(_ y:Double)->SceneItem {
        let v=[LPSPoint(-3,-1,-5),.init(3,-1,-5),.init(3,-1,5),.init(-3,-1,5),
               .init(-3,1,-5),.init(3,1,-5),.init(3,1,5),.init(-3,1,5)]
        let t=[Triangle(0,1,2),.init(0,2,3),.init(4,6,5),.init(4,7,6),.init(0,4,5),.init(0,5,1),
               .init(1,5,6),.init(1,6,2),.init(2,6,7),.init(2,7,3),.init(3,7,4),.init(3,4,0)]
        return SceneItem(.init(mesh:.init(vertices:v,triangles:t),transform:.init(translation:.init(0,y,0))),color:.init(1,0,0,1))
    }
    private func center(_ r:SceneRenderer)throws->SceneHit? {
        try r.render(width:129,height:129);return try r.pick(x:64,y:64)
    }
    private func pixel(_ r:SceneRenderer)throws->UInt32 {try XCTUnwrap(r.pixelBGRA(x:64,y:64))}
    func testFrontInsideBehindOpaqueAndTransparent()throws {
        let r=try renderer();try phantom(r)
        for y in [-12.0,0,12] {
            let m=implant(y);try r.setItems([m]);r.opacity=1
            let hit=try XCTUnwrap(center(r));let opaque=try pixel(r)
            if y<0 {XCTAssertEqual(hit.id,m.geometry.id);XCTAssertEqual(hit.point.y,y-1,accuracy:0.01)}
            else {XCTAssertNil(hit.id);XCTAssertEqual(hit.point.y,-5,accuracy:0.7)}
            r.opacity=0
            let transparent=try XCTUnwrap(center(r))
            XCTAssertEqual(transparent.id,m.geometry.id);XCTAssertEqual(transparent.point.y,y-1,accuracy:0.01)
            let clear=try pixel(r)
            if y>=0 {XCTAssertNotEqual(opaque,clear)}else{XCTAssertEqual(opaque,clear)}
            r.opacity=0.2
            XCTAssertEqual(try center(r)?.id,m.geometry.id)
            if y>=0 {XCTAssertNotEqual(try pixel(r),clear)}
        }
    }
    func testClipAndSelectionAndMeshDepth()throws {
        let r=try renderer();try phantom(r)
        let back=implant(12),front=implant(8)
        try r.setItems([back,front]);r.opacity=1
        XCTAssertNil(try center(r)?.id)
        r.clip = .init(point:.init(0,6,0),normal:.init(0,1,0))
        XCTAssertEqual(try center(r)?.id,front.geometry.id)
        let normal=try pixel(r);r.selected=front.geometry.id
        XCTAssertEqual(try center(r)?.id,front.geometry.id)
        XCTAssertNotEqual(normal,try pixel(r))
        r.clip=nil;r.opacity=0;r.preset(.posterior)
        XCTAssertEqual(try center(r)?.id,back.geometry.id)
    }

    func testTexturedFaceAndDentalProposalShareDepth()throws {
        let r=try renderer()
        try phantom(r)
        // 2x2 synthetic opaque diffuse image; no patient data.
        let png=try XCTUnwrap(Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGO805PHwMDAxMDAwMDAAAAWoAHaRHXaBgAAAABJRU5ErkJggg=="))
        let mesh=Mesh(vertices:[.init(-10,0,-10),.init(10,0,-10),.init(10,0,10),.init(-10,0,10)],
                      triangles:[Triangle(0,1,2),Triangle(0,2,3)])
        let geometry=Object3D(mesh:mesh,transform:.init(translation:.init(0,-15,0)))
        let material=SceneTextureMaterial(diffuseImage:png,uv:[.init(0,0),.init(1,0),.init(1,1),.init(0,0),.init(1,1),.init(0,1)])
        func face(_ opacity:Float)->SceneItem {
            SceneItem(geometry,color:.init(1,1,1,opacity),material:material)
        }
        let tooth=implant(12)
        r.opacity=0
        try r.setItems([face(1),tooth])
        XCTAssertEqual(try center(r)?.id,geometry.id)
        let solid=try pixel(r)
        try r.setItems([face(0),tooth])
        XCTAssertEqual(try center(r)?.id,tooth.geometry.id)
        let clear=try pixel(r)
        XCTAssertNotEqual(solid,clear)
        try r.setItems([face(0.35),tooth])
        XCTAssertEqual(try center(r)?.id,geometry.id)
        let mixed=try pixel(r)
        XCTAssertNotEqual(mixed,solid)
        XCTAssertNotEqual(mixed,clear)
        r.opacity=1
        _=try center(r)
        XCTAssertNotEqual(try pixel(r),mixed)
        try r.setItems([face(0),tooth])
        XCTAssertNil(try center(r)?.id)
    }
    func testBenchmark512Cubed()throws {
        guard ProcessInfo.processInfo.environment["SCENE3D_BENCHMARK"]=="1" else{throw XCTSkip("Enable SCENE3D_BENCHMARK=1 for large GPU test")}
        let r=try renderer()
        let start=Date();try phantom(r,size:512,extent:153.6)
        let upload=Date().timeIntervalSince(start)*1000
        try r.setItems([implant(0)]);r.opacity=0.25
        for _ in 0..<3 {try r.render(width:512,height:512)}
        var gpu=[Double](),wall=[Double]()
        for _ in 0..<20 {
            let start=Date();try r.render(width:512,height:512);wall.append(Date().timeIntervalSince(start)*1000);gpu.append(r.gpuMilliseconds)
        }
        XCTAssertTrue(gpu.allSatisfy{$0.isFinite && $0>0})
        gpu.sort();wall.sort()
        print("SCENE3D_BENCHMARK device=\(r.device.name) volume=512^3 voxel=0.3mm texture=256MiB output=512x512 upload_ms=\(upload) gpu_p50_ms=\(gpu[10]) gpu_p95_ms=\(gpu[18]) wall_p50_ms=\(wall[10]) wall_p95_ms=\(wall[18])")
    }
}
#endif
