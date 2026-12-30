#if os(macOS)
import SwiftUI
import Foundation
import Core
import Imaging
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

/// Scheda Impianti. I campi sono bozze di interfaccia: ogni operazione confermata passa dall'unico CaseStore
/// ed è un solo passo di Annulla. Le distanze si ricalcolano da sole, fuori dal MainActor.
@MainActor struct ImplantPanel: View {
    private struct MeasureRequest: Equatable {
        let implantID: UUID?
        let inputs: ImplantClearance.Inputs
        let catalogReady: Bool
    }

    @ObservedObject var workspace: Workspace
    @State private var catalog: ImplantCatalog?
    @State private var catalogError: String?
    @State private var engine = ImplantClearanceEngine()

    /// Resta sull'ultimo impianto scelto anche se si clicca altrove nella scena per prendere un punto.
    @State private var activeID: UUID?
    @State private var group: Set<UUID> = []

    @State private var newArticle = ArticleDraft()
    @State private var jaw: ImplantJaw = .mandible

    @State private var articleDraft = ArticleDraft()
    @State private var confirmConnection = false
    @State private var confirmRemoval = false
    @State private var confirmGroupRemoval = false

    @State private var stepMM = 0.5
    @State private var x = 0.0
    @State private var y = 0.0
    @State private var z = 0.0
    @State private var alongDegrees = 0.0
    @State private var outwardDegrees = 0.0
    @State private var rollDegrees = 0.0
    @State private var pivot: ImplantPivot = .platform

    @State private var report: ImplantClearance.Report?
    @State private var measureError: String?

    private var implants: [Implant] { workspace.store.value.implants }
    private var selected: Implant? { implants.first { $0.id == activeID } }
    private var request: MeasureRequest {
        .init(implantID: selected?.id, inputs: .init(workspace.store.value), catalogReady: catalog != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Involucro nominale, senza filetto · non validato clinicamente").font(.caption).foregroundStyle(.secondary)
            if let catalogError { Text(catalogError).foregroundStyle(.orange) }
            if let catalog {
                implantList
                newImplantSection(catalog)
                if let implant = selected {
                    articleSection(implant, catalog)
                    positionSection(implant)
                    clearanceSection
                }
                if implants.count > 1 { groupSection }
            }
        }
        .disabled(workspace.loading)
        .onAppear { loadCatalog(); follow(workspace.selectedObject); resetDrafts() }
        .onChange(of: workspace.selectedObject) { _, id in follow(id) }
        .onChange(of: activeID) { _, _ in resetDrafts() }
        .onChange(of: workspace.store.value) { _, _ in
            group.formIntersection(implants.map(\.id))
            resetDrafts()
        }
        .task(id: request) { await measure(request) }
    }

    // MARK: Elenco

    /// Stessa numerazione della scheda MUA: posizione nell'elenco del caso.
    private func name(_ id: UUID) -> String {
        implants.firstIndex { $0.id == id }.map { "I\($0 + 1)" } ?? "–"
    }
    private func size(_ implant: Implant) -> String { "Ø\(implant.diameterMM.formatted()) × \(implant.lengthMM.formatted())" }
    private func jawName(_ implant: Implant) -> String {
        switch ImplantPlanning.jaw(of: implant) {
        case .maxilla: return "superiore"
        case .mandible: return "inferiore"
        case nil: return "asse orizzontale"
        }
    }
    /// Un clic su un altro oggetto della scena non toglie l'impianto dalla scheda.
    private func follow(_ id: UUID?) {
        if let id, implants.contains(where: { $0.id == id }) { activeID = id }
    }
    private func select(_ id: UUID) { activeID = id; workspace.selectedObject = id }

