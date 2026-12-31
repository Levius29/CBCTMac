import Foundation
import Core
@testable import Registration

/// Deterministic generator: a failing test must fail again with the same numbers.
struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z=state; z=(z^(z>>30)) &* 0xBF58476D1CE4E5B9; z=(z^(z>>27)) &* 0x94D049BB133111EB
        return z^(z>>31)
    }
    mutating func gaussian() -> Double {
        sqrt(-2*log(Double.random(in:1e-12...1,using:&self)))*cos(2*Double.pi*Double.random(in:0...1,using:&self))
    }
}

/// Fully synthetic dental arch: star-shaped teeth with cusps and different sizes along a parabola.
/// The same analytic shape gives the scan mesh, the reference mesh and the CBCT intensities.
struct SyntheticArch {
    struct Tooth { let center, tangent, outward: LPSPoint; let a, b, h: Double; let phase: Double }
    let teeth: [Tooth]
    init(_ range: Range<Int> = 0..<12) {
        teeth=range.map { k in
            let u=(Double(k)-5.5)*4.6, slope=0.075*u, n=sqrt(1+slope*slope)
            let t=LPSPoint(1/n,slope/n,0)
            let molar=abs(Double(k)-5.5)>3
            return Tooth(center:.init(u,0.0375*u*u,0.3*sin(Double(k))),tangent:t,outward:.init(slope/n,-1/n,0),
                         a:(molar ? 2.9:2.1)+0.15*sin(Double(k)*1.7),b:molar ? 3.6:2.2,h:molar ? 4.2:5.2,phase:0.4*Double(k))
        }
    }
    private func radius(_ t: Tooth,_ x: Double,_ y: Double,_ z: Double) -> Double {
        let ellipsoid=1/sqrt(x*x/(t.a*t.a)+y*y/(t.b*t.b)+z*z/(t.h*t.h))
        return ellipsoid*(1+0.10*z*z*cos(4*atan2(y,x)+t.phase)*(x*x+y*y))
    }
    /// Crown portion only when `above` is set; triangles buried in a neighbouring tooth are removed.
    func mesh(above z0: Double = -.infinity, rings: Int = 14, sectors: Int = 20, offsetMM: Double = 0) -> Mesh {
        var vertices=[LPSPoint](), triangles=[Triangle]()
        for (k,t) in teeth.enumerated() {
            let base=vertices.count
            for i in 0...rings { for j in 0..<sectors {
                let polar=Double.pi*(0.02+0.96*Double(i)/Double(rings)), azimuth=2*Double.pi*Double(j)/Double(sectors)
                let x=sin(polar)*cos(azimuth), y=sin(polar)*sin(azimuth), z=cos(polar), r=radius(t,x,y,z)+offsetMM
                vertices.append(t.center+t.tangent*(x*r)+t.outward*(y*r)+LPSPoint(0,0,z*r))
            } }
            for i in 0..<rings { for j in 0..<sectors {
                let p=base+i*sectors+j, q=base+i*sectors+(j+1)%sectors
                for f in [Triangle(p,p+sectors,q),Triangle(q,p+sectors,q+sectors)] {
                    let points=[f.a,f.b,f.c].map { vertices[$0] }
                    guard points.allSatisfy({ $0.z>=z0 && !buried($0,except:k) }) else { continue }
                    triangles.append(f)
                }
            } }
        }
        return Self.compact(.init(vertices:vertices,triangles:triangles))
    }
    private func depth(_ t: Tooth,_ p: LPSPoint) -> Double {
        let d=p-t.center, n=d.length
        guard n>1e-9 else { return 1 }
        return radius(t,d.dot(t.tangent)/n,d.dot(t.outward)/n,d.z/n)-n
    }
    private func buried(_ p: LPSPoint, except k: Int) -> Bool { teeth.indices.contains { $0 != k && depth(teeth[$0],p)>0 } }
    /// 2000 inside, 100 outside, blurred over `blurMM` with the half level on the analytic surface.
    func intensity(_ p: LPSPoint, blurMM: Double = 0.35) -> Double {
        let d=teeth.map { depth($0,p) }.max() ?? -1
        return 100+1900/(1+exp(-4*d/blurMM))
    }
    static func compact(_ m: Mesh) -> Mesh {
        var map=[Int:Int](), vertices=[LPSPoint]()
        func id(_ i: Int) -> Int { if let v=map[i] { return v }; map[i]=vertices.count; vertices.append(m.vertices[i]); return map[i]! }
        let triangles=m.triangles.map { Triangle(id($0.a),id($0.b),id($0.c)) }
        return .init(vertices:vertices,triangles:triangles)
    }
    /// STL-like: every triangle owns its three vertices.
    static func soup(_ m: Mesh) -> Mesh {
        var v=[LPSPoint](), t=[Triangle]()
        for f in m.triangles { t.append(.init(v.count,v.count+1,v.count+2)); v += [m.vertices[f.a],m.vertices[f.b],m.vertices[f.c]] }
        return .init(vertices:v,triangles:t)
    }
}
struct ArchSampler: VolumeSampling {
    let arch: SyntheticArch
    var spacingMM: Double { 0.3 }
    func intensity(at p: LPSPoint) -> Double? { abs(p.x)<60 && abs(p.y)<60 && abs(p.z)<30 ? arch.intensity(p) : nil }
}
extension RigidTransform {
    init(axis: LPSPoint, degrees: Double, translation: LPSPoint) {
        let u=axis.normalized!, h=degrees*Double.pi/360
        self.init(translation:translation,qx:u.x*sin(h),qy:u.y*sin(h),qz:u.z*sin(h),qw:cos(h))
    }
    var inverted: RigidTransform {
        let r=RigidTransform(qx:-qx,qy:-qy,qz:-qz,qw:qw)
        return .init(translation:r.applying(to:translation)*(-1),qx:-qx,qy:-qy,qz:-qz,qw:qw)
    }
}
extension Mesh {
    func moved(_ t: RigidTransform) -> Mesh { .init(vertices:vertices.map { t.applying(to:$0) },triangles:triangles) }
    func noisy(_ sigma: Double, seed: UInt64) -> Mesh {
        var g=Seeded(state:seed)
        return .init(vertices:vertices.map { $0+LPSPoint(g.gaussian(),g.gaussian(),g.gaussian())*sigma },triangles:triangles)
    }
}
/// Largest displacement between two poses over the scan: the error that matters at the implant site.
func poseError(_ a: RigidTransform,_ b: RigidTransform, on mesh: Mesh) -> Double {
    mesh.vertices.map { a.applying(to:$0).distance(to:b.applying(to:$0)) }.max() ?? .infinity
}
