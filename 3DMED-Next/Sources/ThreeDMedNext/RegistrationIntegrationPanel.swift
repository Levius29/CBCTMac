#if os(macOS)
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Foundation
import Core
import Scene3D
import Registration

/// A temporary registration proposal. Only the module's confirm operation
/// can insert a scan into the active CaseStore.
@MainActor struct RegistrationIntegrationPanel: View {
    @ObservedObject var workspace: Workspace
    @State private var sourceUnit: ScanUnit?
    @State private var source: Scan?
    @State private var targetID: UUID?
    @State private var sourcePoints: [LPSPoint]=[]
    @State private var targetPoints: [LPSPoint]=[]
    @State private var sourceMask=""
    @State private var targetMask=""
    @State private var sourceExclusions=""
    @State private var targetExclusions=""
    @State private var cutoff=2.0
    @State private var approvedMask=false
    @State private var reviewed=false
    @State private var proposal: RegistrationPreview?
    @State private var job: Task<Void,Never>?
    @State private var status=""
    @State private var layer: Layer?
    private enum Layer: Equatable { case source,target,preview }
    private struct Target: Identifiable {
        let geometry: Object3D
        let label: String
        var id: UUID { geometry.id }
    }
    private var targets: [Target] {
        let c=workspace.store.value
        let teeth=c.teeth.map { Target(geometry:$0.geometry,label:"Dente FDI \($0.fdi)") }
        let segments=c.segmentedStructures.enumerated().filter{$0.element.label == .tooth}.map {
            Target(geometry:$0.element.geometry,label:"Segmento dentale \($0.offset+1)")
        }
        return (teeth+segments).filter{$0.geometry.mesh?.triangles.isEmpty == false}
    }
    private var target: Target? { targets.first{$0.id==targetID} }
    private var maskSignature: [String] {
        [sourceMask,targetMask,sourceExclusions,targetExclusions]
    }
    private func label(_ u:ScanUnit)->String {
        switch u { case .millimetre:return "mm";case .centimetre:return "cm";case .metre:return "m";case .inch:return "pollici" }
    }
    private func resetFit() {
        proposal=nil;reviewed=false
        if layer == .preview { layer=nil;workspace.setRegistrationScene(nil) }
    }
    private func clearPoints() {
        sourcePoints=[];targetPoints=[];approvedMask=false;resetFit()
        layer=nil;workspace.setRegistrationScene(nil)
    }
    private func importSource() {
        guard let sourceUnit else { return }
        let picker=NSOpenPanel()
        picker.allowedContentTypes=["stl","obj","ply"].compactMap{UTType(filenameExtension:$0)}
        picker.allowsMultipleSelection=false
        guard picker.runModal() == .OK,let url=picker.url else { return }
        let scoped=url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            var scan=try ScanImporter.load(url:url,unit:sourceUnit)
            scan.name="Scansione IOS (registrazione generale)"
            source=scan;sourceMask="";sourceExclusions="";clearPoints();show(.source)
            status="Scansione importata in anteprima, non salvata."
        } catch { status="Importazione non riuscita: \(error.localizedDescription)" }
    }
    private func show(_ mode:Layer) {
        switch mode {
        case .source:
            guard let source else{return}
            workspace.setRegistrationScene([SceneItem(source.geometry,color:.init(0.9,0.9,0.75,1))])
        case .target:
            guard let target else{return}
            workspace.setRegistrationScene([SceneItem(target.geometry,color:.init(0.35,0.8,0.9,1))])
        case .preview:
            guard let proposal,let target else{return}
            workspace.setRegistrationScene([SceneItem(target.geometry,color:.init(0.35,0.8,0.9,0.55)),
                                            SceneItem(proposal.scan.geometry,color:.init(0.9,0.9,0.75,0.8))],picking:false)
        }
        layer=mode
    }
    private func capture(_ mode:Layer) {
        guard layer == mode, let p=workspace.focusLPS, p.isFinite else { status="Selezionare un punto nello strato isolato.";return }
        if mode == .source {
            guard workspace.selectedObject==source?.id,sourcePoints.count==targetPoints.count else { status="Completare prima la coppia precedente.";return }
            // ScanImporter returns an identity pose: source coordinates are local mm.
            sourcePoints.append(p)
        } else if mode == .target {
            guard workspace.selectedObject==target?.id,targetPoints.count<sourcePoints.count else { status="Selezionare prima il reperto corrispondente IOS.";return }
            targetPoints.append(p)
        }
        resetFit();status="Coppie complete: \(targetPoints.count)"
    }
    private func removeLast() {
        if sourcePoints.count>targetPoints.count { sourcePoints.removeLast() }
        else if !sourcePoints.isEmpty { sourcePoints.removeLast();targetPoints.removeLast() }
        resetFit()
    }
    private func calculate() {
        guard job==nil,workspace.exam != nil,let source,let scanMesh=source.geometry.mesh,
              let target,let mesh=target.geometry.mesh,approvedMask,
              sourcePoints.count==targetPoints.count,sourcePoints.count>=3 else{return}
        do {
            let sv=try RegistrationMask.indices(sourceMask,count:scanMesh.vertices.count,allowEmpty:false)
            let tf=try RegistrationMask.indices(targetMask,count:mesh.triangles.count,allowEmpty:false)
            let se=try RegistrationMask.indices(sourceExclusions,count:scanMesh.vertices.count,allowEmpty:true)
            let te=try RegistrationMask.indices(targetExclusions,count:mesh.triangles.count,allowEmpty:true)
            let selection=DentalSelection(scanVertices:sv,targetTriangles:tf,excludedScanVertices:se,excludedTargetTriangles:te)
            let targetLPS=Mesh(vertices:mesh.vertices.map { target.geometry.transform.applying(to:$0) },triangles:mesh.triangles)
            let store=workspace.store,sp=sourcePoints,tp=targetPoints,limit=cutoff
            resetFit();status="Calcolo ICP in corso…"
            job=Task {
                do {
                    let result=try await Task.detached(priority:.userInitiated) {
                        try RegistrationPreview.prepare(store:store,scan:source,sourceLandmarks:sp,
                            targetLandmarksLPS:tp,targetLPS:targetLPS,selection:selection,cutoffMM:limit)
                    }.value
                    guard !Task.isCancelled else{return}
                    guard workspace.store.value==store.value else {
                        status="Caso modificato: ricalcolare la proposta.";job=nil;return
                    }
                    proposal=result;reviewed=false;show(.preview)
                    status=result.report.converged ? "Proposta calcolata: verificare i reperti e le superfici.":"ICP non convergente: conferma bloccata."
                } catch {
                    guard !Task.isCancelled else{return}
                    status="Registrazione non riuscita: \(error.localizedDescription)"
                }
                job=nil
            }
        } catch { status=error.localizedDescription }
    }
    private func confirm() {
        guard reviewed,let proposal,let target,proposal.report.converged,workspace.exam != nil else{return}
        if workspace.performStoreEdit({try proposal.confirm(in:&$0)}) {
            workspace.recordGeneralRegistration(scanID:proposal.scan.id,target:target.geometry)
            source=nil;clearPoints();status="Registrazione inserita nel caso. Non costituisce validazione clinica."
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Registrazione IOS → superficie dentale LPS").font(.headline)
            Text("Prototipo: corrispondenze manuali e ICP. Serve una CBCT in memoria e una mesh dentale controllata; nessun riconoscimento automatico degli artefatti.").font(.caption).foregroundStyle(.secondary)
            if workspace.exam == nil { Text("Caricare una CBCT prima della registrazione.").foregroundStyle(.orange) }
            Picker("Unità file",selection:$sourceUnit) {
                Text("Dichiarare unità").tag(nil as ScanUnit?)
                ForEach(ScanUnit.allCases,id:\.self) { Text(label($0)).tag(Optional($0)) }
            }
            Button("Importa IOS STL / OBJ / PLY…",action:importSource).disabled(sourceUnit==nil)
            if let source,let mesh=source.geometry.mesh {
                Text("IOS: \(mesh.vertices.count) vertici · \(mesh.triangles.count) facce").font(.caption)
            }
            Picker("Superficie target",selection:$targetID) {
                Text("Selezionare").tag(nil as UUID?)
                ForEach(targets) { Text($0.label).tag(Optional($0.id)) }
            }
            if targets.isEmpty { Text("Nessuna superficie dentale segmentata nel caso.").font(.caption).foregroundStyle(.orange) }
            if let target,let mesh=target.geometry.mesh {
                Text("Target: \(mesh.triangles.count) triangoli").font(.caption)
            }
            HStack {
                Button("Isola IOS"){show(.source)}.disabled(source==nil)
                Button("Isola target"){show(.target)}.disabled(target==nil)
            }
            HStack {
                Button("Acquisisci IOS"){capture(.source)}.disabled(layer != .source || sourcePoints.count != targetPoints.count)
                Button("Acquisisci target"){capture(.target)}.disabled(layer != .target || targetPoints.count>=sourcePoints.count)
            }
            Text("Reperi: IOS \(sourcePoints.count) / target \(targetPoints.count) · almeno 3 coppie non collineari").font(.caption)
            Button("Rimuovi ultimo reperto",action:removeLast).disabled(sourcePoints.isEmpty)
            Button("Vista combinata") { layer=nil;workspace.setRegistrationScene(nil) }
            Divider()
            Text("Maschere dentali").font(.headline)
            Text("Indici a base zero separati da virgola, es. 0-20,25. Scrivere tutti solo per una superficie interamente dentale controllata.").font(.caption).foregroundStyle(.secondary)
            TextField("Vertici IOS inclusi",text:$sourceMask)
            TextField("Triangoli target inclusi",text:$targetMask)
            TextField("Vertici IOS esclusi (opz.)",text:$sourceExclusions)
            TextField("Triangoli target esclusi (opz.)",text:$targetExclusions)
            Toggle("Ho controllato le regioni dentali e le esclusioni metalliche",isOn:$approvedMask)
            TextField("Cutoff ICP (mm, parametro numerico)",value:$cutoff,format:.number)
            Button("Calcola anteprima ICP",action:calculate)
                .disabled(workspace.exam==nil || source==nil || target==nil || sourcePoints.count<3 || sourcePoints.count != targetPoints.count || !approvedMask || sourceMask.isEmpty || targetMask.isEmpty || !cutoff.isFinite || cutoff<=0)
            if let proposal {
                let r=proposal.report
                Text(String(format:"RMS %.3f mm · medio %.3f · max %.3f",r.rmsMM,r.meanMM,r.maxMM)).font(.caption).monospacedDigit()
                Text("Iterazioni: \(r.iterations) · inlier: \(r.inlierCount) · convergenza: \(r.converged ? "sì":"no")").font(.caption)
                Button("Mostra sovrapposizione"){show(.preview)}
                Toggle("Ho verificato la sovrapposizione; accetto la posa sperimentale",isOn:$reviewed)
                Button("Conferma registrazione nel caso",action:confirm).disabled(!reviewed || !r.converged)
            }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
        }
        .disabled(workspace.loading || job != nil)
        .onChange(of:targetID) { _,_ in targetMask="";targetExclusions="";clearPoints() }
        .onChange(of:maskSignature) { _,_ in approvedMask=false;resetFit() }
        .onChange(of:approvedMask) { _,_ in resetFit() }
        .onChange(of:cutoff) { _,_ in resetFit() }
        .onChange(of:sourceUnit) { _,_ in source=nil;sourceMask="";sourceExclusions="";clearPoints() }
        .onChange(of:target?.geometry) { _,_ in targetMask="";targetExclusions="";clearPoints() }
        .onChange(of:workspace.store.value) { _,_ in resetFit() }
        .onDisappear { job?.cancel();job=nil;workspace.setRegistrationScene(nil) }
    }
}
#endif