    @ViewBuilder private var implantList: some View {
        if implants.isEmpty {
            Text("Nessun impianto nel caso.").foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(implants) { implant in
                    HStack {
                        if implants.count > 1 {
                            Toggle("Nel gruppo", isOn: Binding(
                                get: { group.contains(implant.id) },
                                set: { if $0 { group.insert(implant.id) } else { group.remove(implant.id) } }
                            )).labelsHidden().accessibilityLabel("\(name(implant.id)) nel gruppo")
                        }
                        Button { select(implant.id) } label: {
                            HStack {
                                Text(name(implant.id)).bold()
                                Text("\(jawName(implant)) · \(size(implant)) · \(implant.catalogSKU ?? "senza articolo")")
                                Spacer()
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(4)
                        .background(implant.id == activeID ? Color.accentColor.opacity(0.2) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
        }
    }

    // MARK: Nuovo impianto

    private func newImplantSection(_ catalog: ImplantCatalog) -> some View {
        GroupBox("Nuovo impianto") {
            VStack(alignment: .leading, spacing: 8) {
                ArticlePicker(draft: $newArticle, catalog: catalog)
                Picker("Arcata", selection: $jaw) {
                    Text("Inferiore").tag(ImplantJaw.mandible)
                    Text("Superiore").tag(ImplantJaw.maxilla)
                }
                Button("Posa nel punto selezionato") {
                    guard let point = workspace.focusLPS, let sku = newArticle.sku(in: catalog) else { return }
                    insert { store in
                        try ImplantPlanning.add(sku: sku, pose: ImplantPlanning.initialPose(at: point, jaw: jaw), catalog: catalog, store: &store)
                    }
                }.disabled(newArticle.sku(in: catalog) == nil || !canPlace)
                if let implant = selected {
                    Button("Copia \(name(implant.id)) nel punto, parallelo") {
                        guard let point = workspace.focusLPS else { return }
                        insert { try ImplantPlanning.duplicate(implant.id, at: point, store: &$0) }
                    }.disabled(!canPlace)
                }
                if !canPlace {
                    Text("Serve una CBCT disponibile e un punto selezionato.").font(.caption).foregroundStyle(.secondary)
                }
                let excluded = catalog.entries.filter { !$0.hasNominalEnvelope }.count
                if excluded > 0 {
                    Text("\(excluded) articoli del catalogo non sono in elenco: mancano le quote esterne pubblicate.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private var canPlace: Bool { workspace.exam != nil && workspace.focusLPS != nil }
    private func insert(_ change: (inout CaseStore) throws -> UUID) {
        var added: UUID?
        if workspace.performStoreEdit({ added = try change(&$0) }), let added { select(added) }
    }

    // MARK: Misura

    private func articleSection(_ implant: Implant, _ catalog: ImplantCatalog) -> some View {
        GroupBox("Misura di \(name(implant.id))") {
            VStack(alignment: .leading, spacing: 8) {
                switch ImplantPlanning.envelopeStatus(of: implant, catalog: catalog) {
                case .current: EmptyView()
                case .outdated:
                    Text("Le quote salvate non corrispondono più al catalogo: distanze e contorni sospesi.").font(.caption).foregroundStyle(.orange)
                    Button("Rigenera dalle quote di catalogo") {
                        workspace.performStoreEdit { try ImplantPlanning.rebuildEnvelope(implant.id, catalog: catalog, store: &$0) }
                    }
                case .unknownArticle:
                    Text("Articolo non riconosciuto: scegline uno per misurare le distanze.").font(.caption).foregroundStyle(.orange)
                }
                ArticlePicker(draft: $articleDraft, catalog: catalog)
                Button("Applica misura") {
                    if changesConnection(implant, catalog) { confirmConnection = true } else { applyArticle(implant, catalog, allow: false) }
                }
                .disabled(articleDraft.sku(in: catalog) == nil || articleDraft.sku(in: catalog) == implant.catalogSKU)
                .confirmationDialog("Cambiare connessione?", isPresented: $confirmConnection) {
                    Button("Cambia connessione") { applyArticle(implant, catalog, allow: true) }
                } message: {
                    Text("La posizione resta quella pianificata. I MUA scelti per la connessione attuale andranno riselezionati.")
                }
                Text("Posizione, asse e rotazione restano invariati.").font(.caption).foregroundStyle(.secondary)
                dependentsNote([implant.id])
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func changesConnection(_ implant: Implant, _ catalog: ImplantCatalog) -> Bool {
        guard let old = implant.catalogSKU.flatMap({ try? catalog.entry(sku: $0) }), let line = articleDraft.line else { return true }
        return old.manufacturer != line.manufacturer || old.connection != line.connection
    }
    private func applyArticle(_ implant: Implant, _ catalog: ImplantCatalog, allow: Bool) {
        guard let sku = articleDraft.sku(in: catalog) else { return }
        workspace.performStoreEdit {
            try ImplantPlanning.replaceArticle(implant.id, with: sku, allowConnectionChange: allow, catalog: catalog, store: &$0)
        }
    }
    @ViewBuilder private func dependentsNote(_ ids: Set<UUID>) -> some View {
        let d = ImplantDependents(of: ids, in: workspace.store.value)
        if !d.isEmpty {
            Text("Ogni modifica rende da rifare: \(d.muaIDs.count) MUA, \(d.barIDs.count) barre, \(d.guideIDs.count) dime.")
                .font(.caption).foregroundStyle(.orange)
        }
    }

    // MARK: Posizione

    /// Direzioni dell'arcata nel punto della piattaforma; senza arcata tracciata, quelle del paziente.
    private func frame(at p: LPSPoint) -> (ImplantReferenceFrame, fromArch: Bool) {
        if let curve = workspace.store.value.archCurves.first, let arch = try? PreparedArch(curve),
           let station = arch.closestStationMM(to: p), let sample = try? arch.sample(atMM: station),
           let frame = ImplantReferenceFrame(along: sample.tangent, outward: sample.outward) {
            return (frame, true)
        }
        return (.patient, false)
    }
    private func positionSection(_ implant: Implant) -> some View {
        let platform = implant.geometry.transform.translation
        let (frame, fromArch) = frame(at: platform)
        return GroupBox("Posizione di \(name(implant.id))") {
            VStack(alignment: .leading, spacing: 8) {
                translationControls(implant, frame, fromArch)
                Divider()
                orientationControls(implant, frame, fromArch)
                Divider()
                Button("Elimina solo \(name(implant.id))", role: .destructive) { confirmRemoval = true }
                    .confirmationDialog("Eliminare \(name(implant.id))?", isPresented: $confirmRemoval) {
                        Button("Elimina", role: .destructive) { remove([implant.id]) }
                    } message: { Text("Gli altri impianti non cambiano. Si può annullare.") }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    @ViewBuilder private func translationControls(_ implant: Implant, _ frame: ImplantReferenceFrame, _ fromArch: Bool) -> some View {
        Picker("Passo", selection: $stepMM) {
            ForEach([0.1, 0.5, 1.0], id: \.self) { Text("\($0.formatted()) mm").tag($0) }
        }.pickerStyle(.segmented)
        nudge("Profondità", "verso la corona", "verso l'apice") { amount in
            { try ImplantPlanning.advance([implant.id], byMM: amount, store: &$0) }
        }
        nudge(fromArch ? "Lungo l'arcata" : "Destra / sinistra", "a destra del paziente", "a sinistra del paziente") { amount in
            { try ImplantPlanning.translate([implant.id], by: scaled(frame.along, amount), store: &$0) }
        }
        nudge(fromArch ? "Linguale / vestibolare" : "Indietro / avanti", fromArch ? "verso linguale" : "indietro",
              fromArch ? "verso vestibolare" : "avanti") { amount in
            { try ImplantPlanning.translate([implant.id], by: scaled(frame.outward, amount), store: &$0) }
        }
        Button("Porta la piattaforma nel punto") {
            guard let point = workspace.focusLPS else { return }
            workspace.performStoreEdit { try ImplantPlanning.move(implant.id, platform: point, store: &$0) }
        }.disabled(workspace.focusLPS == nil)
        Button("Punta l'apice verso il punto") {
            guard let point = workspace.focusLPS else { return }
            workspace.performStoreEdit { try ImplantPlanning.aimApex(implant.id, at: point, store: &$0) }
        }.disabled(workspace.focusLPS == nil)
        DisclosureGroup("Coordinate della piattaforma") {
            numberField("X, verso sinistra (mm)", $x)
            numberField("Y, verso dietro (mm)", $y)
            numberField("Z, verso l'alto (mm)", $z)
            Button("Applica coordinate") {
                workspace.performStoreEdit { try ImplantPlanning.move(implant.id, platform: .init(x, y, z), store: &$0) }
            }
        }
    }
    @ViewBuilder private func orientationControls(_ implant: Implant, _ frame: ImplantReferenceFrame, _ fromArch: Bool) -> some View {
        Text(fromArch ? "Inclinazione dell'apice, nelle sezioni dell'arcata" : "Inclinazione dell'apice, rispetto al paziente (arcata non tracciata)").font(.caption)
        numberField(fromArch ? "Lungo l'arcata, + a sinistra (°)" : "Laterale, + a sinistra (°)", $alongDegrees)
        numberField(fromArch ? "Vestibolare + / linguale − (°)" : "Avanti + / indietro − (°)", $outwardDegrees)
        Picker("Punto fermo", selection: $pivot) {
            Text("Piattaforma").tag(ImplantPivot.platform)
            Text("Apice").tag(ImplantPivot.apex)
        }.pickerStyle(.segmented)
        Button("Applica inclinazione") {
            workspace.performStoreEdit { store in
                guard let jaw = ImplantPlanning.jaw(of: implant) else { throw ImplantPlanningError.invalidPose }
                let axis = try ImplantPlanning.axis(for: .init(alongDegrees: alongDegrees, outwardDegrees: outwardDegrees), jaw: jaw, in: frame)
                try ImplantPlanning.setAxis([implant.id], direction: axis, keeping: pivot, store: &store)
            }
        }.disabled(ImplantPlanning.jaw(of: implant) == nil)
        numberField(fromArch ? "Rotazione dal vestibolare (°)" : "Rotazione dal davanti (°)", $rollDegrees)
        Button("Applica rotazione") {
            workspace.performStoreEdit { try ImplantPlanning.setRoll(implant.id, degrees: rollDegrees, relativeTo: frame.outward, store: &$0) }
        }.disabled(ImplantPlanning.rollDegrees(of: implant, relativeTo: frame.outward) == nil)
    }
    private func scaled(_ p: LPSPoint, _ k: Double) -> LPSPoint { .init(p.x * k, p.y * k, p.z * k) }
    private func numberField(_ title: String, _ value: Binding<Double>) -> some View {
        LabeledContent(title) {
            TextField(title, value: value, format: .number.precision(.fractionLength(0...2))).labelsHidden().frame(width: 80)
        }.font(.caption)
    }
    private func nudge(_ title: String, _ minus: String, _ plus: String,
                       _ change: @escaping (Double) -> (inout CaseStore) throws -> Void) -> some View {
        LabeledContent(title) {
            HStack {
                Button("−") { workspace.performStoreEdit(change(-stepMM)) }.help(minus).accessibilityLabel("\(title), \(minus)")
                Button("+") { workspace.performStoreEdit(change(stepMM)) }.help(plus).accessibilityLabel("\(title), \(plus)")
            }
        }
    }
    private func remove(_ ids: Set<UUID>) {
        guard workspace.performStoreEdit({ try ImplantPlanning.remove(Array(ids), store: &$0) }) else { return }
        if let id = activeID, ids.contains(id) { activeID = nil }
        if let id = workspace.selectedObject, ids.contains(id) { workspace.selectedObject = nil }
    }

    // MARK: Distanze

    private func title(_ category: ImplantClearance.Category) -> String {
        switch category {
        case .implant: return "Altri impianti"
        case .nerve: return "Nervo"
        case .tooth: return "Denti"
        case .bone: return "Osso"
        }
    }
    private var clearanceSection: some View {
        GroupBox("Distanze geometriche") {
            VStack(alignment: .leading, spacing: 6) {
                if let report {
                    ForEach(report.lines) { line in
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(title(line.category)): \(line.text)")
                                .foregroundStyle(line.interference ? Color.red : Color.primary)
                            Spacer()
                            if let point = line.focusLPS {
                                Button("Mostra") { workspace.focusLPS = point }.controlSize(.small)
                                    .accessibilityLabel("Mostra il punto più vicino: \(title(line.category))")
                            }
                        }
                    }
                } else if let measureError {
                    Text(measureError).foregroundStyle(.orange)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text("Distanze fra superfici nominali, solo per le strutture presenti nel caso. Non sono margini di sicurezza clinica.")
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    /// SwiftUI annulla questo lavoro appena la richiesta cambia; un risultato arrivato tardi si scarta comunque.
    private func measure(_ asked: MeasureRequest) async {
        report = nil; measureError = nil
        guard let id = asked.implantID, let catalog else { return }
        let snapshot = workspace.store.value
        do {
            // Durante una serie di ritocchi si misura solo l'ultima posizione.
            try await Task.sleep(for: .milliseconds(120))
            let result = try await engine.report(for: id, in: snapshot, catalog: catalog)
            guard !Task.isCancelled, asked == request else { return }
            report = result
        } catch is CancellationError {
        } catch { if !Task.isCancelled, asked == request { measureError = error.localizedDescription } }
    }

    // MARK: Gruppo

    private var groupSection: some View {
        GroupBox("Più impianti") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(ImplantPlanning.pairs(in: workspace.store.value, among: group.count > 1 ? group : nil), id: \.self) { pair in
                    Text(pairText(pair)).font(.caption).monospacedDigit()
                }
                Text("Divergenza fra gli assi degli impianti, prima dei MUA; interasse fra le piattaforme.").font(.caption).foregroundStyle(.secondary)
                if group.isEmpty {
                    Text("Spunta gli impianti in elenco per lavorare su un gruppo.").font(.caption).foregroundStyle(.secondary)
                } else {
                    if let reference = selected {
                        Button("Rendi il gruppo parallelo a \(name(reference.id))") {
                            workspace.performStoreEdit { try ImplantPlanning.align(Array(group), to: reference.id, keeping: pivot, store: &$0) }
                        }.disabled(group.subtracting([reference.id]).isEmpty)
                    }
                    nudge("Profondità del gruppo", "verso la corona", "verso l'apice") { amount in
                        { try ImplantPlanning.advance(Array(group), byMM: amount, store: &$0) }
                    }
                    dependentsNote(group)
                    Button("Elimina i \(group.count) del gruppo", role: .destructive) { confirmGroupRemoval = true }
                        .confirmationDialog("Eliminare \(group.count) impianti?", isPresented: $confirmGroupRemoval) {
                            Button("Elimina", role: .destructive) { remove(group) }
                        } message: { Text("Si può annullare con un solo passo.") }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func pairText(_ pair: ImplantPair) -> String {
        let spacing = String(format: "interasse %.1f mm", pair.platformDistanceMM)
        let angle = pair.opposed ? "assi in versi opposti" : String(format: "%.1f°", pair.divergenceDegrees)
        return "\(name(pair.first)) – \(name(pair.second)): \(angle), \(spacing)"
    }

    // MARK: Bozze

    private func loadCatalog() {
        guard catalog == nil else { return }
        do {
            let loaded = try AppImplantCatalog.load()
            catalog = loaded
            if let first = loaded.entries.first(where: \.hasNominalEnvelope) { newArticle = ArticleDraft(first) }
            catalogError = nil
        } catch { catalogError = error.localizedDescription }
    }
    /// I campi mostrano sempre lo stato salvato, anche dopo Annulla.
    private func resetDrafts() {
        guard let implant = selected else { return }
        let p = implant.geometry.transform.translation, (frame, _) = frame(at: p)
        x = p.x; y = p.y; z = p.z
        let lean = ImplantPlanning.inclination(of: ImplantPlanning.axis(of: implant), in: frame)
        alongDegrees = lean?.alongDegrees ?? 0; outwardDegrees = lean?.outwardDegrees ?? 0
        rollDegrees = ImplantPlanning.rollDegrees(of: implant, relativeTo: frame.outward) ?? 0
        articleDraft = implant.catalogSKU.flatMap { try? catalog?.entry(sku: $0) }.map(ArticleDraft.init) ?? ArticleDraft()
    }
}

/// Scelta in corso. Diventa un articolo solo se la combinazione esiste nel catalogo.
private struct ArticleDraft: Equatable {
    var line: ImplantLine?
    var diameterMM: Double?
    var lengthMM: Double?
    /// Serve solo se la stessa misura ha più REF.
    var preferredSKU: String?

    init() {}
    init(_ entry: ImplantCatalogEntry) {
        line = ImplantLine(entry); diameterMM = entry.diameter.mm; lengthMM = entry.length.mm; preferredSKU = entry.sku
    }
    func matches(in catalog: ImplantCatalog) -> [ImplantCatalogEntry] {
        guard let line, let diameterMM, let lengthMM else { return [] }
        return ImplantArticles.articles(of: line, diameterMM: diameterMM, lengthMM: lengthMM, in: catalog)
    }
    func sku(in catalog: ImplantCatalog) -> String? {
        let found = matches(in: catalog)
        return found.first { $0.sku == preferredSKU }?.sku ?? (found.count == 1 ? found[0].sku : nil)
    }
}

/// Linea, diametro, lunghezza. Cambiando i primi due la lunghezza resta se esiste, altrimenti va riscelta.
@MainActor private struct ArticlePicker: View {
    @Binding var draft: ArticleDraft
    let catalog: ImplantCatalog

    private func title(_ line: ImplantLine) -> String {
        ([line.manufacturer, line.family, line.connection] + [line.surface].compactMap { $0 }).joined(separator: " ")
    }
    private func keepOnlyExistingSizes() {
        guard let line = draft.line else { return }
        if let d = draft.diameterMM, !ImplantArticles.diameters(of: line, in: catalog).contains(d) { draft.diameterMM = nil }
        guard let d = draft.diameterMM, let l = draft.lengthMM else { return }
        if !ImplantArticles.lengths(of: line, diameterMM: d, in: catalog).contains(l) { draft.lengthMM = nil }
    }
    var body: some View {
        Picker("Linea", selection: Binding(get: { draft.line }, set: { draft.line = $0; keepOnlyExistingSizes() })) {
            Text("Scegli").tag(nil as ImplantLine?)
            ForEach(ImplantArticles.lines(in: catalog), id: \.self) { Text(title($0)).tag(Optional($0)) }
        }
        if let line = draft.line {
            Picker("Diametro", selection: Binding(get: { draft.diameterMM }, set: { draft.diameterMM = $0; keepOnlyExistingSizes() })) {
                Text("Scegli").tag(nil as Double?)
                ForEach(ImplantArticles.diameters(of: line, in: catalog), id: \.self) { Text("\($0.formatted()) mm").tag(Optional($0)) }
            }
            if let diameter = draft.diameterMM {
                Picker("Lunghezza", selection: $draft.lengthMM) {
                    Text("Scegli").tag(nil as Double?)
                    ForEach(ImplantArticles.lengths(of: line, diameterMM: diameter, in: catalog), id: \.self) { Text("\($0.formatted()) mm").tag(Optional($0)) }
                }
            }
        }
        let found = draft.matches(in: catalog)
        if found.count > 1 {
            Picker("REF", selection: $draft.preferredSKU) {
                Text("Scegli").tag(nil as String?)
                ForEach(found) { Text($0.reference).tag(Optional($0.sku)) }
            }
        }
        if let entry = found.first(where: { $0.sku == draft.sku(in: catalog) }) {
            Text("REF \(entry.reference) · \(entry.geometryNote)").font(.caption).foregroundStyle(.secondary)
        }
    }
}
#endif
