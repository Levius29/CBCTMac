import Foundation
import Core

/// Stateless operations for an inspector. Drafts are temporary UI intent, not Core.MUA.
public enum MUAWorkspace {
    public typealias Draft = CoreMUAAdapter.Draft
    public static func choose(implantID: UUID, itemID: String, index: Int = 0,
                              indexing: MUAPlanning.Indexing, snapshot: Case,
                              catalog: MUAPlanning.Catalog,
                              resolve: CoreMUAAdapter.ResolveIdentity) throws -> Draft {
        guard let implant = snapshot.implants.first(where: { $0.id == implantID })
        else { throw CoreMUAAdapter.Failure.missingImplant }
        let pose = try CoreMUAAdapter.pose(of: implant, resolve: resolve)
        let selection = MUAPlanning.Selection(implantID: implantID, connection: pose.connection,
                                             itemID: itemID, index: index)
        _ = try catalog.axis(for: selection, on: pose, indexing: indexing)
        return Draft(selection: selection, indexing: indexing)
    }

    /// An existing incompatible draft cannot silently acquire a new connection.
    public static func rotate(_ draft: Draft, to index: Int, snapshot: Case,
                              catalog: MUAPlanning.Catalog,
                              resolve: CoreMUAAdapter.ResolveIdentity) throws -> Draft {
        guard case .available = CoreMUAAdapter.review(draft, in: snapshot, catalog: catalog, resolve: resolve)
        else { throw MUAPlanning.Failure.incompatible }
        return try choose(implantID: draft.selection.implantID, itemID: draft.selection.itemID,
                          index: index, indexing: draft.indexing, snapshot: snapshot, catalog: catalog, resolve: resolve)
    }

    /// Changing assumed index count/phase resets the index explicitly to zero.
    public static func configure(_ draft: Draft, indexing: MUAPlanning.Indexing, snapshot: Case,
                                 catalog: MUAPlanning.Catalog,
                                 resolve: CoreMUAAdapter.ResolveIdentity) throws -> Draft {
        guard case .available = CoreMUAAdapter.review(draft, in: snapshot, catalog: catalog, resolve: resolve)
        else { throw MUAPlanning.Failure.incompatible }
        return try choose(implantID: draft.selection.implantID, itemID: draft.selection.itemID,
                          index: 0, indexing: indexing, snapshot: snapshot, catalog: catalog, resolve: resolve)
    }

    /// The caller must display these objects as non-measurable preview glyphs.
    /// No Object3D/MUA is created; no preview mesh can reach CaseStore.exportMesh.
    public struct PreviewGlyph: Sendable {
        public let implantID: UUID
        public let itemID: String
        public let axisOrigin: LPSPoint
        public let axisDirection: LPSPoint
        public let axisEnd: LPSPoint
        public let displayMeshLPS: Mesh
    }

    /// A simple cylindrical visual proxy, NOT a reconstruction of the physical MUA.
    /// The radius and length encode catalog diameter and cuff height; placement follows
    /// the schematic prosthetic ray. True angled shoulder center, offset, emergence
    /// and overall profile are not known. Use only in a clearly labelled preview layer.
    public static func preview(_ draft: Draft, snapshot: Case, catalog: MUAPlanning.Catalog,
                               axisDisplayLengthMM: Double = 8,
                               resolve: CoreMUAAdapter.ResolveIdentity) throws -> PreviewGlyph {
        guard axisDisplayLengthMM.isFinite, axisDisplayLengthMM > 0 else { throw MUAPlanning.Failure.invalidPose }
        guard case .available(let axis) = CoreMUAAdapter.review(draft, in: snapshot, catalog: catalog, resolve: resolve),
              let row = catalog.items.first(where: { $0.id == draft.selection.itemID }),
              row.cuffHeightMM > 0 else { throw MUAPlanning.Failure.incompatible }
        let z = try axis.direction.unit()
        let ref = abs(z.z) < 0.9 ? MUAPlanning.Vector(0,0,1) : MUAPlanning.Vector(1,0,0)
        let x = try ref.cross(z).unit()
        let y = z.cross(x)
        func point(_ v: MUAPlanning.Vector) -> LPSPoint { .init(v.x,v.y,v.z) }
        let n = 64
        let radius = row.diameterMM / 2
        let h = row.cuffHeightMM
        var vertices: [LPSPoint] = []
        for distance in [0.0,h] {
            for j in 0..<n {
                let t = 2 * Double.pi * Double(j) / Double(n)
                let v = axis.origin + z * distance + x * (radius*cos(t)) + y * (radius*sin(t))
                vertices.append(point(v))
            }
        }
        vertices.append(point(axis.origin))
        vertices.append(point(axis.origin + z*h))
        var triangles: [Triangle] = []
        for j in 0..<n {
            let k = (j+1)%n
            triangles += [.init(j,k,n+k),.init(j,n+k,n+j),
                          .init(2*n,k,j),.init(2*n+1,n+j,n+k)]
        }
        let mesh = Mesh(vertices: vertices, triangles: triangles)
        let end = point(axis.origin + z*axisDisplayLengthMM)
        guard mesh.isValid, end.isFinite else { throw MUAPlanning.Failure.invalidPose }
        return PreviewGlyph(implantID: draft.selection.implantID, itemID: row.id,
                            axisOrigin: point(axis.origin), axisDirection: point(z),
                            axisEnd: end, displayMeshLPS: mesh)
    }
}
