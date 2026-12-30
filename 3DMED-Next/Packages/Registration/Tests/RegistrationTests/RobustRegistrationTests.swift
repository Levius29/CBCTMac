import XCTest
import Core
@testable import Registration

/// Known rigid motions on synthetic geometry. Tolerances are test bounds, not clinical ones.
final class RobustRegistrationTests: XCTestCase {
    static let arch=SyntheticArch()
    static let scan=arch.mesh(above:0.5)
    static let reference=arch.mesh()
    private let known=RigidTransform(axis:.init(0.2,1,-0.4),degrees:24,translation:.init(15,-8,30))
    /// Landmark-grade starting error: about 1.5 mm and 2 degrees.
    private var start: RigidTransform {
        let off=RigidTransform(axis:.init(1,-1,0.5),degrees:2,translation:.init(0.8,-0.7,0.6))
        let q=off.composed(with:known); return q
    }
    private func options(_ change: (inout RegistrationOptions) -> Void = { _ in }) -> RegistrationOptions {
        var o=RegistrationOptions(); o.sampleLimit=700; o.restarts=4; change(&o); return o
    }
    private func fit(_ scan: Mesh,_ target: Mesh, from pose: RigidTransform? = nil, options o: RegistrationOptions? = nil) throws -> SurfaceReport {
        try SurfaceRegistration.refine(scan:scan,vertices:Set(scan.vertices.indices),
            reference:.surface(target,triangles:Set(target.triangles.indices)),initial:pose ?? start,options:o ?? options())
    }

    func testExactSurfaceIsRecovered() throws {
        let r=try fit(Self.scan,Self.reference.moved(known))
        XCTAssertLessThan(poseError(r.transform,known,on:Self.scan),0.01)
        XCTAssertTrue(r.converged); XCTAssertEqual(r.issues.filter(\.isBlocking),[]); XCTAssertGreaterThan(r.overlap,0.9)
        XCTAssertTrue(r.transform.isValid)
    }
    func testNoisySurface() throws {
        let r=try fit(Self.scan.noisy(0.05,seed:1),Self.reference.noisy(0.1,seed:2).moved(known))
        XCTAssertLessThan(poseError(r.transform,known,on:Self.scan),0.12)
        XCTAssertEqual(r.issues.filter(\.isBlocking),[])
    }
    /// Restoration scatter: about a third of the reference is incoherently wrong by 0.5 to 2 mm.
    func testOutliersDoNotDragThePose() throws {
        var g=Seeded(state:11), target=Self.reference
        for i in target.vertices.indices where target.vertices[i].x > 5 && target.vertices[i].x < 19 {
            let d=LPSPoint(g.gaussian(),g.gaussian(),g.gaussian()).normalized!
            target.vertices[i]=target.vertices[i]+d*Double.random(in:0.5...2,using:&g)
        }
        let r=try fit(Self.scan,target.moved(known))
        XCTAssertLessThan(poseError(r.transform,known,on:Self.scan),0.05)
        XCTAssertEqual(r.issues.filter(\.isBlocking),[])
        XCTAssertGreaterThan(r.distribution.p95MM,0.2,"il residuo degli outlier resta nel referto")
        XCTAssertLessThan(r.distribution.medianMM,0.05)
    }
    /// Known limit, kept visible: when one end of the arch is bent as a block, the fit shares the error
    /// out by tilting. The pose is wrong at the bent end while the median residual stays small:
    /// only the tail of the distribution shows it.
    func testCoherentBendingShowsOnlyInTheTailOfTheResiduals() throws {
        var scan=Self.scan
        for i in scan.vertices.indices where scan.vertices[i].x > 13 { scan.vertices[i]=scan.vertices[i]+LPSPoint(0.3,-0.4,1.3) }
        let r=try fit(scan,Self.reference.moved(known))
        XCTAssertGreaterThan(r.distribution.p95MM,4*r.distribution.medianMM)
    }
    /// Reference covers only part of the arch: its cut edge must not attract the rest of the scan.
    func testPartialOverlapIsMeasuredNotHidden() throws {
        let partial=SyntheticArch(0..<8).mesh()
        let r=try fit(Self.scan,partial.moved(known))
        XCTAssertLessThan(poseError(r.transform,known,on:Self.scan),0.08)
        XCTAssertGreaterThan(r.overlap,0.5); XCTAssertLessThan(r.overlap,0.8)
        XCTAssertGreaterThan(r.distribution.maxMM,5); XCTAssertLessThan(r.overlapDistribution.p95MM,0.1)
    }
    func testTooLittleOverlapBlocks() throws {
        let r=try fit(Self.scan,SyntheticArch(0..<3).mesh().moved(known))
        XCTAssertTrue(r.issues.contains { if case .insufficientOverlap = $0 { return $0.isBlocking }; return false })
    }
    func testUnweldedSTLBehavesLikeTheSameMeshWelded() throws {
        let r=try fit(SyntheticArch.soup(Self.scan),SyntheticArch.soup(SyntheticArch(0..<8).mesh()).moved(known))
        XCTAssertLessThan(poseError(r.transform,known,on:Self.scan),0.08)
    }
    func testReversedWindingIsHandledAndReported() throws {
        var flipped=Self.scan; flipped.triangles=flipped.triangles.map { .init($0.a,$0.c,$0.b) }
        let r=try fit(flipped,Self.reference.moved(known))
        XCTAssertLessThan(poseError(r.transform,known,on:Self.scan),0.01)
        XCTAssertTrue(r.issues.contains(.reversedNormals))
    }
    func testHopelessStartIsNotReportedAsReliable() throws {
        let far=RigidTransform(axis:.init(0,0,1),degrees:14,translation:.init(5,3,0)).composed(with:known)
        let r=try? fit(Self.scan,Self.reference.moved(known),from:far)
        if let r, poseError(r.transform,known,on:Self.scan)>0.2 { XCTAssertFalse(r.issues.filter(\.isBlocking).isEmpty) }
    }

