#if os(macOS)
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Foundation
import Core
import Imaging
import Segmentation
import Scene3D

/// Deliberately closed until the external runtime, model provenance and
/// sandbox are separately approved and verified on macOS (CONTRATTO §9/10).
/// Both the UI and the process-launch boundary enforce this gate.
private enum OfflineAIRuntimeGate {
    static let approved = false
}

@MainActor private final class OfflineAIWorkspace:ObservableObject {
    @Published var python:URL?
    @Published var worker:URL?
    @Published var model:URL?
    @Published private(set) var running=false
    @Published private(set) var phase=""
    @Published private(set) var status=""
    @Published private(set) var proposal:DentalProposal?
    @Published private(set) var generation=0
    @Published private(set) var publishedGeneration:Int?
    @Published private(set) var strokes:[DentalBrush]=[]
    private var published:DentalProposal?
    private weak var workspace:Workspace?
    private var job:Task<Void,Never>?
    private struct Session {
        let id:UUID
        let caseID:UUID
        let volume:Volume
        let directory:URL
        let engine:DentalSegmentationEngine
        let scopes:[URL]
    }
    private var session:Session?
    var configured:Bool {python != nil && worker != nil && model != nil}
    var canPublish:Bool {proposal != nil && publishedGeneration != generation && !running && OfflineAIRuntimeGate.approved}
    func attach(_ workspace:Workspace) {self.workspace=workspace}
    func detach() {
        workspace?.designPreviewItems=[];workspace=nil
        cancelAndDiscard()
    }
    func select(_ kind:Int) {
        guard OfflineAIRuntimeGate.approved,!running,session==nil else{return}
        let picker=NSOpenPanel()
        picker.canChooseDirectories=kind==2;picker.canChooseFiles=kind != 2
        picker.allowsMultipleSelection=false
        if kind==1 {picker.allowedContentTypes=[UTType(filenameExtension:"py") ?? .data]}
        guard picker.runModal() == .OK,let url=picker.url else{return}
        switch kind {case 0:python=url;case 1:worker=url;default:model=url}
    }
    private func matches(_ s:Session)->Bool {
        guard let workspace else{return false}
        return workspace.store.value.id==s.caseID && workspace.store.value.volume==s.volume && workspace.exam != nil
    }
    private func progress(_ id:UUID)->@Sendable (DentalProgress)->Void {
        { [weak self] value in
            Task { @MainActor in
                guard let self,self.running,self.session?.id==id else{return}
                self.phase=value.rawValue
            }
        }
    }
    func start(trusted:Bool) {
        // Do not remove this gate solely to make the button look operational.
        guard OfflineAIRuntimeGate.approved,trusted,!running,session==nil,
              let workspace,let exam=workspace.exam,let volume=workspace.store.value.volume,
              let python,let worker,let model else{return}
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent("3dmed-ai-"+UUID().uuidString,isDirectory:true)
        var scopes:[URL]=[]
        do {
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            for url in [python,worker,model] where url.startAccessingSecurityScopedResource(){scopes.append(url)}
            let engine=try DentalSegmentationEngine(python:python,worker:worker,modelFolder:model,workspace:directory)
            let current=Session(id:UUID(),caseID:workspace.store.value.id,volume:volume,directory:directory,engine:engine,scopes:scopes)
            session=current;running=true;phase="preparing";status="";strokes=[]
            let input=directory.appendingPathComponent("input.nii.gz"),grid=exam.grid
            let report=progress(current.id)
            job=Task {
                do {
                    let write=Task.detached(priority:.utility){try grid.writeSegmentationNIfTI(to:input)}
                    try await withTaskCancellationHandler(operation:{try await write.value},onCancel:{write.cancel()})
                    try Task.checkCancellation()
                    let result=try await current.engine.segment(input:input,caseID:current.caseID,volume:current.volume,progress:report)
                    try Task.checkCancellation()
                    guard matches(current) else{throw DentalSegmentationError.staleCase}
                    accept(result);running=false;job=nil
                } catch {finishFailure(error)}
            }
        } catch {
            for url in scopes {url.stopAccessingSecurityScopedResource()}
            try? FileManager.default.removeItem(at:directory)
            status="Preparazione AI non riuscita: \(error.localizedDescription)"
        }
    }
    private func accept(_ result:DentalProposal) {
        proposal=result;generation+=1;strokes=[];phase="complete"
        status="Proposta non validata: controllare ogni struttura sulle sezioni originali."
        showPreview()
    }
    func showPreview() {
        guard let proposal,let session,matches(session) else{return}
        // New presentation IDs: a refined preview may coexist with a previously
        // published mesh that has the same stable segmentation UUID.
        workspace?.designPreviewItems=proposal.preview().compactMap { item in
            guard let mesh=item.geometry.mesh else{return nil}
            let color:SIMD4<Float>
            switch item.label {case .bone:color = .init(0.9,0.82,0.6,0.45)
            case .tooth:color = .init(0.9,0.95,1,0.8)
            case .nerve:color = .init(1,0.25,0.15,0.9)}
            return SceneItem(Object3D(mesh:mesh,transform:item.geometry.transform),color:color)
        }
    }
    func addStroke(label:DentalClass,radius:String,erase:Bool) {
        guard OfflineAIRuntimeGate.approved,!running,proposal != nil,let session,matches(session),
              let point=workspace?.focusLPS,workspace?.exam?.grid.interpolated(at:point) != nil else{return}
        do {strokes.append(try DentalBrush(center:point,radiusMM:DesignInput.scalar(radius),label:label,erase:erase))}
        catch {status=error.localizedDescription}
    }
    func clearStrokes(){if !running{strokes=[]}}
    func refine() {
        guard OfflineAIRuntimeGate.approved,!running,let current=session,matches(current),
              let previous=proposal,!strokes.isEmpty else{return}
        let edits=strokes,report=progress(current.id)
        running=true;phase="correction";status=""
        job=Task {
            do {
                let result=try await current.engine.refine(previous,strokes:edits,progress:report)
                try Task.checkCancellation()
                guard matches(current) else{throw DentalSegmentationError.staleCase}
                // The old proposal's published value snapshot is retained, but
                // its mask is no longer needed once refinement has succeeded.
                try? current.engine.discard(previous)
                accept(result);running=false;job=nil
            } catch {
                if Task.isCancelled || !matches(current) {finishFailure(error)}
                else {status="Correzione non riuscita: \(error.localizedDescription)";running=false;job=nil}
            }
        }
    }
    func publish(reviewed:Bool) {
        guard OfflineAIRuntimeGate.approved,reviewed,canPublish,let current=session,matches(current),
              let proposal,let workspace else{return}
        if workspace.performStoreEdit({try proposal.publish(to:&$0,acknowledgedReview:true,replacing:published)}) {
            published=proposal;publishedGeneration=generation
            workspace.designPreviewItems=[]
            status="Superfici pubblicate nel caso, non validate clinicamente. Le maschere restano temporanee."
        }
    }
    func caseChanged() {
        if let session,!matches(session){cancelAndDiscard()}
    }
    func cancelAndDiscard() {
        workspace?.designPreviewItems=[]
        if let job {job.cancel();phase="annullamento";return}
        cleanup()
        status="Sessione AI scartata. Le superfici già pubblicate rimangono nel caso."
    }
    private func finishFailure(_ error:Error) {
        let canceled=Task.isCancelled
        cleanup()
        status=canceled ? "Sessione AI annullata.":"Segmentazione non riuscita: \(error.localizedDescription)"
    }
    private func cleanup() {
        workspace?.designPreviewItems=[]
        if let session {
            // Called only after the writer/worker has ended.
            do {try FileManager.default.removeItem(at:session.directory)}
            catch {status="Pulizia della cartella temporanea non riuscita."}
            for url in session.scopes {url.stopAccessingSecurityScopedResource()}
        }
        session=nil;proposal=nil;published=nil;publishedGeneration=nil;strokes=[]
        running=false;job=nil;phase=""
    }
}

