#if os(macOS)
import Foundation
import Core
import Imaging
import Implants

/// Le conferme passano tutte dal CaseStore, così Annulla e Ripristina valgono anche qui.
extension ViewerState {
    private func canal(id: UUID, points: [LPSPoint], radiusMM: Double) -> Object3D? {
        let path = SmoothCurve.through(points, samplesPerSpan: 8)
        guard let mesh = Tube.mesh(along: path, radiusMM: radiusMM) else { return nil }
        return Object3D(id: id, mesh: mesh)
    }

    func saveArch(in workspace: Workspace) {
        guard draft.count >= 2 else { return }
        workspace.setArch(draft)
        if workspace.store.value.archCurves.first?.points == draft { draft = [] }
    }

    func saveNerve(in workspace: Workspace) {
        guard let geometry = canal(id: UUID(), points: draft, radiusMM: nerveDiameter / 2) else { return }
        let nerve = Nerve(geometry: geometry, points: draft)
        if workspace.performStoreEdit({ store in try store.edit { $0.nerves.append(nerve) } }) { draft = [] }
    }

    func replaceNerve(_ id: UUID, points: [LPSPoint], in workspace: Workspace) {
        guard let old = workspace.store.value.nerves.first(where: { $0.id == id }),
              let geometry = canal(id: id, points: points, radiusMM: Self.radius(of: old)) else { return }
        workspace.performStoreEdit { store in
            try store.edit { c in
                guard let i = c.nerves.firstIndex(where: { $0.id == id }) else { return }
                c.nerves[i] = Nerve(geometry: geometry, points: points)
            }
        }
    }

    func addImplant(at platform: LPSPoint, in workspace: Workspace) {
        guard let catalog, !sku.isEmpty else {
            workspace.error = "Catalogo impianti non disponibile"
            return
        }
        var added: UUID?
        workspace.performStoreEdit { store in
            let pose = try ImplantPlanning.initialPose(at: platform, jaw: jaw)
            added = try ImplantPlanning.add(sku: sku, pose: pose, catalog: catalog, store: &store)
        }
        if let added { workspace.selectedObject = added }
    }
}
#endif
