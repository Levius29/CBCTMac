import Foundation
import Core

/// Vertices with identical coordinates share an identity: STL repeats every vertex per triangle.
struct Welding {
    let ids: [Int]
    init(_ vertices: [LPSPoint]) {
        var seen=[Vec:Int](minimumCapacity:vertices.count)
        ids=vertices.map { p in
            let key=Vec(p)+Vec.zero   // -0.0 and 0.0 are the same position
            if let id=seen[key] { return id }
            seen[key]=seen.count; return seen.count-1
        }
    }
    /// Area-weighted normals averaged over a few rings of neighbours, because scanner noise on dense
    /// triangles tilts single-ring normals wildly; nil where every incident triangle is degenerate.
    func normals(of mesh: Mesh, smoothing passes: Int = 3) -> [Vec?] {
        var sum=[Vec](repeating:.zero,count:mesh.vertices.count)
        for t in mesh.triangles {
            let a=Vec(mesh.vertices[t.a]), n=(Vec(mesh.vertices[t.b])-a).cross(Vec(mesh.vertices[t.c])-a)
            for i in [t.a,t.b,t.c] { sum[ids[i]] += n }
        }
        for _ in 0..<passes {
            let current=sum.map { $0.unit ?? .zero }
            sum=current
            for t in mesh.triangles {
                let a=ids[t.a], b=ids[t.b], c=ids[t.c]
                sum[a] += (current[b]+current[c])/2; sum[b] += (current[c]+current[a])/2; sum[c] += (current[a]+current[b])/2
            }
        }
        return ids.map { sum[$0].unit }
    }
}
/// Bounding volume hierarchy over a triangle subset, in flat arrays.
struct TriangleTree: Sendable {
    struct Hit { let point, normal: Vec; let squared: Double; let inside, onBoundary: Bool }
    private struct Face { let a, b, c, n: Vec; var border: UInt8 }   // bits 0-2: edges ab bc ca, bits 3-5: a b c
    private struct Node { var lo, hi: Vec; var first, count, right: Int32 }  // count > 0: leaf
    private var faces: [Face]=[]
    private var nodes: [Node]=[]

