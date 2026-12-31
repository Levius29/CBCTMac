import Foundation

public enum StructureLabel: String, Codable, Sendable { case tooth, bone, nerve }
public enum BuildState: String, Codable, Sendable { case current, needsRebuild }
/// Distanza (due punti) o angolo (tre, col vertice in mezzo) in coordinate LPS.
public struct CaseMeasure: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var points: [LPSPoint]
    public init(id: UUID = UUID(), points: [LPSPoint]) { self.id = id; self.points = points }
}

public struct Volume: SpatialObject {
    public var geometry: Object3D
    public var name: String
    public var localAsset: String?
    public init(geometry: Object3D = .init(), name: String = "Volume", localAsset: String? = nil) {
        self.geometry = geometry
        self.name = name
        self.localAsset = localAsset
    }
}
public struct ArchCurve: SpatialObject {
    public var geometry: Object3D
    public var points: [LPSPoint]
    public init(geometry: Object3D = .init(), points: [LPSPoint] = []) {
        self.geometry = geometry
        self.points = points
    }
}
public struct Nerve: SpatialObject {
    public var geometry: Object3D
    public var points: [LPSPoint]
    public init(geometry: Object3D = .init(), points: [LPSPoint] = []) {
        self.geometry = geometry
        self.points = points
    }
}
public struct Tooth: SpatialObject {
    public var geometry: Object3D
    public var fdi: Int
    public init(geometry: Object3D = .init(), fdi: Int) {
        self.geometry = geometry
        self.fdi = fdi
    }
}
public struct Implant: SpatialObject {
    public var geometry: Object3D
    public var diameterMM: Double
    public var lengthMM: Double
    /// Optional for legacy schema-1 cases. Stable key of the selected commercial article.
    public var catalogSKU: String?
    public init(geometry: Object3D = .init(), diameterMM: Double, lengthMM: Double, catalogSKU: String? = nil) {
        self.geometry = geometry
        self.diameterMM = diameterMM
        self.lengthMM = lengthMM
        self.catalogSKU = catalogSKU
    }
}
public struct MUA: SpatialObject {
    public var geometry: Object3D
    public var implantID: UUID
    public var state: BuildState
    public init(geometry: Object3D = .init(), implantID: UUID, state: BuildState = .needsRebuild) {
        self.geometry = geometry
        self.implantID = implantID
        self.state = state
    }
}
public struct Bar: SpatialObject {
    public var geometry: Object3D
    public var muaIDs: [UUID]
    public var state: BuildState
    public init(geometry: Object3D = .init(), muaIDs: [UUID], state: BuildState = .needsRebuild) {
        self.geometry = geometry
        self.muaIDs = muaIDs
        self.state = state
    }
}
public enum ScanKind: String, Codable, Sendable { case facial, intraoral, dentalProposal }
/// A confirmed registration, not a clinical validation. Optional in schema 1.
public struct FaceAlignment: Codable, Equatable, Sendable {
    public let revision: UUID
    public let faceID, intraoralID, volumeID: UUID
    public let oralRMSMM, faceRMSMM: Double
    public init(faceID: UUID, intraoralID: UUID, volumeID: UUID, oralRMSMM: Double, faceRMSMM: Double) {
        revision=UUID();self.faceID=faceID;self.intraoralID=intraoralID;self.volumeID=volumeID
        self.oralRMSMM=oralRMSMM;self.faceRMSMM=faceRMSMM
    }
}
public struct Scan: SpatialObject {
    public var geometry: Object3D
    public var name: String
    public var localAsset: String?
    public var kind: ScanKind?
    public var referenceScanID: UUID?
    public init(geometry: Object3D = .init(), name: String = "Scan", localAsset: String? = nil,
                kind: ScanKind? = nil, referenceScanID: UUID? = nil) {
        self.geometry = geometry
        self.name = name
        self.localAsset = localAsset
        self.kind=kind;self.referenceScanID=referenceScanID
    }
}
/// What a scan was registered against. Every registered pose is local mm -> patient LPS.
public enum RegistrationTarget: String, Codable, Sendable { case volume, surface, scan }
/// A confirmed rigid registration of one scan: provenance and measured residuals, never a clinical
/// validation. The pose itself lives only in the scan. Optional in schema 1.
/// `id` is a revision: a new fit is a new record, so a stale one cannot be relabelled as current.
public struct ScanRegistration: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let scanID, volumeID: UUID
    public let target: RegistrationTarget
    /// Tooth or segmented structure for `.surface`, scan for `.scan`, nil for `.volume`.
    public let targetID: UUID?
    public let rmsMM, medianMM, p95MM, maxMM: Double
    /// Measured fraction (0...1) of the selected scan region that had a valid counterpart.
    public let overlap: Double
    public let sampleCount: Int
    /// Cautious bound on the pose error over the registered region, along its freest motion. A low RMS
    /// with a high value here means the surfaces fit but do not fix the position.
    public let uncertaintyMM: Double
    public internal(set) var state: BuildState
    public init(scanID: UUID, volumeID: UUID, target: RegistrationTarget, targetID: UUID? = nil,
                rmsMM: Double, medianMM: Double, p95MM: Double, maxMM: Double, overlap: Double, sampleCount: Int, uncertaintyMM: Double) {
        id=UUID();self.scanID=scanID;self.volumeID=volumeID;self.target=target;self.targetID=targetID
        self.rmsMM=rmsMM;self.medianMM=medianMM;self.p95MM=p95MM;self.maxMM=maxMM
        self.overlap=overlap;self.sampleCount=sampleCount;self.uncertaintyMM=uncertaintyMM;state = .current
    }
    var hasValidMetrics: Bool {
        [rmsMM,medianMM,p95MM,maxMM,uncertaintyMM].allSatisfy { $0.isFinite && $0 >= 0 } && overlap.isFinite && (0...1).contains(overlap) && sampleCount > 0
    }
}
public struct SegmentedStructure: SpatialObject {
    public var geometry: Object3D
    public var label: StructureLabel
    public init(geometry: Object3D = .init(), label: StructureLabel) {
        self.geometry = geometry
        self.label = label
    }
}
public struct Guide: SpatialObject {
    public var geometry: Object3D
    public var implantIDs: [UUID]
    public var state: BuildState
    public init(geometry: Object3D = .init(), implantIDs: [UUID], state: BuildState = .needsRebuild) {
        self.geometry = geometry
        self.implantIDs = implantIDs
        self.state = state
    }
}
