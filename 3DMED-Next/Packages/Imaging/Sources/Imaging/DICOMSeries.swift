import Foundation
import Core
import DICOMCore

/// Una serie trovata nella cartella scelta, da mostrare nell'elenco. Senza dati del paziente.
public struct DICOMSeriesChoice: Sendable, Identifiable {
    public let id: String
    public let title: String
    public let detail: String
    public let sliceCount: Int
    let series: ScannedSeries
}

/// Apertura come nella 3DMED di prima: cartella, file singolo o DICOMDIR, anche compressi.
public extension DICOMImporter {
    /// Serie apribili trovate in `url`, la più grande per prima.
    static func scan(at url: URL, progress: (@Sendable (Int, Int) -> Void)? = nil) throws -> [DICOMSeriesChoice] {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw ImagingError.invalid("File o cartella non trovati")
        }
        let isIndex = !isDirectory.boolValue && url.lastPathComponent.uppercased() == "DICOMDIR"
        var found = try imageSeries(isIndex ? url.deletingLastPathComponent() : url, progress: progress)
        // Un file preso da una serie a fette separate: si apre l'intera serie della sua cartella.
        if !isDirectory.boolValue, !isIndex, found.count == 1, found[0].sliceCount == 1 {
            let wanted = found[0].seriesInstanceUID
            found = try imageSeries(url.deletingLastPathComponent(), progress: progress)
                .filter { $0.seriesInstanceUID == wanted }
        }
        let choices = found.filter { $0.sliceCount >= 2 }
            .sorted { ($0.sliceCount, $1.seriesNumber ?? 0) > ($1.sliceCount, $0.seriesNumber ?? 0) }
            .map { s in
                var parts = ["\(s.sliceCount) fette"]
                if let r = s.rows, let c = s.columns { parts.append("\(c) × \(r)") }
                if let p = s.pixelSpacingMM { parts.append(String(format: "%.2f mm", p.columnMM)) }
                return DICOMSeriesChoice(id: s.seriesInstanceUID,
                    title: s.description ?? "Serie \(s.seriesNumber.map(String.init) ?? "senza nome")",
                    detail: parts.joined(separator: " · "), sliceCount: s.sliceCount, series: s)
            }
        guard !choices.isEmpty else {
            throw ImagingError.unsupported("Nessuna serie DICOM con almeno due fette in questa posizione")
        }
        return choices
    }

    static func load(_ choice: DICOMSeriesChoice, progress: (@Sendable (Int, Int) -> Void)? = nil) throws -> Result {
        let built = try VolumeBuilder.build(series: choice.series) { p in
            progress?(p.completedSlices, p.totalSlices)
        }
        // Next non ricostruisce fette che mancano: meglio fermarsi che inventare anatomia.
        guard built.unreadableSlices == 0 else {
            throw ImagingError.invalid("\(built.unreadableSlices) immagini della serie non si leggono. Importazione bloccata.")
        }
        // Le fette mancanti vanno dette per prime: la spaziatura irregolare ne è la conseguenza.
        let severe = built.geometryIssues.filter(\.isSevere).sorted { a, _ in
            if case .missingSlices = a { return true } else { return false }
        }
        for issue in severe {
            if case .missingSlices(let count, _) = issue {
                let present = built.volume.geometry.sliceCount - count
                throw ImagingError.missingSlices(expected: present + count, found: present)
            }
            throw ImagingError.invalid(issue.localizedDescription)
        }
        let v = built.volume, g = v.geometry
        func lps(_ p: Vec3) -> LPSPoint { .init(p.x, p.y, p.z) }
        let grid = try VolumeGrid(width: g.columnCount, height: g.rowCount, depth: g.sliceCount,
            spacing: .init(g.columnSpacingMM, g.rowSpacingMM, g.sliceSpacingMM), origin: lps(g.originMM),
            u: lps(g.orientation.columnDirection), v: lps(g.orientation.rowDirection),
            raw: v.samples, slope: v.rescaleSlope, intercept: v.rescaleIntercept)
        var warnings = built.warnings
        warnings += built.geometryIssues.filter { !$0.isSevere }.map(\.localizedDescription)
        let first = choice.series.instances.first?.url
        let photometric = first.flatMap { try? DICOMParser.parse(url: $0, depth: .metadataOnly) }?
            .dataset.string(DICOMTags.photometricInterpretation)
        return Result(grid: grid, warnings: warnings,
                      monochromeInverted: photometric?.trimmingCharacters(in: .whitespaces) == "MONOCHROME1")
    }

    private static func imageSeries(_ url: URL, progress: (@Sendable (Int, Int) -> Void)?) throws -> [ScannedSeries] {
        try DICOMScanner.scan(directory: url, progress: progress).patients
            .flatMap(\.studies).flatMap(\.series).filter(\.isImageSeries)
    }
}
