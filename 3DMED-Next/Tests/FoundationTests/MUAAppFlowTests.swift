import XCTest
import Core
import Implants
import Prosthetics

final class MUAAppFlowTests: XCTestCase {
    func testSharedCaseCatalogResolverAndDraftIsolation() throws {
        let implants=try ImplantCatalog.bundled()
        let mua=try MUACatalog.bundled().planning
        let resolve: CoreMUAAdapter.ResolveIdentity = { sku in
            let row=try implants.entry(sku:sku)
            return .init(sku:row.sku,manufacturer:row.manufacturer,family:row.family,
                         connection:row.connection,diameterMM:row.diameter.mm,lengthMM:row.length.mm)
        }
        var store=try CaseStore()
        let first=try ImplantPlanning.add(sku:"ABT-1938",pose:.identity,catalog:implants,store:&store)
        let second=try ImplantPlanning.add(sku:"ABT-1930",pose:.init(translation:.init(10,0,0)),catalog:implants,store:&store)
        let before=store.value
        let a=try MUAWorkspace.choose(implantID:first,itemID:"ABT-MUA-5701",indexing:.init(),
                                      snapshot:before,catalog:mua,resolve:resolve)
        let b=try MUAWorkspace.choose(implantID:second,itemID:"ABT-MUA-5701",indexing:.init(),
                                      snapshot:before,catalog:mua,resolve:resolve)
        let pairs=try CoreMUAAdapter.divergences([a,b],in:before,catalog:mua,resolve:resolve)
        XCTAssertEqual(pairs.count,1)
        XCTAssertEqual(pairs[0].degrees,0,accuracy:1e-10)
        XCTAssertThrowsError(try MUAWorkspace.choose(implantID:first,itemID:"ABT-MUA-5681",indexing:.init(),
                                                      snapshot:before,catalog:mua,resolve:resolve))
        XCTAssertThrowsError(try MUAWorkspace.choose(implantID:first,itemID:"ABT-MUA-5707",indexing:.init(),
                                                      snapshot:before,catalog:mua,resolve:resolve))
        XCTAssertEqual(store.value,before)
        XCTAssertTrue(store.value.muas.isEmpty)
        try ImplantPlanning.remove(first,store:&store)
        if case .unresolvedImplant=CoreMUAAdapter.review(a,in:store.value,catalog:mua,resolve:resolve) {} else {
            XCTFail("Removed implant must invalidate draft")
        }
        store.undo()
        XCTAssertEqual(store.value,before)
    }
}
