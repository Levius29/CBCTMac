import Foundation
import Core

/// What to register against. Surfaces and scans are named by ID and read from the case, so the
/// record written on confirmation always points at the geometry that was actually used.
public enum RegistrationAnchor: Sendable {
    case volume(any VolumeSampling,minimumContrast: Double? = nil)
    /// Tooth or segmented structure of the case; `triangles` nil = the whole surface.
    case surface(UUID,triangles: Set<Int>? = nil)
    /// Another scan of the case, which must itself be registered.
    case scan(UUID,triangles: Set<Int>? = nil)
}
/// A transient proposal, not a second editable case. Only `confirm` writes to CaseStore.
public struct RegistrationPreview: Sendable {
    /// Aligned copy of the scan; the original mesh is untouched, only the pose differs.
    public let scan: Scan
    public let landmarks: LandmarkFit
    public let report: SurfaceReport
    private let inputs: Inputs
    private let target: RegistrationTarget
    /// Everything the fit depended on. Unrelated edits (a name, an implant) do not discard the proposal.
    private struct Inputs: Equatable {
        let caseID: UUID
        let volume: Volume?
        let scan: Scan?
        let anchor: Object3D?
    }
    private static func inputs(_ c: Core.Case, scanID: UUID, anchorID: UUID?) -> Inputs {
        let objects=c.scans.map(\.geometry)+c.teeth.map(\.geometry)+c.segmentedStructures.map(\.geometry)
        return .init(caseID:c.id,volume:c.volume,scan:c.scans.first { $0.id == scanID },
                     anchor:anchorID.flatMap { id in objects.first { $0.id == id } })
    }
    /// `sourceLandmarks` and `vertices` are in the scan's own frame, `targetLandmarksLPS` in LPS.
    /// Synchronous and cancellable: call it from a background task on a copy of the store.
    public static func prepare(store: CaseStore, scan: Scan, anchor: RegistrationAnchor,
                               sourceLandmarks: [LPSPoint], targetLandmarksLPS: [LPSPoint],
                               vertices: Set<Int>, options: RegistrationOptions = .init()) throws -> Self {
        let c=store.value
        guard c.volume != nil else { throw RegistrationFailure.missingVolume }
        guard let mesh=scan.geometry.mesh, !mesh.triangles.isEmpty else { throw RegistrationFailure.invalidMesh }
        if let old=c.scans.first(where:{$0.id == scan.id}), old != scan { throw RegistrationFailure.stalePreview }
        func placed(_ object: Object3D?,_ triangles: Set<Int>?) throws -> RegistrationReference {
            guard let object, let m=object.mesh, !m.triangles.isEmpty else { throw RegistrationFailure.invalidMesh }
            return .surface(.init(vertices:m.vertices.map(object.transform.applying),triangles:m.triangles),
                            triangles:triangles ?? Set(m.triangles.indices))
        }
        let reference: RegistrationReference, target: RegistrationTarget, anchorID: UUID?
        switch anchor {
        case .volume(let v,let contrast): (reference,target,anchorID)=(.volume(v,minimumContrast:contrast),.volume,nil)
        case .surface(let id,let triangles):
            let object=c.teeth.first { $0.id == id }?.geometry ?? c.segmentedStructures.first { $0.id == id }?.geometry
            (reference,target,anchorID)=(try placed(object,triangles),.surface,id)
        case .scan(let id,let triangles):
            guard id != scan.id, c.isRegistered(scanID:id) else { throw RegistrationFailure.referenceNotRegistered }
            (reference,target,anchorID)=(try placed(c.scans.first { $0.id == id }?.geometry,triangles),.scan,id)
        }
        let landmarks=try LandmarkRegistration.fit(source:sourceLandmarks,target:targetLandmarksLPS)
        let report=try SurfaceRegistration.refine(scan:mesh,vertices:vertices,reference:reference,initial:landmarks.transform,options:options)
        var aligned=scan; aligned.geometry.transform=report.transform
        return .init(scan:aligned,landmarks:landmarks,report:report,inputs:inputs(c,scanID:scan.id,anchorID:anchorID),target:target)
    }
    /// Whether the inputs of this proposal are still those of the case.
    public func isCurrent(in store: CaseStore) -> Bool {
        Self.inputs(store.value,scanID:scan.id,anchorID:inputs.anchor?.id) == inputs
    }
    /// Invoke only on explicit user approval. One transaction: pose, record, and proposals that live
    /// in this scan's frame. CaseStore marks whatever else rested on the previous pose.
    public func confirm(in store: inout CaseStore) throws {
        guard isCurrent(in:store), let volume=store.value.volume else { throw RegistrationFailure.stalePreview }
        guard report.isReliable else { throw RegistrationFailure.unreliable }
        let m=report.overlapDistribution
        let record=ScanRegistration(scanID:scan.id,volumeID:volume.id,target:target,targetID:inputs.anchor?.id,
                                    rmsMM:m.rmsMM,medianMM:m.medianMM,p95MM:m.p95MM,maxMM:m.maxMM,
                                    overlap:report.overlap,sampleCount:m.count,uncertaintyMM:report.uncertaintyMM)
        try store.edit { value in
            if let i=value.scans.firstIndex(where:{$0.id == scan.id}) { value.scans[i]=scan } else { value.scans.append(scan) }
            for i in value.scans.indices where value.scans[i].kind == .dentalProposal && value.scans[i].referenceScanID == scan.id {
                value.scans[i].geometry.transform=scan.geometry.transform
            }
            value.scanRegistrations=(value.scanRegistrations ?? []).filter { $0.scanID != scan.id }+[record]
        }
    }
}
