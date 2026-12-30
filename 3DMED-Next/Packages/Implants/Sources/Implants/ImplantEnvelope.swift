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
}
