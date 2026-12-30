#if os(macOS)
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Foundation
import Core
import Imaging
import Scene3D
import Registration

/// Registers a scan on the CBCT, on a segmented tooth or on another registered scan.
/// The draft and the proposal are temporary: only `RegistrationPreview.confirm` writes to the case.
@MainActor struct RegistrationIntegrationPanel: View {
    @ObservedObject var workspace: Workspace
    @State private var draft=RegistrationDraft()
    @State private var unit: ScanUnit?
    @State private var layer: Layer?
    @State private var proposal: Proposal?
    @State private var showResiduals=false
    @State private var reviewed=false
    @State private var job: Task<Void,Never>?
    @State private var status=""
    private enum Layer { case source,target,preview }
    private struct Proposal: Sendable { let preview: RegistrationPreview; let bands: [Mesh] }
    private struct AnchorOption: Identifiable { let id: RegistrationDraft.Anchor; let label: String }
    /// Display classes, not tolerances.
    private static let edgesMM=[0.1,0.25,0.5]
    private static let bandColors: [SIMD4<Float>]=[.init(0.2,0.8,0.35,1),.init(0.95,0.85,0.2,1),.init(1,0.55,0.1,1),.init(0.9,0.15,0.15,1),.init(0.55,0.55,0.55,1)]
    private static let scanColor=SIMD4<Float>(0.9,0.9,0.75,1), targetColor=SIMD4<Float>(0.35,0.8,0.9,1)

    private var c: Core.Case { workspace.store.value }
    private var scans: [Scan] { c.scans.filter { $0.kind != .dentalProposal } }
    private var anchors: [AnchorOption] {
        let references=c.scans.filter { $0.id != draft.source?.id && $0.kind != .dentalProposal && c.isRegistered(scanID:$0.id) }
            .map { AnchorOption(id:.scan($0.id),label:$0.name) }
        // Skin against enamel or bone is not a correspondence: a face goes on a scan that shows the same teeth.
        if draft.source?.kind == .facial { return references }
        let volume=workspace.exam == nil ? [] : [AnchorOption(id:.volume,label:"TAC")]
        let teeth=c.teeth.filter { $0.geometry.mesh?.triangles.isEmpty == false }.map { AnchorOption(id:.surface($0.id),label:"Dente FDI \($0.fdi)") }
        let segments=c.segmentedStructures.filter { $0.label == .tooth && $0.geometry.mesh?.triangles.isEmpty == false }
            .enumerated().map { AnchorOption(id:.surface($0.element.id),label:"Segmento dentale \($0.offset+1)") }
        return volume+teeth+segments+references
    }
    private var anchorObject: Object3D? {
        switch draft.anchor {
        case .surface(let id): return c.teeth.first { $0.id == id }?.geometry ?? c.segmentedStructures.first { $0.id == id }?.geometry
        case .scan(let id): return c.scans.first { $0.id == id }?.geometry
        default: return nil
        }
    }
    private func label(_ u: ScanUnit) -> String {
        switch u { case .millimetre:return "mm";case .centimetre:return "cm";case .metre:return "m";case .inch:return "pollici" }
    }

