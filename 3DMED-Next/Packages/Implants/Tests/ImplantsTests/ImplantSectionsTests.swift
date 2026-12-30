import XCTest
import Core
import Implants

final class ImplantSectionsTests: XCTestCase {
    func testAxialAndCap() throws {
        let c=try ImplantCatalog.bundled()
        var s=try CaseStore()
        _=try ImplantPlanning.add(sku:"ABT-1930",pose:.identity,catalog:c,store:&s)
        let i=try XCTUnwrap(s.value.implants.first)
        let row=try c.entry(sku:"ABT-1930")
        let top=try XCTUnwrap(row.coronalOuterDiameter).mm/2
        let bottom=try XCTUnwrap(row.apicalOuterDiameter).mm/2
        let mid=try ImplantSections.intersect(i,originMM:.init(0,0,5),normal:.init(0,0,1),catalog:c)
        XCTAssertTrue(mid.isClosed)
        XCTAssertEqual(try XCTUnwrap(mid.verticesMM.map {abs($0.x)}.max()),(top+bottom)/2,accuracy:1e-8)
        XCTAssertTrue(mid.verticesMM.allSatisfy{abs($0.z-5)<1e-8})
        let cap=try ImplantSections.intersect(i,originMM:.zero,normal:.init(0,0,1),catalog:c)
        XCTAssertEqual(cap.verticesMM.count,64)
        XCTAssertTrue(try ImplantSections.intersect(i,originMM:.init(0,0,11),normal:.init(0,0,1),catalog:c).verticesMM.isEmpty)
    }
    func testTransformedAndInvalid() throws {
        let c=try ImplantCatalog.bundled()
        var s=try CaseStore()
        let pose=try ImplantPlanning.pose(at:.init(10,-5,20),jaw:.mandible,tilt:0.4,azimuth:0.8,roll:0.2)
        _=try ImplantPlanning.add(sku:"ABT-1930",pose:pose,catalog:c,store:&s)
        var i=try XCTUnwrap(s.value.implants.first)
        let center=pose.applying(to:.init(0,0,5)),axis=ImplantPlanning.axis(of:i)
        let contour=try ImplantSections.intersect(i,originMM:center,normal:axis,catalog:c)
        XCTAssertTrue(contour.isClosed)
        for p in contour.verticesMM {
            XCTAssertEqual((p.x-center.x)*axis.x+(p.y-center.y)*axis.y+(p.z-center.z)*axis.z,0,accuracy:1e-8)
        }
        XCTAssertThrowsError(try ImplantSections.intersect(i,originMM:center,normal:.zero,catalog:c))
        i.geometry.mesh=nil
        XCTAssertThrowsError(try ImplantSections.intersect(i,originMM:center,normal:axis,catalog:c))
    }
}
