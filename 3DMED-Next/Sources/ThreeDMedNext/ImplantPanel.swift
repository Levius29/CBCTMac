#if os(macOS)
import SwiftUI
import Foundation
import Core
import Implants

/// The signed .app has an explicit local resource; swift run uses SwiftPM's bundle.
enum AppImplantCatalog {
    static func load() throws -> ImplantCatalog {
        if Bundle.main.bundleURL.pathExtension == "app" {
            guard let url = Bundle.main.url(forResource: "implant-catalog", withExtension: "json") else {
                throw CaseError.invalid("Catalogo implantare assente nel bundle")
            }
            return try ImplantCatalog(data: Data(contentsOf: url))
        }
        return try ImplantCatalog.bundled()
    }
}

/// UI drafts are not clinical state. Every confirmed operation uses the one CaseStore.
@MainActor struct ImplantPanel: View {
    @ObservedObject var workspace: Workspace
    @State private var catalog: ImplantCatalog?
    @State private var catalogError: String?
    @State private var sku = ""
    @State private var jaw: ImplantJaw = .mandible
    @State private var x = 0.0
    @State private var y = 0.0
    @State private var z = 0.0
    @State private var tilt = 0.0
    @State private var azimuth = 0.0
    @State private var roll = 0.0
    @State private var resizeSKU = ""
    @State private var distanceReport: String?
    @State private var confirmRemoval = false

