import Foundation
import Core

typealias Vec = SIMD3<Double>
extension SIMD3 where Scalar == Double {
    init(_ p: LPSPoint) { self.init(p.x,p.y,p.z) }
    var point: LPSPoint { .init(x,y,z) }
    func dot(_ b: Self) -> Double { x*b.x+y*b.y+z*b.z }
    func cross(_ b: Self) -> Self { .init(y*b.z-z*b.y,z*b.x-x*b.z,x*b.y-y*b.x) }
    var length: Double { dot(self).squareRoot() }
    var unit: Self? { let n=length; return n > 1e-12 && n.isFinite ? self/n : nil }
}
/// Rotation matrix form of a RigidTransform, for the inner loops.
struct Pose: Sendable {
    let x, y, z, t: Vec
    init(_ r: RigidTransform) {
        t=Vec(r.translation)
        func axis(_ p: LPSPoint) -> Vec { Vec(r.applying(to:p))-Vec(r.translation) }
        x=axis(.init(1,0,0)); y=axis(.init(0,1,0)); z=axis(.init(0,0,1))
    }
    func rotating(_ v: Vec) -> Vec { x*v.x+y*v.y+z*v.z }
    func applying(_ v: Vec) -> Vec { rotating(v)+t }
}
extension RigidTransform {
    /// self after `first`, renormalised so that repeated products stay proper rotations.
    func composed(with first: RigidTransform) -> RigidTransform {
        let w=qw*first.qw-qx*first.qx-qy*first.qy-qz*first.qz
        let x=qw*first.qx+qx*first.qw+qy*first.qz-qz*first.qy
        let y=qw*first.qy-qx*first.qz+qy*first.qw+qz*first.qx
        let z=qw*first.qz+qx*first.qy-qy*first.qx+qz*first.qw
        let n=(w*w+x*x+y*y+z*z).squareRoot()
        return .init(translation:applying(to:first.translation),qx:x/n,qy:y/n,qz:z/n,qw:w/n)
    }
    /// Rotation vector (radians) about `centre`, then translation.
    init(rotation: Vec, about centre: Vec, translation: Vec) {
        let angle=rotation.length, k=angle > 1e-12 ? sin(angle/2)/angle : 0.5
        let raw=[rotation.x*k,rotation.y*k,rotation.z*k,cos(angle/2)]
        let n=raw.reduce(0) { $0+$1*$1 }.squareRoot()
        self.init(qx:raw[0]/n,qy:raw[1]/n,qz:raw[2]/n,qw:raw[3]/n)
        self.translation=(centre+translation-Vec(applying(to:centre.point))).point
    }
}
struct SymmetricMatrix {
    let n: Int
    private var m: [Double]
    init(_ n: Int) { self.n=n; m = .init(repeating:0,count:n*n) }
    subscript(i: Int,j: Int) -> Double { get { m[i*n+j] } set { m[i*n+j]=newValue } }
    mutating func add(_ v: [Double], weight: Double) {
        for i in 0..<n { for j in 0..<n { m[i*n+j] += weight*v[i]*v[j] } }
    }
    mutating func scale(_ k: Double) { for i in m.indices { m[i] *= k } }
    var trace: Double { (0..<n).reduce(0) { $0+self[$1,$1] } }
    /// Cyclic Jacobi; ascending eigenvalues, `vectors[k]` belongs to `values[k]`.
    func eigen() -> (values: [Double], vectors: [[Double]]) {
        var a=self, v=(0..<n).map { i in (0..<n).map { $0 == i ? 1.0 : 0.0 } }   // v[row][column]
        for _ in 0..<60 {
            var off=0.0
            for i in 0..<n { for j in 0..<n where i != j { off += a[i,j]*a[i,j] } }
            if off <= 1e-30*max(a.trace*a.trace,1e-300) { break }
            for p in 0..<n-1 { for q in p+1..<n where a[p,q] != 0 {
                let tau=(a[q,q]-a[p,p])/(2*a[p,q]), t=(tau >= 0 ? 1.0 : -1.0)/(abs(tau)+(1+tau*tau).squareRoot())
                let c=1/(1+t*t).squareRoot(), s=t*c
                for k in 0..<n { let x=a[k,p], y=a[k,q]; a[k,p]=c*x-s*y; a[k,q]=s*x+c*y }
                for k in 0..<n { let x=a[p,k], y=a[q,k]; a[p,k]=c*x-s*y; a[q,k]=s*x+c*y }
                for k in 0..<n { let x=v[k][p], y=v[k][q]; v[k][p]=c*x-s*y; v[k][q]=s*x+c*y }
            } }
        }
        let order=(0..<n).sorted { a[$0,$0] < a[$1,$1] }
        return (order.map { a[$0,$0] },order.map { k in (0..<n).map { v[$0][k] } })
    }
}
