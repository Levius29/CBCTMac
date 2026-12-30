import Foundation
import Core

/// Adapts any voxel reader, so this package keeps depending on Core alone. Inverted (MONOCHROME1)
/// series are negated: the edge search expects teeth brighter than their surroundings.
public struct VolumeSampler: VolumeSampling {
    public let spacingMM: Double
    private let inverted: Bool
    private let read: @Sendable (LPSPoint) -> Double?
    public init(spacingMM: Double, inverted: Bool = false, read: @escaping @Sendable (LPSPoint) -> Double?) {
        self.spacingMM=spacingMM; self.inverted=inverted; self.read=read
    }
    public func intensity(at point: LPSPoint) -> Double? { read(point).map { inverted ? -$0 : $0 } }
}
/// What the operator prepares before a fit. Temporary state: nothing here is in the case, and only
/// `RegistrationPreview.confirm` can write to it.
public struct RegistrationDraft: Equatable, Sendable {
    public enum Anchor: Hashable, Sendable { case volume, surface(UUID), scan(UUID) }
    public private(set) var source: Scan?
    public private(set) var anchor: Anchor?
    /// Scan frame and patient LPS respectively; pairs share the index.
    public private(set) var sourcePoints: [LPSPoint] = []
    public private(set) var targetPoints: [LPSPoint] = []
    /// Centres of the areas to ignore (metal, soft tissue), scan frame.
    public private(set) var exclusions: [LPSPoint] = []
    public var wholeScan = false
    public var regionRadiusMM = 8.0
    public var exclusionRadiusMM = 4.0
    public var cutoffMM = 2.0
    /// The geometry the picks were made on; when it changes in the case the picks are worthless.
    private var reference: Reference?
    private var sourceInCase = false
    private struct Reference: Equatable { let volume: Volume?; let object: Object3D? }
    public init() {}

    public var waitingForTarget: Bool { sourcePoints.count > targetPoints.count }
    public var isReady: Bool {
        source?.geometry.mesh?.triangles.isEmpty == false && anchor != nil && targetPoints.count >= 3 && !waitingForTarget
            && [regionRadiusMM,exclusionRadiusMM,cutoffMM].allSatisfy { $0.isFinite && $0 > 0 }
    }
    private static func reference(_ anchor: Anchor,in c: Case) -> Reference? {
        switch anchor {
        case .volume: return c.volume.map { .init(volume:$0,object:nil) }
        case .surface(let id):
            let object=c.teeth.first { $0.id == id }?.geometry ?? c.segmentedStructures.first { $0.id == id }?.geometry
            return object.map { .init(volume:c.volume,object:$0) }
        case .scan(let id):
            guard c.isRegistered(scanID:id) else { return nil }
            return c.scans.first { $0.id == id }.map { .init(volume:c.volume,object:$0.geometry) }
        }
    }
    public mutating func choose(source scan: Scan?,in c: Case) {
        source=scan; sourcePoints=[]; targetPoints=[]; exclusions=[]
        sourceInCase=scan.map { s in c.scans.contains { $0.id == s.id } } ?? false
        if case .scan(let id)=anchor, id == scan?.id { anchor=nil; reference=nil }
    }
    public mutating func choose(anchor new: Anchor?,in c: Case) {
        sourcePoints=[]; targetPoints=[]
        reference=new.flatMap { Self.reference($0,in:c) }
        anchor=reference == nil ? nil : new
    }
    /// Call when the case changes (undo included): drops only what rested on geometry that changed.
    public mutating func sync(with c: Case) {
        if sourceInCase, let source {
            let now=c.scans.first { $0.id == source.id }
            if now != source { choose(source:now,in:c) }
        }
        if let anchor, Self.reference(anchor,in:c) != reference { choose(anchor:Self.reference(anchor,in:c) == nil ? nil : anchor,in:c) }
    }
    /// `lps` is a pick on the scan as displayed, that is with its current pose.
    public mutating func addSource(lps: LPSPoint) throws {
        guard let source, lps.isFinite, !waitingForTarget else { throw RegistrationFailure.invalidSelection }
        sourcePoints.append(Self.local(lps,of:source))
    }
    public mutating func addTarget(lps: LPSPoint) throws {
        guard anchor != nil, lps.isFinite, waitingForTarget else { throw RegistrationFailure.invalidSelection }
        targetPoints.append(lps)
    }
    public mutating func exclude(lps: LPSPoint) throws {
        guard let source, lps.isFinite else { throw RegistrationFailure.invalidSelection }
        exclusions.append(Self.local(lps,of:source))
    }
    public mutating func clearExclusions() { exclusions=[] }
    public mutating func removeLast() {
        if waitingForTarget { sourcePoints.removeLast() } else if !sourcePoints.isEmpty { sourcePoints.removeLast(); targetPoints.removeLast() }
    }
    public mutating func removePair(_ i: Int) {
        guard targetPoints.indices.contains(i) else { return }
        sourcePoints.remove(at:i); targetPoints.remove(at:i)
    }
    private static func local(_ p: LPSPoint,of scan: Scan) -> LPSPoint {
        let t=scan.geometry.transform
        return RigidTransform(qx:-t.qx,qy:-t.qy,qz:-t.qz,qw:t.qw)
            .applying(to:.init(p.x-t.translation.x,p.y-t.translation.y,p.z-t.translation.z))
    }
    /// Scan vertices that take part in the fit.
    public func vertices() -> Set<Int> {
        guard let mesh=source?.geometry.mesh else { return [] }
        let included=wholeScan ? Set(mesh.vertices.indices) : SurfaceRegion.vertices(of:mesh,near:sourcePoints,radiusMM:regionRadiusMM)
        return included.subtracting(SurfaceRegion.vertices(of:mesh,near:exclusions,radiusMM:exclusionRadiusMM))
    }
    /// Pure computation on copies: run it off the main actor. Honours task cancellation.
    public func propose(in store: CaseStore, volume: (any VolumeSampling)?) throws -> RegistrationPreview {
        guard isReady, let source, let anchor else { throw RegistrationFailure.invalidSelection }
        let target: RegistrationAnchor
        switch anchor {
        case .volume:
            guard let volume else { throw RegistrationFailure.missingVolume }
            target = .volume(volume)
        case .surface(let id): target = .surface(id)
        case .scan(let id): target = .scan(id)
        }
        var options=RegistrationOptions(); options.cutoffMM=cutoffMM
        return try .prepare(store:store,scan:source,anchor:target,sourceLandmarks:sourcePoints,
                            targetLandmarksLPS:targetPoints,vertices:vertices(),options:options)
    }
}
/// What a scan's registration is worth right now, in words.
public enum RegistrationStatus {
    public static func text(_ id: UUID,in c: Case) -> String {
        let record=c.scanRegistrations?.first { $0.scanID == id }
        if let r=record, r.state == .current {
            return String(format:"Registrata · RMS %.2f mm · incertezza stimata %.2f mm · copertura %.0f%%",r.rmsMM,r.uncertaintyMM,r.overlap*100)
        }
        if c.isRegistered(scanID:id) { return "Registrata con il volto o con la sua scansione di riferimento" }
        return record == nil ? "Non registrata" : "Registrazione da rifare"
    }
}