    // MARK: Scene
    /// Small octahedron: shows where the landmarks already are.
    private func marker(_ p: LPSPoint,_ color: SIMD4<Float>) -> SceneItem {
        let r=0.6, v: [LPSPoint]=[.init(r,0,0),.init(-r,0,0),.init(0,r,0),.init(0,-r,0),.init(0,0,r),.init(0,0,-r)]
        let t: [Triangle]=[.init(0,2,4),.init(2,1,4),.init(1,3,4),.init(3,0,4),.init(2,0,5),.init(1,2,5),.init(3,1,5),.init(0,3,5)]
        return SceneItem(Object3D(mesh:Mesh(vertices:v,triangles:t),transform:.init(translation:p)),color:color)
    }
    private func show(_ mode: Layer) {
        switch mode {
        case .source:
            guard let source=draft.source else { return }
            let pose=source.geometry.transform
            workspace.setRegistrationScene([SceneItem(source.geometry,color:Self.scanColor)]
                + draft.sourcePoints.map { marker(pose.applying(to:$0),.init(0.1,0.4,1,1)) }
                + draft.exclusions.map { marker(pose.applying(to:$0),.init(0.9,0.1,0.1,1)) })
        case .target:
            guard draft.anchor != nil else { return }
            if let object=anchorObject {
                workspace.setRegistrationScene([SceneItem(object,color:Self.targetColor)]+draft.targetPoints.map { marker($0,.init(0.1,0.4,1,1)) })
            } else {
                workspace.setRegistrationScene(nil);workspace.selectPickMode(.cbct)
            }
        case .preview:
            guard let proposal else { return }
            let geometry=proposal.preview.scan.geometry
            let coloured=showResiduals ? zip(proposal.bands,Self.bandColors).filter { !$0.0.triangles.isEmpty }
                .map { SceneItem(Object3D(id:geometry.id,mesh:$0.0,transform:geometry.transform),color:$0.1) } : [SceneItem(geometry,color:Self.scanColor)]
            workspace.setRegistrationScene(coloured+(anchorObject.map { [SceneItem($0,color:.init(0.35,0.8,0.9,0.5))] } ?? []),picking:false,preview:geometry)
            workspace.focusLPS=draft.targetPoints.first
        }
        layer=mode
    }
    private func leaveScene() {
        layer=nil;workspace.setRegistrationScene(nil)
        if workspace.facePickMode != .combined { workspace.selectPickMode(.combined) }
    }
    private func discardProposal() {
        guard proposal != nil else { return }
        proposal=nil;reviewed=false
        if layer == .preview { leaveScene() }
    }

