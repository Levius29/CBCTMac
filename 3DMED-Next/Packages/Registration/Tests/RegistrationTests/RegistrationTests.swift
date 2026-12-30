import XCTest
import Core
@testable import Registration

final class RegistrationTests: XCTestCase {
    let points=[LPSPoint(0,0,0),.init(7,0,0),.init(1,5,0),.init(1,2,4)]
    var mesh:Mesh { .init(vertices:points,triangles:[.init(0,1,2),.init(0,1,3),.init(0,2,3),.init(1,2,3)]) }
    var known:RigidTransform { .init(translation:.init(12,-7,4),qx:0,qy:sin(0.35),qz:0,qw:cos(0.35)) }
    func testKnownTransform() throws {
        let target=points.map {known.applying(to:$0)}
        let result=try PointRegistration.align(source:points,target:target)
        for (p,q) in zip(points,target) {XCTAssertLessThan(result.transform.applying(to:p).distance(to:q),1e-8)}
        XCTAssertLessThan(result.rmsErrorMM,1e-8)
        XCTAssertThrowsError(try PointRegistration.align(source:[.zero,.init(1,0,0),.init(2,0,0)],target:[.zero,.init(1,0,0),.init(2,0,0)]))
    }
    func testICPAndExcludedArtifact() throws {
        var source=mesh;source.vertices.append(.init(100,100,100))
        let target=Mesh(vertices:points.map {known.applying(to:$0)},triangles:mesh.triangles)
        let mask=DentalSelection(scanVertices:Set(0...4),targetTriangles:Set(0...3),excludedScanVertices:[4])
        let report=try SurfaceRegistration.refine(scan:source,targetLPS:target,selection:mask,initial:known)
        XCTAssertTrue(report.converged);XCTAssertLessThan(report.maxMM,1e-8);XCTAssertNil(report.distancesMM[4])
        XCTAssertEqual(report.colors(scaleMM:1)[4],ResidualColor(r:0.5,g:0.5,b:0.5))
    }
    func testICPImprovesPerturbedPose() throws {
        let target=Mesh(vertices:points.map {known.applying(to:$0)},triangles:mesh.triangles)
        var start=known;start.translation=start.translation + .init(0.03,-0.02,0.04)
        let report=try SurfaceRegistration.refine(scan:mesh,targetLPS:target,selection:.init(scanVertices:Set(0...3),targetTriangles:Set(0...3)),initial:start,maxIterations:200,toleranceMM:1e-7)
        XCTAssertTrue(report.converged);XCTAssertLessThan(report.meanMM,0.001)
    }
    func testConfirmationAndUndo() throws {
        var value=Core.Case();value.volume=Volume()
        var store=try CaseStore(value)
        let scan=Scan(geometry:.init(mesh:mesh))
        let target=Mesh(vertices:points.map {known.applying(to:$0)},triangles:mesh.triangles)
        let preview=try RegistrationPreview.prepare(store:store,scan:scan,sourceLandmarks:points,targetLandmarksLPS:target.vertices,targetLPS:target,selection:.init(scanVertices:Set(0...3),targetTriangles:Set(0...3)))
        XCTAssertTrue(store.value.scans.isEmpty)
        try preview.confirm(in:&store);XCTAssertEqual(store.value.scans.first?.id,scan.id)
        XCTAssertThrowsError(try preview.confirm(in:&store))
        store.undo();XCTAssertTrue(store.value.scans.isEmpty)
    }
    func testUnitsAndFormats() throws {
        let obj=Data("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".utf8)
        XCTAssertThrowsError(try ScanImporter.decode(obj,format:.obj,unit:nil))
        let scan=try ScanImporter.decode(obj,format:.obj,unit:.centimetre)
        XCTAssertEqual(scan.geometry.mesh?.vertices[1],.init(10,0,0))
        let ply=Data("ply\nformat ascii 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n0 0 0\n1 0 0\n0 1 0\n3 0 1 2\n".utf8)
        XCTAssertEqual(try ScanImporter.decode(ply,format:.ply,unit:.millimetre).geometry.mesh?.triangles.count,1)
        let stl=Data("solid t\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\nendloop\nendfacet\nendsolid t\n".utf8)
        XCTAssertEqual(try ScanImporter.decode(stl,format:.stl,unit:.millimetre).geometry.mesh?.triangles.count,1)
    }
    func testSection() throws {
        let segments=try ScanSections.contour(mesh:mesh,pose:known,origin:.init(0,0,4),normal:.init(0,0,1))
        XCTAssertFalse(segments.isEmpty)
        for s in segments {XCTAssertEqual(s.a.z,4,accuracy:1e-8);XCTAssertEqual(s.b.z,4,accuracy:1e-8)}
    }
}
