import Foundation
import Core

/// Un caso salvato è una cartella: `caso.json`, le immagini e gli eventuali altri file.
/// Si scrive tutto a parte e si sostituisce alla fine, così un salvataggio fallito non rovina quello di prima.
public enum CaseFolder {
    public static let caseFile = "caso.json"

    public static func isCase(_ folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(caseFile).path)
    }

    /// `exam` sono le immagini in memoria; se mancano si conservano quelle già salvate in `destination`.
    public static func write(_ value: Case, exam: DICOMImporter.Result?, to destination: URL,
                             extras: (URL) throws -> Void = { _ in }) throws {
        let files = FileManager.default
        let replacing = files.fileExists(atPath: destination.path)
        guard !replacing || isCase(destination) else {
            throw ImagingError.invalid("Esiste già qualcosa con questo nome che non è un caso 3DMED: scegline un altro")
        }
        let staging = files.temporaryDirectory.appendingPathComponent("salvataggio-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }

        if let name = value.volume?.localAsset {
            let target = staging.appendingPathComponent(name)
            if let exam {
                try VolumeArchive.encode(exam).write(to: target)
            } else if replacing {
                let old = destination.appendingPathComponent(name)
                if files.fileExists(atPath: old.path) { try files.copyItem(at: old, to: target) }
            }
        }
        try extras(staging)
        try CaseJSON.save(value, to: staging.appendingPathComponent(caseFile))

        if replacing {
            // La versione precedente resta da parte finché la nuova non è al suo posto.
            let previous = destination.deletingLastPathComponent()
                .appendingPathComponent(".precedente-" + UUID().uuidString, isDirectory: true)
            let aside = (try? files.moveItem(at: destination, to: previous)) != nil ? previous : nil
            if let aside {
                do { try files.moveItem(at: staging, to: destination) }
                catch { try? files.moveItem(at: aside, to: destination); throw error }
                try? files.removeItem(at: aside)
            } else {
                // In sandbox non si può creare un fratello della cartella scelta: si sostituisce direttamente.
                _ = try files.replaceItemAt(destination, withItemAt: staging)
            }
        } else {
            try files.moveItem(at: staging, to: destination)
        }
    }

    /// Le immagini tornano con lo stesso `Volume` del caso: registrazioni e misure restano valide.
    public static func read(_ folder: URL) throws -> (value: Case, exam: DICOMImporter.Result?) {
        let value = try CaseJSON.load(from: folder.appendingPathComponent(caseFile))
        guard let name = value.volume?.localAsset else { return (value, nil) }
        let file = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: file.path) else { return (value, nil) }
        return (value, try VolumeArchive.decode(try Data(contentsOf: file, options: .mappedIfSafe)))
    }
}
