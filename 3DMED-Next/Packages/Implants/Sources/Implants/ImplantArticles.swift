import Foundation

/// Una serie di catalogo: dentro una linea, diametro e lunghezza bastano a trovare l'articolo.
public struct ImplantLine: Hashable, Sendable {
    public let manufacturer, family, connection: String
    public let surface: String?
    public init(manufacturer: String, family: String, connection: String, surface: String?) {
        self.manufacturer = manufacturer; self.family = family; self.connection = connection; self.surface = surface
    }
    public init(_ entry: ImplantCatalogEntry) {
        self.init(manufacturer: entry.manufacturer, family: entry.family, connection: entry.connection, surface: entry.surface)
    }
}

/// Scelta per linea, diametro e lunghezza fra gli articoli che si possono posare, cioè con quote esterne pubblicate.
/// Restituisce solo combinazioni esistenti, mai la «più vicina».
public enum ImplantArticles {
    private static func placeable(_ line: ImplantLine, _ catalog: ImplantCatalog) -> [ImplantCatalogEntry] {
        catalog.entries.filter { $0.hasNominalEnvelope && ImplantLine($0) == line }
    }
    public static func lines(in catalog: ImplantCatalog) -> [ImplantLine] {
        var seen = Set<ImplantLine>()
        return catalog.entries.filter(\.hasNominalEnvelope).map(ImplantLine.init).filter { seen.insert($0).inserted }
    }
    public static func diameters(of line: ImplantLine, in catalog: ImplantCatalog) -> [Double] {
        Set(placeable(line, catalog).map(\.diameter.mm)).sorted()
    }
    public static func lengths(of line: ImplantLine, diameterMM: Double, in catalog: ImplantCatalog) -> [Double] {
        Set(placeable(line, catalog).filter { $0.diameter.mm == diameterMM }.map(\.length.mm)).sorted()
    }
    /// Di solito uno; più d'uno se il produttore vende la stessa misura con REF diversi.
    public static func articles(of line: ImplantLine, diameterMM: Double, lengthMM: Double, in catalog: ImplantCatalog) -> [ImplantCatalogEntry] {
        placeable(line, catalog).filter { $0.diameter.mm == diameterMM && $0.length.mm == lengthMM }
    }
}
