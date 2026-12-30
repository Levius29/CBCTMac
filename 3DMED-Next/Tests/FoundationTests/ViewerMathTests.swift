import XCTest
import Core
import Imaging
import Implants

final class ViewerMathTests: XCTestCase {
    func testViewportKeepsMillimetresSquareAndProjectsBack() throws {
        let base = try Plane(.axial, through: .init(10, 20, 30), widthMM: 80, heightMM: 40)
        let view = try base.viewport(width: 400, height: 400, zoom: 2, panRightMM: 3, panDownMM: -4)
        XCTAssertEqual(view.widthMM, view.heightMM, accuracy: 1e-9)
        XCTAssertEqual(view.widthMM, 40, accuracy: 1e-9)
        let p = view.point(u: 0.2, v: 0.7)
        let q = view.project(p)
        XCTAssertEqual(q.u, 0.2, accuracy: 1e-9)
        XCTAssertEqual(q.v, 0.7, accuracy: 1e-9)
        XCTAssertEqual(q.offsetMM, 0, accuracy: 1e-9)
    }

    func testAngle() throws {
        let angle = Measurements.angleDegrees(.init(1, 0, 0), vertex: .zero, .init(0, 2, 0))
        XCTAssertEqual(try XCTUnwrap(angle), 90, accuracy: 1e-9)
        XCTAssertNil(Measurements.angleDegrees(.zero, vertex: .zero, .init(0, 1, 0)))
    }

    func testSmoothCurvePassesThroughControlPoints() {
        let control: [LPSPoint] = [.init(0, 0, 0), .init(10, 8, 0), .init(20, 8, 1), .init(30, 0, 1)]
        let curve = SmoothCurve.through(control, samplesPerSpan: 8)
        XCTAssertEqual(curve.count, 25)
        for (i, p) in control.enumerated() {
            XCTAssertEqual(Measurements.distanceMM(curve[i * 8], p) ?? 1, 0, accuracy: 1e-9)
        }
    }

    func testNerveTubeIsValidAndAtRadius() throws {
        let path: [LPSPoint] = [.init(0, 0, 0), .init(5, 0, 0), .init(10, 3, 0)]
        let mesh = try XCTUnwrap(Tube.mesh(along: path, radiusMM: 1.4))
        XCTAssertTrue(mesh.isValid)
        XCTAssertEqual(Measurements.distanceMM(mesh.vertices[0], path[0]) ?? 0, 1.4, accuracy: 1e-9)
        XCTAssertNil(Tube.mesh(along: [.zero], radiusMM: 1.4))
    }

    func testAlignedImplantPointsWhereAsked() throws {
        for jaw in [ImplantJaw.mandible, .maxilla] {
            let start = try ImplantPlanning.initialPose(at: .init(1, 2, 3), jaw: jaw)
            for direction in [LPSPoint(0.3, -0.5, -0.8), .init(0, 0, 1), .init(0, 0, -1), .init(1, 0, 0)] {
                let pose = try XCTUnwrap(ImplantPlanning.aligned(start, axisToward: direction))
                let tip = pose.applying(to: .init(0, 0, 10))
                let n = (direction.x * direction.x + direction.y * direction.y + direction.z * direction.z).squareRoot()
                XCTAssertEqual(tip.x, 1 + 10 * direction.x / n, accuracy: 1e-6)
                XCTAssertEqual(tip.y, 2 + 10 * direction.y / n, accuracy: 1e-6)
                XCTAssertEqual(tip.z, 3 + 10 * direction.z / n, accuracy: 1e-6)
            }
        }
    }
}
