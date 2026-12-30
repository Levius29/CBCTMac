#if os(macOS)
import SwiftUI
import Foundation
import Core
import Implants
import Prosthetics
import Scene3D

/// Composition root: resolve commercial identity through Implants; never
/// infer it from a nominal diameter. Drafts remain outside persisted Case.
@MainActor struct MUAIntegrationPanel: View {
    @ObservedObject var workspace: Workspace
    @State private var implants: ImplantCatalog?
    @State private var mua: MUACatalog?
    @State private var loadError: String?
    @State private var showPreview=false
    @State private var previewIDs: [UUID:UUID] = [:]
    @State private var unavailable=0
    private var draftSignature: [String] {
        workspace.muaDrafts.map { d in
            "\(d.selection.implantID)/\(d.selection.connection.manufacturer)/\(d.selection.connection.interface)/\(d.selection.itemID)/\(d.selection.index)/\(d.indexing.count)/\(d.indexing.phaseDegrees)"
        }
    }
    private func load() {
        do {
            implants=try AppImplantCatalog.load()
            if Bundle.main.bundleURL.pathExtension == "app" {
                guard let url=Bundle.main.url(forResource:"mua-catalog",withExtension:"json") else {
                    throw CaseError.invalid("Catalogo MUA assente nel bundle")
                }
                mua=try MUACatalog(data:Data(contentsOf:url))
            } else { mua=try MUACatalog.bundled() }
            loadError=nil
        } catch { implants=nil; mua=nil; loadError=error.localizedDescription }
    }
    private func refreshPreview() {
        guard showPreview, let implants, let mua else {
            workspace.muaPreviewItems=[];unavailable=0;return
        }
        let snapshot=workspace.store.value
        var items: [SceneItem]=[], ids=previewIDs
        let liveIDs=Set(workspace.muaDrafts.map { $0.selection.implantID })
        ids=ids.filter { liveIDs.contains($0.key) }
        for draft in workspace.muaDrafts {
            guard let glyph=try? MUAWorkspace.preview(draft,snapshot:snapshot,catalog:mua.planning,resolve:{ sku in
                let row=try implants.entry(sku:sku)
                return .init(sku:row.sku,manufacturer:row.manufacturer,family:row.family,
                             connection:row.connection,diameterMM:row.diameter.mm,lengthMM:row.length.mm)
            }) else { continue }
            let id=ids[glyph.implantID] ?? UUID()
            ids[glyph.implantID]=id
            items.append(SceneItem(Object3D(id:id,mesh:glyph.displayMeshLPS),color:.init(0.9,0.55,0.15,0.8)))
        }
        previewIDs=ids;unavailable=workspace.muaDrafts.count-items.count
        workspace.muaPreviewItems=items
    }
    private func prune() {
        let ids=Set(workspace.store.value.implants.map(\.id))
        workspace.muaDrafts.removeAll{!ids.contains($0.selection.implantID)}
    }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            if let implants, let mua {
                MUAInspector(snapshot:workspace.store.value,catalog:mua.planning,drafts:$workspace.muaDrafts) { sku in
                    let row=try implants.entry(sku:sku)
                    return .init(sku:row.sku,manufacturer:row.manufacturer,family:row.family,
                                 connection:row.connection,diameterMM:row.diameter.mm,lengthMM:row.length.mm)
                }.id(workspace.store.value.id)
                Toggle("Mostra anteprima MUA in 3D",isOn:$showPreview)
                    .disabled(workspace.muaDrafts.isEmpty)
                if showPreview && unavailable > 0 {
                    Text("Anteprime non disponibili: \(unavailable)").font(.caption).foregroundStyle(.orange)
                }
                Text("Le bozze sono assi nominali, non componenti ricostruiti. Non vengono salvate o esportate; la barra richiede piattaforme reali verificate.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let loadError {
                Text(loadError).foregroundStyle(.orange)
                Button("Ricarica cataloghi") { load();refreshPreview() }
            } else { Text("Caricamento cataloghi locali…") }
        }.disabled(workspace.loading)
        .onAppear { prune(); load(); refreshPreview() }
        .onChange(of:workspace.store.value) { _,_ in prune();refreshPreview() }
        .onChange(of:draftSignature) { _,_ in refreshPreview() }
        .onChange(of:showPreview) { _,_ in refreshPreview() }
        .onDisappear { workspace.muaPreviewItems=[] }
    }
}
#endif
