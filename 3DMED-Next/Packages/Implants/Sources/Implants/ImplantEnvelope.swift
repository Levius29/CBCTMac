import Foundation
import Core

public enum ImplantEnvelopeStatus: Equatable, Sendable {
    /// Mesh, diametro e lunghezza salvati coincidono con il catalogo in uso.
    case current
    /// Stesso articolo, ma le quote di catalogo sono cambiate dopo il salvataggio.
    case outdated
    /// Articolo assente, sconosciuto o senza quote esterne pubblicate.
    case unknownArticle
}

extension ImplantPlanning {
    public static func envelopeStatus(of implant: Implant, catalog: ImplantCatalog) -> ImplantEnvelopeStatus {
        guard let sku = implant.catalogSKU, let row = try? catalog.entry(sku: sku),
              let expected = try? nominalMesh(row) else { return .unknownArticle }
        let same = row.diameter.mm == implant.diameterMM && row.length.mm == implant.lengthMM && implant.geometry.mesh == expected
        return same ? .current : .outdated
    }
    /// Scarto massimo fra il cerchio nominale e il poligono inscritto che lo rappresenta.
    static func facetingBoundMM(_ diameter: Double) -> Double {
        diameter / 2 * (1 - cos(Double.pi / Double(sides)))
    }

    /// Cambia articolo tenendo identità, posizione, asse e rotazione dell'impianto. La piattaforma resta ferma.
    /// Produttore o connessione diversi richiedono un consenso esplicito, perché i MUA vanno riscelti.
    public static func replaceArticle(_ id: UUID, with sku: String, allowConnectionChange: Bool = false,
                                      catalog: ImplantCatalog, store: inout CaseStore) throws {
        guard let current = store.value.implants.first(where: { $0.id == id }) else { throw ImplantPlanningError.missingImplant }
        let row = try catalog.nominalEnvelopeEntry(sku: sku)
        if !allowConnectionChange {
            let old = current.catalogSKU.flatMap { try? catalog.entry(sku: $0) }
            guard let old, old.manufacturer == row.manufacturer, old.connection == row.connection else {
                throw ImplantPlanningError.connectionChangeNotConfirmed
            }
        }
        let mesh = try nominalMesh(row)
        try store.edit { c in
            guard let i = c.implants.firstIndex(where: { $0.id == id }) else { throw ImplantPlanningError.missingImplant }
            c.implants[i].geometry.mesh = mesh
            c.implants[i].diameterMM = row.diameter.mm
            c.implants[i].lengthMM = row.length.mm
            c.implants[i].catalogSKU = sku
        }
    }
    /// Riporta mesh e quote di un impianto salvato a quelle del catalogo in uso.
    public static func rebuildEnvelope(_ id: UUID, catalog: ImplantCatalog, store: inout CaseStore) throws {
        guard let sku = store.value.implants.first(where: { $0.id == id })?.catalogSKU else {
            throw ImplantPlanningError.unknownCatalogIdentity
        }
        try replaceArticle(id, with: sku, catalog: catalog, store: &store)
    }
}

/// Oggetti che una modifica agli impianti rende da rifare, seguendo impianto → MUA → barra e impianto → dima.
/// Lo stato lo aggiorna CaseStore; questo serve a dirlo prima di confermare.
public struct ImplantDependents: Equatable, Sendable {
    public let muaIDs, barIDs, guideIDs: [UUID]
    public var isEmpty: Bool { muaIDs.isEmpty && barIDs.isEmpty && guideIDs.isEmpty }

    public init(of implantIDs: Set<UUID>, in c: Case) {
        let muas = c.muas.filter { implantIDs.contains($0.implantID) }.map(\.id)
        muaIDs = muas
        barIDs = c.bars.filter { !Set($0.muaIDs).isDisjoint(with: muas) }.map(\.id)
        guideIDs = c.guides.filter { !implantIDs.isDisjoint(with: $0.implantIDs) }.map(\.id)
    }
}
