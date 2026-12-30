import XCTest
import Foundation
import Core
@testable import FaceScan

final class FaceScanTests: XCTestCase {
    private let points = [LPSPoint(1,2,3), LPSPoint(11,2,3), LPSPoint(1,12,3), LPSPoint(4,5,9)]
    private func pairs(_ t: RigidTransform) -> [LandmarkPair] {
        points.map { LandmarkPair(source: $0, target: t.applying(to: $0)) }
    }
    func testKnownRigidTransforms() throws {
        for t in [RigidTransform(translation: .init(7,-3,19), qz: sqrt(0.5), qw: sqrt(0.5)),
                  RigidTransform(translation: .init(-2,3,7), qx: 1, qw: 0),
                  RigidTransform(qy: 1, qw: 0), RigidTransform(qz: 1, qw: 0)] {
            let fit = try FaceRegistration.fit(pairs(t))
            XCTAssertTrue(fit.transform.isValid)
            XCTAssertLessThan(fit.maxMM, 1e-8)
            XCTAssertLessThan(fit.rmsMM, 1e-8)
        }
    }
    func testCollinearRejectedAndIndependentResidual() throws {
        let line = (0...2).map { LPSPoint(Double($0),0,0) }
        XCTAssertThrowsError(try FaceRegistration.fit(line.map { LandmarkPair(source: $0, target: $0) }))
        var p = pairs(.identity)
        p[3] = LandmarkPair(source: points[3], target: .init(20,20,20))
        XCTAssertGreaterThan(try FaceRegistration.fit(p).maxMM, 10)
    }
    func testChainedRegistrationAndAtomicUndo() throws {
        let mesh = Mesh(vertices: points, triangles: [Triangle(0,1,2)])
        let face = Scan(geometry: Object3D(mesh: mesh), name: "Face")
        let oral = Scan(geometry: Object3D(mesh: mesh), name: "IOS")
        let volume = Volume()
        var value = Case()
        value.volume = volume; value.scans = [face,oral]
        var store = try CaseStore(value)
        let a = RigidTransform(translation: .init(5,2,1), qz: sqrt(0.5), qw: sqrt(0.5))
        let b = RigidTransform(translation: .init(1,3,2), qx: 1, qw: 0)
        let proposal = try FaceRegistration.propose(face: face, intraoral: oral, volume: volume,
                                                    intraoralToLPS: pairs(a), faceToIntraoral: pairs(b))
        try proposal.apply(to: &store, maximumResidualMM: 1e-6)
        let actual = store.value.scans[0].geometry.transform.applying(to: points[3])
        let expected = a.applying(to: b.applying(to: points[3]))
        XCTAssertEqual(actual.x, expected.x, accuracy: 1e-8)
        XCTAssertEqual(actual.y, expected.y, accuracy: 1e-8)
        XCTAssertEqual(actual.z, expected.z, accuracy: 1e-8)
        XCTAssertThrowsError(try proposal.apply(to: &store, maximumResidualMM: 1e-6))
        store.undo()
        XCTAssertEqual(store.value, value)
        XCTAssertFalse(store.canUndo)
    }
    func testOBJAndTextureMapping() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let obj = dir.appendingPathComponent("face.obj")
        let source = """
        mtllib face.mtl
        v 0 0 0
        v 1 0 0
        v 0 1 0
        vt 0 0
        vt 1 0
        vt 0 1
        vt 0.5 0.5
        usemtl skin
        f 1/1 2/2 3/3
        f -3/-1 -1/-2 -2/-3
        """
        try source.write(to: obj, atomically: true, encoding: .utf8)
        let mtl = dir.appendingPathComponent("face.mtl")
        try "newmtl skin\nmap_Kd skin.png".write(to: mtl, atomically: true, encoding: .utf8)
        // The importer preserves bytes, not a decoded image.
        let bytes = Data([1,2,3])
        try bytes.write(to: dir.appendingPathComponent("skin.png"))
        let asset = try TexturedOBJ.load(obj, millimetresPerUnit: 10)
        XCTAssertEqual(asset.mesh.vertices[1], LPSPoint(10,0,0))
        XCTAssertEqual(asset.mesh.triangles.count, 2)
        XCTAssertEqual(asset.uvTriangles[1].a, 3)
        XCTAssertEqual(asset.textures["skin"], bytes)
        try "newmtl skin\nmap_Kd ../outside.png".write(to: mtl, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try TexturedOBJ.load(obj, millimetresPerUnit: 1))
    }
    func testOpacityIndependent() throws {
        var layers = FaceLayers()
        try layers.setOpacity(0.3, for: .face)
        XCTAssertEqual(layers.opacity(.face), 0.3)
        XCTAssertEqual(layers.opacity(.proposedTeeth), 1)
        XCTAssertThrowsError(try layers.setOpacity(.nan, for: .cbct))
    }
}
