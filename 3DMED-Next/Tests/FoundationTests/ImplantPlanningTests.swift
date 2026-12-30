import XCTest
import Core
import Implants

final class ImplantPlanningTests: XCTestCase {
    func testOrientationAndRotation() throws {
        let catalog=try ImplantCatalog.bundled()
        var store=try CaseStore()
        let origin=LPSPoint(1,2,3)
        for jaw in ImplantJaw.allCases {
            let id=try ImplantPlanning.add(sku:"ABT-1930",pose:ImplantPlanning.initialPose(at:origin,jaw:jaw),catalog:catalog,store:&store)
            let i=try XCTUnwrap(store.value.implants.last)
            XCTAssertEqual(ImplantPlanning.apex(of:i).z,3+(jaw == .maxilla ? 10 : -10),accuracy:1e-10)
            let axis=ImplantPlanning.axis(of:i)
            try ImplantPlanning.rotate(id,radians:0.5,store:&store)
            let rotated=try XCTUnwrap(store.value.implants.last)
            XCTAssertEqual(ImplantPlanning.axis(of:rotated).z,axis.z,accuracy:1e-9)
            XCTAssertEqual(rotated.geometry.transform.translation,origin)
            XCTAssertEqual(rotated.geometry.mesh?.triangles.count,256)
        }
    }
    func testSharedUndoAndPersistence() throws {
        let catalog=try ImplantCatalog.bundled()
        var store=try CaseStore()
        let id=try ImplantPlanning.add(sku:"ABT-1930",pose:.identity,catalog:catalog,store:&store)
        let saved=store.value
        try ImplantPlanning.move(id,platform:.init(1,2,3),store:&store);store.undo();XCTAssertEqual(store.value,saved)
        try ImplantPlanning.setPose(id,pose:ImplantPlanning.pose(at:.zero,jaw:.maxilla,tilt:0.4,azimuth:0.5,roll:0.6),store:&store)
        store.undo();XCTAssertEqual(store.value,saved)
        try ImplantPlanning.rotate(id,radians:0.7,store:&store);store.undo();XCTAssertEqual(store.value,saved)
        try ImplantPlanning.resize(id,to:"ABT-1948",catalog:catalog,store:&store)
        XCTAssertEqual(store.value.implants[0].id,id)
        XCTAssertEqual(store.value.implants[0].geometry.transform,saved.implants[0].geometry.transform)
        store.undo();XCTAssertEqual(store.value,saved)
        XCTAssertThrowsError(try ImplantPlanning.resize(id,to:"ABT-1900",catalog:catalog,store:&store))
        XCTAssertThrowsError(try ImplantPlanning.add(sku:"NEO-140.943",pose:.identity,catalog:catalog,store:&store))
        XCTAssertEqual(try CaseJSON.decode(CaseJSON.encode(store.value)),saved)
        let second=try ImplantPlanning.add(sku:"ABT-1930",pose:.identity,catalog:catalog,store:&store)
        try ImplantPlanning.remove(id,store:&store);XCTAssertEqual(store.value.implants.map(\.id),[second])
        store.undo();XCTAssertEqual(store.value.implants.count,2)
    }
    func testKnownSurfaceGap() throws {
        let catalog=try ImplantCatalog.bundled()
        var store=try CaseStore()
        _=try ImplantPlanning.add(sku:"ABT-1930",pose:.identity,catalog:catalog,store:&store)
        _=try ImplantPlanning.add(sku:"ABT-1930",pose:.init(translation:.init(6.75,0,0)),catalog:catalog,store:&store)
        let a=store.value.implants[0],b=store.value.implants[1]
        let gap=try XCTUnwrap(ImplantSurfaceDistance.toOtherImplant(a,b))
        XCTAssertEqual(gap.surfaceMM,3,accuracy:1e-8)
        XCTAssertFalse(gap.overlapsOrTouches)
        XCTAssertNil(ImplantSurfaceDistance.toNerve(a,Nerve(points:[.zero,.init(0,0,3)])))
        let nerve=Nerve(geometry:b.geometry)
        XCTAssertEqual(try XCTUnwrap(ImplantSurfaceDistance.toNerve(a,nerve)).surfaceMM,3,accuracy:1e-8)
    }
}
