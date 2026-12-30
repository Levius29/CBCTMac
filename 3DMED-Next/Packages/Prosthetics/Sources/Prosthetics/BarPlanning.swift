import Foundation
import Core

/// Nominal, patient-LPS geometry only. Not a manufacturing or mechanical assessment.
public enum BarPlanning {
    public enum Failure: Error, Equatable {
        case missingPlatform, stalePlatform, invalidDesign, degeneratePath, selfIntersection, invalidMesh, complexityLimit
    }
    public enum Profile: Codable, Equatable, Sendable {
        case round(diameterMM: Double)
        case oval(widthMM: Double, heightMM: Double)
        case rectangular(widthMM: Double, heightMM: Double)
    }
    /// Explicit local prosthetic shoulder frame, supplied by the MUA adapter.
    /// Never substitute the implant origin or the MUAPlanning.Axis origin.
    /// Snapshot prevents reuse after a change to the MUA.
    public struct Platform: Equatable, Sendable {
        public let mua: MUA
        public let centerLocal: LPSPoint
        public let coronalLocal: LPSPoint
        public init(mua: MUA, centerLocal: LPSPoint, coronalLocal: LPSPoint) {
            self.mua = mua; self.centerLocal = centerLocal; self.coronalLocal = coronalLocal
        }
    }
    /// Ordered MUA IDs determine the path. Each span has zero or more free LPS points.
    /// Anchors cannot be edited independently. Extensions follow the end span tangents.
    public struct Design: Codable, Equatable, Sendable {
        public var muaIDs: [UUID]
        public var spanWaypoints: [[LPSPoint]]
        public var profile: Profile
        public var firstExtensionMM: Double
        public var lastExtensionMM: Double
        public init(muaIDs: [UUID], spanWaypoints: [[LPSPoint]], profile: Profile,
                    firstExtensionMM: Double = 0, lastExtensionMM: Double = 0) {
            self.muaIDs = muaIDs; self.spanWaypoints = spanWaypoints; self.profile = profile
            self.firstExtensionMM = firstExtensionMM; self.lastExtensionMM = lastExtensionMM
        }
    }
    public enum BoneStatus: Equatable, Sendable {
        case collision([UUID])
        case noIntersectionDetected
        case indeterminate
    }
    public struct Result: Sendable {
        public let bar: Bar
        public let boneStatus: BoneStatus
    }
    private typealias V = MUAPlanning.Vector
    private static let epsilon = 1e-8
    private static func v(_ p: LPSPoint) -> V { .init(p.x, p.y, p.z) }
    private static func p(_ v: V) -> LPSPoint { .init(v.x,v.y,v.z) }
    private static func norm(_ a: V) -> Double { hypot(hypot(a.x,a.y),a.z) }
    private static func unit(_ a: V) throws -> V {
        guard a.finite, norm(a) > epsilon else { throw Failure.degeneratePath }
        return try a.unit()
    }
    private struct Node {
        let point: V
        let up: V
    }
    /// Builds a closed swept envelope whose inferior midline passes exactly through
    /// every supplied prosthetic platform centre. This is point contact, not a CAD mating socket.
    /// No implicit platform offsets, dimensions or connection geometry are inferred.
    public static func preview(in snapshot: Case, id: UUID = UUID(), design: Design,
                               platforms: [Platform]) throws -> Result {
        try snapshot.validate()
        let ids = design.muaIDs
        guard ids.count >= 2, Set(ids).count == ids.count,
              design.spanWaypoints.count == ids.count - 1,
              [design.firstExtensionMM,design.lastExtensionMM].allSatisfy({ $0.isFinite && $0 >= 0 }),
              design.spanWaypoints.flatMap({$0}).allSatisfy(\.isFinite) else { throw Failure.invalidDesign }
        guard ids.count + design.spanWaypoints.reduce(0, { $0 + $1.count }) <= 128 else { throw Failure.complexityLimit }
        var anchors: [Node] = []
        for id in ids {
            let matches = platforms.filter { $0.mua.id == id }
            guard matches.count == 1, let frame = matches.first,
                  let mua = snapshot.muas.first(where: { $0.id == id }) else { throw Failure.missingPlatform }
            guard mua == frame.mua, mua.state == .current,
                  let mesh = mua.geometry.mesh, !mesh.triangles.isEmpty else { throw Failure.stalePlatform }
            guard frame.centerLocal.isFinite, frame.coronalLocal.isFinite else { throw Failure.invalidDesign }
            let t = mua.geometry.transform
            let center = v(t.applying(to: frame.centerLocal))
            let up = try unit(v(t.applying(to: frame.coronalLocal)) - v(t.translation))
            anchors.append(Node(point: center, up: up))
        }
        var nodes = [anchors[0]]
        for i in design.spanWaypoints.indices {
            let points = design.spanWaypoints[i]
            for (j, point) in points.enumerated() {
                let f = Double(j+1)/Double(points.count+1)
                let up = try unit(anchors[i].up * (1-f) + anchors[i+1].up * f)
                nodes.append(Node(point: v(point), up: up))
            }
            nodes.append(anchors[i+1])
        }
        if design.firstExtensionMM > 0 {
            let d = try unit(nodes[0].point - nodes[1].point)
            nodes.insert(Node(point: nodes[0].point + d * design.firstExtensionMM, up: nodes[0].up), at: 0)
        }
        if design.lastExtensionMM > 0 {
            let last = nodes[nodes.count-1]
            let d = try unit(last.point - nodes[nodes.count-2].point)
            nodes.append(Node(point: last.point + d * design.lastExtensionMM, up: last.up))
        }
        let profile = try section(design.profile)
        var vertices: [LPSPoint] = [], triangles: [Triangle] = []
        var previousSide: V?
        for i in nodes.indices {
            let n = nodes[i]
            let tangent: V
            if i == 0 { tangent = try unit(nodes[1].point - n.point) }
            else if i == nodes.count-1 { tangent = try unit(n.point - nodes[i-1].point) }
            else {
                let before = try unit(n.point - nodes[i-1].point)
                let after = try unit(nodes[i+1].point - n.point)
                tangent = try unit(before + after)
            }
            // side × up points along the path's projected forward direction.
            let side = try unit(n.up.cross(tangent))
            if let previousSide, previousSide.dot(side) <= 0 { throw Failure.degeneratePath }
            previousSide = side
            for (x,y) in profile { vertices.append(p(n.point + side*x + n.up*y)) }
        }
        let sides = profile.count
        for i in 0..<(nodes.count-1) {
            for j in 0..<sides {
                let a = i*sides+j, b = i*sides+(j+1)%sides
                let c = a+sides, d = b+sides
                triangles.append(.init(a,b,d)); triangles.append(.init(a,d,c))
            }
        }
        for (ring, start) in [(0,true),(nodes.count-1,false)] {
            let offset = ring*sides
            let center = vertices[offset..<(offset+sides)].reduce(V(0,0,0)) { $0 + v($1) } * (1/Double(sides))
            let cap = vertices.count; vertices.append(p(center))
            for j in 0..<sides {
                let a = offset+j, b = offset+(j+1)%sides
                triangles.append(start ? .init(cap,b,a) : .init(cap,a,b))
            }
        }
        let mesh = Mesh(vertices: vertices, triangles: triangles)
        guard mesh.isValid, closed(mesh), faces(mesh).allSatisfy({ $0.valid }) else { throw Failure.invalidMesh }
        try rejectCrossings(mesh)
        let bar = Bar(geometry: Object3D(id: id, mesh: mesh, transform: .identity), muaIDs: ids, state: .current)
        return Result(bar: bar, boneStatus: boneStatus(mesh, in: snapshot))
    }
    /// Single atomic transaction, stable UUID on rebuild; never updates a MUA.
    @discardableResult
    public static func rebuild(in store: inout CaseStore, id: UUID = UUID(), design: Design,
                               platforms: [Platform]) throws -> Result {
        let result = try preview(in: store.value, id: id, design: design, platforms: platforms)
        try store.edit { value in
            if let i = value.bars.firstIndex(where: { $0.id == id }) { value.bars[i] = result.bar }
            else { value.bars.append(result.bar) }
        }
        return result
    }
    private static func section(_ profile: Profile) throws -> [(Double,Double)] {
        let w: Double, h: Double, rect: Bool
        switch profile {
        case let .round(d): w=d; h=d; rect=false
        case let .oval(width,height): w=width; h=height; rect=false
        case let .rectangular(width,height): w=width; h=height; rect=true
        }
        guard [w,h].allSatisfy({ $0.isFinite && $0 > epsilon }) else { throw Failure.invalidDesign }
        // Counterclockwise, inferior midline is exactly (0,0).
        if rect { return [(0,0),(w/2,0),(w/2,h/2),(w/2,h),(0,h),(-w/2,h),(-w/2,h/2),(-w/2,0)] }
        return (0..<32).map { j in
            if j == 0 { return (0,0) }
            let a = Double(j)*2*Double.pi/32
            return (w/2*sin(a),h/2*(1-cos(a)))
        }
    }
    private struct Edge: Hashable {
        let lo: Int, hi: Int
        init(_ a: Int,_ b: Int) { lo=min(a,b); hi=max(a,b) }
    }
    /// Each undirected edge must be shared by two oppositely oriented faces.
    public static func closed(_ mesh: Mesh) -> Bool {
        guard mesh.isValid, !mesh.triangles.isEmpty else { return false }
        var counts: [Edge:Int] = [:], balance: [Edge:Int] = [:]
        for t in mesh.triangles {
            for (a,b) in [(t.a,t.b),(t.b,t.c),(t.c,t.a)] {
                let e = Edge(a,b); counts[e,default:0] += 1; balance[e,default:0] += a<b ? 1 : -1
            }
        }
        return counts.values.allSatisfy { $0 == 2 } && balance.values.allSatisfy { $0 == 0 }
    }
    private struct Face {
        let a: V, b: V, c: V
        var points: [V] { [a,b,c] }
        var edges: [V] { [b-a,c-b,a-c] }
        var normal: V { (b-a).cross(c-a) }
        var valid: Bool { a.finite && b.finite && c.finite && norm(normal).isFinite && norm(normal) > epsilon }
        var low: V { .init(min(a.x,b.x,c.x),min(a.y,b.y,c.y),min(a.z,b.z,c.z)) }
        var high: V { .init(max(a.x,b.x,c.x),max(a.y,b.y,c.y),max(a.z,b.z,c.z)) }
    }
    private static func faces(_ mesh: Mesh) -> [Face] {
        mesh.triangles.map { Face(a:v(mesh.vertices[$0.a]), b:v(mesh.vertices[$0.b]), c:v(mesh.vertices[$0.c])) }
    }
    private static func overlaps(_ a: Face,_ b: Face) -> Bool {
        let l=a.low, h=a.high, m=b.low, n=b.high
        return l.x <= n.x+epsilon && m.x <= h.x+epsilon &&
               l.y <= n.y+epsilon && m.y <= h.y+epsilon &&
               l.z <= n.z+epsilon && m.z <= h.z+epsilon
    }
    /// Triangle separating axes, including in-plane axes for coplanar faces.
    private static func intersects(_ a: Face,_ b: Face) -> Bool {
        guard overlaps(a,b) else { return false }
        let ae=a.edges, be=b.edges, an=a.normal, bn=b.normal
        let axes=[an,bn] + ae.flatMap { e in be.map { e.cross($0) } }
            + ae.map { an.cross($0) } + be.map { bn.cross($0) }
        for axis in axes {
            let length=norm(axis)
            if length <= epsilon { continue }
            let u=axis*(1/length)
            let x=a.points.map { ($0-a.a).dot(u) }, y=b.points.map { ($0-a.a).dot(u) }
            if x.max()! < y.min()!-epsilon || y.max()! < x.min()!-epsilon { return false }
        }
        return true
    }
    private static func rejectCrossings(_ mesh: Mesh) throws {
        let fs=faces(mesh), ts=mesh.triangles
        // Broad phase sorted by X; bounded so pathological inputs fail rather than hang.
        let order=fs.indices.sorted { fs[$0].low.x < fs[$1].low.x }
        var comparisons=0
        for (k,i) in order.enumerated() {
            let a=ts[i], ids=Set([a.a,a.b,a.c])
            for j in order.dropFirst(k+1) {
                if fs[j].low.x > fs[i].high.x+epsilon { break }
                comparisons += 1
                if comparisons > 2_000_000 { throw Failure.complexityLimit }
                let b=ts[j]
                // Adjacent faces share intentional boundary contact.
                if !ids.isDisjoint(with:[b.a,b.b,b.c]) { continue }
                if intersects(fs[i],fs[j]) { throw Failure.selfIntersection }
            }
        }
    }
    /// Solid-angle winding for closed consistently oriented surfaces.
    private static func inside(_ q: V,_ fs: [Face]) -> Bool {
        var angle=0.0
        for f in fs {
            let a=f.a-q,b=f.b-q,c=f.c-q
            let la=norm(a),lb=norm(b),lc=norm(c)
            if min(la,lb,lc) <= epsilon { return true }
            let denominator=la*lb*lc+a.dot(b)*lc+b.dot(c)*la+c.dot(a)*lb
            angle += 2*atan2(a.dot(b.cross(c)),denominator)
        }
        return abs(angle) > 2*Double.pi
    }
    /// Re-evaluate against current segmented bone, including its rigid transform.
    /// Missing/open/invalid/too-complex bone is not reported as clear.
    public static func boneStatus(_ barLPS: Mesh, in snapshot: Case) -> BoneStatus {
        guard closed(barLPS) else { return .indeterminate }
        let barFaces=faces(barLPS)
        guard barFaces.allSatisfy({ $0.valid }) else { return .indeterminate }
        let bones=snapshot.segmentedStructures.filter { $0.label == .bone }
        guard !bones.isEmpty else { return .indeterminate }
        var hits: [UUID]=[], unknown=false
        for bone in bones {
            guard let mesh=bone.geometry.mesh, mesh.isValid, !mesh.triangles.isEmpty,
                  bone.geometry.transform.isValid else { unknown=true; continue }
            let world=Mesh(vertices:mesh.vertices.map { bone.geometry.transform.applying(to:$0) },triangles:mesh.triangles)
            let bf=faces(world)
            guard bf.allSatisfy({ $0.valid }) else { unknown=true; continue }
            var hit=false, exhausted=false, comparisons=0
            scan: for a in barFaces {
                for b in bf {
                    comparisons += 1
                    if comparisons > 5_000_000 { exhausted=true; break scan }
                    if intersects(a,b) { hit=true; break scan }
                }
            }
            if !hit && !exhausted && closed(world) {
                // Check vertices from every component; do not assume one connected shell.
                // Bounded containment work as with the surface check.
                let cost=barLPS.vertices.count.multipliedReportingOverflow(by: bf.count)
                let reverse=world.vertices.count.multipliedReportingOverflow(by: barFaces.count)
                if cost.overflow || reverse.overflow || cost.partialValue > 5_000_000 || reverse.partialValue > 5_000_000 {
                    unknown=true
                } else {
                    hit=barLPS.vertices.contains { inside(v($0),bf) } ||
                        world.vertices.contains { inside(v($0),barFaces) }
                }
            } else if !hit { unknown=true }
            if hit { hits.append(bone.id) }
        }
        return !hits.isEmpty ? .collision(hits) : (unknown ? .indeterminate : .noIntersectionDetected)
    }
}
