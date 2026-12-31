import Foundation

/// Standalone planning kernel. An adapter must map the real catalog and Core poses.
public enum MUAPlanning {
    public enum Failure: Error, Equatable { case invalidPose, invalidCatalog, incompatible, invalidIndex, noCandidates, invalidBudget }
    public struct Vector: Equatable, Sendable {
        public let x: Double, y: Double, z: Double
        public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
        public static func + (a: Self, b: Self) -> Self { .init(a.x+b.x,a.y+b.y,a.z+b.z) }
        public static func - (a: Self, b: Self) -> Self { a + b * -1 }
        public static func * (a: Self, s: Double) -> Self { .init(a.x*s,a.y*s,a.z*s) }
        public func dot(_ b: Self) -> Double { x*b.x+y*b.y+z*b.z }
        public func cross(_ b: Self) -> Self { .init(y*b.z-z*b.y,z*b.x-x*b.z,x*b.y-y*b.x) }
        public var finite: Bool { x.isFinite && y.isFinite && z.isFinite }
        public func unit() throws -> Self {
            let n = hypot(hypot(x,y),z)
            guard finite, n.isFinite, n > 1e-12 else { throw Failure.invalidPose }
            return self * (1/n)
        }
    }
    public struct Connection: Hashable, Codable, Sendable {
        public let manufacturer: String, interface: String
        public init(manufacturer: String, interface: String) { self.manufacturer = manufacturer; self.interface = interface }
    }
    /// Values are supplied by catalog adapter, not generated from dimensional ranges.
    public struct CatalogItem: Codable, Equatable, Sendable {
        public let id: String, connection: Connection
        public let diameterMM: Double, cuffHeightMM: Double, angleDegrees: Double
        public let source: String
        public let longSideHeightMM: Double?, totalHeightMM: Double?
        public let disabledReason: String?, torqueNote: String?
        public var isSelectable: Bool { disabledReason == nil }
        public init(id: String, connection: Connection, diameterMM: Double, cuffHeightMM: Double, angleDegrees: Double, source: String,
                    longSideHeightMM: Double? = nil, totalHeightMM: Double? = nil, disabledReason: String? = nil, torqueNote: String? = nil) {
            self.id=id; self.connection=connection; self.diameterMM=diameterMM; self.cuffHeightMM=cuffHeightMM; self.angleDegrees=angleDegrees; self.source=source
            self.longSideHeightMM=longSideHeightMM; self.totalHeightMM=totalHeightMM
            self.disabledReason=disabledReason; self.torqueNote=torqueNote
        }
    }
    public struct Indexing: Sendable {
        public let count: Int, phaseDegrees: Double
        public init(count: Int = 6, phaseDegrees: Double = 0) throws {
            guard (1...360).contains(count), phaseDegrees.isFinite else { throw Failure.invalidIndex }
            self.count=count; self.phaseDegrees=phaseDegrees.truncatingRemainder(dividingBy: 360)
        }
    }
    /// All coordinates in patient LPS mm. radialZero already includes implant axial rotation.
    public struct ImplantPose: Sendable {
        public let id: UUID, connection: Connection, platform: Vector, apical: Vector, radialZero: Vector
        public init(id: UUID, connection: Connection, platform: Vector, apical: Vector, radialZero: Vector) throws {
            guard platform.finite else { throw Failure.invalidPose }
            let a = try apical.unit()
            let x = try (radialZero - a * a.dot(radialZero)).unit()
            self.id=id; self.connection=connection; self.platform=platform; self.apical=a; self.radialZero=x
        }
    }
    public struct Selection: Codable, Equatable, Sendable {
        public let implantID: UUID, connection: Connection, itemID: String, index: Int
        public init(implantID: UUID, connection: Connection, itemID: String, index: Int) {
            self.implantID=implantID; self.connection=connection; self.itemID=itemID; self.index=index
        }
    }
    public struct Axis: Sendable { public let origin: Vector, direction: Vector }
    public struct Catalog: Sendable {
        public let items: [CatalogItem]
        public init(items: [CatalogItem]) throws {
            var ids = Set<String>()
            for i in items {
                guard !i.id.isEmpty, ids.insert(i.id).inserted, !i.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !i.connection.manufacturer.isEmpty, !i.connection.interface.isEmpty,
                      i.diameterMM.isFinite, i.diameterMM > 0, i.cuffHeightMM.isFinite, i.cuffHeightMM >= 0,
                      i.angleDegrees.isFinite, (0..<90).contains(i.angleDegrees),
                      [i.longSideHeightMM, i.totalHeightMM].compactMap({ $0 }).allSatisfy({ $0.isFinite && $0 >= i.cuffHeightMM }) else { throw Failure.invalidCatalog }
                // Canonical Alpha-Bio adapter key: "Alpha-Bio". Never alias CS and CHC.
                if i.connection.manufacturer == "Alpha-Bio" {
                    guard ["CS", "CHC", "IH"].contains(i.connection.interface),
                          (i.diameterMM == 4.8 && [0.0,17.0,30.0].contains(i.angleDegrees)) ||
                          (i.diameterMM == 3.5 && i.angleDegrees == 0) else { throw Failure.invalidCatalog }
                }
            }
            self.items=items.sorted { $0.id < $1.id }
        }
        public func compatible(with pose: ImplantPose) -> [CatalogItem] { items.filter { $0.connection == pose.connection && $0.isSelectable } }
        public func axis(for s: Selection, on pose: ImplantPose, indexing: Indexing) throws -> Axis {
            guard s.implantID == pose.id, s.connection == pose.connection,
                  let i = items.first(where: { $0.id == s.itemID }), i.connection == pose.connection, i.isSelectable else { throw Failure.incompatible }
            guard i.angleDegrees == 0 ? s.index == 0 : (0..<indexing.count).contains(s.index) else { throw Failure.invalidIndex }
            let angle = i.angleDegrees * .pi / 180
            let azimuth = (indexing.phaseDegrees + 360 * Double(s.index) / Double(indexing.count)) * .pi / 180
            let y = pose.apical.cross(pose.radialZero)
            let radial = pose.radialZero * cos(azimuth) + y * sin(azimuth)
            let axis = try (pose.apical * -cos(angle) + radial * sin(angle)).unit()
            // Origin is a platform reference, not a measured prosthetic shoulder location.
            return Axis(origin: pose.platform, direction: axis)
        }
        public func needsReselection(_ s: Selection, on pose: ImplantPose, indexing: Indexing) -> Bool {
            (try? axis(for: s, on: pose, indexing: indexing)) == nil
        }
    }
    public static func divergence(_ a: Vector, _ b: Vector) throws -> Double {
        let u = try a.unit(), v = try b.unit()
        return atan2(hypot(hypot(u.cross(v).x,u.cross(v).y),u.cross(v).z), max(-1,min(1,u.dot(v)))) * 180 / .pi
    }
    public struct Candidate: Sendable {
        public let index: Int, angleDegrees: Double, itemIDs: [String], axis: Axis
    }
    public struct Request: Sendable {
        public let pose: ImplantPose, indexing: Indexing, allowedItemIDs: Set<String>?
        public init(pose: ImplantPose, indexing: Indexing, allowedItemIDs: Set<String>? = nil) {
            self.pose=pose; self.indexing=indexing; self.allowedItemIDs=allowedItemIDs
        }
    }
    public struct Proposal: Sendable {
        public let choices: [Candidate], maxDivergence: Double, sumDivergence: Double, exhaustive: Bool, visitedNodes: Int
    }
    /// Exact minimax pairwise divergence, then sum; deterministic tie order.
    /// Heights/diameters sharing an axis are returned as alternatives, never selected by geometry.
    /// A finite budget yields best-so-far with exhaustive=false, not a certified optimum.
    public static func optimize(_ requests: [Request], catalog: Catalog, nodeBudget: Int = 1_000_000) throws -> Proposal {
        guard nodeBudget > 0 else { throw Failure.invalidBudget }
        guard !requests.isEmpty, Set(requests.map { $0.pose.id }).count == requests.count else { throw Failure.noCandidates }
        let groups: [[Candidate]] = try requests.map { request in
            let items = catalog.compatible(with: request.pose).filter { request.allowedItemIDs?.contains($0.id) ?? true }
            guard !items.isEmpty else { throw Failure.noCandidates }
            let byAngle = Dictionary(grouping: items, by: \.angleDegrees)
            return try byAngle.keys.sorted().flatMap { angle -> [Candidate] in
                let variants = byAngle[angle]!.sorted { $0.id < $1.id }
                return try (0..<(angle == 0 ? 1 : request.indexing.count)).map { index in
                    let s = Selection(implantID: request.pose.id, connection: request.pose.connection, itemID: variants[0].id, index: index)
                    return Candidate(index: index, angleDegrees: angle, itemIDs: variants.map(\.id), axis: try catalog.axis(for: s, on: request.pose, indexing: request.indexing))
                }
            }
        }
        var best = groups.map { $0[0] }, bestMax = 0.0, bestSum = 0.0
        for i in best.indices { for j in 0..<i { let d = try divergence(best[i].axis.direction,best[j].axis.direction); bestMax=max(bestMax,d); bestSum += d } }
        var visited = 0, stopped = false
        let epsilon = 1e-9
        func visit(_ current: [Candidate], _ worst: Double, _ sum: Double) throws {
            if visited >= nodeBudget { stopped = true; return }
            visited += 1
            if worst > bestMax + epsilon || (abs(worst-bestMax) <= epsilon && sum > bestSum + epsilon) { return }
            if current.count == groups.count {
                if worst < bestMax - epsilon || (abs(worst-bestMax) <= epsilon && sum < bestSum - epsilon) { best=current; bestMax=worst; bestSum=sum }
                return
            }
            for c in groups[current.count] {
                var w=worst, s=sum
                for p in current { let d=try divergence(c.axis.direction,p.axis.direction); w=max(w,d); s += d }
                try visit(current+[c],w,s)
                if stopped { return }
            }
        }
        try visit([],0,0)
        return Proposal(choices: best,maxDivergence: bestMax,sumDivergence: bestSum,exhaustive: !stopped,visitedNodes: visited)
    }
    /// No torque is emitted by the preview; in particular angled CHC must remain hidden.
    public static func suppressTorque(for item: CatalogItem) -> Bool {
        item.connection.manufacturer == "Alpha-Bio" && item.connection.interface == "CHC" && item.angleDegrees > 0
    }
}
