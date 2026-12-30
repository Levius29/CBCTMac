import Foundation
import Core

public enum RegistrationFailure: Error, Equatable {
    case invalidMesh, invalidSelection, invalidSettings, insufficientOverlap, stalePreview, missingVolume, unsupportedFormat, malformedFile, unitRequired
}

/// Explicit selections: scan vertices on teeth, target triangles on teeth in LPS.
/// Exclusion indices must be supplied by the caller for known metal artifacts.
public struct DentalSelection: Sendable {
    public let scanVertices, targetTriangles, excludedScanVertices, excludedTargetTriangles: Set<Int>
    public init(scanVertices: Set<Int>, targetTriangles: Set<Int>, excludedScanVertices: Set<Int> = [], excludedTargetTriangles: Set<Int> = []) {
        self.scanVertices = scanVertices; self.targetTriangles = targetTriangles
        self.excludedScanVertices = excludedScanVertices; self.excludedTargetTriangles = excludedTargetTriangles
    }
}
public struct SurfaceReport: Sendable {
    public let meanMM, maxMM, rmsMM: Double
    /// One entry per scan vertex; nil means outside the dental selection or masked.
    public let distancesMM: [Double?]
    public let iterations: Int
    public let converged: Bool
    public let inlierCount: Int
    public let transform: RigidTransform
    /// Fixed legend selected by caller, not a clinical tolerance. Gray = excluded.
    public func colors(scaleMM: Double) -> [ResidualColor] {
        distancesMM.map { value in
            guard let d = value, scaleMM.isFinite, scaleMM > 0 else { return .init(r: 0.5,g: 0.5,b: 0.5) }
            let t = min(1,max(0,d/scaleMM))
            return .init(r: min(1,2*t),g: min(1,2*(1-t)),b: 0)
        }
    }
}
public struct ResidualColor: Equatable, Sendable {
    public let r,g,b: Double
}
private struct Face: Sendable {
    let a,b,c: LPSPoint
    var center: LPSPoint { (a+b+c)/3 }
    // Closest point on a nondegenerate triangle, including edges and vertices.
    func closest(_ p: LPSPoint) -> LPSPoint {
        let ab=b-a, ac=c-a, ap=p-a
        let d1=ab.dot(ap), d2=ac.dot(ap)
        if d1 <= 0 && d2 <= 0 { return a }
        let bp=p-b, d3=ab.dot(bp), d4=ac.dot(bp)
        if d3 >= 0 && d4 <= d3 { return b }
        let vc=d1*d4-d3*d2
        if vc <= 0 && d1 >= 0 && d3 <= 0 { return a+ab*(d1/(d1-d3)) }
        let cp=p-c, d5=ab.dot(cp), d6=ac.dot(cp)
        if d6 >= 0 && d5 <= d6 { return c }
        let vb=d5*d2-d1*d6
        if vb <= 0 && d2 >= 0 && d6 <= 0 { return a+ac*(d2/(d2-d6)) }
        let va=d3*d6-d5*d4
        if va <= 0 && d4-d3 >= 0 && d5-d6 >= 0 { return b+(c-b)*((d4-d3)/((d4-d3)+(d5-d6))) }
        let inv=1/(va+vb+vc)
        return a+ab*(vb*inv)+ac*(vc*inv)
    }
}
private struct Bounds: Sendable {
    let lo,hi: LPSPoint
    init(_ faces: [Face]) {
        var l=faces[0].a, h=l
        for f in faces { for p in [f.a,f.b,f.c] {
            l = .init(min(l.x,p.x),min(l.y,p.y),min(l.z,p.z))
            h = .init(max(h.x,p.x),max(h.y,p.y),max(h.z,p.z))
        }}
        lo=l; hi=h
    }
    func distance2(_ p: LPSPoint) -> Double {
        let x=max(0,max(lo.x-p.x,p.x-hi.x)), y=max(0,max(lo.y-p.y,p.y-hi.y)), z=max(0,max(lo.z-p.z,p.z-hi.z))
        return x*x+y*y+z*z
    }
}
private indirect enum BVH: Sendable {
    case leaf(Bounds,[Face]), node(Bounds,BVH,BVH)
    var bounds: Bounds { switch self { case .leaf(let b,_), .node(let b,_,_): return b } }
    init(_ faces: [Face]) {
        let b=Bounds(faces)
        if faces.count <= 8 { self = .leaf(b,faces); return }
        let d=b.hi-b.lo
        let axis = d.x >= max(d.y,d.z) ? 0 : (d.y >= d.z ? 1 : 2)
        func component(_ p: LPSPoint) -> Double { axis == 0 ? p.x : (axis == 1 ? p.y : p.z) }
        let sorted=faces.sorted { component($0.center) < component($1.center) }
        let m=sorted.count/2
        self = .node(b,BVH(Array(sorted[..<m])),BVH(Array(sorted[m...])))
    }
    func nearest(_ p: LPSPoint, best: inout LPSPoint, distance: inout Double) {
        guard bounds.distance2(p) <= distance else { return }
        switch self {
        case .leaf(_,let faces):
            for f in faces { let q=f.closest(p), d=(p-q).lengthSquared
                if d < distance { best=q; distance=d }
            }
        case .node(_,let a,let b):
            if a.bounds.distance2(p) <= b.bounds.distance2(p) {
                a.nearest(p,best:&best,distance:&distance); b.nearest(p,best:&best,distance:&distance)
            } else { b.nearest(p,best:&best,distance:&distance); a.nearest(p,best:&best,distance:&distance) }
        }
    }
    func nearest(_ p: LPSPoint) -> (LPSPoint,Double) {
        var best=LPSPoint.zero, d=Double.infinity
        nearest(p,best:&best,distance:&d)
        return (best,sqrt(d))
    }
}
public enum SurfaceRegistration {
    /// Point-to-triangle ICP with an explicit dental mask and a distance cutoff.
    /// The report includes all selected residuals, not just the inliers used for fitting.
    public static func refine(scan: Mesh, targetLPS: Mesh, selection: DentalSelection,
                              initial: RigidTransform, cutoffMM: Double = 2,
                              maxIterations: Int = 50, toleranceMM: Double = 0.0001) throws -> SurfaceReport {
        guard scan.isValid, targetLPS.isValid, initial.isValid else { throw RegistrationFailure.invalidMesh }
        guard cutoffMM.isFinite, cutoffMM > 0, toleranceMM.isFinite, toleranceMM > 0, (1...500).contains(maxIterations) else { throw RegistrationFailure.invalidSettings }
        guard selection.scanVertices.union(selection.excludedScanVertices).allSatisfy(scan.vertices.indices.contains),
              selection.targetTriangles.union(selection.excludedTargetTriangles).allSatisfy(targetLPS.triangles.indices.contains) else { throw RegistrationFailure.invalidSelection }
        let indices=selection.scanVertices.subtracting(selection.excludedScanVertices).sorted()
        let faces=selection.targetTriangles.subtracting(selection.excludedTargetTriangles).sorted().compactMap { i -> Face? in
            let t=targetLPS.triangles[i], a=targetLPS.vertices[t.a], b=targetLPS.vertices[t.b], c=targetLPS.vertices[t.c]
            return (b-a).cross(c-a).lengthSquared > 1e-20 ? Face(a:a,b:b,c:c) : nil
        }
        guard indices.count >= 3, !faces.isEmpty else { throw RegistrationFailure.invalidSelection }
        let tree=BVH(faces)
        var pose=initial, converged=false, iterations=0
        for step in 1...maxIterations {
            var source=[LPSPoint](), target=[LPSPoint]()
            for i in indices {
                let (q,d)=tree.nearest(pose.applying(to:scan.vertices[i]))
                if d <= cutoffMM { source.append(scan.vertices[i]); target.append(q) }
            }
            guard source.count >= 3 else { throw RegistrationFailure.insufficientOverlap }
            let next=try PointRegistration.align(source:source,target:target).transform
            let movement=source.map { next.applying(to:$0).distance(to:pose.applying(to:$0)) }.max() ?? .infinity
            pose=next; iterations=step
            if movement <= toleranceMM { converged=true; break }
        }
        var distances=[Double?](repeating:nil,count:scan.vertices.count), sum=0.0, squares=0.0, maximum=0.0, inliers=0
        for i in indices {
            let (_,d)=tree.nearest(pose.applying(to:scan.vertices[i]))
            guard d.isFinite else { throw RegistrationFailure.invalidMesh }
            distances[i]=d; sum+=d; squares+=d*d; maximum=max(maximum,d)
            if d <= cutoffMM { inliers+=1 }
        }
        guard inliers >= 3, sum.isFinite, squares.isFinite else { throw RegistrationFailure.insufficientOverlap }
        return .init(meanMM:sum/Double(indices.count),maxMM:maximum,rmsMM:sqrt(squares/Double(indices.count)),
                     distancesMM:distances,iterations:iterations,converged:converged,inlierCount:inliers,transform:pose)
    }
}

