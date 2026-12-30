import Foundation
import Core

public struct ICPOptions: Sendable {
    public var maximumIterations = 35
    public var maximumDistanceMM = 3.0
    public var convergenceMM = 0.0001
    public var retainedFraction = 0.85
    public var minimumOverlap = 0.5
    public var sampleLimit = 2000
    public init() {}
}
public struct ICPResult: Sendable {
    public let transform: RigidTransform
    public let rmsMM: Double
    public let overlap: Double
    public let iterations: Int
    public let converged: Bool
}
/// Local point-to-point refinement. Use only a manually selected common surface,
/// e.g. exposed teeth or registration markers, not skin versus enamel.
public enum FaceICP {
    private typealias V = SIMD3<Double>
    private static func v(_ p: LPSPoint) -> V { V(p.x,p.y,p.z) }
    private static func p(_ x: V) -> LPSPoint { LPSPoint(x.x,x.y,x.z) }
    private static func dot(_ a: V,_ b: V) -> Double { a.x*b.x+a.y*b.y+a.z*b.z }
    private static func norm2(_ x: V) -> Double { dot(x,x) }
    private static func cross(_ a: V,_ b: V) -> V {
        V(a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x)
    }
    private indirect enum KD {
        case empty
        case node(V,Int,KD,KD)
        static func make(_ values: [V], depth: Int = 0) -> KD {
            guard !values.isEmpty else { return .empty }
            let axis = depth % 3
            let sorted = values.sorted { $0[axis] < $1[axis] }
            let i = sorted.count/2
            return .node(sorted[i],axis,make(Array(sorted[..<i]),depth: depth+1),
                         make(Array(sorted[(i+1)...]),depth: depth+1))
        }
        func nearest(_ query: V, best: inout (V,Double)?) {
            switch self {
            case .empty: return
            case let .node(point,axis,left,right):
                let distance = FaceICP.norm2(point-query)
                if best == nil || distance < best!.1 { best = (point,distance) }
                let delta = query[axis]-point[axis]
                let near = delta < 0 ? left : right, far = delta < 0 ? right : left
                near.nearest(query,best: &best)
                if delta*delta <= (best?.1 ?? .infinity) { far.nearest(query,best: &best) }
            }
        }
    }
    private struct Match { let source,target: V; let distance: Double }
    private static func sample(_ input: [LPSPoint], limit: Int) -> [V] {
        let n = min(input.count,limit)
        return (0..<n).map { v(input[Int(Double($0)*Double(input.count)/Double(n))]) }
    }
    private static func hasArea(_ points: [V]) -> Bool {
        guard let a = points.first, let b = points.max(by: { norm2($0-a) < norm2($1-a) }) else { return false }
        let length2 = norm2(b-a)
        return length2 > 1e-12 && points.contains { norm2(cross(b-a,$0-a)) > length2*length2*1e-10 }
    }
    /// Horn's proper rigid least-squares fit via Jacobi eigensolver on a symmetric 4x4 matrix.
    private static func solve(_ matches: [Match]) throws -> RigidTransform {
        let xs = matches.map(\.source), ys = matches.map(\.target)
        guard hasArea(xs), hasArea(ys) else { throw FaceScanError.invalid("Degenerate ICP correspondences") }
        let x0 = xs.reduce(V.zero,+)/Double(xs.count), y0 = ys.reduce(V.zero,+)/Double(ys.count)
        var s = Array(repeating: Array(repeating: 0.0,count: 3),count: 3)
        for (x,y) in zip(xs,ys) {
            let a = x-x0, b = y-y0
            for i in 0..<3 { for j in 0..<3 { s[i][j] += a[i]*b[j] } }
        }
        let xx=s[0][0], xy=s[0][1], xz=s[0][2], yx=s[1][0], yy=s[1][1], yz=s[1][2], zx=s[2][0], zy=s[2][1], zz=s[2][2]
        var a = [[xx+yy+zz,yz-zy,zx-xz,xy-yx],
                 [yz-zy,xx-yy-zz,xy+yx,zx+xz],
                 [zx-xz,xy+yx,-xx+yy-zz,yz+zy],
                 [xy-yx,zx+xz,yz+zy,-xx-yy+zz]]
        let scale = a.flatMap { $0 }.map(abs).max() ?? 0
        guard scale.isFinite, scale > 0 else { throw FaceScanError.invalid("Invalid covariance") }
        a = a.map { $0.map { $0/scale } }
        var e = (0..<4).map { i in (0..<4).map { j in i == j ? 1.0 : 0.0 } }
        for _ in 0..<80 {
            var i=0, j=1
            for u in 0..<4 { for w in (u+1)..<4 { if abs(a[u][w]) > abs(a[i][j]) { i=u; j=w } } }
            if abs(a[i][j]) < 1e-14 { break }
            let angle = 0.5*atan2(2*a[i][j],a[j][j]-a[i][i])
            let c=cos(angle), t=sin(angle), ii=a[i][i], jj=a[j][j], ij=a[i][j]
            for k in 0..<4 where k != i && k != j {
                let ki=a[k][i], kj=a[k][j]
                a[k][i]=c*ki-t*kj; a[i][k]=a[k][i]
                a[k][j]=t*ki+c*kj; a[j][k]=a[k][j]
            }
            a[i][i]=c*c*ii-2*c*t*ij+t*t*jj
            a[j][j]=t*t*ii+2*c*t*ij+c*c*jj
            a[i][j]=0; a[j][i]=0
            for k in 0..<4 { let ei=e[k][i], ej=e[k][j]; e[k][i]=c*ei-t*ej; e[k][j]=t*ei+c*ej }
        }
        let k = (0..<4).max { a[$0][$0] < a[$1][$1] }!
        let q = e.map { $0[k] }, n = sqrt(q.reduce(0) { $0+$1*$1 })
        var transform = RigidTransform(qx:q[1]/n,qy:q[2]/n,qz:q[3]/n,qw:q[0]/n)
        transform.translation = p(y0-v(transform.applying(to:p(x0))))
        guard transform.isValid else { throw FaceScanError.invalid("Invalid ICP transform") }
        return transform
    }
    public static func refine(source: [LPSPoint], targetLPS: [LPSPoint],
                              initial: RigidTransform, options o: ICPOptions = .init()) throws -> ICPResult {
        guard source.count >= 3, targetLPS.count >= 3, initial.isValid,
              source.allSatisfy(\.isFinite), targetLPS.allSatisfy(\.isFinite),
              (1...200).contains(o.maximumIterations), (3...10000).contains(o.sampleLimit),
              o.maximumDistanceMM.isFinite, o.maximumDistanceMM > 0, o.maximumDistanceMM < 1000,
              o.convergenceMM.isFinite, o.convergenceMM > 0,
              o.retainedFraction.isFinite, (0.1...1).contains(o.retainedFraction),
              o.minimumOverlap.isFinite, (0.1...1).contains(o.minimumOverlap) else {
            throw FaceScanError.invalid("Invalid ICP inputs")
        }
        let xs=sample(source,limit:o.sampleLimit), ys=sample(targetLPS,limit:o.sampleLimit)
        guard hasArea(xs), hasArea(ys) else { throw FaceScanError.invalid("Degenerate ICP surface") }
        let tree=KD.make(ys)
        func matches(_ t: RigidTransform) throws -> ([Match],Double,Double) {
            var m: [Match]=[]
            for x in xs {
                var best: (V,Double)?
                tree.nearest(v(t.applying(to:p(x))),best:&best)
                if let b=best, b.1 <= o.maximumDistanceMM*o.maximumDistanceMM {
                    m.append(Match(source:x,target:b.0,distance:b.1))
                }
            }
            let overlap=Double(m.count)/Double(xs.count)
            guard m.count >= 3, overlap >= o.minimumOverlap else { throw FaceScanError.invalid("Insufficient ICP overlap") }
            let keep=max(3,Int(Double(m.count)*o.retainedFraction))
            m=Array(m.sorted { $0.distance < $1.distance }.prefix(keep))
            let rms=sqrt(m.reduce(0) { $0+$1.distance }/Double(m.count))
            return (m,overlap,rms)
        }
        var transform=initial
        var state=try matches(transform)
        for i in 1...o.maximumIterations {
            let next=try solve(state.0)
            let nextState=try matches(next)
            // Bound convergence by actual vertex displacement, not just RMS plateau.
            let step=sqrt(xs.reduce(0) { $0+norm2(v(next.applying(to:p($1)))-v(transform.applying(to:p($1)))) }/Double(xs.count))
            transform=next; state=nextState
            if step <= o.convergenceMM {
                return ICPResult(transform:transform,rmsMM:state.2,overlap:state.1,iterations:i,converged:true)
            }
        }
        return ICPResult(transform:transform,rmsMM:state.2,overlap:state.1,iterations:o.maximumIterations,converged:false)
    }
}
