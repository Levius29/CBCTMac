import Foundation
import XCTest
import Core
import Prosthetics

final class MUAWorkspaceTests: XCTestCase {
    typealias A=CoreMUAAdapter
    typealias W=MUAWorkspace
    typealias P=MUAPlanning
    func resolve(_ sku:String) throws -> A.ImplantIdentity {
        switch sku {
        case "cs": return .init(sku:sku,manufacturer:"Alpha-Bio Tec.",family:"MultiNeO",connection:"CS",diameterMM:3.75,lengthMM:8)
        case "chc": return .init(sku:sku,manufacturer:"Alpha-Bio Tec.",family:"MultiNeO",connection:"CHC",diameterMM:3.5,lengthMM:8)
        default: throw A.Failure.missingSKU
        }
    }
    func fixture() -> (Case,UUID) {
        let t=RigidTransform(translation:.init(10,20,30),qx:cos(Double.pi/12),qz:-sin(Double.pi/12),qw:0)
        let i=Implant(geometry:.init(transform:t),diameterMM:3.75,lengthMM:8,catalogSKU:"cs")
        var c=Case();c.implants=[i]
        return (c,i.id)
    }
    func testChooseRotateAndPreview() throws {
        let (c,id)=fixture(), cat=try MUACatalog.bundled().planning
        let initial=try W.choose(implantID:id,itemID:"ABT-MUA-5761",indexing:.init(),snapshot:c,catalog:cat,resolve:resolve)
        let rotated=try W.rotate(initial,to:3,snapshot:c,catalog:cat,resolve:resolve)
        let glyph=try W.preview(rotated,snapshot:c,catalog:cat,resolve:resolve)
        XCTAssertEqual(glyph.axisOrigin,.init(10,20,30))
        XCTAssertEqual(glyph.axisDirection.z,1,accuracy:1e-10)
        XCTAssertEqual(glyph.axisEnd.z,38,accuracy:1e-10)
        XCTAssertEqual(glyph.displayMeshLPS.vertices.count,130)
        XCTAssertEqual(glyph.displayMeshLPS.triangles.count,256)
        XCTAssertTrue(glyph.displayMeshLPS.isValid)
        XCTAssertEqual(c.muas.count,0)
        let reconfigured=try W.configure(rotated,indexing:.init(count:4,phaseDegrees:180),snapshot:c,catalog:cat,resolve:resolve)
        XCTAssertEqual(reconfigured.selection.index,0)
        XCTAssertEqual(try W.preview(reconfigured,snapshot:c,catalog:cat,resolve:resolve).axisDirection.z,1,accuracy:1e-10)
    }
    func testStaleDraftCannotBeRotatedOrRendered() throws {
        var (c,id)=fixture()
        let cat=try MUACatalog.bundled().planning
        let old=try W.choose(implantID:id,itemID:"ABT-MUA-5761",indexing:.init(),snapshot:c,catalog:cat,resolve:resolve)
        c.implants[0].catalogSKU="chc";c.implants[0].diameterMM=3.5
        XCTAssertThrowsError(try W.rotate(old,to:1,snapshot:c,catalog:cat,resolve:resolve))
        XCTAssertThrowsError(try W.preview(old,snapshot:c,catalog:cat,resolve:resolve))
        XCTAssertThrowsError(try W.choose(implantID:id,itemID:"ABT-MUA-5761",indexing:.init(),snapshot:c,catalog:cat,resolve:resolve))
        let new=try W.choose(implantID:id,itemID:"ABT-MUA-5781",indexing:.init(),snapshot:c,catalog:cat,resolve:resolve)
        XCTAssertEqual(new.selection.connection.interface,"CHC")
    }
    func testStraightOnlyIndexZeroAndMissingSKU() throws {
        var (c,id)=fixture()
        let cat=try MUACatalog.bundled().planning
        XCTAssertThrowsError(try W.choose(implantID:id,itemID:"ABT-MUA-5601",index:1,indexing:.init(),snapshot:c,catalog:cat,resolve:resolve))
        c.implants[0].catalogSKU=nil
        XCTAssertThrowsError(try W.choose(implantID:id,itemID:"ABT-MUA-5601",indexing:.init(),snapshot:c,catalog:cat,resolve:resolve))
    }
}