/// A transient proposal, not a second editable case. Only confirm writes to CaseStore.
public struct RegistrationPreview: Sendable {
    private let baseline: Core.Case
    public let scan: Scan
    public let report: SurfaceReport
    private init(baseline: Core.Case, scan: Scan, report: SurfaceReport) {
        self.baseline=baseline; self.scan=scan; self.report=report
    }
    public static func prepare(store: CaseStore, scan: Scan, sourceLandmarks: [LPSPoint],
                               targetLandmarksLPS: [LPSPoint], targetLPS: Mesh, selection: DentalSelection,
                               cutoffMM: Double = 2) throws -> Self {
        guard store.value.volume != nil else { throw RegistrationFailure.missingVolume }
        guard let mesh=scan.geometry.mesh else { throw RegistrationFailure.invalidMesh }
        if let old=store.value.scans.first(where: {$0.id == scan.id}), old != scan { throw RegistrationFailure.stalePreview }
        let initial=try PointRegistration.align(source:sourceLandmarks,target:targetLandmarksLPS).transform
        let report=try SurfaceRegistration.refine(scan:mesh,targetLPS:targetLPS,selection:selection,initial:initial,cutoffMM:cutoffMM)
        var aligned=scan; aligned.geometry.transform=report.transform
        return .init(baseline:store.value,scan:aligned,report:report)
    }
    /// Invoke only on explicit user approval. Any case edit since preview forces a new proposal.
    public func confirm(in store: inout CaseStore) throws {
        guard store.value == baseline else { throw RegistrationFailure.stalePreview }
        guard report.converged else { throw RegistrationFailure.insufficientOverlap }
        try store.edit { value in
            if let i=value.scans.firstIndex(where: {$0.id == scan.id}) { value.scans[i]=scan }
            else { value.scans.append(scan) }
        }
    }
}
public struct SectionSegment: Equatable, Sendable { public let a,b: LPSPoint }
public enum ScanSections {
    /// Intersection of the transformed triangle mesh with an arbitrary LPS plane.
    /// Coplanar faces are skipped (ambiguous section); segments are not stitched.
    public static func contour(mesh: Mesh, pose: RigidTransform, origin: LPSPoint, normal: LPSPoint) throws -> [SectionSegment] {
        guard mesh.isValid, pose.isValid, origin.isFinite, let n=normal.normalized else { throw RegistrationFailure.invalidMesh }
        let vertices=mesh.vertices.map { pose.applying(to:$0) }
        let eps=1e-8
        var output=[SectionSegment]()
        for t in mesh.triangles {
            let p=[vertices[t.a],vertices[t.b],vertices[t.c]], d=p.map { ($0-origin).dot(n) }
            if d.allSatisfy({abs($0)<=eps}) { continue }
            var hits=[LPSPoint]()
            for i in 0..<3 {
                let j=(i+1)%3
                if abs(d[i])<=eps { hits.append(p[i]) }
                if (d[i] > eps && d[j] < -eps) || (d[i] < -eps && d[j] > eps) {
                    hits.append(p[i]+(p[j]-p[i])*(d[i]/(d[i]-d[j])))
                }
            }
            if hits.count==2, hits[0].distance(to:hits[1])>eps { output.append(.init(a:hits[0],b:hits[1])) }
        }
        return output
    }
}
/// Reserved extension point only; facial scans are not accepted by dental registration.
public enum RegistrationScanKind: Sendable { case intraoral, facialReserved }
