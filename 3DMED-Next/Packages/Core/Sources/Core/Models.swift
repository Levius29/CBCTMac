import Foundation

public enum StructureLabel: String, Codable, Sendable { case tooth, bone, nerve }
public enum BuildState: String, Codable, Sendable { case current, needsRebuild }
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
public struct Scan: SpatialObject {
    public var geometry: Object3D
    public var name: String
    public var localAsset: String?
    public init(geometry: Object3D = .init(), name: String = "Scan", localAsset: String? = nil) {
        self.geometry = geometry
        self.name = name
        self.localAsset = localAsset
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
