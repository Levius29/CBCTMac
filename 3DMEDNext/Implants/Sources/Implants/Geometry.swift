import Foundation

public typealias PointMM = SIMD3<Double>
func dot(_ a: PointMM,_ b: PointMM) -> Double { a.x*b.x+a.y*b.y+a.z*b.z }
func cross(_ a: PointMM,_ b: PointMM) -> PointMM {
    .init(a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x)
}
func norm(_ p: PointMM) -> Double { sqrt(dot(p,p)) }
func finite(_ p: PointMM) -> Bool { p.x.isFinite && p.y.isFinite && p.z.isFinite }
func unit(_ p: PointMM) throws -> PointMM {
    let n = norm(p)
    guard finite(p), n.isFinite, n > 1e-12 else { throw ImplantError.invalidPose }
    return p/n
}

public enum Jaw: Sendable { case maxilla, mandible
    // Patient LPS: +z superiore. L'apice si allontana dal piano occlusale.
    public var defaultAxis: PointMM { self == .maxilla ? .init(0,0,1) : .init(0,0,-1) }
}
public struct ImplantPose: Equatable, Sendable {
    public let platformMM: PointMM
    public let axis: PointMM
    public let rollRadians: Double
    public init(platformMM: PointMM, axis: PointMM, rollRadians: Double = 0) throws {
        guard finite(platformMM), rollRadians.isFinite else { throw ImplantError.invalidPose }
        self.platformMM = platformMM; self.axis = try unit(axis); self.rollRadians = rollRadians
    }
    public func transform(_ local: PointMM) -> PointMM {
        let reference: PointMM = abs(axis.x) < 0.9 ? .init(1,0,0) : .init(0,1,0)
        let raw = reference-axis*dot(reference,axis)
        let u = raw/norm(raw), v = cross(axis,u)
        let x = u*cos(rollRadians)+v*sin(rollRadians)
        let y = cross(axis,x)
        return platformMM+x*local.x+y*local.y+axis*local.z
    }
}
public struct Face: Equatable, Sendable {
    public let a: PointMM, b: PointMM, c: PointMM
    public init(_ a: PointMM,_ b: PointMM,_ c: PointMM) { self.a=a;self.b=b;self.c=c }
    var points: [PointMM] { [a,b,c] }
    var edges: [(PointMM,PointMM)] { [(a,b),(b,c),(c,a)] }
}
public struct ImplantSurface: Sendable {
    public let faces: [Face]
    public let radialErrorMM: Double
    public init(entry: CatalogEntry, pose: ImplantPose, sides: Int = 64) throws {
        guard entry.valid, entry.missingGeometry.isEmpty, let p=entry.platform, let a=entry.apex else {
            throw ImplantError.missingGeometry
        }
        let count = max(48,min(sides,512))
        var profile = [(0.0,p.mm/2)]
        if let station=entry.bodyStation { profile.append((station.mm,entry.diameter.mm/2)) }
        profile.append((entry.length.mm,a.mm/2))
        let rings = profile.map { z,r in
            (0..<count).map { i in
                let t=2*Double.pi*Double(i)/Double(count)
                return pose.transform(.init(r*cos(t),r*sin(t),z))
            }
        }
        var result: [Face] = []
        for j in 0..<(rings.count-1) {
            for i in 0..<count {
                let k=(i+1)%count
                result.append(Face(rings[j][i],rings[j][k],rings[j+1][k]))
                result.append(Face(rings[j][i],rings[j+1][k],rings[j+1][i]))
            }
        }
        let top=pose.platformMM, bottom=pose.transform(.init(0,0,entry.length.mm))
        let last=rings[rings.count-1]
        for i in 0..<count {
            let k=(i+1)%count
            result.append(Face(top,rings[0][k],rings[0][i]))
            result.append(Face(bottom,last[i],last[k]))
        }
        faces=result
        radialErrorMM=entry.diameter.mm/2*(1-cos(.pi/Double(count)))
    }
    // Intersezioni della STESSA superficie usata per le misure con un piano Patient.
    // I triangoli complanari non vengono proiettati come falsi contorni.
    public func section(origin: PointMM, normal: PointMM) throws -> [(PointMM,PointMM)] {
        let n=try unit(normal)
        guard finite(origin) else { throw ImplantError.invalidPose }
        return faces.compactMap { f in
            var hits: [PointMM]=[]
            func add(_ p: PointMM) { if !hits.contains(where:{norm($0-p)<1e-8}) {hits.append(p)} }
            if f.points.allSatisfy({abs(dot($0-origin,n))<1e-9}) {return nil}
            for (a,b) in f.edges {
                let da=dot(a-origin,n), db=dot(b-origin,n)
                if abs(da)<1e-9 {add(a)}
                if abs(db)<1e-9 {add(b)}
                if da*db<0 {add(a+(b-a)*(da/(da-db)))}
            }
            return hits.count==2 ? (hits[0],hits[1]) : nil
        }
    }
}
