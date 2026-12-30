import Foundation
import XCTest
import Core
@testable import Prosthetics

final class CoreMUAAdapterTests: XCTestCase {
    typealias P=MUAPlanning
    typealias A=CoreMUAAdapter
    func resolve(_ sku:String) throws -> A.ImplantIdentity {
        switch sku {
        case "CS-fixture": return .init(sku:sku,manufacturer:"Alpha-Bio Tec.",family:"MultiNeO",connection:"CS",diameterMM:3.75,lengthMM:8)
        case "CHC-fixture": return .init(sku:sku,manufacturer:"Alpha-Bio Tec.",family:"MultiNeO",connection:"CHC",diameterMM:3.5,lengthMM:8)
        default: throw A.Failure.missingSKU
        }
    }
    func implant(tilted:Bool=false, roll:Double=0) -> Implant {
        // Mandible apical -Z. Tilt +30° about Y after flipping 180° about X.
        let s=sin(Double.pi/12),c=cos(Double.pi/12)
        let x=tilted ? c : 1.0, z=tilted ? -s : 0.0
        let h=roll/2
        let t=RigidTransform(translation:.init(1,2,3),qx:x*cos(h),qy:-x*sin(h),qz:z*cos(h),qw:-z*sin(h))
        return .init(geometry:.init(transform:t),diameterMM:3.75,lengthMM:8,catalogSKU:"CS-fixture")
    }
    func draft(_ i:Implant, ref:String, index:Int=0) throws -> A.Draft {
        .init(selection:.init(implantID:i.id,connection:.init(manufacturer:"Alpha-Bio",interface:"CS"),itemID:"ABT-MUA-"+ref,index:index),indexing:try .init())
    }
    func testBundledCatalog() throws {
        let c=try MUACatalog.bundled().planning
        XCTAssertEqual(c.items.count,80)
        XCTAssertEqual(Set(c.items.map(\.id)).count,80)
        let cs=try A.pose(of:implant(),resolve:resolve)
        let items=c.compatible(with:cs)
        XCTAssertEqual(items.count,16)
        XCTAssertTrue(items.allSatisfy {$0.connection.interface=="CS"})
        XCTAssertEqual(Set(items.filter {$0.diameterMM==3.5}.map(\.angleDegrees)),[0])
        XCTAssertEqual(Set(items.filter {$0.angleDegrees==30}.map(\.cuffHeightMM)),[1.5,2.5,3.5])
        XCTAssertEqual(c.items.filter { $0.cuffHeightMM == 0.75 }.count, 6)
        XCTAssertTrue(c.items.filter { $0.cuffHeightMM == 0.75 }.allSatisfy { !$0.isSelectable })
        XCTAssertFalse(items.contains { $0.cuffHeightMM == 0.75 })
        XCTAssertThrowsError(try c.axis(for: P.Selection(implantID:cs.id,connection:cs.connection,itemID:"ABT-MUA-5707",index:0),on:cs,indexing:.init()))
        let angled = try XCTUnwrap(c.items.first { $0.id == "ABT-MUA-5681" })
        XCTAssertEqual(angled.longSideHeightMM, 2.9)
        XCTAssertTrue(angled.torqueNote?.contains("20 Ncm") == true)
        XCTAssertTrue(angled.torqueNote?.contains("30 Ncm") == true)
        let neo = try XCTUnwrap(c.items.first { $0.id == "NEO-MUA-115.275" })
        XCTAssertEqual(neo.longSideHeightMM, 2.9)
        XCTAssertEqual(neo.diameterMM, 4.8)
        XCTAssertTrue(neo.isSelectable)
        XCTAssertFalse(try XCTUnwrap(c.items.first { $0.id == "NEO-MUA-115.281" }).isSelectable)
        XCTAssertTrue(c.items.filter {$0.connection.interface=="CHC" && $0.angleDegrees>0}.allSatisfy(P.suppressTorque))
    }
    func testNeodentAndNiNAIdentity() throws {
        let catalog = try MUACatalog.bundled().planning
        let i = implant()
        let neo = try A.pose(of:i) { sku in
            .init(sku:sku,manufacturer:"Neodent",family:"Helix GM",connection:"GM",diameterMM:3.75,lengthMM:8)
        }
        XCTAssertEqual(catalog.compatible(with:neo).count,18)
        XCTAssertTrue(catalog.compatible(with:neo).allSatisfy { $0.connection.manufacturer == "Neodent" })
        let nina = try A.pose(of:i) { sku in
            .init(sku:sku,manufacturer:"Alpha-Bio Tec.",family:"MultiNeO NiNA",connection:"CS",diameterMM:3.75,lengthMM:8)
        }
        XCTAssertEqual(catalog.compatible(with:nina).count,16)
    }
    func testActualCorePoseThirtyDegreeCorrection() throws {
        let c=try MUACatalog.bundled().planning
        let i=implant(tilted:true)
        let p=try A.pose(of:i,resolve:resolve)
        let a=try c.axis(for:draft(i,ref:"5761",index:3).selection,on:p,indexing:.init())
        XCTAssertEqual(try P.divergence(a.direction,.init(0,0,1)),0,accuracy:1e-9)
        XCTAssertEqual(a.origin,.init(1,2,3))
        let rolled=implant(tilted:true,roll:Double.pi)
        let rp=try A.pose(of:rolled,resolve:resolve)
        let ra=try c.axis(for:draft(rolled,ref:"5761").selection,on:rp,indexing:.init())
        XCTAssertEqual(try P.divergence(ra.direction,.init(0,0,1)),0,accuracy:1e-9)
    }
    func testConnectionChangeAndMissingIdentity() throws {
        let c=try MUACatalog.bundled().planning
        let i=implant()
        let d=try draft(i,ref:"5701")
        var snapshot=Case(); snapshot.implants=[i]
        let store=try CaseStore(snapshot)
        var edited=store
        try edited.edit { $0.implants[0].catalogSKU="CHC-fixture";$0.implants[0].diameterMM=3.5 }
        if case .requiresReselection=A.review(d,in:edited.value,catalog:c,resolve:resolve) {} else { XCTFail("Connection change must invalidate draft") }
        edited.undo()
        if case .available=A.review(d,in:edited.value,catalog:c,resolve:resolve) {} else { XCTFail("Undo must restore compatibility") }
        try edited.edit { $0.implants[0].catalogSKU=nil }
        if case .unresolvedImplant=A.review(d,in:edited.value,catalog:c,resolve:resolve) {} else { XCTFail("Legacy SKU cannot be guessed") }
    }
    func testOptimizationFromSnapshot() throws {
        let c=try MUACatalog.bundled().planning
        let i=implant(tilted:true),j=implant()
        var snapshot=Case();snapshot.implants=[i,j]
        let result=try A.optimize([.init(implantID:i.id,indexing:.init()),.init(implantID:j.id,indexing:.init(),allowedItemIDs:["ABT-MUA-5701"])],in:snapshot,catalog:c,resolve:resolve)
        XCTAssertEqual(result.implantIDs,[i.id,j.id])
        XCTAssertTrue(result.proposal.exhaustive)
        XCTAssertEqual(result.proposal.maxDivergence,0,accuracy:1e-9)
        XCTAssertEqual(result.proposal.choices[0].angleDegrees,30)
        let pairs=try A.divergences([draft(i,ref:"5761",index:3),draft(j,ref:"5701")],in:snapshot,catalog:c,resolve:resolve)
        XCTAssertEqual(pairs.count,1); XCTAssertEqual(pairs[0].degrees,0,accuracy:1e-9)
    }
}
