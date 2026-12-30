import XCTest
import Prosthetics
final class MUAPlanningTests: XCTestCase {
    typealias P = MUAPlanning
    let cs = P.Connection(manufacturer: "Alpha-Bio", interface: "CS")
    let chc = P.Connection(manufacturer: "Alpha-Bio", interface: "CHC")
    func item(_ id: String, _ c: P.Connection, _ angle: Double, _ d: Double = 4.8, _ h: Double = 2) -> P.CatalogItem {
        .init(id:id,connection:c,diameterMM:d,cuffHeightMM:h,angleDegrees:angle,source:"SYNTHETIC TEST FIXTURE — NOT PRODUCT DATA")
    }
    func pose(_ c: P.Connection, tilted: Bool = false, id: UUID = UUID()) throws -> P.ImplantPose {
        let s = 0.5, k = sqrt(3.0)/2
        return try .init(id:id,connection:c,platform:.init(1,2,3),apical:tilted ? .init(-s,0,-k) : .init(0,0,-1),radialZero:tilted ? .init(k,0,-s) : .init(1,0,0))
    }
    func selection(_ p: P.ImplantPose, _ id: String, _ index: Int) -> P.Selection { .init(implantID:p.id,connection:p.connection,itemID:id,index:index) }
    func testThirtyDegreeCorrection() throws {
        let p=try pose(cs,tilted:true), c=try P.Catalog(items:[item("a",cs,30)])
        let a=try c.axis(for:selection(p,"a",3),on:p,indexing:.init())
        XCTAssertEqual(try P.divergence(a.direction,.init(0,0,1)),0,accuracy:1e-10)
        XCTAssertEqual(a.origin,p.platform)
        let wrong=try c.axis(for:selection(p,"a",0),on:p,indexing:.init())
        XCTAssertEqual(try P.divergence(wrong.direction,.init(0,0,1)),60,accuracy:1e-10)
    }
    func testConnectionsAndInvalidation() throws {
        let p=try pose(cs), q=try pose(chc,id:p.id), c=try P.Catalog(items:[item("a",cs,30),item("b",chc,30)])
        XCTAssertEqual(c.compatible(with:p).map(\.id),["a"])
        XCTAssertTrue(c.needsReselection(selection(p,"a",0),on:q,indexing:try .init()))
        XCTAssertThrowsError(try c.axis(for:selection(q,"a",0),on:q,indexing:.init()))
        XCTAssertTrue(P.suppressTorque(for:item("b",chc,30)))
    }
    func testCatalogAndIndex() throws {
        XCTAssertThrowsError(try P.Catalog(items:[item("bad",cs,17,3.5)]))
        XCTAssertThrowsError(try P.Catalog(items:[item("bad",cs,20)]))
        let p=try pose(cs,tilted:true), c=try P.Catalog(items:[item("a",cs,30),item("b",cs,0,3.5)])
        XCTAssertThrowsError(try c.axis(for:selection(p,"a",6),on:p,indexing:.init()))
        XCTAssertThrowsError(try c.axis(for:selection(p,"b",1),on:p,indexing:.init()))
        let a=try c.axis(for:selection(p,"a",2),on:p,indexing:.init(count:4))
        XCTAssertEqual(try P.divergence(a.direction,.init(0,0,1)),0,accuracy:1e-10)
    }
    func testOptimization() throws {
        let c=try P.Catalog(items:[item("straight",cs,0),item("angled-a",cs,30),item("angled-b",cs,30,4.8,4)])
        let p=try pose(cs,tilted:true), q=try pose(cs)
        let requests=[P.Request(pose:p,indexing:try .init(),allowedItemIDs:["angled-a","angled-b"]),P.Request(pose:q,indexing:try .init(),allowedItemIDs:["straight"])]
        let best=try P.optimize(requests,catalog:c)
        XCTAssertTrue(best.exhaustive); XCTAssertEqual(best.maxDivergence,0,accuracy:1e-10)
        XCTAssertEqual(best.choices[0].index,3); XCTAssertEqual(best.choices[0].itemIDs,["angled-a","angled-b"])
        XCTAssertFalse(try P.optimize(requests,catalog:c,nodeBudget:1).exhaustive)
    }
    func testDirectedAngleAndRoll() throws {
        XCTAssertEqual(try P.divergence(.init(0,0,1),.init(0,0,-1)),180,accuracy:1e-10)
        let p=try P.ImplantPose(id:UUID(),connection:cs,platform:.init(0,0,0),apical:.init(0,0,-1),radialZero:.init(0,-1,0))
        let c=try P.Catalog(items:[item("a",cs,30)])
        let a=try c.axis(for:selection(p,"a",0),on:p,indexing:.init())
        XCTAssertEqual(a.direction.y,-0.5,accuracy:1e-10)
    }
}
