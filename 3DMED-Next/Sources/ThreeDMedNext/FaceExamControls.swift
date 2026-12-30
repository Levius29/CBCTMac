#if os(macOS)
import SwiftUI
import Foundation
import Core
import FaceScan

enum PendingFaceFit: Sendable {
    case landmarks(RegistrationProposal)
    case refined(RefinedRegistrationProposal)
    var oral: LandmarkFit {switch self {case .landmarks(let p):return p.oralFit;case .refined(let p):return p.oralFit}}
    var face: LandmarkFit {switch self {case .landmarks(let p):return p.faceFit;case .refined(let p):return p.faceFit}}
    var detail: String {
        switch self {
        case .landmarks:return "Solo reperi corrispondenti"
        case .refined(let p):
            return String(format:"ICP IOS %.3f mm (%.0f%%) · volto %.3f mm (%.0f%%) · convergenza %@",
                          p.intraoralICP.rmsMM,p.intraoralICP.overlap*100,p.faceICP.rmsMM,p.faceICP.overlap*100,
                          p.intraoralICP.converged && p.faceICP.converged ? "sì":"no")
        }
    }
    func apply(to store:inout CaseStore,landmarkLimit:Double,icpLimit:Double)throws {
        switch self {
        case .landmarks(let p):try p.apply(to:&store,maximumResidualMM:landmarkLimit)
        case .refined(let p):try p.apply(to:&store,maximumLandmarkResidualMM:landmarkLimit,maximumICPRMSMM:icpLimit)
        }
    }
}
@MainActor struct FaceExamControls:View {
    @ObservedObject var workspace:Workspace
    @State private var scale=1.0
    @State private var oralPairs:[LandmarkPair]=[]
    @State private var facePairs:[LandmarkPair]=[]
    @State private var source:LPSPoint?
    @State private var link=0
    @State private var fit:PendingFaceFit?
    @State private var landmarkLimit=1.0
    @State private var icpLimit=0.5
    @State private var refine=false
    @State private var computing=false
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            Text("Paziente virtuale").font(.headline)
            Text("Scansioni locali · unità dichiarate, non dedotte").font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("mm / unità")
                TextField("Scala",value:$scale,format:.number).frame(width:90)
            }
            Button("Importa volto OBJ + MTL…"){workspace.importFacial(scale:scale)}
                .disabled(workspace.facial != nil || workspace.loading || !validScale)
            Button("Importa intraorale STL / OBJ…"){workspace.importDental(kind:.intraoral,scale:scale)}
                .disabled(workspace.oral != nil || workspace.loading || !validScale)
            Button("Importa proposta dentale STL / OBJ…"){
                workspace.importDental(kind:.dentalProposal,scale:scale)
            }.disabled(workspace.oral == nil || workspace.loading || !validScale)
            Text("La proposta deve essere già esportata nel frame originale della scansione intraorale. Nessuna generazione automatica dei denti o simulazione dei tessuti molli.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(workspace.store.value.scans.filter{$0.kind != nil}) { scan in
                HStack {Text(scan.name).font(.caption);Spacer()
                    Button("Rimuovi",role:.destructive){workspace.removeScan(scan.id)}
                        .buttonStyle(.borderless)
                }
            }
            let a=workspace.store.value.faceAlignment
            if workspace.exam == nil {
                Text("TAC non disponibile: la registrazione non è verificabile in questa sessione.")
                    .foregroundStyle(.orange).font(.caption)
            } else if let a {
                Text(String(format:"Registrazione confermata · IOS %.3f mm · volto %.3f mm",a.oralRMSMM,a.faceRMSMM))
                    .font(.caption)
            } else {
                Text("Da allineare. Gli strati non registrati sono visibili separatamente.").font(.caption).foregroundStyle(.orange)
            }
            Picker("Vista",selection:Binding(get:{workspace.facePickMode},set:{workspace.selectPickMode($0)})) {
                ForEach(FacePickMode.allCases,id:\.self){Text($0.rawValue).tag($0)}
            }
            Divider()
            Text("Registrazione").font(.headline)
            Picker("Corrispondenze",selection:$link) {
                Text("IOS → TAC").tag(0);Text("Volto → IOS").tag(1)
            }.onChange(of:link){_ in source=nil;fit=nil}
            let srcMode:FacePickMode=link==0 ? .oral:.face
            let dstMode:FacePickMode=link==0 ? .cbct:.oral
            HStack {
                Button("Mostra sorgente"){workspace.selectPickMode(srcMode)}
                Button("Cattura sorgente"){captureSource(srcMode)}
                    .disabled(workspace.facePickMode != srcMode || workspace.focusLPS == nil)
            }
            Text(source == nil ? "Scegli un reperto nel viewport, poi catturalo.":"Sorgente acquisita; seleziona il reperto corrispondente.")
                .font(.caption)
            HStack {
                Button("Mostra destinazione"){workspace.selectPickMode(dstMode)}
                Button("Cattura coppia"){captureTarget(dstMode)}
                    .disabled(source == nil || workspace.facePickMode != dstMode || workspace.focusLPS == nil)
            }
            HStack {
                Text("IOS–TAC: \(oralPairs.count) · Volto–IOS: \(facePairs.count)").font(.caption).monospacedDigit()
                Spacer()
                Button("Annulla coppia"){
                    if link==0 {if !oralPairs.isEmpty{oralPairs.removeLast()}}
                    else {if !facePairs.isEmpty{facePairs.removeLast()}}
                    source=nil;fit=nil
                }.disabled(link==0 ? oralPairs.isEmpty:facePairs.isEmpty)
            }
            Button("Azzera reperi"){clearDraft()}
            Text("Almeno tre reperi non allineati per collegamento; scegli superfici realmente corrispondenti, non cute rispetto a smalto. Aggiungi reperi indipendenti per controllare l'errore.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Affina ICP sui campioni selezionati",isOn:$refine)
                .onChange(of:refine){_ in fit=nil}
            Text("ICP usa i punti campionati manualmente; non segmenta automaticamente la TAC. Non garantisce una registrazione corretta.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {Text("Residuo massimo reperi (mm)");TextField("",value:$landmarkLimit,format:.number).frame(width:70)}
            if refine {HStack{Text("RMS ICP massimo (mm)");TextField("",value:$icpLimit,format:.number).frame(width:70)}}
            Button(computing ? "Calcolo…":"Calcola proposta di allineamento"){calculate()}
                .disabled(computing || !workspace.registrationAvailable || oralPairs.count<(refine ? 6:3) || facePairs.count<(refine ? 6:3))
            if let fit {
                Text(String(format:"Residuo massimo IOS %.3f mm · volto %.3f mm",fit.oral.maxMM,fit.face.maxMM))
                    .font(.caption).monospacedDigit()
                Text(fit.detail).font(.caption)
                Button("Conferma registrazione"){
                    workspace.applyFaceFit(fit,landmarkLimit:landmarkLimit,icpLimit:icpLimit)
                    self.fit=nil
                }.disabled(!landmarkLimit.isFinite || landmarkLimit<0 || (refine && (!icpLimit.isFinite || icpLimit<0)))
            }
            Text("I limiti numerici sono configurabili, non soglie di validazione clinica. Prototipo.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of:workspace.facial?.id){_ in clearDraft()}
        .onChange(of:workspace.oral?.id){_ in clearDraft()}
        .onChange(of:workspace.store.value.volume?.id){_ in clearDraft()}
    }
    private var validScale:Bool {scale.isFinite && scale>0}
    private func clearDraft(){oralPairs=[];facePairs=[];source=nil;fit=nil}
    private func captureSource(_ mode:FacePickMode){
        do{source=try workspace.pickedPoint(for:mode);fit=nil}catch{workspace.error=error.localizedDescription}
    }
    private func captureTarget(_ mode:FacePickMode){
        do {
            guard let source else{return}
            let pair=LandmarkPair(source:source,target:try workspace.pickedPoint(for:mode))
            if link==0 {oralPairs.append(pair)} else {facePairs.append(pair)}
            self.source=nil;fit=nil
        }catch{workspace.error=error.localizedDescription}
    }
    private func calculate(){
        guard let face=workspace.facial,let oral=workspace.oral,let volume=workspace.store.value.volume else{return}
        let a=oralPairs,b=facePairs,useICP=refine
        computing=true;fit=nil
        Task {
            defer{computing=false}
            do {
                let result=try await Task.detached(priority:.userInitiated){
                    if useICP {
                        var o=ICPOptions();o.retainedFraction=1
                        return PendingFaceFit.refined(try FaceRegistration.proposeRefined(face:face,intraoral:oral,volume:volume,
                            intraoralToLPS:a,faceToIntraoral:b,oralRegion:a.map(\.source),volumeRegionLPS:a.map(\.target),
                            faceRegion:b.map(\.source),oralFaceRegion:b.map(\.target),options:o))
                    }
                    return PendingFaceFit.landmarks(try FaceRegistration.propose(face:face,intraoral:oral,volume:volume,
                        intraoralToLPS:a,faceToIntraoral:b))
                }.value
                guard workspace.facial==face,workspace.oral==oral,workspace.store.value.volume==volume,
                      oralPairs==a,facePairs==b,refine==useICP else{return}
                fit=result
            } catch {workspace.error=error.localizedDescription}
        }
    }
}
#endif
