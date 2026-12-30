import Foundation
import Core

private typealias PointMM = SIMD3<Double>
private func dot(_ a: PointMM,_ b: PointMM)->Double {a.x*b.x+a.y*b.y+a.z*b.z}
private func cross(_ a: PointMM,_ b: PointMM)->PointMM {.init(a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x)}
private func norm(_ a: PointMM)->Double {sqrt(dot(a,a))}
private func finite(_ a: PointMM)->Bool {a.x.isFinite && a.y.isFinite && a.z.isFinite}
private struct Face {
 let a,b,c: PointMM
 var points:[PointMM]{[a,b,c]}
 var edges:[(PointMM,PointMM)]{[(a,b),(b,c),(c,a)]}
}

// Distanza tra triangoli, non fra campioni o assi. Nessun filetto nella mesh di misura.
public enum ImplantSurfaceDistance {
    private static func pointSegment(_ p: PointMM,_ a: PointMM,_ b: PointMM) -> Double {
        let v=b-a, d=dot(v,v)
        if d == 0 {return norm(p-a)}
        let t=max(0,min(1,dot(p-a,v)/d))
        return norm(p-a-v*t)
    }
    private static func pointFace(_ p: PointMM,_ f: Face) -> Double {
        let u=f.b-f.a, v=f.c-f.a, n=cross(u,v), nn=dot(n,n)
        let edge=f.edges.map {pointSegment(p,$0.0,$0.1)}.min() ?? .infinity
        guard nn>1e-24 else {return edge}
        let h=dot(p-f.a,n)/nn, q=p-n*h
        let w=q-f.a
        let s=dot(cross(w,v),n)/nn, t=dot(cross(u,w),n)/nn
        if s >= 0 && t >= 0 && s+t <= 1 {return abs(h)*sqrt(nn)}
        return edge
    }
    private static func segmentSegment(_ a: PointMM,_ b: PointMM,_ c: PointMM,_ d: PointMM) -> Double {
        let u=b-a,v=d-c,w=a-c
        let aa=dot(u,u), bb=dot(u,v), cc=dot(v,v), dd=dot(u,w), ee=dot(v,w)
        let det=aa*cc-bb*bb
        var best=min(pointSegment(a,c,d),pointSegment(b,c,d),pointSegment(c,a,b),pointSegment(d,a,b))
        if det>1e-20*aa*cc {
            let s=(bb*ee-cc*dd)/det, t=(aa*ee-bb*dd)/det
            if s>=0 && s<=1 && t>=0 && t<=1 {best=min(best,norm(w+u*s-v*t))}
        }
        return best
    }
    private static func intersects(_ a: PointMM,_ b: PointMM,_ f: Face) -> Bool {
        let n=cross(f.b-f.a,f.c-f.a), denom=dot(b-a,n)
        guard abs(denom)>1e-15 else {return false}
        let t=dot(f.a-a,n)/denom
        guard t>=0 && t<=1 else {return false}
        return pointFace(a+(b-a)*t,f)<1e-9
    }
    private static func faceDistance(_ a: Face,_ b: Face) -> Double {
        for e in a.edges where intersects(e.0,e.1,b) {return 0}
        for e in b.edges where intersects(e.0,e.1,a) {return 0}
        var best=Double.infinity
        for p in a.points {best=min(best,pointFace(p,b))}
        for p in b.points {best=min(best,pointFace(p,a))}
        for e in a.edges {for f in b.edges {best=min(best,segmentSegment(e.0,e.1,f.0,f.1))}}
        return best
    }
    // Angolo solido: rileva anche contenimento senza intersezione delle superfici.
    // Richiede una mesh chiusa, coerentemente orientata (contratto del chiamante).
    private static func inside(_ p: PointMM,_ mesh: [Face]) -> Bool {
        var sum=0.0
        for f in mesh {
            let a=f.a-p,b=f.b-p,c=f.c-p
            let x=norm(a),y=norm(b),z=norm(c)
            if min(x,y,z)<1e-12 {return true}
            sum += 2*atan2(dot(a,cross(b,c)),x*y*z+dot(a,b)*z+dot(b,c)*x+dot(c,a)*y)
        }
        return abs(sum)>2*Double.pi
    }
    private struct Bounds {
        let lo: PointMM, hi: PointMM
        init(_ f: Face) {
            lo = .init(min(f.a.x,f.b.x,f.c.x),min(f.a.y,f.b.y,f.c.y),min(f.a.z,f.b.z,f.c.z))
            hi = .init(max(f.a.x,f.b.x,f.c.x),max(f.a.y,f.b.y,f.c.y),max(f.a.z,f.b.z,f.c.z))
        }
        func lowerBound(_ b: Bounds) -> Double {
            norm(.init(max(0,lo.x-b.hi.x,b.lo.x-hi.x),max(0,lo.y-b.hi.y,b.lo.y-hi.y),max(0,lo.z-b.hi.z,b.lo.z-hi.z)))
        }
    }
    public struct Result: Equatable, Sendable {
        public let surfaceMM: Double
        public let overlapsOrTouches: Bool
    }
    // nil = dato mancante o non valido, mai un falso margine positivo.
    private static func between(_ a: [Face],_ b: [Face]) -> Result? {
        guard !a.isEmpty,!b.isEmpty,
            (a+b).allSatisfy({$0.points.allSatisfy(finite) && norm(cross($0.b-$0.a,$0.c-$0.a))>1e-12}) else {return nil}
        let bb=b.map(Bounds.init)
        var best=Double.infinity
        for f in a {
            let bound=Bounds(f)
            for (i,g) in b.enumerated() where bound.lowerBound(bb[i]) <= best {
                best=min(best,faceDistance(f,g))
                if best<1e-9 {return Result(surfaceMM:0,overlapsOrTouches:true)}
            }
        }
        guard best.isFinite else {return nil}
        return Result(surfaceMM:best,overlapsOrTouches:a.contains { inside($0.a,b) } || b.contains { inside($0.a,a) })
    }
    private struct Edge: Hashable { let a,b:Int }
    // Reject open or inconsistently wound meshes. Does not certify absence of self intersections.
    private static func faces(_ object: Object3D) -> [Face]? {
        guard object.transform.isValid,let mesh=object.mesh,mesh.isValid,!mesh.triangles.isEmpty else {return nil}
        var counts:[Edge:Int]=[:]
        for t in mesh.triangles {
            for (a,b) in [(t.a,t.b),(t.b,t.c),(t.c,t.a)] {
                counts[Edge(a:a,b:b),default:0]+=1
            }
        }
        guard counts.allSatisfy({ $0.value==1 && counts[Edge(a:$0.key.b,b:$0.key.a)]==1 }) else {return nil}
        let vertices=mesh.vertices.map { p -> PointMM in
            let q=object.transform.applying(to:p);return .init(q.x,q.y,q.z)
        }
        return mesh.triangles.map {Face(a:vertices[$0.a],b:vertices[$0.b],c:vertices[$0.c])}
    }
    public static func between(_ a: Object3D,_ b: Object3D) -> Result? {
        guard let x=faces(a),let y=faces(b) else {return nil}
        return between(x,y)
    }
    /// Nerve without a closed mesh: distance unavailable, never inferred from centerline.
    public static func toNerve(_ implant: Implant,_ nerve: Nerve) -> Result? {
        between(implant.geometry,nerve.geometry)
    }
    public static func toOtherImplant(_ implant: Implant,_ other: Implant) -> Result? {
        guard implant.id != other.id else {return nil}
        return between(implant.geometry,other.geometry)
    }
}
