#if os(macOS)
import AppKit
import Imaging

/// Apertura TAC come nella 3DMED di prima: si sceglie una cartella, un file o il DICOMDIR.
extension Workspace {
    func importDICOM() {
        guard !loading, exam == nil else { return }
        let panel = NSOpenPanel()
        panel.message = "Scegli la cartella della TAC, un file DICOM o il DICOMDIR"
        panel.prompt = "Apri TAC"
        panel.canChooseFiles = true; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let ticket = UUID()
        importTicket = ticket; loading = true; loadingStatus = "Cerco le serie…"
        Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let report = progressReport("Cerco le serie", ticket: ticket)
                let choices = try await Task.detached(priority: .userInitiated) {
                    try DICOMImporter.scan(at: url, progress: report)
                }.value
                guard importTicket == ticket else { return }
                guard let choice = choices.count == 1 ? choices[0] : Self.pickSeries(choices) else { endImport(ticket); return }
                let reading = progressReport("Leggo le immagini", ticket: ticket)
                let result = try await Task.detached(priority: .userInitiated) {
                    try DICOMImporter.load(choice, progress: reading)
                }.value
                guard importTicket == ticket else { return }
                endImport(ticket)
                adopt(result)
            } catch {
                guard importTicket == ticket else { return }
                endImport(ticket)
                self.error = error.localizedDescription
            }
        }
    }

    /// La lettura in corso finisce da sé, ma il suo risultato viene scartato.
    func cancelImport() {
        importTicket = UUID(); loading = false; loadingStatus = nil
    }

    private func endImport(_ ticket: UUID) {
        guard importTicket == ticket else { return }
        loading = false; loadingStatus = nil
    }

    private func progressReport(_ title: String, ticket: UUID) -> @Sendable (Int, Int) -> Void {
        { [weak self] done, total in
            Task { @MainActor in
                guard let self, self.importTicket == ticket else { return }
                self.loadingStatus = "\(title): \(done) di \(total)"
            }
        }
    }

    private static func pickSeries(_ choices: [DICOMSeriesChoice]) -> DICOMSeriesChoice? {
        let alert = NSAlert()
        alert.messageText = "Scegli la serie da aprire"
        alert.informativeText = "La prima è quella con più fette."
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 420, height: 26))
        // Voci aggiunte una a una: due serie con lo stesso nome devono restare distinte.
        for choice in choices {
            popup.menu?.addItem(NSMenuItem(title: "\(choice.title) — \(choice.detail)", action: nil, keyEquivalent: ""))
        }
        alert.accessoryView = popup
        alert.addButton(withTitle: "Apri"); alert.addButton(withTitle: "Annulla")
        guard alert.runModal() == .alertFirstButtonReturn, choices.indices.contains(popup.indexOfSelectedItem) else { return nil }
        return choices[popup.indexOfSelectedItem]
    }

    /// Un caso nuovo butta via quello aperto: prima si chiede.
    func requestNewCase() {
        guard !loading else { return }
        if hasUnsavedChanges {
            let alert = NSAlert()
            alert.messageText = "Chiudere il caso aperto?"
            alert.informativeText = "Quello che non hai salvato andrà perso."
            alert.addButton(withTitle: "Nuovo caso"); alert.addButton(withTitle: "Annulla")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        newCase()
    }
}
#endif
