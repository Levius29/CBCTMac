import Foundation
import Core

public enum ImplantPlanningError: Error, Equatable, Sendable {
    case invalidPose, missingImplant, unknownCatalogIdentity, inconsistentCatalogIdentity
    /// Il nuovo articolo ha un'altra connessione: i MUA scelti non sarebbero più compatibili.
    case connectionChangeNotConfirmed
}
public enum ImplantJaw: String, CaseIterable, Sendable { case maxilla, mandible }

/// Pure geometry; all mutations use the shared CaseStore.
public enum ImplantPlanning {
    public static let sides = 64
    public static func nominalMesh(_ row: ImplantCatalogEntry) throws -> Mesh {
        guard let a=row.coronalOuterDiameter?.mm, let b=row.apicalOuterDiameter?.mm,
              row.hasNominalEnvelope else { throw ImplantCatalogError.incompleteGeometry }
        let n=sides, l=row.length.mm
        var vertices: [LPSPoint] = []
        var triangles: [Triangle] = []
        for (z,r) in [(0.0,a/2),(l,b/2)] {
            for i in 0..<n {
                let t=2*Double.pi*Double(i)/Double(n)
                vertices.append(.init(r*cos(t),r*sin(t),z))
            }
        }
        vertices.append(.zero);vertices.append(.init(0,0,l))
        for i in 0..<n {
            let j=(i+1)%n
            triangles += [.init(i,j,n+j),.init(i,n+j,n+i),.init(2*n,j,i),.init(2*n+1,n+i,n+j)]
        }
        return Mesh(vertices:vertices,triangles:triangles)
    }
    public static func initialPose(at platform: LPSPoint, jaw: ImplantJaw) throws -> RigidTransform {
        guard platform.isFinite else {throw ImplantPlanningError.invalidPose}
        return jaw == .maxilla ? .init(translation:platform) : .init(translation:platform,qx:1,qw:0)
    }
    /// Angles in radians. Rz(azimuth) Ry(tilt) Rz(roll), followed by jaw orientation.
    /// Tilt is relative to the jaw's local apical +Z; no implicit change of platform.
    public static func pose(at platform: LPSPoint, jaw: ImplantJaw, tilt: Double, azimuth: Double, roll: Double) throws -> RigidTransform {
        guard platform.isFinite,[tilt,azimuth,roll].allSatisfy(\.isFinite) else {throw ImplantPlanningError.invalidPose}
        typealias Q = SIMD4<Double>
        func multiply(_ a: Q,_ b: Q) -> Q {
            .init(a.w*b.x+a.x*b.w+a.y*b.z-a.z*b.y,
                  a.w*b.y-a.x*b.z+a.y*b.w+a.z*b.x,
                  a.w*b.z+a.x*b.y-a.y*b.x+a.z*b.w,
                  a.w*b.w-a.x*b.x-a.y*b.y-a.z*b.z)
        }
        func z(_ t: Double)->Q {.init(0,0,sin(t/2),cos(t/2))}
        let q0: Q = jaw == .maxilla ? .init(0,0,0,1) : .init(1,0,0,0)
        let q=multiply(multiply(multiply(q0,z(azimuth)),.init(0,sin(tilt/2),0,cos(tilt/2))),z(roll))
        let result=RigidTransform(translation:platform,qx:q.x,qy:q.y,qz:q.z,qw:q.w)
        guard result.isValid else {throw ImplantPlanningError.invalidPose}
        return result
    }
    public static func axis(of implant: Implant) -> LPSPoint {
        let p=implant.geometry.transform.applying(to:.init(0,0,1)),o=implant.geometry.transform.translation
        return .init(p.x-o.x,p.y-o.y,p.z-o.z)
    }
    public static func apex(of implant: Implant) -> LPSPoint {
        implant.geometry.transform.applying(to:.init(0,0,implant.lengthMM))
    }
    public static func entry(for implant: Implant, catalog: ImplantCatalog) throws -> ImplantCatalogEntry {
        guard let sku=implant.catalogSKU else {throw ImplantPlanningError.unknownCatalogIdentity}
        let row=try catalog.entry(sku:sku)
        guard row.diameter.mm == implant.diameterMM,row.length.mm == implant.lengthMM else {
            throw ImplantPlanningError.inconsistentCatalogIdentity
        }
        return row
    }
    @discardableResult public static func add(sku: String, pose: RigidTransform, catalog: ImplantCatalog, store: inout CaseStore) throws -> UUID {
        let row=try catalog.nominalEnvelopeEntry(sku:sku)
        guard pose.isValid else {throw ImplantPlanningError.invalidPose}
        let implant=Implant(geometry:.init(mesh:try nominalMesh(row),transform:pose),
                            diameterMM:row.diameter.mm,lengthMM:row.length.mm,catalogSKU:sku)
        try store.edit {$0.implants.append(implant)}
        return implant.id
    }
    private static func index(_ id: UUID, _ c: Case) throws -> Int {
        guard let i=c.implants.firstIndex(where:{$0.id==id}) else {throw ImplantPlanningError.missingImplant}
        return i
    }
    public static func setPose(_ id: UUID, pose: RigidTransform, store: inout CaseStore) throws {
        guard pose.isValid else {throw ImplantPlanningError.invalidPose}
        try store.edit { c in let i=try index(id,c); c.implants[i].geometry.transform=pose }
    }
    public static func move(_ id: UUID, platform: LPSPoint, store: inout CaseStore) throws {
        var t=store.value.implants[try index(id,store.value)].geometry.transform
        t.translation=platform
        try setPose(id,pose:t,store:&store)
    }
    /// Local axial rotation leaves the implant axis and platform fixed.
    public static func rotate(_ id: UUID, radians: Double, store: inout CaseStore) throws {
        var t=store.value.implants[try index(id,store.value)].geometry.transform
        let s=sin(radians/2),c=cos(radians/2), x=t.qx,y=t.qy,z=t.qz,w=t.qw
        t.qx=x*c+y*s;t.qy=y*c-x*s;t.qz=z*c+w*s;t.qw=w*c-z*s
        try setPose(id,pose:t,store:&store)
    }
    public static func resize(_ id: UUID, to sku: String, catalog: ImplantCatalog, store: inout CaseStore) throws {
        let current=store.value.implants[try index(id,store.value)]
        let old=try entry(for:current,catalog:catalog)
        let row=try catalog.nominalEnvelopeEntry(sku:sku)
        guard old.manufacturer==row.manufacturer,old.family==row.family,
              old.connection==row.connection,old.surface==row.surface else {throw ImplantCatalogError.unknownSKU}
        let mesh=try nominalMesh(row)
        try store.edit { c in
            let i=try index(id,c)
            c.implants[i].geometry.mesh=mesh
            c.implants[i].diameterMM=row.diameter.mm;c.implants[i].lengthMM=row.length.mm;c.implants[i].catalogSKU=sku
        }
    }
    public static func remove(_ id: UUID, store: inout CaseStore) throws {
        try store.edit { c in let i=try index(id,c); c.implants.remove(at:i) }
    }
}
