import Foundation
import Core
#if os(macOS)
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Scene3D
import Metal
import Imaging

@MainActor final class Workspace: ObservableObject {
    @Published private(set) var store: CaseStore
    @Published var error: String?
    @Published var focusLPS: LPSPoint?
    @Published var selectedObject: UUID?
    @Published private(set) var loading = false
    private var images: [UUID:DICOMImporter.Result] = [:]
    var exam: DICOMImporter.Result? { store.value.volume.flatMap { images[$0.id] } }
    func newCase() { guard !loading else{return};store = try! CaseStore();images.removeAll();focusLPS=nil;selectedObject=nil }
    func importDICOM() {
        guard !loading,store.value.volume == nil else{return}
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
        do { store = try CaseStore(CaseJSON.load(from: url)); images.removeAll();focusLPS=nil;selectedObject=nil } catch { self.error = error.localizedDescription }
    }
    func save() {
        if store.value.volume != nil { let alert=NSAlert();alert.messageText="Salvataggio solo dei metadati";alert.informativeText="I voxel DICOM non vengono salvati in questa versione e non saranno disponibili alla riapertura.";alert.addButton(withTitle:"Continua");alert.addButton(withTitle:"Annulla");guard alert.runModal() == .alertFirstButtonReturn else{return} }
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
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("3DMED Next").font(.headline)
                Spacer(); Text("SOLO LOCALE · PROTOTIPO").font(.caption).foregroundStyle(.secondary)
            }.padding()
            Picker("Sezione", selection: $selection) { ForEach(WorkspaceTab.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).padding(.horizontal).padding(.bottom)
            Divider()
            HSplitView {
                VStack(spacing:0) {
                    if selection == .exam { ExamView(workspace:workspace).frame(minHeight:240);Divider() }
                    ScenePanel(workspace:workspace).frame(minHeight:220)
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
        case .teeth:
            Text("Denti: \(c.teeth.count) · Segmenti: \(c.segmentedStructures.count)")
            Text("Segmentazione e modifica: da implementare").foregroundStyle(.secondary)
        case .implants:
            ImplantPanel(workspace: workspace)
        case .mua:
            Text("MUA: \(c.muas.count) · Da rifare: \(c.muas.filter { $0.state == .needsRebuild }.count)")
            Text("Selezione da catalogo e ricostruzione MUA non ancora collegate al caso.").font(.caption).foregroundStyle(.secondary)
        case .bar:
            Text("Barre: \(c.bars.count) · Da rifare: \(c.bars.filter { $0.state == .needsRebuild }.count)")
            Text("Generazione barra non implementata.").font(.caption).foregroundStyle(.secondary)
        case .guide:
            Text("Dime: \(c.guides.count) · Da rifare: \(c.guides.filter { $0.state == .needsRebuild }.count)")
            Text("Generazione dima non implementata.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
@MainActor private struct ScenePanel: View {
    @ObservedObject var workspace:Workspace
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
            MetalViewport(volume:displayVolume,volumeID:displayID,items:SceneItem.items(in:workspace.store.value),opacity:opacity,threshold:threshold,clip:clip,preset:preset,presetRevision:revision,focus:$workspace.focusLPS,selected:$workspace.selectedObject,onError:{loadError=$0})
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
