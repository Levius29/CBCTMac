import Foundation
import Core
#if os(macOS)
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Scene3D
import Imaging

@MainActor final class Workspace: ObservableObject {
    @Published private(set) var store: CaseStore
    @Published var error: String?
    @Published private(set) var loading = false
    private var images: [UUID:DICOMImporter.Result] = [:]
    var exam: DICOMImporter.Result? { store.value.volume.flatMap { images[$0.id] } }
    func newCase() { guard !loading else{return};store = try! CaseStore();images.removeAll() }
    func importDICOM() {
        guard !loading,store.value.volume == nil else{return}
        let panel=NSOpenPanel();panel.canChooseFiles=true;panel.canChooseDirectories=false;panel.allowsMultipleSelection=true
        guard panel.runModal() == .OK else{return};let urls=panel.urls;loading=true
        Task { do {
            let result=try await Task.detached(priority:.userInitiated){try DICOMImporter.load(files:urls)}.value
            let volume=Volume(name:"CBCT (sessione)");images[volume.id]=result
            do {try store.edit { $0.volume=volume }}catch{images.removeValue(forKey:volume.id);throw error}
        } catch {self.error=error.localizedDescription};loading=false }
    }
    func setArch(_ points:[LPSPoint]) {
        do { let old=store.value.archCurves.first; let curve=ArchCurve(geometry:old.map{Object3D(id:$0.id)} ?? .init(),points:points); _=try PreparedArch(curve);try store.edit{$0.archCurves=[curve]} }catch{self.error=error.localizedDescription}
    }
    init() { store = try! CaseStore() } // The empty case is a validated invariant.
    func edit(_ change: (inout Case) throws -> Void) { do { try store.edit(change) } catch { self.error = error.localizedDescription } }
    func undo() { if !loading {store.undo()} }
    func redo() { if !loading {store.redo()} }
    func open() {
        guard !loading else{return}
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { store = try CaseStore(CaseJSON.load(from: url)); images.removeAll() } catch { self.error = error.localizedDescription }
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
                if selection == .exam { ExamView(workspace:workspace).frame(minWidth:480) } else { ZStack {
                    MetalViewport()
                    VStack(spacing: 8) { Image(systemName: "cube.transparent").font(.largeTitle); Text("Viewport Metal"); Text("Rendering CBCT non ancora implementato").font(.caption) }.foregroundStyle(.white.opacity(0.7))
                }.frame(minWidth: 480) }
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
            Text("Impianti: \(c.implants.count)")
            Text("Pianificazione clinica: da implementare").foregroundStyle(.secondary)
        case .mua:
            Text("MUA: \(c.muas.count) · Da rifare: \(c.muas.filter { $0.state == .needsRebuild }.count)")
        case .bar:
            Text("Barre: \(c.bars.count) · Da rifare: \(c.bars.filter { $0.state == .needsRebuild }.count)")
        case .guide:
            Text("Dime: \(c.guides.count) · Da rifare: \(c.guides.filter { $0.state == .needsRebuild }.count)")
        }
    }
}
#else
@main struct ThreeDMedNextCLI {
    static func main() { print("3DMED Next: la UI nativa richiede macOS. Core e test sono multipiattaforma.") }
}
#endif
