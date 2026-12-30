import Foundation

// Distanza tra triangoli, non fra campioni o assi. Nessun filetto nella mesh di misura.
public enum SurfaceDistance {
    static func pointSegment(_ p: PointMM,_ a: PointMM,_ b: PointMM) -> Double {
        let v=b-a, d=dot(v,v)
        if d == 0 {return norm(p-a)}
        let t=max(0,min(1,dot(p-a,v)/d))
        return norm(p-a-v*t)
    }
    static func pointFace(_ p: PointMM,_ f: Face) -> Double {
        let u=f.b-f.a, v=f.c-f.a, n=cross(u,v), nn=dot(n,n)
        let edge=f.edges.map {pointSegment(p,$0.0,$0.1)}.min() ?? .infinity
        guard nn>1e-24 else {return edge}
        let h=dot(p-f.a,n)/nn, q=p-n*h
        let w=q-f.a
        let s=dot(cross(w,v),n)/nn, t=dot(cross(u,w),n)/nn
        if s >= 0 && t >= 0 && s+t <= 1 {return abs(h)*sqrt(nn)}
        return edge
    }
    static func segmentSegment(_ a: PointMM,_ b: PointMM,_ c: PointMM,_ d: PointMM) -> Double {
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
    static func intersects(_ a: PointMM,_ b: PointMM,_ f: Face) -> Bool {
        let n=cross(f.b-f.a,f.c-f.a), denom=dot(b-a,n)
        guard abs(denom)>1e-15 else {return false}
        let t=dot(f.a-a,n)/denom
        guard t>=0 && t<=1 else {return false}
        return pointFace(a+(b-a)*t,f)<1e-9
    }
    static func faceDistance(_ a: Face,_ b: Face) -> Double {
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
    static func inside(_ p: PointMM,_ mesh: [Face]) -> Bool {
        var sum=0.0
        for f in mesh {
            let a=f.a-p,b=f.b-p,c=f.c-p
            let x=norm(a),y=norm(b),z=norm(c)
            if min(x,y,z)<1e-12 {return true}
            sum += 2*atan2(dot(a,cross(b,c)),x*y*z+dot(a,b)*z+dot(b,c)*x+dot(c,a)*y)
        }
        return abs(sum)>2*Double.pi
    }
    struct Bounds {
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
    public static func between(_ a: [Face],_ b: [Face]) -> Result? {
        guard let firstA=a.first,let firstB=b.first,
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
        return Result(surfaceMM:best,overlapsOrTouches:inside(firstA.a,b) || inside(firstB.a,a))
    }
}
