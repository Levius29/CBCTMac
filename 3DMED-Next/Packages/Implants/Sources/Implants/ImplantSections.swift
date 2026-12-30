import Foundation
import Core

public enum ImplantSectionError: Error, Equatable, Sendable {
    case invalidPlane, unexpectedMesh
}

/// Ordered intersection of a convex nominal implant envelope with a plane in Patient LPS.
/// Zero vertices = no intersection; one/two = tangency; three or more = closed contour.
/// The first vertex is not repeated. The winding follows the supplied plane normal.
public struct ImplantSection: Equatable, Sendable {
    public let verticesMM: [LPSPoint]
    public var isClosed: Bool { verticesMM.count >= 3 }
}

public enum ImplantSections {
    private typealias V = SIMD3<Double>
    private static let epsilon = 1e-8
    private static func vector(_ p: LPSPoint) -> V { .init(p.x,p.y,p.z) }
    private static func point(_ v: V) -> LPSPoint { .init(v.x,v.y,v.z) }
    private static func dot(_ a: V,_ b: V) -> Double { a.x*b.x+a.y*b.y+a.z*b.z }
    private static func cross(_ a: V,_ b: V) -> V {
        .init(a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x)
    }
    private static func norm(_ a: V) -> Double { hypot(hypot(a.x,a.y),a.z) }
    private struct Projected {
        let x,y: Double
        let p: V
    }
    private static func turn(_ a: Projected,_ b: Projected,_ c: Projected) -> Double {
        (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x)
    }

    /// The persisted mesh must match the catalog envelope exactly. Do not silently replace
    /// unknown/custom meshes with an invented contour. Only the convex nominal body is cut.
    public static func intersect(_ implant: Implant, originMM: LPSPoint, normal: LPSPoint,
                                 catalog: ImplantCatalog) throws -> ImplantSection {
        let n0=vector(normal), magnitude=norm(n0)
        guard originMM.isFinite,normal.isFinite,magnitude.isFinite,magnitude>epsilon
        else {throw ImplantSectionError.invalidPlane}
        let n=n0/magnitude, origin=vector(originMM)
        let entry=try ImplantPlanning.entry(for:implant,catalog:catalog)
        let expected=try ImplantPlanning.nominalMesh(entry)
        guard let mesh=implant.geometry.mesh,mesh==expected,implant.geometry.transform.isValid
        else {throw ImplantSectionError.unexpectedMesh}
        let vertices=mesh.vertices.map {vector(implant.geometry.transform.applying(to:$0))}
        let signed=vertices.map {dot($0-origin,n)}
        var candidates:[V]=[]
        func add(_ p: V) {
            // Snap numerical noise to the requested plane.
            let projected=p-n*dot(p-origin,n)
            if !candidates.contains(where:{norm($0-projected)<=epsilon}) {candidates.append(projected)}
        }
        // Include vertices on the plane, including coplanar caps.
        for i in vertices.indices where abs(signed[i])<=epsilon {add(vertices[i])}
        for t in mesh.triangles {
            for (i,j) in [(t.a,t.b),(t.b,t.c),(t.c,t.a)] {
                let a=signed[i],b=signed[j]
                if (a>epsilon && b < -epsilon) || (a < -epsilon && b>epsilon) {
                    add(vertices[i]+(vertices[j]-vertices[i])*(a/(a-b)))
                }
            }
        }
        guard candidates.count>2 else {return ImplantSection(verticesMM:candidates.map(point))}
        // A conical frustum is convex. Its cut is the convex hull of all edge intersections.
        // This removes triangulation diagonals and coplanar cap centres, not anatomical detail.
        let ref:V=abs(n.x)<0.9 ? .init(1,0,0) : .init(0,1,0)
        let raw=ref-n*dot(ref,n),u=raw/norm(raw),v=cross(n,u)
        // Explicit types: a single chained expression exceeds the type checker's time limit.
        let projected:[Projected]=candidates.map { (p:V)->Projected in
            let d:V=p-origin
            return Projected(x:dot(d,u),y:dot(d,v),p:p)
        }
        let sorted:[Projected]=projected.sorted { (a:Projected,b:Projected)->Bool in
            a.x==b.x ? a.y<b.y : a.x<b.x
        }
        func half(_ points:[Projected]) -> [Projected] {
            var hull:[Projected]=[]
            for p in points {
                while hull.count>=2 && turn(hull[hull.count-2],hull[hull.count-1],p)<=epsilon*epsilon {
                    hull.removeLast()
                }
                hull.append(p)
            }
            return hull
        }
        let lower=half(sorted),upper=half(Array(sorted.reversed()))
        let outline=Array(lower.dropLast())+Array(upper.dropLast())
        return ImplantSection(verticesMM:outline.map {point($0.p)})
    }
}
