import XCTest
import Core
import Implants
import Prosthetics

final class CatalogIntegrationTests: XCTestCase {
    func testCanonicalConnectionAndMUASelection() throws {
        let catalog=try ImplantCatalog.bundled(), muas=try MUACatalog.bundled().planning
        var store=try CaseStore()
        let id=try ImplantPlanning.add(sku:"ABT-1938",pose:.identity,catalog:catalog,store:&store)
        let resolve: CoreMUAAdapter.ResolveIdentity = { sku in
            let r=try catalog.entry(sku:sku)
            return .init(sku:r.sku,manufacturer:r.manufacturer,family:r.family,connection:r.connection,
                         diameterMM:r.diameter.mm,lengthMM:r.length.mm)
        }
        let draft=try MUAWorkspace.choose(implantID:id,itemID:"ABT-MUA-5661",indexing:.init(),
                                          snapshot:store.value,catalog:muas,resolve:resolve)
        XCTAssertEqual(draft.selection.connection.interface,"CS")
        XCTAssertEqual(muas.items.first{$0.id=="ABT-MUA-5661"}?.longSideHeightMM,2.9)
        XCTAssertThrowsError(try MUAWorkspace.choose(implantID:id,itemID:"ABT-MUA-5681",indexing:.init(),
                                                      snapshot:store.value,catalog:muas,resolve:resolve))
        XCTAssertThrowsError(try MUAWorkspace.choose(implantID:id,itemID:"ABT-MUA-5707",indexing:.init(),
                                                      snapshot:store.value,catalog:muas,resolve:resolve))
        XCTAssertTrue(store.value.muas.isEmpty)
        let gm=try catalog.entry(sku:"NEO-140.943")
        XCTAssertNil(gm.connectionGeometry?.hexagonMM)
        XCTAssertEqual(gm.connectionGeometry?.coneAngleDegrees,16)
        XCTAssertFalse(gm.hasNominalEnvelope)
        XCTAssertEqual(try catalog.entry(sku:"ABT-1938").connectionGeometry?.hexagonMM,2.5)
    }
}
