import Foundation
import Core
#if os(macOS)
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Scene3D
import Metal
import Imaging
import FaceScan
import Prosthetics


enum FacePickMode: String, CaseIterable {
    case combined="Tutti gli strati", oral="Intraorale", face="Volto", cbct="TAC"
}
@MainActor final class Workspace: ObservableObject {
    @Published private(set) var store: CaseStore
    @Published var error: String?
    @Published var focusLPS: LPSPoint?
    @Published var selectedObject: UUID?
    @Published private(set) var loading = false
    private var images: [UUID:DICOMImporter.Result] = [:]
    @Published private(set) var faceAssets: [UUID:FaceAsset] = [:]
    @Published var muaDrafts: [CoreMUAAdapter.Draft] = []
    // Display-only data; never enter CaseStore or the export gate.
    @Published var muaPreviewItems: [SceneItem] = []
    @Published var designPreviewItems: [SceneItem] = []
    private struct GeneralRegistrationReceipt {
        let caseID: UUID
        let volume: Volume
        let scan: Scan
        let target: Object3D
    }
    private var generalReceipts: [UUID:GeneralRegistrationReceipt]=[:]
    func recordGeneralRegistration(scanID: UUID, target: Object3D) {
        let c=store.value
        guard let volume=c.volume,let scan=c.scans.first(where:{$0.id==scanID}),scan.kind==nil else{return}
        generalReceipts[scanID] = .init(caseID:c.id,volume:volume,scan:scan,target:target)
    }
    /// In-memory confirmation only. A case loaded from disk cannot reuse a general
    /// registration receipt; changed target, scan or volume invalidates it.
    var confirmedIOSForPreview: [Scan] {
        let c=store.value
        guard exam != nil,let volume=c.volume else{return []}
        let targets=c.teeth.map(\.geometry)+c.segmentedStructures.filter{$0.label == .tooth}.map(\.geometry)
        return c.scans.filter { scan in
            guard scan.geometry.mesh?.triangles.isEmpty == false else{return false}
            if scan.kind == .intraoral { return c.faceAlignment?.intraoralID==scan.id && c.faceAlignment?.volumeID==volume.id }
            guard scan.kind==nil,let receipt=generalReceipts[scan.id] else{return false}
            return receipt.caseID==c.id && receipt.volume==volume && receipt.scan==scan && targets.contains(receipt.target)
        }
    }
    @Published private(set) var registrationScene: [SceneItem]?
    @Published private(set) var registrationPicking = true
    func setRegistrationScene(_ items: [SceneItem]?, picking: Bool = true) {
        let wasActive = registrationScene != nil
        registrationScene=items; registrationPicking=picking
        if wasActive || items != nil { selectPickMode(.combined) }
    }
    @Published var facePickMode: FacePickMode = .combined
    @Published var facialOpacity=1.0
    @Published var oralOpacity=1.0
    @Published var proposalOpacity=1.0
    var facial: Scan? {store.value.scans.first{$0.kind == .facial}}
    var oral: Scan? {store.value.scans.first{$0.kind == .intraoral}}
    var registrationAvailable: Bool { exam != nil && facial != nil && oral != nil }
    func resetFacePresentation() {facePickMode = .combined;facialOpacity=1;oralOpacity=1;proposalOpacity=1}
    func importFacial(scale: Double) {
        guard !loading,facial == nil else{return}
        let folder=NSOpenPanel();folder.canChooseFiles=false;folder.canChooseDirectories=true
        folder.prompt="Scegli cartella OBJ e texture"
        guard folder.runModal() == .OK,let directory=folder.url else{return}
        let scoped=directory.startAccessingSecurityScopedResource()
        defer {if scoped{directory.stopAccessingSecurityScopedResource()}}
        let panel=NSOpenPanel();panel.directoryURL=directory;panel.allowedContentTypes=[UTType(filenameExtension:"obj") ?? .data]
        guard panel.runModal() == .OK,let url=panel.url else{return}
        do {
            guard url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL == directory.resolvingSymlinksInPath().standardizedFileURL else {
                throw CaseError.invalid("Scegli un OBJ nella cartella autorizzata")
            }
            let face=try TexturedOBJ.load(url,millimetresPerUnit:scale)
            let id=UUID(),asset=try FaceAsset(face:face,scanID:id)
            try asset.validateImages()
            let scan=Scan(geometry:Object3D(id:id,mesh:face.mesh),name:"Scansione facciale",localAsset:asset.filename,kind:.facial)
            try store.edit{$0.scans.append(scan)}
            faceAssets[id]=asset;facePickMode = .face
        } catch {self.error=error.localizedDescription}
    }
    func importDental(kind: ScanKind,scale: Double) {
        guard !loading,kind == .intraoral || kind == .dentalProposal else{return}
        guard kind != .intraoral || oral == nil else{return}
        guard kind != .dentalProposal || oral != nil else{return}
        let panel=NSOpenPanel();panel.allowedContentTypes=["stl","obj"].compactMap{UTType(filenameExtension:$0)}
        guard panel.runModal() == .OK,let url=panel.url else{return}
        do {
            let mesh=try DentalMeshImport.load(url,millimetresPerUnit:scale)
            let ref=kind == .dentalProposal ? oral:nil
            let scan=Scan(geometry:Object3D(mesh:mesh,transform:ref?.geometry.transform ?? .identity),
                          name:kind == .intraoral ? "Scansione intraorale":"Proposta dentale (frame IOS)",
                          kind:kind,referenceScanID:ref?.id)
            try store.edit{$0.scans.append(scan)}
            facePickMode=kind == .intraoral ? .oral:.combined
        } catch {self.error=error.localizedDescription}
    }
    func removeScan(_ id: UUID) {
        edit { c in c.scans.removeAll{$0.id == id || $0.referenceScanID == id} }
        selectedObject=nil;focusLPS=nil
    }
    func applyFaceFit(_ fit: PendingFaceFit, landmarkLimit: Double, icpLimit: Double) {
        do {
            try fit.apply(to:&store,landmarkLimit:landmarkLimit,icpLimit:icpLimit)
            facePickMode = .combined
        }catch{self.error=error.localizedDescription}
    }
    func pickedPoint(for mode: FacePickMode) throws -> LPSPoint {
        guard facePickMode == mode, let p=focusLPS else{throw CaseError.invalid("Seleziona un punto nello strato richiesto")}
        if mode == .cbct {
            guard selectedObject == nil,exam != nil else{throw CaseError.invalid("Seleziona un punto TAC")}
            return p
        }
        let scan=mode == .face ? facial:oral
        guard let scan,selectedObject == scan.id else{throw CaseError.invalid("Seleziona un punto della scansione richiesta")}
        let t=scan.geometry.transform
        let inverse=RigidTransform(qx:-t.qx,qy:-t.qy,qz:-t.qz,qw:t.qw)
        return inverse.applying(to:.init(p.x-t.translation.x,p.y-t.translation.y,p.z-t.translation.z))
    }
    func selectPickMode(_ mode: FacePickMode) {
        facePickMode=mode;focusLPS=nil;selectedObject=nil
    }
    /// Material batches are render-only; no case mutations and no duplicate scan rendering.
    var sceneItems: [SceneItem] {
        let c=store.value
        let tagged=Set(c.scans.filter{$0.kind != nil}.map(\.id))
        var items=facePickMode == .combined ? SceneItem.items(in:c).filter{!tagged.contains($0.geometry.id)}:[]
        let accepted=c.faceAlignment
        if let face=facial,let asset=faceAssets[face.id],
           facePickMode == .face || (facePickMode == .combined && accepted?.faceID == face.id) {
            var groups:[String:[Int]] = [:]
            for (i,name) in asset.materialNames.enumerated(){groups[name,default:[]].append(i)}
            for name in groups.keys.sorted() {
                guard let indices=groups[name],let texture=asset.textures[name] else{continue}
                let mesh=Mesh(vertices:asset.mesh.vertices,triangles:indices.map{asset.mesh.triangles[$0]})
                let uv=indices.flatMap { i -> [SIMD2<Double>] in
                    let t=asset.uvTriangles[i]
                    return [t.a,t.b,t.c].map{SIMD2(asset.coordinates[$0].u,asset.coordinates[$0].v)}
                }
                let geo=Object3D(id:face.id,mesh:mesh,transform:face.geometry.transform)
                items.append(SceneItem(geo,color:.init(1,1,1,facePickMode == .face ? 1:Float(facialOpacity)),
                    material:SceneTextureMaterial(diffuseImage:texture,uv:uv)))
            }
        }
        if let oral,facePickMode == .oral || (facePickMode == .combined && accepted?.intraoralID == oral.id) {
            items.append(SceneItem(oral.geometry,color:.init(0.82,0.84,0.85,facePickMode == .oral ? 1:Float(oralOpacity))))
        }
        if facePickMode == .combined,let oral,accepted?.intraoralID == oral.id {
            for proposal in c.scans where proposal.kind == .dentalProposal && proposal.referenceScanID == oral.id && proposal.geometry.transform == oral.geometry.transform {
                items.append(SceneItem(proposal.geometry,color:.init(1,0.95,0.78,Float(proposalOpacity))))
            }
        }
        return items
    }
    var exam: DICOMImporter.Result? { store.value.volume.flatMap { images[$0.id] } }
    func newCase() { guard !loading else{return};store = try! CaseStore();images.removeAll();faceAssets.removeAll();muaDrafts.removeAll();muaPreviewItems.removeAll();designPreviewItems.removeAll();generalReceipts.removeAll();setRegistrationScene(nil);resetFacePresentation();focusLPS=nil;selectedObject=nil }
    func importDICOM() {
        guard !loading,exam == nil else{return}
        let panel=NSOpenPanel();panel.canChooseFiles=true;panel.canChooseDirectories=false;panel.allowsMultipleSelection=true
        guard panel.runModal() == .OK else{return};let urls=panel.urls;loading=true
        Task { do {
            let result=try await Task.detached(priority:.userInitiated){try DICOMImporter.load(files:urls)}.value
            let volume=Volume(name:"CBCT (sessione)");images[volume.id]=result
            do {try store.edit { $0.volume=volume };focusLPS=result.grid.centerMM;selectedObject=nil}catch{images.removeValue(forKey:volume.id);throw error}
        } catch {self.error=error.localizedDescription};loading=false }
    }
    func setArch(_ points:[LPSPoint]) {
        do { let old=store.value.archCurves.first; let curve=ArchCurve(geometry:old.map{Object3D(id:$0.id)} ?? .init(),points:points); _=try PreparedArch(curve);try store.edit{$0.archCurves=[curve]} }catch{self.error=error.localizedDescription}
    }
    init() { store = try! CaseStore() } // The empty case is a validated invariant.
    func edit(_ change: (inout Case) throws -> Void) { do { try store.edit(change) } catch { self.error = error.localizedDescription } }
    /// One mutation boundary for feature modules that already transact on CaseStore.
    @discardableResult func performStoreEdit(_ change: (inout CaseStore) throws -> Void) -> Bool {
        guard !loading else { return false }
        do { try change(&store); return true }
        catch { self.error = error.localizedDescription; return false }
    }
    func undo() { if !loading {store.undo()} }
    func redo() { if !loading {store.redo()} }
    func open() {
        guard !loading else{return}
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let candidate=try CaseJSON.load(from:url)
            var assets:[UUID:FaceAsset]=[:]
            let faces=candidate.scans.filter{$0.kind == .facial || $0.localAsset?.hasSuffix(".faceasset") == true}
            if !faces.isEmpty {
                let folder=NSOpenPanel();folder.canChooseFiles=false;folder.canChooseDirectories=true
                folder.directoryURL=url.deletingLastPathComponent();folder.prompt="Apri cartella degli asset"
                guard folder.runModal() == .OK,let dir=folder.url else{return}
                let scoped=dir.startAccessingSecurityScopedResource()
                defer {if scoped{dir.stopAccessingSecurityScopedResource()}}
                for scan in faces {assets[scan.id]=try FaceAssetStore.load(for:scan,from:dir)}
            }
            store=try CaseStore(candidate);faceAssets=assets;images.removeAll();muaDrafts.removeAll();muaPreviewItems.removeAll();designPreviewItems.removeAll();generalReceipts.removeAll();setRegistrationScene(nil)
            resetFacePresentation();focusLPS=nil;selectedObject=nil
        } catch { self.error = error.localizedDescription }
    }
    func save() {
        if store.value.volume != nil { let alert=NSAlert();alert.messageText="Salvataggio solo dei metadati";alert.informativeText="I voxel DICOM non vengono salvati in questa versione e non saranno disponibili alla riapertura.";alert.addButton(withTitle:"Continua");alert.addButton(withTitle:"Annulla");guard alert.runModal() == .alertFirstButtonReturn else{return} }
        let faces=store.value.scans.filter{$0.kind == .facial || $0.localAsset?.hasSuffix(".faceasset") == true}
        if !faces.isEmpty {
            let folder=NSOpenPanel();folder.canChooseFiles=false;folder.canChooseDirectories=true;folder.canCreateDirectories=true
            folder.prompt="Salva caso in cartella locale"
            guard folder.runModal() == .OK,let dir=folder.url else{return}
            let scoped=dir.startAccessingSecurityScopedResource()
            defer {if scoped{dir.stopAccessingSecurityScopedResource()}}
            do {
                let url=dir.appendingPathComponent("caso-"+store.value.id.uuidString.lowercased()+".3dmed.json")
                for scan in faces {
                    guard let asset=faceAssets[scan.id] else{throw CaseError.invalid("Asset facciale mancante")}
                    try asset.validate(for:scan)
                    if FileManager.default.fileExists(atPath:dir.appendingPathComponent(asset.filename).path) {
                        guard try FaceAssetStore.load(for:scan,from:dir)==asset else{throw CaseError.invalid("Asset esistente differente")}
                    } else {try FaceAssetStore.save(asset,to:dir)}
                }
                try CaseJSON.save(store.value,to:url)
            }catch{self.error=error.localizedDescription}
            return
        }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.json]; panel.nameFieldStringValue = "caso.3dmed.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try CaseJSON.save(store.value, to: url) } catch { self.error = error.localizedDescription }
    }
}

