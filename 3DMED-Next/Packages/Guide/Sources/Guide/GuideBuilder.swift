import Foundation
import Core

public enum GuideError: Error, Equatable {
    case alignmentRequired, missingScan, missingImplant, invalidParameters, invalidSupport
    case gridLimit, emptyMesh, invalidTopology, invalidSleeve(UUID), staleGuide
}

private typealias V = SIMD3<Double>
private func v(_ p: LPSPoint) -> V { V(p.x,p.y,p.z) }
private func p(_ x: V) -> LPSPoint { .init(x.x,x.y,x.z) }
private func dot(_ a: V,_ b: V) -> Double { a.x*b.x+a.y*b.y+a.z*b.z }
private func cross(_ a: V,_ b: V) -> V {
    V(a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x)
}
private func norm(_ a: V) -> Double { sqrt(dot(a,a)) }
private func unit(_ a: V) -> V { a/norm(a) }
private func positive(_ x: Double) -> Bool { x.isFinite && x > 0 }

/// Explicit, in-memory confirmation of the *current* scan and reference volume.
/// Registration has no persisted confirmation field in Core schema 1.
public struct GuideAlignment: Equatable, Sendable {
    fileprivate let caseID: UUID
    fileprivate let scan: Scan
    fileprivate let volume: Volume
    public static func confirm(in store: CaseStore, scanID: UUID) throws -> Self {
        guard let volume = store.value.volume,
              let scan = store.value.scans.first(where: { $0.id == scanID }),
              let mesh = scan.geometry.mesh, !mesh.triangles.isEmpty, mesh.isValid,
              scan.geometry.transform.isValid else { throw GuideError.missingScan }
        return Self(caseID: store.value.id, scan: scan, volume: volume)
    }
    fileprivate func matches(_ c: Case) -> Bool {
        c.id == caseID && c.volume == volume && c.scans.contains(scan)
    }
}

/// All dimensions are user supplied; no kit defaults or inferred dimensions.
/// Offset is from implant platform toward the coronal side to the apical sleeve face.
/// Diameter is the sleeve housing bore (including any desired fit allowance).
public struct SleeveDimensions: Equatable, Sendable {
    public let implantID: UUID
    public let diameterMM, heightMM, offsetMM, drillPassageDiameterMM, wallMM, seatThicknessMM: Double
    public init(implantID: UUID, diameterMM: Double, heightMM: Double, offsetMM: Double,
                drillPassageDiameterMM: Double, wallMM: Double, seatThicknessMM: Double) {
        self.implantID=implantID; self.diameterMM=diameterMM; self.heightMM=heightMM
        self.offsetMM=offsetMM; self.drillPassageDiameterMM=drillPassageDiameterMM
        self.wallMM=wallMM; self.seatThicknessMM=seatThicknessMM
    }
}
public struct GuideWindow: Equatable, Sendable {
    public let centerLPS: LPSPoint
    public let diameterMM: Double
    public init(centerLPS: LPSPoint, diameterMM: Double) {
        self.centerLPS=centerLPS; self.diameterMM=diameterMM
    }
}
public struct GuideParameters: Equatable, Sendable {
    /// Explicit triangle selection on the intraoral scan, never a segmented CBCT surface.
    public let supportFaces: [Int]
    /// Direction from teeth towards the guide, expressed in LPS.
    public let insertionDirection: LPSPoint
    public let thicknessMM, clearanceMM, blockoutMM, resolutionMM: Double
    public let sleeves: [SleeveDimensions]
    public let windows: [GuideWindow]
    public init(supportFaces: [Int], insertionDirection: LPSPoint, thicknessMM: Double,
                clearanceMM: Double, blockoutMM: Double, resolutionMM: Double,
                sleeves: [SleeveDimensions], windows: [GuideWindow] = []) {
        self.supportFaces=supportFaces; self.insertionDirection=insertionDirection
        self.thicknessMM=thicknessMM; self.clearanceMM=clearanceMM
        self.blockoutMM=blockoutMM; self.resolutionMM=resolutionMM
        self.sleeves=sleeves; self.windows=windows
    }
}
public struct SleevePlacement: Equatable, Sendable {
    public let implantID: UUID
    public let apicalFaceLPS, coronalFaceLPS, axisTowardCoronal: LPSPoint
    public let platformOffsetMM: Double
}

