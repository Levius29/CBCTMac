import Core

public extension SurfaceReport {
    /// Splits the scan into one mesh per residual class, for a colour map made of plain solid layers.
    /// `edgesMM` ascending: n edges give n+1 classes; the last returned mesh holds the triangles with
    /// an unmeasured vertex. A triangle takes its worst vertex. Vertices stay in the scan frame.
    func bands(of mesh: Mesh, edgesMM: [Double]) -> [Mesh] {
        var groups=[[Triangle]](repeating:[],count:edgesMM.count+2)
        guard distancesMM.count == mesh.vertices.count else { return [] }
        for t in mesh.triangles {
            if let a=distancesMM[t.a], let b=distancesMM[t.b], let c=distancesMM[t.c] {
                let worst=max(a,b,c); groups[edgesMM.firstIndex { worst < $0 } ?? edgesMM.count].append(t)
            } else { groups[edgesMM.count+1].append(t) }
        }
        return groups.map { triangles in
            var ids=[Int:Int](), vertices=[LPSPoint]()
            func local(_ i: Int) -> Int {
                if let k=ids[i] { return k }
                ids[i]=vertices.count; vertices.append(mesh.vertices[i]); return vertices.count-1
            }
            let compact=triangles.map { Triangle(local($0.a),local($0.b),local($0.c)) }
            return Mesh(vertices:vertices,triangles:compact)
        }
    }
}
