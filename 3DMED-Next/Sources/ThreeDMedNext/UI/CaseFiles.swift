#if os(macOS)
import AppKit
import Core
import Imaging
import FaceScan
import UniformTypeIdentifiers

/// Salva e riapre il caso come cartella, con le immagini dentro: in sandbox basta sceglierla una volta.
extension Workspace {
    private var faceScans: [Scan] {
        store.value.scans.filter { $0.kind == .facial || $0.localAsset?.hasSuffix(".faceasset") == true }
    }

    private func confirm(_ title: String, _ detail: String, action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title; alert.informativeText = detail
        alert.addButton(withTitle: action); alert.addButton(withTitle: "Annulla")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func save() {
        guard !loading else { return }
        let value = store.value, result = exam
        if value.volume != nil, result == nil,
           !confirm("Le immagini non sono in memoria", "Si salva la pianificazione. Le immagini restano solo se erano già nella cartella.", action: "Salva") { return }
        var faces: [FaceAsset] = []
        do {
            for scan in faceScans {
                guard let asset = faceAssets[scan.id] else { throw CaseError.invalid("Asset facciale mancante") }
                try asset.validate(for: scan)
                faces.append(asset)
            }
        } catch { self.error = error.localizedDescription; return }

        let panel = NSSavePanel()
        panel.message = "Il caso viene salvato in una cartella, con le immagini e la pianificazione"
        let name = value.name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
        panel.nameFieldStringValue = (name.isEmpty ? "caso" : name) + ".3dmed"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        loading = true; saving = true; loadingStatus = "Salvo il caso…"
        let assets = faces
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try CaseFolder.write(value, exam: result, to: url) { folder in
                        for asset in assets { try FaceAssetStore.save(asset, to: folder) }
                    }
                }.value
                savedRevision = value
            } catch { self.error = "Il caso non è stato salvato. \(error.localizedDescription)" }
            loading = false; saving = false; loadingStatus = nil
        }
    }

    /// C'è qualcosa che andrebbe perso chiudendo il caso.
    var hasUnsavedChanges: Bool { store.canUndo && store.value != savedRevision }

    func open() {
        guard !loading else { return }
        if hasUnsavedChanges,
           !confirm("Chiudere il caso aperto?", "Quello che non hai salvato andrà perso.", action: "Apri un altro caso") { return }
        let panel = NSOpenPanel()
        panel.message = "Scegli la cartella del caso (.3dmed) o un vecchio file .json"
        panel.canChooseFiles = true; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json, .folder]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var isDirectory: ObjCBool = false
        _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        guard isDirectory.boolValue else { openPlanningFile(url); return }
        guard CaseFolder.isCase(url) else { error = "In questa cartella non c'è un caso 3DMED"; return }

        loading = true; saving = true; loadingStatus = "Apro il caso…"
        Task {
            do {
                let opened = try await Task.detached(priority: .userInitiated) { try CaseFolder.read(url) }.value
                var assets: [UUID: FaceAsset] = [:]
                for scan in opened.value.scans where scan.kind == .facial || scan.localAsset?.hasSuffix(".faceasset") == true {
                    assets[scan.id] = try FaceAssetStore.load(for: scan, from: url)
                }
                try install(opened.value, faces: assets, exam: opened.exam)
                savedRevision = opened.value
                if opened.value.volume != nil, opened.exam == nil {
                    error = "Il caso si è aperto senza le immagini: riapri la TAC con «Apri TAC»."
                }
            } catch { self.error = error.localizedDescription }
            loading = false; saving = false; loadingStatus = nil
        }
    }

    /// I casi salvati prima: solo la pianificazione, senza immagini.
    private func openPlanningFile(_ url: URL) {
        do {
            let candidate = try CaseJSON.load(from: url)
            var assets: [UUID: FaceAsset] = [:]
            let faces = candidate.scans.filter { $0.kind == .facial || $0.localAsset?.hasSuffix(".faceasset") == true }
            if !faces.isEmpty {
                let folder = NSOpenPanel()
                folder.canChooseFiles = false; folder.canChooseDirectories = true
                folder.directoryURL = url.deletingLastPathComponent(); folder.prompt = "Apri cartella degli asset"
                guard folder.runModal() == .OK, let dir = folder.url else { return }
                let scoped = dir.startAccessingSecurityScopedResource()
                defer { if scoped { dir.stopAccessingSecurityScopedResource() } }
                for scan in faces { assets[scan.id] = try FaceAssetStore.load(for: scan, from: dir) }
            }
            try install(candidate, faces: assets, exam: nil)
            savedRevision = candidate
        } catch { self.error = error.localizedDescription }
    }
}
#endif
