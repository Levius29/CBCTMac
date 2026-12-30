#if os(macOS)
import SwiftUI
import Foundation
import AppKit
import UniformTypeIdentifiers
import Core
import Scene3D
import Registration
import Segmentation

/// Review already aligned local surfaces without pretending to run the AI model.
/// Native inference stays locked until Imaging NIfTI and offline runtime gates.
@MainActor struct SegmentationIntegrationPanel: View {
    @ObservedObject var workspace: Workspace
    @State private var useAI=false
    @State private var unit:ScanUnit?
    @State private var label:StructureLabel = .tooth
    @State private var candidate:Scan?
    @State private var volume:Volume?
    @State private var reviewed=false
    @State private var removal:UUID?
    @State private var confirmingRemoval=false
    @State private var status=""
    private var items:[SegmentedStructure] { workspace.store.value.segmentedStructures }
    private func title(_ label:StructureLabel)->String {
        switch label {case .tooth:return "Denti";case .bone:return "Osso";case .nerve:return "Nervo / canale"}
    }
    private func resetPreview() { candidate=nil;volume=nil;reviewed=false;workspace.designPreviewItems=[] }
    private func importSurface() {
        guard let unit,workspace.exam != nil,let reference=workspace.store.value.volume else{return}
        let picker=NSOpenPanel();picker.allowedContentTypes=["stl","obj","ply"].compactMap{UTType(filenameExtension:$0)}
        guard picker.runModal() == .OK,let url=picker.url else{return}
        let scoped=url.startAccessingSecurityScopedResource()
        defer{if scoped{url.stopAccessingSecurityScopedResource()}}
        do {
            let scan=try ScanImporter.load(url:url,unit:unit)
            candidate=scan;volume=reference;reviewed=false
            workspace.designPreviewItems=[SceneItem(scan.geometry,color:.init(0.35,0.85,0.95,0.65))]
            status="Superficie in anteprima. Le coordinate del file devono già essere nel frame LPS della CBCT."
        } catch{status="Importazione non riuscita: \(error.localizedDescription)"}
    }
    private func publish() {
        guard reviewed,let candidate,let volume,workspace.store.value.volume==volume,workspace.exam != nil else{return}
        let structure=SegmentedStructure(geometry:candidate.geometry,label:label)
        if workspace.performStoreEdit({try $0.edit{$0.segmentedStructures.append(structure)}}) {
            resetPreview();workspace.selectedObject=structure.id;status="Superficie inserita nel caso; non è una validazione clinica."
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Segmentazione · revisione superfici").font(.headline)
            Toggle("Flusso AI locale",isOn:$useAI)
            if useAI {
                OfflineAIIntegrationPanel(workspace:workspace)
            } else {
            Text(DentalProposal.warning).font(.caption).foregroundStyle(.secondary)
            Text("AI locale non ancora attiva: trasporto NIfTI implementato; restano approvazione e collaudo del runtime, pesi offline e sandbox macOS.").font(.caption).foregroundStyle(.orange)
            Divider()
            Text("Superfici nel caso").font(.headline)
            if items.isEmpty {Text("Nessuna superficie disponibile.").foregroundStyle(.secondary)}
            ForEach(items) { item in
                HStack {
                    VStack(alignment:.leading) {
                        Text(title(item.label))
                        Text("\(item.geometry.mesh?.triangles.count ?? 0) triangoli").font(.caption)
                    }
                    Spacer()
                    Button("Seleziona"){workspace.selectedObject=item.id}.disabled(candidate != nil)
                    Button("Elimina",role:.destructive){removal=item.id;confirmingRemoval=true}
                }
            }
            Divider()
            Text("Importa superficie già allineata").font(.headline)
            Picker("Unità file",selection:$unit){
                Text("Dichiarare unità").tag(nil as ScanUnit?)
                ForEach(ScanUnit.allCases,id:\.self) { u in
                    Text(u == .millimetre ? "mm":u == .centimetre ? "cm":u == .metre ? "m":"pollici").tag(Optional(u))
                }
            }
            Picker("Classe",selection:$label) {
                Text("Denti").tag(StructureLabel.tooth)
                Text("Osso").tag(StructureLabel.bone)
                Text("Nervo / canale").tag(StructureLabel.nerve)
            }
            Button("Apri STL / OBJ / PLY…",action:importSurface).disabled(unit==nil || workspace.exam==nil)
            if candidate != nil {
                Toggle("Ho controllato la sovrapposizione e confermo il frame LPS",isOn:$reviewed)
                Button("Inserisci superficie nel caso",action:publish).disabled(!reviewed)
                Button("Scarta anteprima",action:resetPreview)
            }
            if !status.isEmpty{Text(status).font(.caption).foregroundStyle(.secondary)}
            }
        }.disabled(workspace.loading)
        .confirmationDialog("Eliminare la superficie selezionata?",isPresented:$confirmingRemoval){
            Button("Elimina",role:.destructive){
                if let id=removal { _=workspace.performStoreEdit{try $0.edit{$0.segmentedStructures.removeAll{$0.id==id}}} }
                removal=nil
            }
        }
        .onChange(of:useAI){_,_ in resetPreview()}
        .onChange(of:unit){_,_ in resetPreview()}
        .onChange(of:label){_,_ in reviewed=false}
        .onChange(of:workspace.store.value.volume){_,_ in resetPreview()}
        .onDisappear{workspace.designPreviewItems=[]}
    }
}
#endif
