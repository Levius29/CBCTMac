#if os(macOS)
import SwiftUI
import Foundation
import Core
import Guide
import Scene3D

/// Guide kernel preview only; the app deliberately does not publish a Guide
/// or enable STL until persistent dependencies and native verification exist.
@MainActor struct GuideIntegrationPanel: View {
    @ObservedObject var workspace: Workspace
    private struct SleeveInput:Equatable {
        var diameter="",height="",offset="",passage="",wall="",seat=""
    }
    private struct Form:Equatable {
        var scanID:UUID?
        var support="",direction="",thickness="",clearance="",blockout="",resolution="",windows=""
        var sleeves:[UUID:SleeveInput]=[:]
    }
    @State private var form=Form()
    @State private var acknowledged=false
    @State private var status=""
    @State private var job:Task<Void,Never>?
    private var scan:Scan? { workspace.confirmedIOSForPreview.first{$0.id==form.scanID} }
    private func field(_ id:UUID,_ key:WritableKeyPath<SleeveInput,String>)->Binding<String> {
        Binding(get:{form.sleeves[id,default:SleeveInput()][keyPath:key]},set:{ value in
            guard var item=form.sleeves[id] else{return}
            item[keyPath:key]=value;form.sleeves[id]=item
        })
    }
    private func resetPreview() { workspace.designPreviewItems=[];acknowledged=false;status="" }
    private func calculate() {
        guard acknowledged,job==nil,let scan,let mesh=scan.geometry.mesh else{return}
        do {
            let store=workspace.store,snapshot=store.value
            let alignment=try GuideAlignment.confirm(in:store,scanID:scan.id)
            let faces=try RegistrationMask.indices(form.support,count:mesh.triangles.count,allowEmpty:false).sorted()
            let sleeves=try snapshot.implants.compactMap { i -> SleeveDimensions? in
                guard let a=form.sleeves[i.id] else{return nil}
                return .init(implantID:i.id,diameterMM:try DesignInput.scalar(a.diameter),heightMM:try DesignInput.scalar(a.height),
                    offsetMM:try DesignInput.scalar(a.offset),drillPassageDiameterMM:try DesignInput.scalar(a.passage),
                    wallMM:try DesignInput.scalar(a.wall),seatThicknessMM:try DesignInput.scalar(a.seat))
            }
            let windows=try form.windows.split(whereSeparator:{$0.isNewline}).filter{!$0.trimmingCharacters(in:.whitespaces).isEmpty}.map { line -> GuideWindow in
                let a=try DesignInput.numbers(String(line),count:4)
                return .init(centerLPS:.init(a[0],a[1],a[2]),diameterMM:a[3])
            }
            let parameters=GuideParameters(supportFaces:faces,insertionDirection:try DesignInput.point(form.direction),
                thicknessMM:try DesignInput.scalar(form.thickness),clearanceMM:try DesignInput.scalar(form.clearance),
                blockoutMM:try DesignInput.scalar(form.blockout),resolutionMM:try DesignInput.scalar(form.resolution),sleeves:sleeves,windows:windows)
            workspace.designPreviewItems=[];status="Calcolo della dima in corso…"
            job=Task {
                do {
                    let result=try await Task.detached(priority:.userInitiated) {
                        try GuideBuilder.preview(in:snapshot,alignment:alignment,parameters:parameters)
                    }.value
                    guard !Task.isCancelled else{return}
                    guard workspace.store.value==snapshot,
                          workspace.confirmedIOSForPreview.contains(scan) else{status="Registrazione o caso modificati: ricalcolare.";job=nil;return}
                    workspace.designPreviewItems=[SceneItem(result.geometry,color:.init(0.35,0.85,0.55,0.65))]
                    status="Anteprima generata · \(result.sleeves.count) sedi · passo \(result.gridStepMM) mm. Non destinata alla fabbricazione."
                } catch {
                    guard !Task.isCancelled else{return}
                    status="Anteprima non generata: \(error.localizedDescription)"
                }
                job=nil
            }
        } catch {status=error.localizedDescription}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Dima · anteprima parametrica").font(.headline)
            Text("Solo geometria sperimentale. Nessuna quota di boccola precompilata; nessun export STL o salvataggio dima da questa scheda.").font(.caption).foregroundStyle(.secondary)
            if workspace.confirmedIOSForPreview.isEmpty {
                Text("Bloccata: occorre registrare e confermare la IOS sulla CBCT nella sessione attiva.").foregroundStyle(.orange)
            } else if workspace.store.value.implants.isEmpty {
                Text("Bloccata: pianificare almeno un impianto.").foregroundStyle(.orange)
            } else {
                Picker("IOS registrata",selection:$form.scanID) {
                    Text("Selezionare").tag(nil as UUID?)
                    ForEach(workspace.confirmedIOSForPreview) { Text($0.name).tag(Optional($0.id)) }
                }
                if let scan,let mesh=scan.geometry.mesh {
                    Text("Facce IOS: \(mesh.triangles.count), indici a base zero. Selezionare solo supporti controllati.").font(.caption)
                    TextField("Facce di appoggio (es. 0-20,25)",text:$form.support)
                    TextField("Direzione inserzione LPS x y z",text:$form.direction)
                    TextField("Spessore (mm)",text:$form.thickness)
                    TextField("Clearance (mm)",text:$form.clearance)
                    TextField("Blockout (mm)",text:$form.blockout)
                    TextField("Passo griglia (mm)",text:$form.resolution)
                    ForEach(Array(workspace.store.value.implants.enumerated()),id:\.element.id) { pair in
                        Toggle("Sede impianto \(pair.offset+1) · "+(pair.element.catalogSKU ?? "SKU assente"),
                            isOn:Binding(get:{form.sleeves[pair.element.id] != nil},set:{ on in
                                if on {form.sleeves[pair.element.id]=SleeveInput()} else{form.sleeves.removeValue(forKey:pair.element.id)}
                            }))
                        if form.sleeves[pair.element.id] != nil {
                            TextField("Ø sede boccola (mm)",text:field(pair.element.id,\.diameter))
                            TextField("Altezza boccola (mm)",text:field(pair.element.id,\.height))
                            TextField("Offset dalla piattaforma (mm)",text:field(pair.element.id,\.offset))
                            TextField("Ø passaggio fresa (mm)",text:field(pair.element.id,\.passage))
                            TextField("Parete radiale (mm)",text:field(pair.element.id,\.wall))
                            TextField("Battuta (mm)",text:field(pair.element.id,\.seat))
                        }
                    }
                    Text("Finestre opzionali: una riga x y z diametro, in LPS mm").font(.caption)
                    TextEditor(text:$form.windows).frame(height:48)
                    Toggle("Ho controllato registrazione, supporti e quote del kit",isOn:$acknowledged)
                    Button("Calcola anteprima dima",action:calculate)
                        .disabled(!acknowledged || form.sleeves.isEmpty || form.support.isEmpty)
                }
            }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.orange) }
            if !workspace.designPreviewItems.isEmpty {
                Button("Nascondi anteprima"){workspace.designPreviewItems=[]}
            }
        }.disabled(workspace.loading || job != nil)
        .onChange(of:form){_,_ in resetPreview()}
        .onChange(of:acknowledged){_,accepted in if !accepted {workspace.designPreviewItems=[]}}
        .onChange(of:workspace.store.value){_,_ in form=Form();resetPreview()}
        .onDisappear{job?.cancel();job=nil;workspace.designPreviewItems=[]}
    }
}
#endif