    private var selected: Implant? {
        workspace.store.value.implants.first { $0.id == workspace.selectedObject }
    }
    private var entry: ImplantCatalogEntry? {
        catalog?.entries.first { $0.sku == sku }
    }
    private var selectedEntry: ImplantCatalogEntry? {
        guard let implant = selected, let catalog else { return nil }
        return try? ImplantPlanning.entry(for: implant, catalog: catalog)
    }
    private var alternatives: [ImplantCatalogEntry] {
        guard let catalog, let sku = selectedEntry?.sku else { return [] }
        return ((try? catalog.alternatives(to: sku)) ?? []).filter(\.hasNominalEnvelope)
    }
    private func title(_ item: ImplantCatalogEntry) -> String {
        "\(item.manufacturer) \(item.family) \(item.connection) · Ø\(item.diameter.mm) × \(item.length.mm) · \(item.reference)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Involucro nominale · non validato clinicamente").font(.caption).foregroundStyle(.secondary)
            if let catalogError { Text(catalogError).foregroundStyle(.orange) }
            if let catalog {
                Picker("Articolo", selection: $sku) {
                    ForEach(catalog.entries) { item in Text(title(item)).tag(item.sku) }
                }
                if let entry {
                    Text(entry.geometryNote).font(.caption)
                    if let g=entry.connectionGeometry {
                        Text("Connessione: "+entry.connection).font(.caption).bold()
                        if let d=g.diameterMM { Text(String(format:"Ø connessione %.2f mm",d)).font(.caption) }
                        if let h=g.hexagonMM { Text(String(format:"Esagono %.2f mm",h)).font(.caption) }
                        if let a=g.coneAngleDegrees { Text(String(format:"Angolo documentato %.1f°",a)).font(.caption) }
                        if let note=g.angleNote { Text(note).font(.caption) }
                        if let note=g.indexStatus { Text("Indice: "+note).font(.caption).foregroundStyle(.secondary) }
                    }
                    if !entry.hasNominalEnvelope {
                        Text("Quote mancanti: " + entry.missingGeometry.joined(separator: ", ")).font(.caption).foregroundStyle(.orange)
                    }
                }
                Picker("Arcata", selection: $jaw) {
                    Text("Mandibola").tag(ImplantJaw.mandible)
                    Text("Mascella").tag(ImplantJaw.maxilla)
                }
                Button("Aggiungi alla posizione LPS del cursore") { add(catalog) }
                    .disabled(entry?.hasNominalEnvelope != true || workspace.focusLPS == nil || workspace.exam == nil || workspace.loading)
                if workspace.exam == nil || workspace.focusLPS == nil {
                    Text("Serve una CBCT disponibile e un punto selezionato.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider()
            Picker("Impianto selezionato", selection: Binding<UUID?>(
                get: { selected?.id }, set: { workspace.selectedObject = $0 }
            )) {
                Text("Nessuno").tag(nil as UUID?)
                ForEach(workspace.store.value.implants) { implant in
                    Text("\(implant.catalogSKU ?? "Senza articolo") · Ø\(implant.diameterMM) × \(implant.lengthMM)")
                        .tag(Optional(implant.id))
                }
            }
            if let implant = selected {
                let axis = ImplantPlanning.axis(of: implant)
                Text(String(format: "Asse apicale LPS: %.3f / %.3f / %.3f", axis.x, axis.y, axis.z)).font(.caption)
                TextField("X piattaforma (mm)", value: $x, format: .number)
                TextField("Y piattaforma (mm)", value: $y, format: .number)
                TextField("Z piattaforma (mm)", value: $z, format: .number)
                Button("Applica posizione") {
                    workspace.performStoreEdit { try ImplantPlanning.move(implant.id, platform: .init(x,y,z), store: &$0) }
                }
                Text("Nuova inclinazione rispetto all’arcata selezionata (gradi)").font(.caption)
                TextField("Inclinazione", value: $tilt, format: .number)
                TextField("Azimut", value: $azimuth, format: .number)
                Button("Imposta asse (rollio azzerato)") {
                    workspace.performStoreEdit { store in
                        let pose = try ImplantPlanning.pose(at: implant.geometry.transform.translation, jaw: jaw, tilt: tilt * .pi / 180, azimuth: azimuth * .pi / 180, roll: 0)
                        try ImplantPlanning.setPose(implant.id, pose: pose, store: &store)
                    }
                }
                TextField("Rotazione assiale relativa (gradi)", value: $roll, format: .number)
                Button("Ruota attorno all’asse") {
                    workspace.performStoreEdit { try ImplantPlanning.rotate(implant.id, radians: roll * .pi / 180, store: &$0) }
                }
                if let catalog, selectedEntry != nil, !alternatives.isEmpty {
                    Picker("Modifica dimensioni", selection: $resizeSKU) {
                        ForEach(alternatives) { Text(title($0)).tag($0.sku) }
                    }
                    Button("Applica dimensioni") {
                        workspace.performStoreEdit { try ImplantPlanning.resize(implant.id, to: resizeSKU, catalog: catalog, store: &$0) }
                    }.disabled(!alternatives.contains { $0.sku == resizeSKU } || resizeSKU == implant.catalogSKU)
                } else {
                    Text("Identità catalogo non risolta: cambio dimensioni non disponibile.").font(.caption)
                }
                Button("Calcola distanze nominali") { calculateDistances(implant) }
                if let distanceReport { Text(distanceReport).font(.caption) }
                Button("Elimina solo questo impianto", role: .destructive) { confirmRemoval = true }
                    .confirmationDialog("Eliminare l’impianto selezionato?", isPresented: $confirmRemoval) {
                        Button("Elimina", role: .destructive) {
                            if workspace.selectedObject == implant.id,
                               workspace.performStoreEdit({ try ImplantPlanning.remove(implant.id, store: &$0) }) {
                                workspace.selectedObject = nil
                            }
                        }
                    }
            }
        }
        .disabled(workspace.loading)
        .onAppear { loadCatalog(); resetDrafts() }
        .onChange(of: workspace.selectedObject) { _ in resetDrafts() }
        .onChange(of: workspace.store.value) { _ in resetDrafts() }
    }

    private func loadCatalog() {
        guard catalog == nil else { return }
        do {
            let loaded = try AppImplantCatalog.load()
            catalog = loaded
            sku = loaded.entries.first(where: \.hasNominalEnvelope)?.sku ?? ""
            catalogError = nil
        } catch { catalogError = "Catalogo non disponibile: \(error.localizedDescription)" }
    }
    private func resetDrafts() {
        distanceReport = nil
        guard let implant = selected else { return }
        let p = implant.geometry.transform.translation
        x = p.x; y = p.y; z = p.z
        tilt = 0; azimuth = 0; roll = 0
        resizeSKU = implant.catalogSKU ?? ""
    }
    private func add(_ catalog: ImplantCatalog) {
        guard let point = workspace.focusLPS, workspace.exam != nil else { return }
        var added: UUID?
        if workspace.performStoreEdit({ store in
            added = try ImplantPlanning.add(sku: sku, pose: ImplantPlanning.initialPose(at: point, jaw: jaw), catalog: catalog, store: &store)
        }) { workspace.selectedObject = added }
    }
    private func calculateDistances(_ implant: Implant) {
        let c = workspace.store.value
        func summary(_ results: [ImplantSurfaceDistance.Result?]) -> String {
            guard !results.isEmpty else { return "nessun oggetto" }
            let valid = results.compactMap { $0 }
            if valid.contains(where: \.overlapsOrTouches) { return "contatto o sovrapposizione rilevati" }
            guard valid.count == results.count, let minimum = valid.map(\.surfaceMM).min() else {
                return "non determinabile (geometria mancante o non valida)"
            }
            return String(format: "%.2f mm", minimum)
        }
        let others = c.implants.filter { $0.id != implant.id }.map { ImplantSurfaceDistance.toOtherImplant(implant,$0) }
        let nerves = c.nerves.map { ImplantSurfaceDistance.toNerve(implant,$0) }
        distanceReport = "Altri impianti: \(summary(others))\nNervi: \(summary(nerves))\nDistanze geometriche nominali, non margini di sicurezza clinica."
    }
}
#endif