    // MARK: Actions
    private func choose(_ scan: Scan?) {
        discardProposal();draft.choose(source:scan,in:c)
        if let anchor=draft.anchor, !anchors.contains(where:{ $0.id == anchor }) { draft.choose(anchor:nil,in:c) }
        if scan == nil { leaveScene() } else { show(.source) }
    }
    private func importSource() {
        guard let unit, job == nil else { return }
        let picker=NSOpenPanel()
        picker.allowedContentTypes=["stl","obj","ply"].compactMap { UTType(filenameExtension:$0) }
        picker.allowsMultipleSelection=false
        guard picker.runModal() == .OK,let url=picker.url else { return }
        // The file name may identify the patient: it does not enter the case.
        let number=c.scans.filter { $0.kind == .intraoral }.count+1
        status="Lettura della scansione…"
        job=Task {
            let scoped=url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                var scan=try await Task.detached(priority:.userInitiated) { try ScanImporter.load(url:url,unit:unit) }.value
                guard !Task.isCancelled else { return }
                scan.kind = .intraoral;scan.name=number == 1 ? "Scansione intraorale" : "Scansione intraorale \(number)"
                job=nil;choose(scan);status="Scansione letta. Entra nel caso solo con la conferma."
            } catch {
                guard !Task.isCancelled else { return }
                job=nil;status="Importazione non riuscita: \(error.localizedDescription)"
            }
        }
    }
    /// The point just picked on the isolated layer, or an explanation.
    private func pickedPoint(on mode: Layer) -> LPSPoint? {
        guard layer == mode,let p=workspace.focusLPS,p.isFinite else { status="Fare clic su un punto dello strato mostrato.";return nil }
        let expected=mode == .source ? draft.source?.id : anchorObject?.id
        // The sections start on the volume centre by themselves: that is not a pick.
        guard workspace.selectedObject == expected,expected != nil || p != workspace.exam?.grid.centerMM else {
            status="Fare clic su un punto dello strato mostrato.";return nil
        }
        return p
    }
    private func capture() {
        let onScan = !draft.waitingForTarget
        guard let p=pickedPoint(on:onScan ? .source : .target) else { return }
        do {
            if onScan { try draft.addSource(lps:p) } else { try draft.addTarget(lps:p) }
            discardProposal();status="";show(onScan ? .target : .source)
        } catch { status=error.localizedDescription }
    }
    private func exclude() {
        guard let p=pickedPoint(on:.source) else { return }
        do { try draft.exclude(lps:p);discardProposal();show(.source) } catch { status=error.localizedDescription }
    }
    private func calculate() {
        guard job == nil,draft.isReady else { return }
        discardProposal();reviewed=false;status="Calcolo in corso…"
        let store=workspace.store,snapshot=draft,edges=Self.edgesMM
        let volume=workspace.exam.map { exam in
            let grid=exam.grid
            return VolumeSampler(spacingMM:grid.minimumSpacingMM,inverted:exam.monochromeInverted) { grid.interpolated(at:$0).map(Double.init) }
        }
        job=Task {
            let work=Task.detached(priority:.userInitiated) { () throws -> Proposal in
                let preview=try snapshot.propose(in:store,volume:volume)
                return Proposal(preview:preview,bands:preview.scan.geometry.mesh.map { preview.report.bands(of:$0,edgesMM:edges) } ?? [])
            }
            do {
                let result=try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                guard !Task.isCancelled else { return }
                job=nil
                guard draft == snapshot,result.preview.isCurrent(in:workspace.store) else { status="Il caso è cambiato durante il calcolo: ricalcolare.";return }
                proposal=result;show(.preview)
                status=result.preview.report.isReliable ? "Controllare il contorno sulle sezioni TAC prima di confermare." : "Proposta non confermabile."
            } catch {
                guard !Task.isCancelled else { return }
                job=nil;status="Registrazione non riuscita: \(error.localizedDescription)"
            }
        }
    }
    private func cancel() { job?.cancel();job=nil;status="Operazione annullata. Il caso non è cambiato." }
    private func confirm() {
        guard reviewed,let proposal else { return }
        if workspace.performStoreEdit({ try proposal.preview.confirm(in:&$0) }) {
            discardProposal();draft=RegistrationDraft();leaveScene()
            status="Registrazione salvata nel caso. Si annulla con ⌘Z."
        }
    }
    private func remove(_ scan: Scan) {
        if draft.source?.id == scan.id { choose(nil) }
        workspace.removeScan(scan.id)
    }

    // MARK: View
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Registrazione delle scansioni").font(.headline)
            Text("Almeno tre reperi corrispondenti, poi un affinamento automatico. Prototipo: i valori descrivono il calcolo, non un'accuratezza clinica.").font(.caption).foregroundStyle(.secondary)
            if workspace.exam == nil { Text("Caricare la TAC: senza sezioni la posa non è controllabile.").foregroundStyle(.orange) }
            Group { caseScans;Divider();sourceAndAnchor;landmarks;region }.disabled(workspace.loading || job != nil)
            if job != nil {
                HStack { ProgressView().controlSize(.small);Button("Interrompi",action:cancel) }
            } else {
                Button("Calcola anteprima",action:calculate).disabled(!draft.isReady || workspace.exam == nil || workspace.loading)
            }
            if let proposal { result(proposal.preview) }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
        }
        .onChange(of:workspace.store.value) { _,value in
            draft.sync(with:value)
            if let proposal,!proposal.preview.isCurrent(in:workspace.store) { discardProposal();status="Il caso è cambiato: ricalcolare la proposta." }
            if (draft.source == nil && layer == .source) || (draft.anchor == nil && layer == .target) { leaveScene() }
        }
        .onDisappear { job?.cancel();job=nil;leaveScene() }
    }
    @ViewBuilder private var caseScans: some View {
        ForEach(scans) { scan in
            VStack(alignment:.leading,spacing:2) {
                HStack {
                    Text(scan.name)
                    Spacer()
                    Button("Registra") { choose(scan) }
                    Button("Rimuovi",role:.destructive) { remove(scan) }.buttonStyle(.borderless)
                }
                Text(RegistrationStatus.text(scan.id,in:c)).font(.caption).foregroundStyle(c.isRegistered(scanID:scan.id) ? Color.secondary : Color.orange)
            }
        }
    }
    @ViewBuilder private var sourceAndAnchor: some View {
        Picker("Unità del file",selection:$unit) {
            Text("Dichiarare").tag(nil as ScanUnit?)
            ForEach(ScanUnit.allCases,id:\.self) { Text(label($0)).tag(Optional($0)) }
        }
        Button("Importa intraorale STL / OBJ / PLY…",action:importSource).disabled(unit == nil)
        if let source=draft.source { Text("Da registrare: \(source.name) · \(source.geometry.mesh?.triangles.count ?? 0) facce").font(.caption) }
        Picker("Riferimento",selection:Binding(get:{ draft.anchor },set:{ anchor in
            discardProposal();draft.choose(anchor:anchor,in:c);if draft.source != nil { show(.source) }
        })) {
            Text("Selezionare").tag(nil as RegistrationDraft.Anchor?)
            ForEach(anchors) { Text($0.label).tag(Optional($0.id)) }
        }
        if draft.source?.kind == .facial && anchors.isEmpty {
            Text("Il volto si aggancia a una scansione intraorale già registrata.").font(.caption).foregroundStyle(.orange)
        }
    }
    @ViewBuilder private var landmarks: some View {
        HStack {
            Button("Mostra scansione") { show(.source) }.disabled(draft.source == nil)
            Button("Mostra riferimento") { show(.target) }.disabled(draft.anchor == nil)
        }
        Button(draft.waitingForTarget ? "Acquisisci sul riferimento" : "Acquisisci sulla scansione",action:capture)
            .disabled(draft.source == nil || draft.anchor == nil || layer != (draft.waitingForTarget ? .target : .source))
        ForEach(Array(draft.targetPoints.indices),id:\.self) { i in
            HStack {
                Text("Coppia \(i+1)")
                if let fit=proposal?.preview.landmarks {
                    Text(String(format:"%.2f mm",fit.residualsMM[i])).monospacedDigit().foregroundStyle(fit.suspectPair == i ? Color.orange : Color.secondary)
                    if fit.suspectPair == i { Text("da ricontrollare").foregroundStyle(.orange) }
                }
                Spacer()
                Button("Togli") { discardProposal();draft.removePair(i) }.buttonStyle(.borderless)
            }.font(.caption)
        }
        if draft.waitingForTarget { Button("Annulla il punto in sospeso") { draft.removeLast();show(.source) } }
    }
    @ViewBuilder private var region: some View {
        Toggle("Usa tutta la scansione",isOn:setting(\.wholeScan))
        if !draft.wholeScan { number("Raggio attorno ai reperi (mm)",\.regionRadiusMM) }
        HStack {
            Button("Escludi la zona selezionata",action:exclude).disabled(layer != .source)
            if !draft.exclusions.isEmpty { Button("Azzera \(draft.exclusions.count)") { discardProposal();draft.clearExclusions();show(.source) } }
        }
        if !draft.exclusions.isEmpty { number("Raggio delle esclusioni (mm)",\.exclusionRadiusMM) }
        Text("Escludere metallo, gengiva mobile e zone deformate.").font(.caption).foregroundStyle(.secondary)
        number("Distanza massima di aggancio (mm)",\.cutoffMM)
    }
    private func setting<T: Equatable>(_ key: WritableKeyPath<RegistrationDraft,T>) -> Binding<T> {
        Binding(get:{ draft[keyPath:key] },set:{ value in
            guard draft[keyPath:key] != value else { return }
            discardProposal();draft[keyPath:key]=value
        })
    }
    private func number(_ title: String,_ key: WritableKeyPath<RegistrationDraft,Double>) -> some View {
        HStack { Text(title).font(.caption);Spacer();TextField(title,value:setting(key),format:.number).labelsHidden().frame(width:70) }
    }
    @ViewBuilder private func result(_ preview: RegistrationPreview) -> some View {
        let r=preview.report,m=r.overlapDistribution
        Divider()
        VStack(alignment:.leading,spacing:4) {
            Text(String(format:"RMS %.3f · mediana %.3f · 95%% %.3f · max %.3f mm",m.rmsMM,m.medianMM,m.p95MM,m.maxMM))
            Text(String(format:"Copertura %.0f%% · punti %d",r.overlap*100,m.count))
            Text(r.uncertaintyMM.isFinite ? String(format:"Incertezza stimata nella regione usata: %.2f mm. Cresce allontanandosi.",r.uncertaintyMM) : "Incertezza non determinabile.")
            Text(String(format:"Spostamento rispetto ai soli reperi: %.2f mm",r.correctionMM))
        }.font(.caption).monospacedDigit()
        ForEach(Array(r.issues.enumerated()),id:\.offset) { _,issue in
            Text(issue.message).font(.caption).foregroundStyle(issue.isBlocking ? Color.red : Color.orange)
        }
        HStack {
            Button("Mostra anteprima") { show(.preview) }
            Toggle("Colora i residui",isOn:$showResiduals).onChange(of:showResiduals) { _,_ in if layer == .preview { show(.preview) } }
        }
        if showResiduals { Text("Verde < 0,10 · giallo < 0,25 · arancio < 0,50 · rosso oltre · grigio non misurato (mm)").font(.caption) }
        Toggle("Ho controllato il contorno su più sezioni TAC",isOn:$reviewed).disabled(!r.isReliable)
        HStack {
            Button("Conferma nel caso",action:confirm).disabled(!reviewed || !r.isReliable || job != nil)
            Button("Scarta") { discardProposal();status="Proposta scartata. Il caso non è cambiato." }
        }
    }
}
#endif