@main @MainActor struct ThreeDMedNextApp: App {
    @StateObject private var workspace = Workspace()
    var body: some Scene {
        Window("3DMED Next", id: "main") { WorkspaceView(workspace: workspace).frame(minWidth: 850, minHeight: 540) }
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button("Nuovo caso") { workspace.newCase() }.keyboardShortcut("n")
                    Button("Apri caso…") { workspace.open() }.keyboardShortcut("o")
                    Button("Salva caso…") { workspace.save() }.keyboardShortcut("s")
                }
                CommandGroup(replacing: .undoRedo) {
                    Button("Annulla") { workspace.undo() }.keyboardShortcut("z").disabled(!workspace.store.canUndo)
                    Button("Ripristina") { workspace.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!workspace.store.canRedo)
                }
            }
    }
}

private enum WorkspaceTab: String, CaseIterable, Identifiable {
    case exam = "Esame", teeth = "Denti", implants = "Impianti", mua = "MUA", bar = "Barra", guide = "Dima"
    var id: String { rawValue }
}
private struct WorkspaceView: View {
    @ObservedObject var workspace: Workspace
    @State private var selection: WorkspaceTab = .exam
    @State private var generalRegistration = false
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("3DMED Next").font(.headline)
                Spacer(); Text("SOLO LOCALE · PROTOTIPO").font(.caption).foregroundStyle(.secondary)
            }.padding()
            Picker("Sezione", selection: $selection) { ForEach(WorkspaceTab.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).padding(.horizontal).padding(.bottom)
                .onChange(of: selection) { _,tab in
                    if tab != .exam {
                        workspace.setRegistrationScene(nil)
                        if workspace.facePickMode != .combined { workspace.selectPickMode(.combined) }
                    }
                    if tab != .mua { workspace.muaPreviewItems=[] }
                    workspace.designPreviewItems=[]
                }
            Divider()
            HSplitView {
                VStack(spacing:0) {
                    if (selection == .exam || selection == .implants || selection == .teeth) && workspace.registrationScene == nil { ExamView(workspace:workspace).frame(minHeight:240);Divider() }
                    ScenePanel(workspace:workspace,showMUA:selection == .mua,showDesign:selection == .bar || selection == .guide || selection == .teeth).frame(minHeight:220)
                }.frame(minWidth:480)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(selection.rawValue).font(.title2.bold())
                        panel
                        Spacer()
                    }.padding().frame(maxWidth: .infinity, alignment: .leading)
                }.frame(minWidth: 280, idealWidth: 320)
            }
        }.alert("Operazione non riuscita", isPresented: Binding(get: { workspace.error != nil }, set: { if !$0 { workspace.error = nil } })) { Button("OK") { workspace.error = nil } } message: { Text(workspace.error ?? "") }
    }
    @ViewBuilder private var panel: some View {
        let c = workspace.store.value
        switch selection {
        case .exam:
            TextField("Nome caso", text: Binding(get: { workspace.store.value.name }, set: { name in workspace.edit { $0.name = name } }))
            Text(c.volume?.name ?? "Nessun volume caricato")
            Text("DICOM in memoria: \(workspace.exam == nil ? "non disponibile" : "disponibile")").foregroundStyle(.secondary)
            if workspace.exam == nil {Button("Importa / ricarica TAC…"){workspace.importDICOM()}.disabled(workspace.loading)}
            Divider()
            Toggle("Registrazione generale ICP",isOn:$generalRegistration)
                .onChange(of:generalRegistration) { _,active in
                    workspace.setRegistrationScene(nil)
                    if active { workspace.selectPickMode(.combined) }
                }
            if generalRegistration { RegistrationIntegrationPanel(workspace:workspace).id(c.id) }
            else { FaceExamControls(workspace:workspace).id(c.id) }
        case .teeth:
            Text("Denti: \(c.teeth.count) · Segmenti: \(c.segmentedStructures.count)")
            SegmentationIntegrationPanel(workspace:workspace).id(c.id)
        case .implants:
            ImplantPanel(workspace: workspace)
        case .mua:
            Text("MUA: \(c.muas.count) · Da rifare: \(c.muas.filter { $0.state == .needsRebuild }.count)")
            MUAIntegrationPanel(workspace:workspace)
        case .bar:
            Text("Barre: \(c.bars.count) · Da rifare: \(c.bars.filter { $0.state == .needsRebuild }.count)")
            BarIntegrationPanel(workspace:workspace).id(c.id)
        case .guide:
            Text("Dime: \(c.guides.count) · Da rifare: \(c.guides.filter { $0.state == .needsRebuild }.count)")
            GuideIntegrationPanel(workspace:workspace).id(c.id)
        }
    }
}
@MainActor private struct ScenePanel: View {
    @ObservedObject var workspace:Workspace
    let showMUA: Bool
    let showDesign: Bool
    @State private var displayVolume:SceneVolume?
    @State private var displayID:UUID?
    @State private var opacity=1.0
    @State private var threshold=0.65
    @State private var preset:ScenePreset = .anterior
    @State private var revision=0
    @State private var clipping=false
    @State private var clipAxis="Assiale"
    @State private var reverse=false
    @State private var clipOffset=0.0
    @State private var loadError:String?
    private var clip:SceneClip? {
        guard clipping,let center=workspace.exam?.grid.centerMM else{return nil}
        let sign=reverse ? -1.0:1.0
        switch clipAxis {
        case "Coronale":return .init(point:.init(center.x,center.y+clipOffset,center.z),normal:.init(0,sign,0))
        case "Sagittale":return .init(point:.init(center.x+clipOffset,center.y,center.z),normal:.init(sign,0,0))
        default:return .init(point:.init(center.x,center.y,center.z+clipOffset),normal:.init(0,0,sign))
        }
    }
    private var extent:Double {
        max(1,workspace.exam?.grid.boundsCornersMM.compactMap{ p in
            workspace.exam.flatMap{Measurements.distanceMM($0.grid.centerMM,p)}
        }.max() ?? 1)
    }
    var body:some View {
        VStack(spacing:6) {
            HStack {
                Picker("Vista 3D",selection:$preset){ForEach(ScenePreset.allCases,id:\.self){Text($0.rawValue).tag($0)}}.onChange(of:preset){_ in revision+=1}
                Button("Ripristina vista"){revision+=1}
                Text("Osso");Slider(value:$opacity,in:0...1).frame(maxWidth:130)
                Text("Soglia GV");Slider(value:$threshold,in:0...1).frame(maxWidth:130)
            }.font(.caption)
            HStack {
                Toggle("Taglio",isOn:$clipping)
                if clipping {
                    Picker("Piano",selection:$clipAxis){ForEach(["Assiale","Coronale","Sagittale"],id:\.self){Text($0)}}
                    Slider(value:$clipOffset,in:(-extent)...extent)
                    Text(String(format:"%.1f mm",clipOffset))
                    Toggle("Inverti",isOn:$reverse)
                }
                Spacer()
                if let p=workspace.focusLPS {Text(String(format:"LPS %.1f / %.1f / %.1f mm",p.x,p.y,p.z)).monospacedDigit()}
            }.font(.caption)
            let registration=workspace.registrationScene
            let muaOverlay=showMUA && !workspace.muaPreviewItems.isEmpty && registration == nil
            let designOverlay=showDesign && !workspace.designPreviewItems.isEmpty && registration == nil
            let canPick = !muaOverlay && !designOverlay && (registration == nil || workspace.registrationPicking)
            if registration != nil {
                Text("Registrazione · strato isolato / anteprima non confermata").font(.caption).foregroundStyle(.orange)
            } else if muaOverlay {
                Text("MUA · proxy schematici, non misurabili · selezione 3D sospesa").font(.caption).foregroundStyle(.orange)
            } else if designOverlay {
                Text("Anteprima sperimentale · non salvata · selezione 3D sospesa").font(.caption).foregroundStyle(.orange)
            }
            MetalViewport(
                volume:registration == nil && (workspace.facePickMode == .combined || workspace.facePickMode == .cbct) ? displayVolume:nil,
                volumeID:registration == nil && (workspace.facePickMode == .combined || workspace.facePickMode == .cbct) ? displayID:nil,
                items:registration ?? (workspace.sceneItems + (muaOverlay ? workspace.muaPreviewItems : []) + (designOverlay ? workspace.designPreviewItems : [])),
                opacity:workspace.facePickMode == .cbct ? 1:opacity,threshold:threshold,
                clip:registration == nil && (workspace.facePickMode == .combined || workspace.facePickMode == .cbct) ? clip:nil,
                preset:preset,presetRevision:revision,
                focus:canPick ? $workspace.focusLPS : .constant(nil),
                selected:canPick ? $workspace.selectedObject : .constant(nil),onError:{loadError=$0})
            if registration == nil && workspace.facePickMode == .combined && workspace.facial != nil {
                HStack {Text("Volto");Slider(value:$workspace.facialOpacity,in:0...1)
                    Text("IOS");Slider(value:$workspace.oralOpacity,in:0...1)
                    Text("Proposta");Slider(value:$workspace.proposalOpacity,in:0...1)}
                    .font(.caption)
            }
            if let loadError {Text(loadError).foregroundStyle(.orange).font(.caption)}
            if workspace.exam == nil {Text("Nessuna CBCT disponibile · solo mesh del caso").font(.caption).foregroundStyle(.secondary)}
        }.padding(8)
        .onAppear{load()}
        .onChange(of:workspace.store.value.volume?.id){_ in load()}
    }
    private func load() {
        displayVolume=nil;displayID=nil;loadError=nil;clipping=false;clipOffset=0
        guard let g=workspace.exam?.grid else{return}
        guard let device=MTLCreateSystemDefaultDevice() else{loadError="Metal non disponibile";return}
        let corners=g.boundsCornersMM
        guard corners.count==8 else{loadError="Limiti volume non validi";return}
        do {
            let texture=try g.makeDisplayTexture(device:device)
            displayVolume=SceneVolume(texture:texture,corner:corners[0],xCorner:corners[4],yCorner:corners[2],zCorner:corners[1],minimumSpacingMM:g.minimumSpacingMM)
            displayID=workspace.store.value.volume?.id
        } catch {loadError=error.localizedDescription}
    }
}

#else
@main struct ThreeDMedNextCLI {
    static func main() { print("3DMED Next: la UI nativa richiede macOS. Core e test sono multipiattaforma.") }
}
#endif