    // MARK: Degenerate geometry: the residual is excellent and the pose is meaningless.
    private func grid(_ n: Int,_ f: (Double,Double) -> LPSPoint) -> Mesh {
        var v=[LPSPoint](), t=[Triangle]()
        for i in 0...n { for j in 0...n { v.append(f(Double(i)/Double(n),Double(j)/Double(n))) } }
        for i in 0..<n { for j in 0..<n { let p=i*(n+1)+j; t += [.init(p,p+n+1,p+1),.init(p+1,p+n+1,p+n+2)] } }
        return .init(vertices:v,triangles:t)
    }
    /// Also with a rough reference: its facet noise must not pass for shape.
    private func assertUnderconstrained(_ name: String, small: Mesh, large: Mesh, file: StaticString = #filePath, line: UInt = #line) throws {
        for noise in [0.02,0.1] {
            let r=try fit(small.noisy(0.015,seed:7),large.noisy(noise,seed:8),from:.init(translation:.init(0.2,0.1,0.2)))
            XCTAssertTrue(r.issues.contains { if case .underconstrained = $0 { return $0.isBlocking }; return false },"\(name): vincolo \(r.constraint)",file:file,line:line)
            XCTAssertLessThan(r.overlapDistribution.rmsMM,0.1,name,file:file,line:line)
        }
    }
    /// One tooth fits well and still leaves room to turn: allowed, with the uncertainty declared.
    func testSingleToothDeclaresAnUncertaintyThatCoversTheRealError() throws {
        for tooth in [0,5] {
            let one=SyntheticArch(tooth..<tooth+1)
            let r=try fit(one.mesh(above:0.5).noisy(0.015,seed:3),one.mesh(rings:20,sectors:28).noisy(0.05,seed:4),from:.init(translation:.init(0.3,0.2,0.3)))
            XCTAssertGreaterThan(r.uncertaintyMM,poseError(r.transform,.identity,on:one.mesh(above:0.5)))
            XCTAssertGreaterThan(r.uncertaintyMM,3*r.overlapDistribution.rmsMM)
        }
    }
    func testPlaneIsUnderconstrained() throws {
        try assertUnderconstrained("piano",small:grid(12) { .init(16*$0-8,16*$1-8,0) },large:grid(20) { .init(30*$0-15,30*$1-15,0) })
    }
    func testCylinderIsUnderconstrained() throws {
        try assertUnderconstrained("cilindro",small:grid(14) { .init(6*cos(2.5*$0),6*sin(2.5*$0),12*$1-6) },
                                   large:grid(30) { .init(6*cos(4*$0-0.7),6*sin(4*$0-0.7),30*$1-15) })
    }
    func testSphereIsUnderconstrained() throws {
        func s(_ a: Double,_ b: Double) -> LPSPoint { .init(8*sin(a)*cos(b),8*sin(a)*sin(b),8*cos(a)) }
        try assertUnderconstrained("sfera",small:grid(14) { s(0.7+0.9*$0,1.2*$1) },large:grid(30) { s(0.3+1.8*$0,2.6*$1-0.7) })
    }

