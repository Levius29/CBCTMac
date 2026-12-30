#if canImport(SwiftUI)
import Foundation
import SwiftUI
import Core

/// Inspector for the app's MUA tab. The app owns the active CaseStore and the
/// transient drafts binding. No secondary viewport, undo stack, or case mutations.
public struct MUAInspector: View {
    private let snapshot: Core.Case
    private let catalog: MUAPlanning.Catalog
    private let resolve: CoreMUAAdapter.ResolveIdentity
    @Binding private var drafts: [CoreMUAAdapter.Draft]
    @State private var selectedID: UUID?
    @State private var proposal: CoreMUAAdapter.Suggestion?
    @State private var message: String?

    public init(snapshot: Core.Case, catalog: MUAPlanning.Catalog,
                drafts: Binding<[CoreMUAAdapter.Draft]>,
                resolve: @escaping CoreMUAAdapter.ResolveIdentity) {
        self.snapshot = snapshot; self.catalog = catalog; self.resolve = resolve
        self._drafts = drafts
    }

    private var activeID: UUID? {
        if let selectedID, snapshot.implants.contains(where: { $0.id == selectedID }) { return selectedID }
        return snapshot.implants.first?.id
    }
    private var targetSignature: [String] {
        drafts.map { "\($0.selection.implantID.uuidString)/\($0.indexing.count)/\($0.indexing.phaseDegrees)" }.sorted()
    }
    private func choices(_ id: UUID) -> [MUAPlanning.CatalogItem] {
        (try? CoreMUAAdapter.compatibleItems(for: id, in: snapshot, catalog: catalog, resolve: resolve)) ?? []
    }
    private func draft(_ id: UUID) -> CoreMUAAdapter.Draft? {
        drafts.first(where: { $0.selection.implantID == id })
    }
    private func valid(_ d: CoreMUAAdapter.Draft) -> Bool {
        if case .available = CoreMUAAdapter.review(d, in: snapshot, catalog: catalog, resolve: resolve) { return true }
        return false
    }
    private func saveDraft(_ d: CoreMUAAdapter.Draft) {
        drafts.removeAll { $0.selection.implantID == d.selection.implantID }
        drafts.append(d)
        message = nil
    }
    private func choose(_ id: UUID, _ sku: String, _ index: Int = 0) {
        do {
            let indexing: MUAPlanning.Indexing
            if let existing = draft(id) { indexing = existing.indexing }
            else { indexing = try .init() }
            saveDraft(try MUAWorkspace.choose(implantID:id, itemID:sku, index:index, indexing:indexing,
                                              snapshot:snapshot, catalog:catalog, resolve:resolve))
        } catch { message = "Selezione non valida o non compatibile." }
    }
    private func rotate(_ d: CoreMUAAdapter.Draft, _ index: Int) {
        do { saveDraft(try MUAWorkspace.rotate(d,to:index,snapshot:snapshot,catalog:catalog,resolve:resolve)) }
        catch { message = "Rotazione non valida. Riselezionare il MUA." }
    }
    private func configure(_ d: CoreMUAAdapter.Draft, count: Int, phase: Double) {
        do {
            let settings = try MUAPlanning.Indexing(count:count,phaseDegrees:phase)
            saveDraft(try MUAWorkspace.configure(d,indexing:settings,snapshot:snapshot,catalog:catalog,resolve:resolve))
        } catch { message = "Configurazione non valida." }
    }
    private func optimize() {
        proposal = nil
        guard drafts.count >= 2, drafts.allSatisfy(valid) else {
            message = "Selezionare almeno due MUA compatibili; risolvere eventuali bozze non valide."
            return
        }
        do {
            let targets = drafts.map { CoreMUAAdapter.OptimizationTarget(implantID:$0.selection.implantID,indexing:$0.indexing) }
            proposal = try CoreMUAAdapter.optimize(targets,in:snapshot,catalog:catalog,resolve:resolve)
            message = nil
        } catch { message = "Impossibile calcolare una proposta." }
    }
    private func title(_ item: MUAPlanning.CatalogItem) -> String {
        let basic=String(format:"%@ · Ø %.1f · %.0f° · GH %.2g mm",item.id,item.diameterMM,item.angleDegrees,item.cuffHeightMM)
        if let h=item.longSideHeightMM { return basic + String(format:" · lato lungo %.2g mm",h) }
        return basic
    }
    public var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                Text("MUA").font(.title2.bold())
                Text("Pianificazione sperimentale • bozze non salvate • anteprima non misurabile")
                    .font(.caption).foregroundStyle(.secondary)
                if snapshot.implants.isEmpty {
                    Text("Nessun impianto nel caso.").foregroundStyle(.secondary)
                } else {
                    Picker("Impianto",selection:Binding<UUID?>(get:{activeID},set:{selectedID=$0})) {
                        ForEach(Array(snapshot.implants.enumerated()),id:\.element.id) { pair in
                            Text("Impianto \(pair.offset+1) · \(pair.element.catalogSKU ?? "SKU assente")").tag(Optional(pair.element.id))
                        }
                    }
                    if let id=activeID { implantControls(id) }
                }
                Divider()
                Text("Divergenze tra le bozze").font(.headline)
                if drafts.count >= 2 {
                    if let pairs=try? CoreMUAAdapter.divergences(drafts,in:snapshot,catalog:catalog,resolve:resolve) {
                        ForEach(Array(pairs.enumerated()),id:\.offset) { pair in
                            Text(String(format:"%@ / %@: %.2f°",
                                        label(pair.element.first),label(pair.element.second),pair.element.degrees))
                                .monospacedDigit()
                        }
                    } else { Text("Una o più bozze richiedono riselezione.").foregroundStyle(.orange) }
                } else { Text("Selezionare almeno due MUA.").foregroundStyle(.secondary) }
                Button("Proponi la combinazione più allineata",action:optimize)
                    .disabled(drafts.count < 2)
                if let proposal { proposalControls(proposal) }
                if let message { Text(message).foregroundStyle(.orange) }
                Text("L'allineamento geometrico non determina l'altezza transmucosa clinica. Nessun serraggio indicato.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding()
        }
        .onChange(of:snapshot) { _,_ in proposal=nil; message=nil }
        .onChange(of:targetSignature) { _,_ in proposal=nil }
    }
    private func label(_ id: UUID) -> String {
        if let i=snapshot.implants.firstIndex(where:{$0.id==id}) { return "I\(i+1)" }
        return id.uuidString
    }
    @ViewBuilder private func implantControls(_ id: UUID) -> some View {
        let options=choices(id)
        let current=draft(id)
        if let first=options.first {
            Text("Connessione: \(first.connection.interface)").font(.headline)
            Picker("Componente",selection:Binding<String>(get:{
                guard let current, valid(current) else { return "" }
                return current.selection.itemID
            },set:{ sku in if !sku.isEmpty { choose(id,sku) } })) {
                Text("Seleziona REF").tag("")
                ForEach(options,id:\.id) { item in Text(title(item)).tag(item.id) }
            }
        } else {
            Text("Identità implantare non risolta o connessione non supportata.").foregroundStyle(.orange)
        }
        if let implant=snapshot.implants.first(where:{$0.id==id}),
           let pose=try? CoreMUAAdapter.pose(of:implant,resolve:resolve) {
            let blocked=catalog.items.filter{$0.connection==pose.connection && !$0.isSelectable}
            if !blocked.isEmpty {
                DisclosureGroup("Referenze non selezionabili (\(blocked.count))") {
                    ForEach(blocked,id:\.id) { item in
                        Text(title(item)+" — "+(item.note ?? "Non disponibile")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        if let d=current {
            if valid(d), let item=options.first(where:{$0.id==d.selection.itemID}) {
                if item.angleDegrees > 0 {
                    Stepper("Posizioni indicizzate: \(d.indexing.count)",value:Binding<Int>(
                        get:{d.indexing.count},set:{configure(d,count:$0,phase:d.indexing.phaseDegrees)}),in:1...36)
                    Stepper("Fase ipotetica: \(Int(d.indexing.phaseDegrees.rounded()))°",value:Binding<Double>(
                        get:{d.indexing.phaseDegrees},set:{configure(d,count:d.indexing.count,phase:$0)}),in:-359...359,step:5)
                    Picker("Indice rotazionale",selection:Binding<Int>(get:{d.selection.index},set:{rotate(d,$0)})) {
                        ForEach(0..<d.indexing.count,id:\.self) { i in
                            Text(String(format:"%d · %.1f°",i,d.indexing.phaseDegrees+360*Double(i)/Double(d.indexing.count))).tag(i)
                        }
                    }
                    Text("Indicizzazione dedotta dal catalogo della connessione, non verificata sul componente reale.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if case .available(let axis)=CoreMUAAdapter.review(d,in:snapshot,catalog:catalog,resolve:resolve) {
                    Text(String(format:"Asse LPS: %.3f, %.3f, %.3f",axis.direction.x,axis.direction.y,axis.direction.z))
                        .font(.caption).monospacedDigit()
                }
            } else { Text("MUA da riselezionare.").foregroundStyle(.orange) }
            Button("Rimuovi bozza",role:.destructive) {
                drafts.removeAll {$0.selection.implantID==id}
                proposal=nil
            }
        }
    }
    @ViewBuilder private func proposalControls(_ suggestion: CoreMUAAdapter.Suggestion) -> some View {
        let p=suggestion.proposal
        Text(String(format:"Divergenza massima proposta: %.2f°",p.maxDivergence)).font(.headline)
        if !p.exhaustive { Text("Ricerca limitata: ottimo globale non certificato.").foregroundStyle(.orange) }
        ForEach(Array(p.choices.enumerated()),id:\.offset) { pair in
            let id=suggestion.implantIDs[pair.offset]
            let c=pair.element
            VStack(alignment:.leading,spacing:4) {
                Text(String(format:"%@ · %.0f° · indice %d",label(id),c.angleDegrees,c.index))
                    .font(.subheadline.bold())
                Menu("Scegli una REF proposta") {
                    ForEach(c.itemIDs,id:\.self) { sku in
                        if let item=catalog.items.first(where:{$0.id==sku}) {
                            Button(title(item)) { choose(id,sku,c.index) }
                        }
                    }
                }
            }
        }
    }
}
#endif
