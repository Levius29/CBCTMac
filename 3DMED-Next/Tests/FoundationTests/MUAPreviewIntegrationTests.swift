import XCTest
import Core
import Implants
import Prosthetics

final class MUAPreviewIntegrationTests: XCTestCase {
    func testGlyphIsNotACaseObjectOrExportable() throws {
        let implants=try ImplantCatalog.bundled(),mua=try MUACatalog.bundled().planning
        let resolve: CoreMUAAdapter.ResolveIdentity = { sku in
            let r=try implants.entry(sku:sku)
            return .init(sku:r.sku,manufacturer:r.manufacturer,family:r.family,connection:r.connection,
                         diameterMM:r.diameter.mm,lengthMM:r.length.mm)
        }
        var store=try CaseStore()
        let id=try ImplantPlanning.add(sku:"ABT-1938",pose:.identity,catalog:implants,store:&store)
        let before=store.value
        let draft=try MUAWorkspace.choose(implantID:id,itemID:"ABT-MUA-5701",indexing:.init(),snapshot:before,catalog:mua,resolve:resolve)
        let glyph=try MUAWorkspace.preview(draft,snapshot:before,catalog:mua,resolve:resolve)
        XCTAssertTrue(glyph.displayMeshLPS.isValid)
        XCTAssertEqual(store.value,before)
        XCTAssertTrue(store.value.muas.isEmpty)
        let presentationID=UUID()
        XCTAssertThrowsError(try store.exportMesh(for:presentationID))
        try ImplantPlanning.move(id,platform:.init(4,5,6),store:&store)
        let moved=try MUAWorkspace.preview(draft,snapshot:store.value,catalog:mua,resolve:resolve)
        XCTAssertEqual(moved.axisOrigin,.init(4,5,6))
    }
}
