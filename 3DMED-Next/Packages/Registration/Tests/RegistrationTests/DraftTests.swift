import XCTest
import Core
@testable import Registration

final class DraftTests: XCTestCase {
    private let mesh=Mesh(vertices:[.zero,.init(1,0,0),.init(0,1,0)],triangles:[.init(0,1,2)])
    private func fixture() -> Case { var c=Case(); c.volume=Volume(); return c }

    func testPairsStayAligned() throws {
        let c=fixture(); var d=RegistrationDraft()
        d.choose(source:Scan(geometry:.init(mesh:mesh)),in:c); d.choose(anchor:.volume,in:c)
        XCTAssertThrowsError(try d.addTarget(lps:.zero),"manca il punto sulla scansione")
        try d.addSource(lps:.zero); XCTAssertThrowsError(try d.addSource(lps:.zero)); XCTAssertFalse(d.isReady)
        try d.addTarget(lps:.init(1,0,0)); d.removeLast()
        XCTAssertTrue(d.sourcePoints.isEmpty && d.targetPoints.isEmpty)
        for i in 0..<3 { try d.addSource(lps:.init(Double(i),0,0)); try d.addTarget(lps:.init(Double(i),1,0)) }
        XCTAssertTrue(d.isReady)
        d.cutoffMM = .nan; XCTAssertFalse(d.isReady); d.cutoffMM=2
        d.removePair(1); XCTAssertEqual(d.sourcePoints.map(\.x),[0,2]); XCTAssertEqual(d.targetPoints.map(\.x),[0,2])
        d.choose(anchor:nil,in:c); XCTAssertTrue(d.targetPoints.isEmpty && d.sourcePoints.isEmpty)
    }
    /// A scan already placed in the patient is picked where it is seen, but fitted in its own frame.
    func testPicksOnAPlacedScanAreStoredInItsFrame() throws {
        var c=fixture(); let r=(0.5).squareRoot()
        let scan=Scan(geometry:.init(mesh:mesh,transform:.init(translation:.init(10,20,30),qz:r,qw:r)),kind:.intraoral)
        c.scans=[scan]; var d=RegistrationDraft(); d.choose(source:scan,in:c); d.choose(anchor:.volume,in:c)
        try d.addSource(lps:scan.geometry.transform.applying(to:mesh.vertices[1]))
        let p=d.sourcePoints[0]; XCTAssertEqual(p.x,1,accuracy:1e-12); XCTAssertEqual(p.y,0,accuracy:1e-12); XCTAssertEqual(p.z,0,accuracy:1e-12)
    }
    func testCaseChangesDropOnlyWhatDependedOnThem() throws {
        var c=fixture(); let scan=Scan(geometry:.init(mesh:mesh),kind:.intraoral), tooth=Tooth(geometry:.init(mesh:mesh),fdi:11)
        c.scans=[scan]; c.teeth=[tooth]
        var d=RegistrationDraft(); d.choose(source:scan,in:c); d.choose(anchor:.surface(tooth.id),in:c)
        try d.addSource(lps:.zero); try d.addTarget(lps:.zero); let ready=d
        c.name="altro nome"; d.sync(with:c); XCTAssertEqual(d,ready)
        var moved=c; moved.teeth[0].geometry.transform.translation = .init(1,0,0)
        d.sync(with:moved); XCTAssertEqual(d.anchor,.surface(tooth.id)); XCTAssertTrue(d.targetPoints.isEmpty)
        d=ready; var gone=c; gone.teeth=[]; d.sync(with:gone); XCTAssertNil(d.anchor); XCTAssertNotNil(d.source)
        d=ready; gone=c; gone.scans=[]; d.sync(with:gone); XCTAssertNil(d.source,"una scansione tolta dal caso non rientra dalla bozza")
        // A freshly imported scan is not in the case yet and must survive.
        d=RegistrationDraft(); d.choose(source:Scan(geometry:.init(mesh:mesh)),in:c); d.sync(with:gone); XCTAssertNotNil(d.source)
    }
    func testAnUnregisteredScanCannotBeTheAnchor() {
        var c=fixture(); let scan=Scan(geometry:.init(mesh:mesh),kind:.intraoral); c.scans=[scan]
        var d=RegistrationDraft(); d.choose(anchor:.scan(scan.id),in:c); XCTAssertNil(d.anchor)
    }
}
