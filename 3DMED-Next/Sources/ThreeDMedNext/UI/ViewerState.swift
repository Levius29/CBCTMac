#if os(macOS)
import SwiftUI
import Core
import Imaging
import Implants

enum PaneID: Hashable {
    case axial, coronal, sagittal, volume, panorex, buccolingual, mesiodistal
    /// Sezioni trasversali dell'arcata: indice rispetto a quella centrale.
    case cross(Int)

    var title: String {
        switch self {
        case .axial: return "Assiale"
        case .coronal: return "Coronale"
        case .sagittal: return "Sagittale"
        case .volume: return "3D"
        case .panorex: return "Panoramica"
        case .buccolingual: return "Vestibolo-linguale"
        case .mesiodistal: return "Mesio-distale"
        case .cross: return "Sezione"
        }
    }
}

enum ViewerTool: String, CaseIterable, Identifiable {
    case navigate = "Cursore", pan = "Sposta", contrast = "Contrasto", distance = "Distanza",
         angle = "Angolo", arch = "Arcata", nerve = "Nervo", implant = "Impianto"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .navigate: return "scope"
        case .pan: return "hand.draw"
        case .contrast: return "circle.lefthalf.filled"
        case .distance: return "ruler"
        case .angle: return "angle"
        case .arch: return "point.topleft.down.curvedto.point.bottomright.up"
        case .nerve: return "scribble.variable"
        case .implant: return "screwdriver"
        }
    }
    var hint: String {
        switch self {
        case .navigate: return "Clic o trascina per muovere il cursore in tutte le viste"
        case .pan: return "Trascina per spostare l'immagine"
        case .contrast: return "Trascina: a destra più finestra, in alto più chiaro"
        case .distance: return "Due clic"
        case .angle: return "Tre clic, il secondo è il vertice"
        case .arch: return "Clic sull'assiale per i punti, trascina per correggerli"
        case .nerve: return "Clic lungo il canale, trascina un punto per correggerlo"
        case .implant: return "Clic per inserire, trascina il corpo o l'apice"
        }
    }
}

/// Misura di lettura: vive nella sessione, non entra nel caso.
struct ScreenMeasure: Identifiable {
    let id = UUID()
    let points: [LPSPoint]
    var isAngle: Bool { points.count == 3 }
    var text: String {
        if isAngle {
            return Measurements.angleDegrees(points[0], vertex: points[1], points[2]).map { String(format: "%.1f°", $0) } ?? "-"
        }
        return Measurements.distanceMM(points[0], points[1]).map { String(format: "%.1f mm", $0) } ?? "-"
    }
}

/// Stato di sola visualizzazione. I dati clinici restano in CaseStore.
@MainActor final class ViewerState: ObservableObject {
    /// Raggio del canale dentro la superficie salvata: ogni nervo tiene il suo.
    nonisolated static func radius(of nerve: Nerve) -> Double {
        guard let edge = nerve.geometry.mesh?.vertices.first, let start = nerve.points.first,
              let r = Measurements.distanceMM(edge, start), r > 0 else { return 1.4 }
        return r
    }

    @Published var tool: ViewerTool = .navigate { didSet { if tool != oldValue { draft = [] } } }
    @Published var windowCenter = 0.0
    @Published var windowWidth = 1.0
    @Published var zoom: [PaneID: Double] = [:]
    /// Spostamento in mm (destra, basso) per riquadro.
    @Published var pan: [PaneID: CGSize] = [:]
    @Published var maximized: PaneID?
    /// Punti di arcata, nervo o misura non ancora confermati.
    @Published var draft: [LPSPoint] = []
    /// Punti dell'arcata o del nervo durante il trascinamento di un punto esistente.
    @Published var editing: (id: UUID, points: [LPSPoint])?
    @Published var implantPreview: Implant?
    @Published var measures: [ScreenMeasure] = []
    @Published var slabMM = 8.0
    /// Contorni delle scansioni registrate sulle sezioni.
    @Published var showScanContours = true
    /// Distanza in mm tra le sezioni trasversali affiancate.
    @Published var crossSpacing = 2.0
    /// Diametro dei nervi che si tracciano da ora, in mm.
    @Published var nerveDiameter = 2.8
    @Published var sku = ""
    @Published var jaw: ImplantJaw = .mandible
    let catalog: ImplantCatalog?

    init() {
        let loaded = try? AppImplantCatalog.load()
        catalog = loaded
        sku = loaded?.entries.first(where: \.hasNominalEnvelope)?.sku ?? ""
    }

    func reset(for grid: VolumeGrid?) {
        zoom = [:]; pan = [:]; maximized = nil; draft = []; editing = nil; implantPreview = nil; measures = []
        tool = .navigate
        if let grid { autoContrast(grid) }
    }
    func autoContrast(_ grid: VolumeGrid) {
        let window = grid.suggestedWindow()
        windowCenter = window.center; windowWidth = window.width
    }
    func resetViews() { zoom = [:]; pan = [:] }
    func zoomBy(_ factor: Double, in pane: PaneID) {
        zoom[pane] = min(12, max(0.5, (zoom[pane] ?? 1) * factor))
    }
}
#endif