    init?(_ mesh: Mesh, triangles selection: Set<Int>) throws {
        let weld=Welding(mesh.vertices)
        struct Edge: Hashable { let lo, hi: Int; init(_ a: Int,_ b: Int) { lo=min(a,b); hi=max(a,b) } }
        var uses=[Edge:Int]()
        let kept=selection.sorted().filter { i in
            let t=mesh.triangles[i], a=Vec(mesh.vertices[t.a]), n=(Vec(mesh.vertices[t.b])-a).cross(Vec(mesh.vertices[t.c])-a)
            return n.dot(n) > 1e-20
        }
        guard !kept.isEmpty else { return nil }
        for i in kept { let t=mesh.triangles[i], a=weld.ids[t.a], b=weld.ids[t.b], c=weld.ids[t.c]
            for e in [Edge(a,b),Edge(b,c),Edge(c,a)] { uses[e,default:0] += 1 }
        }
        // The rim of the selection counts as a border too: past it the real surface continues.
        var rim=Set<Int>()
        for (e,n) in uses where n == 1 { rim.insert(e.lo); rim.insert(e.hi) }
        try Task.checkCancellation()
        faces=kept.map { i in
            let t=mesh.triangles[i], ids=[weld.ids[t.a],weld.ids[t.b],weld.ids[t.c]]
            var bits: UInt8=0
            for k in 0..<3 {
                if uses[Edge(ids[k],ids[(k+1)%3])] == 1 { bits |= 1<<UInt8(k) }
                if rim.contains(ids[k]) { bits |= 8<<UInt8(k) }
            }
            let a=Vec(mesh.vertices[t.a]), b=Vec(mesh.vertices[t.b]), c=Vec(mesh.vertices[t.c]), n=(b-a).cross(c-a)
            return Face(a:a,b:b,c:c,n:n/n.length,border:bits)
        }
        try build(0,faces.count)
    }
    private mutating func build(_ first: Int,_ end: Int) throws {
        var lo=Vec(repeating:.infinity), hi=Vec(repeating:-.infinity), clo=lo, chi=hi, mean=Vec.zero
        for f in faces[first..<end] {
            lo=pointwiseMin(lo,pointwiseMin(f.a,pointwiseMin(f.b,f.c))); hi=pointwiseMax(hi,pointwiseMax(f.a,pointwiseMax(f.b,f.c)))
            let c=(f.a+f.b+f.c)/3; clo=pointwiseMin(clo,c); chi=pointwiseMax(chi,c); mean += c
        }
        let index=nodes.count
        nodes.append(.init(lo:lo,hi:hi,first:Int32(first),count:Int32(end-first),right:0))
        guard end-first > 6 else { return }
        if end-first > 20_000 { try Task.checkCancellation() }
        let d=chi-clo, axis=d.x >= max(d.y,d.z) ? 0 : (d.y >= d.z ? 1 : 2), cut=mean[axis]/Double(end-first)
        var middle=faces[first..<end].partition { ($0.a[axis]+$0.b[axis]+$0.c[axis])/3 >= cut }
        if middle == first || middle == end { middle=(first+end)/2 }
        nodes[index].count=0
        try build(first,middle)
        nodes[index].right=Int32(nodes.count)
        try build(middle,end)
    }
    private static func squared(_ p: Vec,_ n: Node) -> Double {
        let d=pointwiseMax(pointwiseMax(n.lo-p,p-n.hi),.zero); return d.dot(d)
    }
    /// Nearest point within `radius`; nil when nothing is that close.
    func nearest(_ p: Vec, within radius: Double) -> Hit? {
        nodes.withUnsafeBufferPointer { nodes in faces.withUnsafeBufferPointer { faces in
            var best=radius*radius, found: (face: Int,point: Vec,feature: UInt8)?
            func visit(_ i: Int) {
                let node=nodes[i]
                if node.count > 0 {
                    for k in Int(node.first)..<Int(node.first+node.count) {
                        let (q,feature)=Self.closest(p,faces[k]), d=p-q, s=d.dot(d)
                        if s <= best && (found == nil || s < best) { best=s; found=(k,q,feature) }
                    }
                    return
                }
                let l=i+1, r=Int(node.right), dl=Self.squared(p,nodes[l]), dr=Self.squared(p,nodes[r])
                let near=dl <= dr ? l : r, far=dl <= dr ? r : l
                if min(dl,dr) <= best { visit(near) }
                if max(dl,dr) <= best { visit(far) }
            }
            if Self.squared(p,nodes[0]) <= best { visit(0) }
            return found.map { f in
                Hit(point:f.point,normal:faces[f.face].n,squared:best,inside:f.feature == 0,onBoundary:faces[f.face].border & f.feature != 0)
            }
        } }
    }
    /// Closest point and the feature holding it: 0 for the interior, otherwise the matching border bit.
    private static func closest(_ p: Vec,_ f: Face) -> (Vec,UInt8) {
        let ab=f.b-f.a, ac=f.c-f.a, ap=p-f.a
        let d1=ab.dot(ap), d2=ac.dot(ap)
        if d1 <= 0 && d2 <= 0 { return (f.a,8) }
        let bp=p-f.b, d3=ab.dot(bp), d4=ac.dot(bp)
        if d3 >= 0 && d4 <= d3 { return (f.b,16) }
        let vc=d1*d4-d3*d2
        if vc <= 0 && d1 >= 0 && d3 <= 0 { return (f.a+ab*(d1/(d1-d3)),1) }
        let cp=p-f.c, d5=ab.dot(cp), d6=ac.dot(cp)
        if d6 >= 0 && d5 <= d6 { return (f.c,32) }
        let vb=d5*d2-d1*d6
        if vb <= 0 && d2 >= 0 && d6 <= 0 { return (f.a+ac*(d2/(d2-d6)),4) }
        let va=d3*d6-d5*d4
        if va <= 0 && d4-d3 >= 0 && d5-d6 >= 0 { return (f.b+(f.c-f.b)*((d4-d3)/((d4-d3)+(d5-d6))),2) }
        let inv=1/(va+vb+vc)
        return (f.a+ab*(vb*inv)+ac*(vc*inv),0)
    }
}
