#if os(macOS)
import SwiftUI
import Foundation
import Core
import Implants
import Prosthetics

/// Composition root: resolve commercial identity through Implants; never
/// infer it from a nominal diameter. Drafts remain outside persisted Case.
@MainActor struct MUAIntegrationPanel: View {
    @ObservedObject var workspace: Workspace
    @State private var implants: ImplantCatalog?
    @State private var mua: MUACatalog?
    @State private var loadError: String?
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
                Text("Le bozze sono assi nominali, non componenti ricostruiti. Non vengono salvate o esportate; la barra richiede piattaforme reali verificate.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let loadError {
                Text(loadError).foregroundStyle(.orange)
                Button("Ricarica cataloghi",action:load)
            } else { Text("Caricamento cataloghi locali…") }
        }.disabled(workspace.loading)
        .onAppear { prune(); load() }
        .onChange(of:workspace.store.value.implants.map(\.id)) { _,_ in prune() }
    }
}
#endif