    // MARK: Directly on the CBCT, without any segmentation.
    func testScanOnVolumeWithoutSegmentation() throws {
        let pose=known.inverted, moved=Self.scan.moved(pose)   // scan in its own frame, volume in LPS
        let near=RigidTransform(axis:.init(1,-1,0.5),degrees:1.5,translation:.init(0.6,-0.5,0.5)).composed(with:known)
        let r=try SurfaceRegistration.refine(scan:moved,vertices:Set(moved.vertices.indices),
            reference:.volume(ArchSampler(arch:Self.arch)),initial:near,options:options())
        XCTAssertLessThan(poseError(r.transform,known,on:moved),0.1)
        XCTAssertEqual(r.issues.filter(\.isBlocking),[]); XCTAssertGreaterThan(r.overlap,0.8)
    }
    func testVolumeWithoutEdgesIsRefused() {
        struct Flat: VolumeSampling { var spacingMM: Double { 0.3 }; func intensity(at: LPSPoint) -> Double? { 100 } }
        XCTAssertThrowsError(try SurfaceRegistration.refine(scan:Self.scan,vertices:Set(Self.scan.vertices.indices),
            reference:.volume(Flat()),initial:.identity,options:options())) { XCTAssertEqual($0 as? RegistrationFailure,.insufficientOverlap) }
    }

    // MARK: Numbers in the report
    func testDistributionAgainstHandComputedValues() {
        let d=ResidualDistribution([1,2,3,4,10])!
        XCTAssertEqual(d.meanMM,4,accuracy:1e-12); XCTAssertEqual(d.medianMM,3); XCTAssertEqual(d.maxMM,10)
        XCTAssertEqual(d.rmsMM,sqrt(26),accuracy:1e-12); XCTAssertEqual(d.p95MM,8.8,accuracy:1e-12)
        XCTAssertEqual(d.histogram(edgesMM:[2,5]),[1,3,1],"classi: <2, da 2 a <5, da 5 in su")
        XCTAssertNil(ResidualDistribution([])); XCTAssertNil(ResidualDistribution([1,.nan]))
    }
    func testCancellationStopsTheFit() async {
        let scan=Self.scan, target=Self.reference, pose=start, o=options()
        let task=Task { () throws -> SurfaceReport in
            while !Task.isCancelled { await Task.yield() }
            return try SurfaceRegistration.refine(scan:scan,vertices:Set(scan.vertices.indices),
                reference:.surface(target,triangles:Set(target.triangles.indices)),initial:pose,options:o)
        }
        task.cancel()
        do { _=try await task.value; XCTFail("attesa cancellazione") } catch { XCTAssertTrue(error is CancellationError) }
    }
    func testRegionAroundLandmarks() {
        let m=Mesh(vertices:[.zero,.init(1,0,0),.init(5,0,0)],triangles:[.init(0,1,2)])
        XCTAssertEqual(SurfaceRegion.vertices(of:m,near:[.zero],radiusMM:1.5),[0,1])
        XCTAssertEqual(SurfaceRegion.vertices(of:m,near:[],radiusMM:1.5),[])
        XCTAssertEqual(SurfaceRegion.triangles(of:m,near:[.init(5,0,0)],radiusMM:1),[0])
    }
}
