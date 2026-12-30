#if os(macOS)
import SwiftUI
import Foundation
import Core
import Prosthetics
import Scene3D

/// Read-only bar preview. Platform frames must come from the real MUA geometry;
/// a schematic draft/implant origin is never substituted for a shoulder.
@MainActor struct BarIntegrationPanel: View {
    @ObservedObject var workspace: Workspace
    private enum Shape: String, CaseIterable { case round="Circolare",oval="Ovale",rectangular="Rettangolare" }
    private struct FrameInput: Equatable { var center="",direction="" }
    private struct Form: Equatable {
        var order:[UUID]=[]
        var frames:[UUID:FrameInput]=[:]
        var waypoints:[String]=[]
        var shape:Shape = .round
        var width="",height="",first="0",last="0"
    }
    @State private var form=Form()
    @State private var acknowledged=false
    @State private var status=""
    @State private var job:Task<Void,Never>?
    private var available:[MUA] {
        workspace.store.value.muas.filter{$0.state == .current && $0.geometry.mesh?.triangles.isEmpty == false}
    }
    private func resetPreview() { workspace.designPreviewItems=[];acknowledged=false;status="" }
    private func updateOrder(_ order:[UUID]) {
        form.order=order
        form.waypoints=Array(repeating:"",count:max(0,order.count-1))
        form.frames=form.frames.filter{order.contains($0.key)}
    }
    private func move(_ index:Int,_ delta:Int) {
        let next=index+delta
        guard form.order.indices.contains(next) else{return}
        var order=form.order;order.swapAt(index,next);updateOrder(order)
    }
    private func field(_ id:UUID,_ key:WritableKeyPath<FrameInput,String>)->Binding<String> {
        Binding(get:{form.frames[id,default:FrameInput()][keyPath:key]},set:{ value in
            var frame=form.frames[id] ?? FrameInput();frame[keyPath:key]=value;form.frames[id]=frame
        })
    }
    private func calculate() {
        guard acknowledged,job==nil,form.order.count>=2 else{return}
        do {
            let snapshot=workspace.store.value
            let frames=try form.order.map { id -> BarPlanning.Platform in
                guard let mua=available.first(where:{$0.id==id}),let frame=form.frames[id] else{throw DesignInput.Failure.invalid}
                return .init(mua:mua,centerLocal:try DesignInput.point(frame.center),coronalLocal:try DesignInput.point(frame.direction))
            }
            let w=try DesignInput.scalar(form.width)
            let profile:BarPlanning.Profile
            switch form.shape {
            case .round:profile = .round(diameterMM:w)
            case .oval:profile = .oval(widthMM:w,heightMM:try DesignInput.scalar(form.height))
            case .rectangular:profile = .rectangular(widthMM:w,heightMM:try DesignInput.scalar(form.height))
            }
            let design=BarPlanning.Design(muaIDs:form.order,spanWaypoints:try form.waypoints.map(DesignInput.points),
                profile:profile,firstExtensionMM:try DesignInput.scalar(form.first),lastExtensionMM:try DesignInput.scalar(form.last))
            workspace.designPreviewItems=[];status="Calcolo in corso…"
            job=Task {
                do {
                    let result=try await Task.detached(priority:.userInitiated) {
                        try BarPlanning.preview(in:snapshot,design:design,platforms:frames)
                    }.value
                    guard !Task.isCancelled else{return}
                    guard workspace.store.value==snapshot else{status="Caso modificato: ricalcolare.";job=nil;return}
                    workspace.designPreviewItems=[SceneItem(result.bar.geometry,color:.init(0.35,0.75,0.9,0.8))]
                    switch result.boneStatus {
                    case .collision(let ids):status="Intersezione ossea rilevata su \(ids.count) segmenti."
                    case .noIntersectionDetected:status="Nessuna intersezione rilevata nelle mesh disponibili; non è garanzia clinica."
                    case .indeterminate:status="Collisione ossea indeterminata: geometrie mancanti, non valide o troppo complesse."
                    }
                } catch {
                    guard !Task.isCancelled else{return}
                    status="Anteprima non generata: \(error.localizedDescription)"
                }
                job=nil
            }
        } catch { status=error.localizedDescription }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Progetto barra · anteprima parametrica").font(.headline)
            Text("Richiede MUA ricostruiti, aggiornati e frame delle spalle protesiche documentati. Le bozze MUA non sono utilizzabili. Nessun salvataggio o export da questa scheda.").font(.caption).foregroundStyle(.secondary)
            if available.count<2 {
                Text("Bloccata: servono almeno due MUA con mesh reale e stato aggiornato. Disponibili: \(available.count).").foregroundStyle(.orange)
            } else {
                Menu("Aggiungi MUA al percorso") {
                    ForEach(available.filter{!form.order.contains($0.id)}) { mua in
                        Button("MUA "+String(mua.id.uuidString.prefix(8))) { updateOrder(form.order+[mua.id]) }
                    }
                }
                ForEach(Array(form.order.enumerated()),id:\.element) { pair in
                    VStack(alignment:.leading,spacing:5) {
                        HStack {
                            Text("\(pair.offset+1) · MUA "+String(pair.element.uuidString.prefix(8))).bold()
                            Button("↑"){move(pair.offset,-1)}.disabled(pair.offset==0)
                            Button("↓"){move(pair.offset,1)}.disabled(pair.offset==form.order.count-1)
                            Button("Rimuovi"){updateOrder(form.order.filter{$0 != pair.element})}
                        }
                        TextField("Centro spalla locale x y z",text:field(pair.element,\.center))
                        TextField("Direzione coronale locale x y z",text:field(pair.element,\.direction))
                        if form.waypoints.indices.contains(pair.offset) {
                            Text("Punti liberi LPS verso il MUA seguente (opzionali, una riga x y z)").font(.caption)
                            TextEditor(text:Binding(get:{form.waypoints.indices.contains(pair.offset) ? form.waypoints[pair.offset]:""},
                                set:{if form.waypoints.indices.contains(pair.offset){form.waypoints[pair.offset]=$0}})).frame(height:48)
                        }
                    }
                }
                Picker("Profilo",selection:$form.shape) { ForEach(Shape.allCases,id:\.self){Text($0.rawValue).tag($0)} }
                TextField(form.shape == .round ? "Diametro (mm)":"Larghezza (mm)",text:$form.width)
                if form.shape != .round { TextField("Altezza (mm)",text:$form.height) }
                TextField("Estensione iniziale (mm)",text:$form.first)
                TextField("Estensione finale (mm)",text:$form.last)
                Toggle("Ho verificato le spalle e le direzioni sulla geometria reale",isOn:$acknowledged)
                Button("Calcola anteprima barra",action:calculate).disabled(form.order.count<2 || !acknowledged)
            }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.orange) }
            if !workspace.designPreviewItems.isEmpty {
                Button("Nascondi anteprima"){workspace.designPreviewItems=[]}
            }
        }.disabled(workspace.loading || job != nil)
        .onChange(of:form){_,_ in resetPreview()}
        .onChange(of:acknowledged){_,accepted in if !accepted {workspace.designPreviewItems=[]}}
        .onChange(of:workspace.store.value){_,_ in
            form=Form();resetPreview()
        }
        .onDisappear{job?.cancel();job=nil;workspace.designPreviewItems=[]}
    }
}
#endif
