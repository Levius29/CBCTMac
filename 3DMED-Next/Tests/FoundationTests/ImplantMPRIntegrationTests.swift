import XCTest
import Core
import Imaging
import Implants

final class ImplantMPRIntegrationTests: XCTestCase {
    func testNominalOutlineFollowsSharedPlaneAndStore() throws {
        let catalog=try ImplantCatalog.bundled()
        var store=try CaseStore()
        let id=try ImplantPlanning.add(sku:"ABT-1938",pose:.identity,catalog:catalog,store:&store)
        let plane=try Plane(.axial,through:.init(0,0,4),widthMM:20,heightMM:20)
        func contour() throws -> ImplantSection {
            let implant=try XCTUnwrap(store.value.implants.first)
            return try ImplantSections.intersect(implant,originMM:plane.centerMM,normal:plane.normal,catalog:catalog)
        }
        let initial=try contour()
        XCTAssertTrue(initial.isClosed)
        XCTAssertTrue(initial.verticesMM.allSatisfy{ abs($0.z-4)<1e-8 })
        try ImplantPlanning.move(id,platform:.init(0,0,20),store:&store)
        XCTAssertTrue(try contour().verticesMM.isEmpty)
        store.undo()
        XCTAssertEqual(try contour(),initial)
    }
    func testUnknownIdentityDoesNotGenerateOutline() throws {
        let catalog=try ImplantCatalog.bundled()
        var store=try CaseStore()
        _=try ImplantPlanning.add(sku:"ABT-1938",pose:.identity,catalog:catalog,store:&store)
        var implant=try XCTUnwrap(store.value.implants.first)
        implant.catalogSKU=nil
        XCTAssertThrowsError(try ImplantSections.intersect(implant,originMM:.init(0,0,4),normal:.init(0,0,1),catalog:catalog))
    }
}