/// Receipt is a dependency snapshot, not another mutable case or an undo history.
/// After reopening a case, require reconfirmation and a real rebuild before STL export.
public struct GuideBuild: Sendable {
    public let guideID: UUID
    public let sleeves: [SleevePlacement]
    public let gridStepMM: Double
    fileprivate let alignment: GuideAlignment
    fileprivate let parameters: GuideParameters
    fileprivate let implants: [Implant]
    fileprivate let guide: Core.Guide
}

private struct Frame {
    let o,u,w,n: V
    init(origin: V, direction: V) {
        o=origin; n=unit(direction)
        let reference = abs(n.z)<0.9 ? V(0,0,1) : V(1,0,0)
        u=unit(cross(reference,n)); w=cross(n,u)
    }
    func local(_ x: V) -> V { let d=x-o; return V(dot(d,u),dot(d,w),dot(d,n)) }
    func world(_ x: V) -> V { o+u*x.x+w*x.y+n*x.z }
}
private struct Seat {
    let spec: SleeveDimensions
    let base, axis: V
    var radius: Double { spec.diameterMM/2 }
    var passage: Double { spec.drillPassageDiameterMM/2 }
    var outer: Double { radius+spec.wallMM }
    func coordinates(_ q: V) -> (Double, Double) {
        let d=q-base, s=dot(d,axis)
        return (s,norm(d-axis*s))
    }
    func boss(_ q: V) -> Bool {
        let (s,r)=coordinates(q)
        return s >= -spec.seatThicknessMM && s <= spec.heightMM && r <= outer
    }
    func hole(_ q: V) -> Bool {
        let (s,r)=coordinates(q)
        return r < (s >= 0 ? radius : passage)
    }
}
private struct I3: Hashable {
    let x,y,z: Int
    init(_ x: Int,_ y: Int,_ z: Int) { self.x=x;self.y=y;self.z=z }
    static func + (a: Self,b: Self) -> Self { .init(a.x+b.x,a.y+b.y,a.z+b.z) }
}
private struct Edge: Hashable {
    let a,b: Int
    init(_ x: Int,_ y: Int) { a=min(x,y);b=max(x,y) }
}
private struct EdgeUse {
    var faces: [Int] = []
    var orientation = 0
}

/// The output of the cubical mesher must be a single oriented closed 2-manifold.
/// The vertex-link check rejects corner-touching shells that pass edge counting.
public enum GuideTopology {
    public static func validate(_ mesh: Mesh) throws {
        guard mesh.isValid, !mesh.triangles.isEmpty else { throw GuideError.emptyMesh }
        var edges=[Edge:EdgeUse](), incident=Array(repeating:[Int](),count:mesh.vertices.count)
        var volume=0.0
        let origin=v(mesh.vertices[0])
        for (i,t) in mesh.triangles.enumerated() {
            let a=v(mesh.vertices[t.a])-origin, b=v(mesh.vertices[t.b])-origin, c=v(mesh.vertices[t.c])-origin
            guard norm(cross(b-a,c-a)) > 1e-14 else { throw GuideError.invalidTopology }
            volume += dot(a,cross(b,c))/6
            for j in [t.a,t.b,t.c] { incident[j].append(i) }
            for (j,k) in [(t.a,t.b),(t.b,t.c),(t.c,t.a)] {
                let key=Edge(j,k)
                edges[key,default:EdgeUse()].faces.append(i)
                edges[key,default:EdgeUse()].orientation += j<k ? 1 : -1
            }
        }
        guard volume.isFinite, volume>0, edges.values.allSatisfy({$0.faces.count==2 && $0.orientation==0})
        else { throw GuideError.invalidTopology }
        var neighbors=Array(repeating:[Int](),count:mesh.triangles.count)
        for e in edges.values {
            neighbors[e.faces[0]].append(e.faces[1]); neighbors[e.faces[1]].append(e.faces[0])
        }
        func connected(_ allowed: Set<Int>, from start: Int) -> Bool {
            var seen:Set<Int>=[start], queue=[start], i=0
            while i<queue.count {
                for j in neighbors[queue[i]] where allowed.contains(j) && seen.insert(j).inserted { queue.append(j) }
                i += 1
            }
            return seen.count==allowed.count
        }
        guard connected(Set(mesh.triangles.indices),from:0) else { throw GuideError.invalidTopology }
        for f in incident {
            guard let first=f.first, connected(Set(f),from:first) else { throw GuideError.invalidTopology }
        }
    }
}

