import Foundation
import Core

public struct LandmarkPair: Equatable, Sendable {
    public let source, target: LPSPoint
    public init(source: LPSPoint, target: LPSPoint) { self.source = source; self.target = target }
}
public struct LandmarkFit: Equatable, Sendable {
    public let transform: RigidTransform
    public let rmsMM, maxMM: Double
}
public enum FaceRegistration {
    private typealias V = SIMD3<Double>
    private static func vec(_ p: LPSPoint) -> V { V(p.x,p.y,p.z) }
    private static func point(_ v: V) -> LPSPoint { LPSPoint(v.x,v.y,v.z) }
    private static func dot(_ a: V, _ b: V) -> Double { a.x*b.x+a.y*b.y+a.z*b.z }
    private static func cross(_ a: V, _ b: V) -> V { V(a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x) }
    private static func norm(_ a: V) -> Double { sqrt(dot(a,a)) }
    private static func frame(_ a: V, _ b: V, _ c: V) throws -> [V] {
        let ab = b-a, ac = c-a, l = norm(ab), k = norm(ac)
        guard l.isFinite, k.isFinite, l > 1e-6, k > 1e-6 else { throw FaceScanError.invalid("Coincident landmarks") }
        let x = ab/l, w = cross(x,ac/k), n = norm(w)
        guard n > 1e-4 else { throw FaceScanError.invalid("Collinear landmarks") }
        let z = w/n
        return [x,cross(z,x),z]
    }
    /// Exact three-anchor frame registration, not ICP or least-squares fitting.
    /// Additional landmarks are independent residual checks; first three must be well separated.
    public static func fit(_ pairs: [LandmarkPair]) throws -> LandmarkFit {
        guard pairs.count >= 3, pairs.allSatisfy({ $0.source.isFinite && $0.target.isFinite }) else {
            throw FaceScanError.invalid("At least three finite corresponding landmarks required")
        }
        let s = try frame(vec(pairs[0].source),vec(pairs[1].source),vec(pairs[2].source))
        let t = try frame(vec(pairs[0].target),vec(pairs[1].target),vec(pairs[2].target))
        func rotate(_ p: V) -> V { t[0]*dot(s[0],p)+t[1]*dot(s[1],p)+t[2]*dot(s[2],p) }
        let a = rotate(V(1,0,0)), b = rotate(V(0,1,0)), c = rotate(V(0,0,1))
        let trace = a.x+b.y+c.z
        var q: SIMD4<Double>
        if trace > 0 {
            let k = sqrt(1+trace)*2
            q = SIMD4((b.z-c.y)/k,(c.x-a.z)/k,(a.y-b.x)/k,k/4)
        } else if a.x > b.y && a.x > c.z {
            let k = sqrt(1+a.x-b.y-c.z)*2
            q = SIMD4(k/4,(a.y+b.x)/k,(a.z+c.x)/k,(b.z-c.y)/k)
        } else if b.y > c.z {
            let k = sqrt(1+b.y-a.x-c.z)*2
            q = SIMD4((a.y+b.x)/k,k/4,(b.z+c.y)/k,(c.x-a.z)/k)
        } else {
            let k = sqrt(1+c.z-a.x-b.y)*2
            q = SIMD4((a.z+c.x)/k,(b.z+c.y)/k,k/4,(a.y-b.x)/k)
        }
        q /= sqrt(q.x*q.x+q.y*q.y+q.z*q.z+q.w*q.w)
        // Align centroids of the three fitting anchors; additional points remain checks.
        let sourceCentre = pairs.prefix(3).map { vec($0.source) }.reduce(V.zero,+)/3
        let targetCentre = pairs.prefix(3).map { vec($0.target) }.reduce(V.zero,+)/3
        let transform = RigidTransform(translation: point(targetCentre-rotate(sourceCentre)), qx: q.x,qy: q.y,qz: q.z,qw: q.w)
        guard transform.isValid else { throw FaceScanError.invalid("Invalid rigid transform") }
        let errors = pairs.map { norm(vec(transform.applying(to: $0.source))-vec($0.target)) }
        let rms = sqrt(errors.reduce(0) { $0+$1*$1 } / Double(errors.count))
        guard rms.isFinite else { throw FaceScanError.invalid("Invalid residual") }
        return LandmarkFit(transform: transform, rmsMM: rms, maxMM: errors.max() ?? 0)
    }
    /// Both registrations are computed in LPS. Face correspondences target the IOS local frame.
    public static func propose(face: Scan, intraoral: Scan, volume: Volume,
                               intraoralToLPS: [LandmarkPair], faceToIntraoral: [LandmarkPair]) throws -> RegistrationProposal {
        guard face.id != intraoral.id, volume.geometry.transform == .identity,
              face.geometry.mesh?.isValid == true, intraoral.geometry.mesh?.isValid == true else {
            throw FaceScanError.invalid("Distinct scans and LPS volume required")
        }
        let oralFit = try fit(intraoralToLPS)
        let faceFit = try fit(faceToIntraoral.map {
            LandmarkPair(source: $0.source, target: oralFit.transform.applying(to: $0.target))
        })
        return RegistrationProposal(face: face, intraoral: intraoral, volume: volume, oralFit: oralFit, faceFit: faceFit)
    }
}
public struct RegistrationProposal: Sendable {
    fileprivate let face: Scan
    fileprivate let intraoral: Scan
    fileprivate let volume: Volume
    public let oralFit, faceFit: LandmarkFit
    /// Explicit confirmation, one CaseStore transaction. Tolerance is set by the caller,
    /// not a clinical claim. Reject stale inputs rather than applying a stale pose.
    public func apply(to store: inout CaseStore, maximumResidualMM: Double) throws {
        guard maximumResidualMM.isFinite, maximumResidualMM >= 0,
              oralFit.maxMM <= maximumResidualMM, faceFit.maxMM <= maximumResidualMM else {
            throw FaceScanError.invalid("Residual exceeds selected tolerance")
        }
        try store.edit { value in
            guard value.volume == volume,
                  let f = value.scans.firstIndex(where: { $0 == face }),
                  let i = value.scans.firstIndex(where: { $0 == intraoral }) else { throw FaceScanError.staleRegistration }
            value.scans[f].geometry.transform = faceFit.transform
            value.scans[i].geometry.transform = oralFit.transform
        }
    }
}
