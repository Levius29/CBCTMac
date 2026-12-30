import Foundation
import Core

/// Read-only access to volume intensities in patient LPS mm. The app adapts Imaging to this protocol:
/// no voxel index and no dependency between the two packages.
public protocol VolumeSampling: Sendable {
    /// Smallest voxel spacing, mm.
    var spacingMM: Double { get }
    /// nil outside the volume; grey values, never assumed to be Hounsfield units.
    func intensity(at point: LPSPoint) -> Double?
}
public enum RegistrationReference: Sendable {
    /// Mesh already in LPS. Only the listed triangles are used.
    case surface(Mesh,triangles: Set<Int>)
    /// Radiopaque-to-lucent edges of the CBCT, searched along the scan normals. No segmentation.
    /// `minimumContrast` in grey values; nil derives it from the edges found at the starting pose.
    case volume(any VolumeSampling,minimumContrast: Double? = nil)
}
/// One scan point paired with the reference: signed residual along `direction` (unit, LPS).
struct Correspondence { let residual: Double; let direction: Vec }
protocol CorrespondenceSource: Sendable {
    /// nil when there is no counterpart within `radius`, or only one that must not be trusted.
    func match(_ p: Vec, normal: Vec?, within radius: Double) -> Correspondence?
    /// Unsigned distance for the report; nil when it cannot be determined.
    func distance(_ p: Vec, normal: Vec?, within radius: Double) -> Double?
}
struct SurfaceSource: CorrespondenceSource {
    let tree: TriangleTree
    let minimumCosine: Double
    func match(_ p: Vec, normal: Vec?, within radius: Double) -> Correspondence? {
        // A point past the rim of a partial reference projects onto the rim: not a correspondence.
        guard let hit=tree.nearest(p,within:radius), !hit.onBoundary else { return nil }
        if let normal, normal.dot(hit.normal) < minimumCosine { return nil }
        let d=p-hit.point
        if hit.inside { return .init(residual:d.dot(hit.normal),direction:hit.normal) }
        guard let direction=d.unit else { return .init(residual:0,direction:hit.normal) }
        return .init(residual:d.length,direction:direction)
    }
    func distance(_ p: Vec, normal: Vec?, within radius: Double) -> Double? {
        tree.nearest(p,within:.infinity).map { $0.squared.squareRoot() }
    }
}
struct EdgeSource: CorrespondenceSource {
    let volume: any VolumeSampling
    var minimumContrast: Double
    private var half: Double { max(volume.spacingMM,0.1) }
    /// Strongest inside-bright edge on the normal through `p`: offset along the normal and contrast.
    func edge(_ p: Vec,_ n: Vec, within radius: Double) -> (offset: Double,contrast: Double)? {
        let step=half/2, reach=Int((radius/step).rounded(.up))
        // profile[i] sits at (i-reach-2)*step, two samples wider than the search on both sides.
        let profile=(-reach-2...reach+2).map { volume.intensity(at:(p+n*(Double($0)*step)).point) }
        var contrast=[Double](repeating:0,count:2*reach+1)
        for i in contrast.indices { if let a=profile[i], let b=profile[i+4], a.isFinite, b.isFinite { contrast[i]=a-b } }
        // Nearer edges win over slightly stronger distant ones (neighbouring teeth, restorations).
        func score(_ i: Int) -> Double { let t=Double(i-reach)*step/radius; return contrast[i]*(1-0.5*t*t) }
        guard contrast.count > 2, let k=(1..<contrast.count-1).max(by:{ score($0) < score($1) }),
              contrast[k] > 0, contrast[k] >= contrast[k-1], contrast[k] >= contrast[k+1] else { return nil }
        let curvature=contrast[k-1]-2*contrast[k]+contrast[k+1]
        let shift=curvature < 0 ? 0.5*(contrast[k-1]-contrast[k+1])/curvature : 0
        let offset=(Double(k-reach)+shift)*step
        return abs(offset) <= radius ? (offset,contrast[k]) : nil
    }
    func match(_ p: Vec, normal: Vec?, within radius: Double) -> Correspondence? {
        guard let normal, let e=edge(p,normal,within:radius), e.contrast >= minimumContrast else { return nil }
        return .init(residual:-e.offset,direction:normal)
    }
    func distance(_ p: Vec, normal: Vec?, within radius: Double) -> Double? {
        match(p,normal:normal,within:radius).map { abs($0.residual) }
    }
}
/// Region around picked landmarks: the practical way to say "these teeth" without listing indices.
public enum SurfaceRegion {
    public static func vertices(of mesh: Mesh, near centres: [LPSPoint], radiusMM: Double) -> Set<Int> {
        guard radiusMM.isFinite, radiusMM > 0 else { return [] }
        return Set(mesh.vertices.indices.filter { i in centres.contains { $0.distance(to:mesh.vertices[i]) <= radiusMM } })
    }
    /// Triangles with at least one vertex in the region.
    public static func triangles(of mesh: Mesh, near centres: [LPSPoint], radiusMM: Double) -> Set<Int> {
        let near=vertices(of:mesh,near:centres,radiusMM:radiusMM)
        return Set(mesh.triangles.indices.filter { let t=mesh.triangles[$0]; return near.contains(t.a) || near.contains(t.b) || near.contains(t.c) })
    }
}