private struct Grid {
    let frame: Frame
    let lower: V
    let h: Double
    let nx,ny,nz: Int
    var filled: Set<I3> = []
    func point(_ i: I3, center: Bool = true) -> V {
        let d=center ? 0.5 : 0
        return lower+h*V(Double(i.x)+d,Double(i.y)+d,Double(i.z)+d)
    }
    func has(_ q: V) -> Bool {
        let d=(q-lower)/h
        guard d.x>=0,d.y>=0,d.z>=0,d.x<Double(nx),d.y<Double(ny),d.z<Double(nz) else { return false }
        return filled.contains(I3(Int(d.x),Int(d.y),Int(d.z)))
    }
    func mesh() -> Mesh {
        // Each quad is wound outward; coincident lattice corners share an index.
        let faces:[(I3,[I3])] = [
            (I3(-1,0,0),[I3(0,0,0),I3(0,0,1),I3(0,1,1),I3(0,1,0)]),
            (I3(1,0,0),[I3(1,0,0),I3(1,1,0),I3(1,1,1),I3(1,0,1)]),
            (I3(0,-1,0),[I3(0,0,0),I3(1,0,0),I3(1,0,1),I3(0,0,1)]),
            (I3(0,1,0),[I3(0,1,0),I3(0,1,1),I3(1,1,1),I3(1,1,0)]),
            (I3(0,0,-1),[I3(0,0,0),I3(0,1,0),I3(1,1,0),I3(1,0,0)]),
            (I3(0,0,1),[I3(0,0,1),I3(1,0,1),I3(1,1,1),I3(0,1,1)])
        ]
        var vertices=[LPSPoint](), triangles=[Triangle](), indices=[I3:Int]()
        for cell in filled.sorted(by: { ($0.x,$0.y,$0.z)<($1.x,$1.y,$1.z) }) {
            for (normal,corners) in faces where !filled.contains(cell+normal) {
                let ids=corners.map { offset -> Int in
                    let k=cell+offset
                    if let id=indices[k] { return id }
                    let id=vertices.count; indices[k]=id
                    vertices.append(p(frame.world(point(k,center:false))))
                    return id
                }
                triangles.append(Triangle(ids[0],ids[1],ids[2]))
                triangles.append(Triangle(ids[0],ids[2],ids[3]))
            }
        }
        return Mesh(vertices:vertices,triangles:triangles)
    }
}

/// CPU reference prototype; no claim of fabrication accuracy or clinical validation.
/// Render-only result: no persisted guide, no manufacturing receipt.
public struct GuidePreview: Sendable {
    public let geometry: Object3D
    public let sleeves: [SleevePlacement]
    public let gridStepMM: Double
}

