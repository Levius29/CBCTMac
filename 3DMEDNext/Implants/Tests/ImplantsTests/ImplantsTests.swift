import XCTest
@testable import Implants

final class ImplantsTests: XCTestCase {
    private func measure(_ mm: Double) -> SourcedMeasure { .init(mm:mm,source:"Fantoccio sintetico; non commerciale") }
    private func entry(_ sku: String,_ diameter: Double=4,_ length: Double=10) -> CatalogEntry {
        .init(sku:sku,manufacturer:"TEST",family:"TEST",diameter:measure(diameter),
              length:measure(length),platform:measure(diameter),apex:measure(diameter/2))
    }
    private func pose(_ p: PointMM = .zero,_ jaw: Jaw = .maxilla) throws -> ImplantPose {
        try .init(platformMM:p,axis:jaw.defaultAxis)
    }
    func testOrientationAndRoll() throws {
        for jaw in [Jaw.maxilla,.mandible] {
            let p=try pose(.init(1,2,3),jaw)
            XCTAssertEqual(p.transform(.zero),p.platformMM)
            XCTAssertEqual(p.transform(.init(0,0,10)),p.platformMM+jaw.defaultAxis*10)
            let surface=try ImplantSurface(entry:entry("a"),pose:p,sides:4)
            XCTAssertGreaterThanOrEqual(surface.faces.count,192)
            XCTAssertFalse(try surface.section(origin:p.platformMM+jaw.defaultAxis*5,normal:jaw.defaultAxis).isEmpty)
        }
        let p=try ImplantPose(platformMM:.zero,axis:.init(0,0,1),rollRadians:.pi/2)
        XCTAssertEqual(p.transform(.init(1,0,0)).y,1,accuracy:1e-10)
    }
    func testKnownDistances() throws {
        let a=try ImplantSurface(entry:entry("a"),pose:pose()).faces
        let b=try ImplantSurface(entry:entry("b"),pose:pose(.init(7,0,0))).faces
        let c=try ImplantSurface(entry:entry("c"),pose:pose(.init(0,0,13))).faces
        XCTAssertEqual(try XCTUnwrap(SurfaceDistance.between(a,b)).surfaceMM,3,accuracy:1e-8)
        XCTAssertEqual(try XCTUnwrap(SurfaceDistance.between(a,c)).surfaceMM,3,accuracy:1e-8)
        XCTAssertTrue(try XCTUnwrap(SurfaceDistance.between(a,a)).overlapsOrTouches)
        let nested=try ImplantSurface(entry:entry("small",1,2),pose:pose(.init(0,0,3))).faces
        XCTAssertTrue(try XCTUnwrap(SurfaceDistance.between(a,nested)).overlapsOrTouches)
    }
    func testNerveAndUndoEveryMutation() throws {
        var plan=ImplantPlan(catalog:try .init(entries:[entry("a"),entry("b",5,12)]))
        let id=try plan.add(sku:"a",pose:pose())
        let original=plan.implants
        try plan.move(id,to:.init(1,2,3));plan.undo();XCTAssertEqual(plan.implants,original)
        try plan.incline(id,axis:.init(1,1,1));plan.undo();XCTAssertEqual(plan.implants,original)
        try plan.rotate(id,radians:1);plan.undo();XCTAssertEqual(plan.implants,original)
        try plan.resize(id,to:"b");XCTAssertEqual(plan.implants[0].pose,original[0].pose)
        plan.undo();XCTAssertEqual(plan.implants,original)
        XCTAssertThrowsError(try plan.resize(id,to:"nonexistent"))
        let second=try plan.add(sku:"a",pose:pose(.init(7,0,0)))
        XCTAssertEqual(try XCTUnwrap(plan.closestOther(to:id)).surfaceMM,3,accuracy:1e-8)
        let nerve=try plan.surface(second).faces
        XCTAssertEqual(try XCTUnwrap(plan.distanceToNerve(id,nerve:nerve)).surfaceMM,3,accuracy:1e-8)
        XCTAssertNil(try plan.distanceToNerve(id,nerve:nil))
        try plan.remove(id);XCTAssertEqual(plan.implants.map(\.id),[second])
        plan.undo();XCTAssertEqual(plan.implants.count,2)
        plan.redo();XCTAssertEqual(plan.implants.map(\.id),[second])
        plan.undo();plan.undo();XCTAssertEqual(plan.implants,original)
        plan.undo();XCTAssertTrue(plan.implants.isEmpty)
    }
    func testMissingGeometryAndCatalog() throws {
        let missing=CatalogEntry(sku:"missing",manufacturer:"TEST",family:"TEST",
            diameter:measure(4),length:measure(10),platform:nil,apex:nil)
        var plan=ImplantPlan(catalog:try .init(entries:[missing]))
        XCTAssertThrowsError(try plan.add(sku:"missing",pose:pose()))
        XCTAssertThrowsError(try plan.add(sku:"unknown",pose:pose()))
        XCTAssertThrowsError(try ImplantCatalog(entries:[missing,missing]))
        XCTAssertTrue(try ImplantCatalog.bundled().entries.isEmpty)
    }
}
