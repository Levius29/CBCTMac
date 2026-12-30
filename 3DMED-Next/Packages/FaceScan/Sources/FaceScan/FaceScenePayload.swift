import Foundation
import Core

/// Renderer-neutral data; Scene3D alone converts to GPU Float and allocates Metal resources.
public struct TexturedCorner: Equatable, Sendable {
    public let positionLPS: LPSPoint
    public let uv: UV
}
public struct FaceMaterialBatch: Sendable {
    public let materialName: String
    public let triangleCorners: [TexturedCorner]
    public let diffuseImage: Data
    public let opacity: Double
}
public struct FaceMeshLayer: Sendable {
    public let id: UUID
    public let mesh: Mesh
    public let transform: RigidTransform
    public let opacity: Double
}
public struct FaceScenePayload: Sendable {
    public let face: [FaceMaterialBatch]
    public let intraoral: FaceMeshLayer
    public let proposedTeeth: [FaceMeshLayer]
    public let cbctOpacity: Double
}
public enum FaceScenePreparation {
    /// Returns geometry and materials for the existing shared viewport, not a second renderer.
    /// Explicit tooth objects are presentation inputs from the active case/proposal.
    /// No tooth movement or soft-tissue response is inferred.
    public static func prepare(asset: FaceAsset, face: Scan, intraoral: Scan,
                               proposedTeeth: [Tooth], layers: FaceLayers) throws -> FaceScenePayload {
        try asset.validate(for:face)
        guard face.id != intraoral.id else { throw FaceScanError.invalid("Distinct scans required") }
        var groups: [String:[TexturedCorner]] = [:]
        for (i,t) in asset.mesh.triangles.enumerated() {
            let uv=asset.uvTriangles[i]
            let name=asset.materialNames[i]
            for (v,w) in zip([t.a,t.b,t.c],[uv.a,uv.b,uv.c]) {
                let position=face.geometry.transform.applying(to:asset.mesh.vertices[v])
                guard position.isFinite else { throw FaceScanError.invalid("Invalid LPS position") }
                groups[name,default:[]].append(TexturedCorner(positionLPS:position,uv:asset.coordinates[w]))
            }
        }
        let batches=try groups.keys.sorted().map { key -> FaceMaterialBatch in
            guard let corners=groups[key], let image=asset.textures[key] else {
                throw FaceScanError.invalid("Missing material")
            }
            return FaceMaterialBatch(materialName:key,triangleCorners:corners,diffuseImage:image,opacity:layers.opacity(.face))
        }
        func layer(_ geometry: Object3D,_ kind: FaceLayer) throws -> FaceMeshLayer {
            guard let mesh=geometry.mesh, mesh.isValid, !mesh.triangles.isEmpty, geometry.transform.isValid else {
                throw FaceScanError.invalid("Invalid layer geometry")
            }
            return FaceMeshLayer(id:geometry.id,mesh:mesh,transform:geometry.transform,opacity:layers.opacity(kind))
        }
        guard Set(proposedTeeth.map(\.id)).count == proposedTeeth.count else { throw FaceScanError.invalid("Duplicate tooth") }
        return FaceScenePayload(face:batches,intraoral:try layer(intraoral.geometry,.intraoral),
                                proposedTeeth:try proposedTeeth.map { try layer($0.geometry,.proposedTeeth) },
                                cbctOpacity:layers.opacity(.cbct))
    }
}