public enum GuideBuilder {
    public static func preview(in snapshot: Case, alignment: GuideAlignment?, parameters: GuideParameters) throws -> GuidePreview {
        let result=try build(in:snapshot,guideID:UUID(),alignment:alignment,parameters:parameters)
        return GuidePreview(geometry:result.guide.geometry,sleeves:result.sleeves,gridStepMM:result.gridStepMM)
    }
    public static func rebuild(in store: inout CaseStore, guideID: UUID = UUID(),
                               alignment: GuideAlignment?, parameters a: GuideParameters) throws -> GuideBuild {
        let result=try build(in:store.value,guideID:guideID,alignment:alignment,parameters:a)
        try store.edit { c in
            if let i=c.guides.firstIndex(where:{$0.id==guideID}) { c.guides[i]=result.guide }
            else { c.guides.append(result.guide) }
        }
        return result
    }
    private static func build(in snapshot: Case, guideID: UUID,
                              alignment: GuideAlignment?, parameters a: GuideParameters) throws -> GuideBuild {
        try snapshot.validate()
        guard let alignment, alignment.matches(snapshot) else { throw GuideError.alignmentRequired }
        let h=a.resolutionMM
        guard positive(h), h>=0.02, positive(a.thicknessMM), a.thicknessMM>=4*h,
              a.clearanceMM.isFinite, a.clearanceMM>=0, a.blockoutMM.isFinite,
              a.blockoutMM>=0, a.blockoutMM/h<=16,
              a.insertionDirection.isFinite, positive(norm(v(a.insertionDirection))),
              !a.sleeves.isEmpty, Set(a.sleeves.map(\.implantID)).count==a.sleeves.count,
              a.windows.allSatisfy({$0.centerLPS.isFinite && positive($0.diameterMM) && $0.diameterMM>=4*h})
        else { throw GuideError.invalidParameters }
        guard let scan=alignment.scan.geometry.mesh, scan.isValid, !a.supportFaces.isEmpty,
              Set(a.supportFaces).count==a.supportFaces.count,
              a.supportFaces.allSatisfy({scan.triangles.indices.contains($0)})
        else { throw GuideError.invalidSupport }
        let origin=v(alignment.scan.geometry.transform.applying(to:scan.vertices[scan.triangles[a.supportFaces[0]].a]))
        let frame=Frame(origin:origin,direction:v(a.insertionDirection))
        let vertices=scan.vertices.map { frame.local(v(alignment.scan.geometry.transform.applying(to:$0))) }
        let chosen=Set(a.supportFaces)
        let supportVertices=a.supportFaces.flatMap { i -> [V] in
            let t=scan.triangles[i]; return [vertices[t.a],vertices[t.b],vertices[t.c]]
        }
        var bounds=supportVertices, implants=[Implant](), seats=[Seat](), placements=[SleevePlacement]()
        for s in a.sleeves {
            guard [s.diameterMM,s.heightMM,s.wallMM,s.seatThicknessMM,s.drillPassageDiameterMM].allSatisfy(positive),
                  s.offsetMM.isFinite,s.offsetMM>=0,s.wallMM>=5*h,s.seatThicknessMM>=5*h,
                  s.heightMM>=5*h,s.drillPassageDiameterMM>=4*h,
                  (s.diameterMM-s.drillPassageDiameterMM)/2>=5*h else { throw GuideError.invalidParameters }
            guard let implant=snapshot.implants.first(where:{$0.id==s.implantID}) else { throw GuideError.missingImplant }
            let t=implant.geometry.transform, platform=v(t.translation)
            let axis=unit(platform-v(t.applying(to:LPSPoint(0,0,1))))
            let base=platform+axis*s.offsetMM
            let seat=Seat(spec:s,base:frame.local(base),axis:unit(frame.local(base+axis)-frame.local(base)))
            seats.append(seat); implants.append(implant)
            placements.append(SleevePlacement(implantID:s.implantID,apicalFaceLPS:p(base),
                coronalFaceLPS:p(base+axis*s.heightMM),axisTowardCoronal:p(axis),platformOffsetMM:s.offsetMM))
            for end in [seat.base-seat.axis*s.seatThicknessMM,seat.base+seat.axis*s.heightMM] {
                bounds += [end-V(repeating:seat.outer),end+V(repeating:seat.outer)]
            }
        }
        guard bounds.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { throw GuideError.gridLimit }
        let margin=2*h+a.clearanceMM+a.thicknessMM+a.blockoutMM
        let lo=V(bounds.map(\.x).min()!,bounds.map(\.y).min()!,bounds.map(\.z).min()!)-V(repeating:margin)
        let hi=V(bounds.map(\.x).max()!,bounds.map(\.y).max()!,bounds.map(\.z).max()!)+V(repeating:margin)
        let d=(hi-lo)/h
        guard [d.x,d.y,d.z].allSatisfy({$0.isFinite && $0>0 && $0<=500}),
              ceil(d.x)*ceil(d.y)*ceil(d.z)<=4_000_000 else { throw GuideError.gridLimit }
        var g=Grid(frame:frame,lower:lo,h:h,nx:Int(ceil(d.x)),ny:Int(ceil(d.y)),nz:Int(ceil(d.z)))
        let cols=g.nx*g.ny
        var full=Array(repeating:-Double.infinity,count:cols), support=full
        func column(_ x:Int,_ y:Int)->Int { x+g.nx*y }
        // Rasterize the entire IOS for collision/blockout; only selected faces may create support.
        // Highest intersection along insertion direction defines directional blockout.
        for (i,t) in scan.triangles.enumerated() {
            let b=vertices[t.a], c=vertices[t.b], e=vertices[t.c]
            let u=c-b, w=e-b, det=u.x*w.y-u.y*w.x
            if abs(det)<1e-14 { continue }
            let x0=max(0.0,ceil((min(b.x,c.x,e.x)-lo.x)/h-0.5))
            let x1=min(Double(g.nx-1),floor((max(b.x,c.x,e.x)-lo.x)/h-0.5))
            let y0=max(0.0,ceil((min(b.y,c.y,e.y)-lo.y)/h-0.5))
            let y1=min(Double(g.ny-1),floor((max(b.y,c.y,e.y)-lo.y)/h-0.5))
            guard x0<=x1,y0<=y1 else { continue }
            for y in Int(y0)...Int(y1) { for x in Int(x0)...Int(x1) {
                let q=g.point(I3(x,y,0))
                let dx=q.x-b.x,dy=q.y-b.y
                let l=(dx*w.y-dy*w.x)/det, m=(u.x*dy-u.y*dx)/det
                guard l >= -1e-9,m >= -1e-9,l+m<=1+1e-9 else { continue }
                let z=b.z+l*u.z+m*w.z, k=column(x,y)
                full[k]=max(full[k],z)
                if chosen.contains(i) { support[k]=max(support[k],z) }
            }}
        }
        guard support.contains(where:{$0.isFinite}) else { throw GuideError.invalidSupport }
        // Reject hidden selected surfaces instead of silently changing the support selection.
        for i in 0..<cols where support[i].isFinite {
            guard full[i]-support[i]<1e-6 else { throw GuideError.invalidSupport }
        }
        var blocked=full
        let r=Int(ceil(a.blockoutMM/h))
        if r>0 {
            for y in 0..<g.ny { for x in 0..<g.nx {
                for dy in -r...r { for dx in -r...r where hypot(Double(dx),Double(dy))*h<=a.blockoutMM {
                    let xx=x+dx,yy=y+dy
                    if xx>=0,xx<g.nx,yy>=0,yy<g.ny {
                        blocked[column(x,y)]=max(blocked[column(x,y)],full[column(xx,yy)])
                    }
                }}
            }}
        }
        let windows=a.windows.map { (frame.local(v($0.centerLPS)),$0.diameterMM/2) }
        var cut=Array(repeating:false,count:windows.count), retainedSupport=0
        for y in 0..<g.ny { for x in 0..<g.nx { for z in 0..<g.nz {
            let cell=I3(x,y,z), q=g.point(cell), k=column(x,y)
            let floorZ=blocked[k]+a.clearanceMM
            guard q.z>=floorZ else { continue }
            let shell=support[k].isFinite && q.z<=floorZ+a.thicknessMM
            guard shell || seats.contains(where:{$0.boss(q)}) else { continue }
            var windowHit=false
            for (j,w) in windows.enumerated() where hypot(q.x-w.0.x,q.y-w.0.y)<w.1 {
                windowHit=true; if shell { cut[j]=true }
            }
            guard !windowHit,!seats.contains(where:{$0.hole(q)}) else { continue }
            g.filled.insert(cell); if shell { retainedSupport += 1 }
        }}}
        guard retainedSupport>0,cut.allSatisfy({$0}) else { throw GuideError.invalidSupport }
        // Check the *actual sampled solid*, not just its nominal analytic axis.
        // These are sampling checks at grid-scale tolerances, not metrology.
        for seat in seats { try checkSeat(seat,in:g) }
        let mesh=g.mesh(); try GuideTopology.validate(mesh)
        let guide=Core.Guide(geometry:Object3D(id:guideID,mesh:mesh),implantIDs:implants.map(\.id),state:.current)
        return GuideBuild(guideID:guideID,sleeves:placements,gridStepMM:h,alignment:alignment,
                          parameters:a,implants:implants,guide:guide)
    }
    private static func checkSeat(_ s: Seat,in g: Grid) throws {
        let f=Frame(origin:s.base,direction:s.axis), h=g.h
        func hit(_ t:Double,_ r:Double,_ angle:Double)->Bool {
            g.has(f.world(V(r*cos(angle),r*sin(angle),t)))
        }
        let ring=(s.radius+s.outer)/2, shoulder=(s.passage+s.radius)/2
        let lower=1.5*h, upper=s.spec.heightMM-1.5*h
        let count=max(1,Int(ceil((upper-lower)/h)))
        for j in 0...count {
            let t=lower+(upper-lower)*Double(j)/Double(count)
            guard !hit(t,0,0) else { throw GuideError.invalidSleeve(s.spec.implantID) }
            for k in 0..<48 {
                let angle=2*Double.pi*Double(k)/48
                guard hit(t,ring,angle),!hit(t,s.radius-1.5*h,angle) else {
                    throw GuideError.invalidSleeve(s.spec.implantID)
                }
            }
        }
        for k in 0..<48 {
            let angle=2*Double.pi*Double(k)/48
            guard hit(-1.5*h,shoulder,angle),!hit(1.5*h,shoulder,angle),
                  !hit(-1.5*h,s.passage-1.5*h,angle),
                  !hit(s.spec.heightMM+1.5*h,ring,angle) else {
                throw GuideError.invalidSleeve(s.spec.implantID)
            }
        }
    }
    public static func invalidate(in store: inout CaseStore, guideID: UUID) throws {
        try store.edit { c in
            guard let i=c.guides.firstIndex(where:{$0.id==guideID}) else { throw GuideError.staleGuide }
            c.guides[i].state = .needsRebuild
        }
    }
    /// Serialize only the LPS mesh authorized by the central CaseStore export gate.
    /// The caller must pass the *currently* confirmed alignment and current UI parameters.
    public static func experimentalSTL(in store: CaseStore, build: GuideBuild,
                                       alignment: GuideAlignment?, parameters: GuideParameters) throws -> Data {
        guard let alignment,alignment==build.alignment,alignment.matches(store.value) else { throw GuideError.alignmentRequired }
        guard parameters==build.parameters,store.value.guides.contains(build.guide),
              build.implants.allSatisfy({store.value.implants.contains($0)}) else { throw GuideError.staleGuide }
        let mesh=try store.exportMesh(for:build.guideID)
        try GuideTopology.validate(mesh)
        // ASCII STL has no unit metadata; the unchanged LPS numbers represent millimetres.
        var out="solid 3DMED_Next_experimental_mm\n"
        for t in mesh.triangles {
            let a=v(mesh.vertices[t.a]),b=v(mesh.vertices[t.b]),c=v(mesh.vertices[t.c])
            let n=unit(cross(b-a,c-a))
            out += "  facet normal \(n.x) \(n.y) \(n.z)\n    outer loop\n"
            for q in [a,b,c] { out += "      vertex \(q.x) \(q.y) \(q.z)\n" }
            out += "    endloop\n  endfacet\n"
        }
        out += "endsolid 3DMED_Next_experimental_mm\n"
        return Data(out.utf8)
    }
}