@MainActor struct OfflineAIIntegrationPanel:View {
    @ObservedObject var workspace:Workspace
    @StateObject private var ai=OfflineAIWorkspace()
    @State private var trusted=false
    @State private var reviewed=false
    @State private var brushClass:DentalClass = .lowerTeeth
    @State private var radius=""
    @State private var erase=false
    private func title(_ c:DentalClass)->String {
        switch c {case .upperSkull:return "Osso superiore";case .mandible:return "Mandibola"
        case .upperTeeth:return "Denti superiori";case .lowerTeeth:return "Denti inferiori"
        case .mandibularCanal:return "Canale mandibolare"}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("DentalSegmentator · AI locale").font(.headline)
            if !OfflineAIRuntimeGate.approved {
                Text("DISATTIVATA — il flusso UI è predisposto, ma serve approvazione separata e collaudo del runtime, pesi e sandbox macOS. Nessun processo verrà avviato.")
                    .font(.caption).foregroundStyle(.orange)
            }
            Text("Solo risorse locali fidate, nessun download. NIfTI temporaneo in coordinate RAS. La revisione umana non è validazione clinica.").font(.caption).foregroundStyle(.secondary)
            VStack(alignment:.leading,spacing:8) {
                Button(ai.python?.lastPathComponent ?? "Scegli interprete Python…"){ai.select(0)}
                Button(ai.worker?.lastPathComponent ?? "Scegli dental_worker.py…"){ai.select(1)}
                Button(ai.model?.lastPathComponent ?? "Scegli cartella modello…"){ai.select(2)}
                Toggle("Ho verificato provenienza, versioni e integrità del runtime e dei pesi",isOn:$trusted)
                Button("Avvia segmentazione locale"){ai.start(trusted:trusted)}
                    .disabled(!trusted || !ai.configured || workspace.exam==nil || ai.proposal != nil)
            }.disabled(!OfflineAIRuntimeGate.approved || ai.running || ai.proposal != nil)
            if ai.running {
                ProgressView()
                Text(ai.phase).font(.caption)
                Button("Annulla e scarta sessione",role:.destructive){ai.cancelAndDiscard()}
            }
            if let proposal=ai.proposal {
                Text(DentalProposal.warning).font(.caption).foregroundStyle(.orange)
                ForEach(proposal.surfaces,id:\.label){ item in
                    HStack {Text(title(item.label));Spacer()
                        Text(item.mesh == nil ? "Non rilevata":"\(item.mesh?.triangles.count ?? 0) triangoli").font(.caption)
                    }
                }
                Button("Mostra proposta 3D"){ai.showPreview()}
                Text("Pennello LPS da cursore MPR").font(.headline)
                Picker("Classe",selection:$brushClass){ForEach(DentalClass.allCases,id:\.self){Text(title($0)).tag($0)}}
                TextField("Raggio (mm)",text:$radius)
                Toggle("Rimuovi classe",isOn:$erase)
                Button("Aggiungi pennellata al cursore"){ai.addStroke(label:brushClass,radius:radius,erase:erase)}
                    .disabled(ai.running || workspace.focusLPS==nil || radius.isEmpty)
                Text("Pennellate in coda: \(ai.strokes.count)").font(.caption)
                HStack {
                    Button("Azzera"){ai.clearStrokes()}.disabled(ai.running || ai.strokes.isEmpty)
                    Button("Ricalcola proposta"){reviewed=false;ai.refine()}.disabled(ai.running || ai.strokes.isEmpty)
                }
                Toggle("Ho controllato le superfici sulle immagini originali",isOn:$reviewed)
                Button("Pubblica superfici nel caso"){ai.publish(reviewed:reviewed)}
                    .disabled(!reviewed || !ai.canPublish)
                Button("Scarta maschere e sessione",role:.destructive){ai.cancelAndDiscard()}
                    .disabled(ai.running)
            }
            if !ai.status.isEmpty {Text(ai.status).font(.caption).foregroundStyle(.secondary)}
        }
        .onAppear{ai.attach(workspace)}
        .onChange(of:workspace.store.value.volume){_,_ in ai.caseChanged()}
        .onChange(of:workspace.store.value.id){_,_ in ai.caseChanged()}
        .onChange(of:ai.generation){_,_ in reviewed=false}
        .onChange(of:ai.python){_,_ in trusted=false}
        .onChange(of:ai.worker){_,_ in trusted=false}
        .onChange(of:ai.model){_,_ in trusted=false}
        .onDisappear{ai.detach()}
    }
}
#endif
