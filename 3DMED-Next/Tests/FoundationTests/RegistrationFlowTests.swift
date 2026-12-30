import XCTest
import Core
import Registration
@testable import Imaging

/// Whole flow on a synthetic voxel volume: landmarks, fit on the CBCT, confirmation, reopening, undo.
final class RegistrationFlowTests: XCTestCase {
    /// Five bumps of different size standing on a block, as height over (x,y); bright below the surface.
    private static func height(_ x: Double,_ y: Double) -> Double {
        let bumps: [(Double,Double,Double,Double)]=[(-11,3,5,3),(-5,-1,4,2.4),(1,-3,6,2.2),(7,-1,4.5,2.6),(12,4,5.5,3.2)]
        return bumps.reduce(0) { $0+$1.2*exp(-((x-$1.0)*(x-$1.0)+(y-$1.1)*(y-$1.1))/(2*$1.3*$1.3)) }
    }
    private static let spacing=0.4
    /// Oblique grid: a mistake between voxel axes and LPS would show up as a pose error.
    private static let grid: VolumeGrid={
        let n=(96,64,40), tilt=0.2, u=LPSPoint(cos(tilt),sin(tilt),0), v=LPSPoint(-sin(tilt),cos(tilt),0)
        let half=(Double(n.0-1)/2*spacing,Double(n.1-1)/2*spacing)
        let origin=LPSPoint(-u.x*half.0-v.x*half.1,-u.y*half.0-v.y*half.1,-5)
        var values=[Float](); values.reserveCapacity(n.0*n.1*n.2)
        for k in 0..<n.2 { for j in 0..<n.1 { for i in 0..<n.0 {
            let a=Double(i)*spacing, b=Double(j)*spacing
            let x=origin.x+u.x*a+v.x*b, y=origin.y+u.y*a+v.y*b, z = -5+Double(k)*spacing
            values.append(Float(100+1500/(1+exp((z-height(x,y))/0.15))))
        } } }
        return try! VolumeGrid(width:n.0,height:n.1,depth:n.2,spacing:.init(spacing,spacing,spacing),origin:origin,u:u,v:v,values:values)
    }()
    private static let pose=RigidTransform(translation:.init(20,-9,4),qx:0.1,qy:0.2,qz:-0.15,qw:(1-0.01-0.04-0.0225).squareRoot())
    private static func toScan(_ p: LPSPoint) -> LPSPoint {
        let inverse=RigidTransform(qx:-pose.qx,qy:-pose.qy,qz:-pose.qz,qw:pose.qw)
        return inverse.applying(to:.init(p.x-pose.translation.x,p.y-pose.translation.y,p.z-pose.translation.z))
    }
    /// The scan sits in its own frame; `pose` is what the registration must find.
    private static let scan: Scan={
        let nx=60, ny=28; var v=[LPSPoint](), t=[Triangle]()
        for j in 0...ny { for i in 0...nx { let x = -15+0.5*Double(i), y = -7+0.5*Double(j); v.append(toScan(.init(x,y,height(x,y)))) } }
        for j in 0..<ny { for i in 0..<nx { let p=j*(nx+1)+i; t += [.init(p,p+1,p+nx+1),.init(p+1,p+nx+2,p+nx+1)] } }
        return Scan(geometry:.init(mesh:.init(vertices:v,triangles:t)),name:"IOS sintetica",kind:.intraoral)
    }()
    private static func sampler(_ g: VolumeGrid,inverted: Bool = false) -> VolumeSampler {
        .init(spacingMM:g.minimumSpacingMM,inverted:inverted) { g.interpolated(at:$0).map(Double.init) }
    }
    private func draft(_ c: Case) throws -> RegistrationDraft {
        var d=RegistrationDraft(); d.choose(source:Self.scan,in:c); d.choose(anchor:.volume,in:c); d.wholeScan=true
        for (x,y) in [(-11.0,3.0),(1,-3),(12,4),(-5,-1)] {
            let p=LPSPoint(x,y,Self.height(x,y))
            try d.addSource(lps:Self.toScan(p)); try d.addTarget(lps:.init(p.x+0.4,p.y-0.3,p.z+0.3))
        }
        return d
    }
    private func error(_ t: RigidTransform) -> Double {
        Self.scan.geometry.mesh!.vertices.compactMap { Measurements.distanceMM(t.applying(to:$0),Self.pose.applying(to:$0)) }.max()!
    }
    private func emptyStore() throws -> CaseStore { var c=Case(); c.volume=Volume(); return try CaseStore(c) }

    func testRegisterOnVoxelsConfirmReopenAndUndo() throws {
        var store=try emptyStore(); let before=store.value
        let preview=try draft(store.value).propose(in:store,volume:Self.sampler(Self.grid))
        XCTAssertLessThan(error(preview.report.transform),0.15,"meno di mezzo voxel")
        XCTAssertEqual(preview.report.issues,[])
        try preview.confirm(in:&store)
        let reopened=try CaseJSON.decode(CaseJSON.encode(store.value))
        XCTAssertEqual(reopened,store.value); XCTAssertTrue(reopened.isRegistered(scanID:Self.scan.id))
        XCTAssertTrue(RegistrationStatus.text(Self.scan.id,in:reopened).hasPrefix("Registrata"))
        try store.edit { $0.volume=Volume() }
        XCTAssertEqual(RegistrationStatus.text(Self.scan.id,in:store.value),"Registrazione da rifare")
        store.undo(); store.undo(); XCTAssertEqual(store.value,before)
    }
    /// MONOCHROME1 stores the negative; uncorrected, the scan would be blamed for normals it does not have reversed.
    func testInvertedSeriesGivesTheSamePose() throws {
        let g=Self.grid, negative=VolumeSampler(spacingMM:g.minimumSpacingMM,inverted:true) { g.interpolated(at:$0).map { -Double($0) } }
        let store=try emptyStore(), d=try draft(store.value)
        let report=try d.propose(in:store,volume:negative).report
        XCTAssertLessThan(error(report.transform),0.15); XCTAssertEqual(report.issues,[])
        let wrong=VolumeSampler(spacingMM:g.minimumSpacingMM) { g.interpolated(at:$0).map { -Double($0) } }
        XCTAssertEqual(try d.propose(in:store,volume:wrong).report.issues,[.reversedNormals])
    }
    func testRegionFollowsLandmarksAndExclusions() throws {
        var d=try draft(emptyStore().value); let all=d.vertices().count
        d.wholeScan=false; d.regionRadiusMM=4; let region=d.vertices()
        XCTAssertGreaterThan(region.count,50); XCTAssertLessThan(region.count,all)
        try d.exclude(lps:d.sourcePoints[0]); d.exclusionRadiusMM=4
        XCTAssertLessThan(d.vertices().count,region.count)
    }
    /// Colour classes cover every triangle once.
    func testResidualBandsPartitionTheScan() throws {
        let store=try emptyStore(), preview=try draft(store.value).propose(in:store,volume:Self.sampler(Self.grid)), mesh=Self.scan.geometry.mesh!
        let bands=preview.report.bands(of:mesh,edgesMM:[0.1,0.25])
        XCTAssertEqual(bands.count,4); XCTAssertEqual(bands.map(\.triangles.count).reduce(0,+),mesh.triangles.count)
        XCTAssertTrue(bands.allSatisfy(\.isValid))
    }
}
