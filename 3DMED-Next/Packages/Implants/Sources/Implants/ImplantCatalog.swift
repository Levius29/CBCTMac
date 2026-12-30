import Foundation

public enum ImplantCatalogError: Error, Equatable, Sendable {
    case invalidCatalog
    case unknownSKU
    case incompleteGeometry
}

public struct CatalogMeasure: Codable, Equatable, Sendable {
    public let mm: Double
    public let source: String
    fileprivate var valid: Bool {
        mm.isFinite && mm > 0 && !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct CatalogConnectionGeometry: Codable, Equatable, Sendable {
    public let diameterMM, hexagonMM, coneAngleDegrees, depthMM: Double?
    public let indexPositions: Int?
    public let indexStatus, angleNote: String?
    public let source: String
}

public struct ImplantCatalogEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { sku }
    public let sku: String
    public let reference: String
    public let manufacturer: String
    public let family: String
    public let connection: String
    public let surface: String?
    public let diameter: CatalogMeasure
    public let length: CatalogMeasure
    public let coronalOuterDiameter: CatalogMeasure?
    public let apicalOuterDiameter: CatalogMeasure?
    public let dimensions: [String: CatalogMeasure]
    public let connectionGeometry: CatalogConnectionGeometry?
    public let source: String
    public let geometryNote: String

    // Solo involucro nominale semplificato, non CAD né diametro effettivo della punta.
    public var hasNominalEnvelope: Bool {
        coronalOuterDiameter != nil && apicalOuterDiameter != nil
    }
    public var missingGeometry: [String] {
        var fields: [String] = []
        if coronalOuterDiameter == nil { fields.append("diametro esterno coronale") }
        if apicalOuterDiameter == nil { fields.append("diametro esterno apicale") }
        return fields
    }
    fileprivate var valid: Bool {
        let strings = [sku, reference, manufacturer, family, connection, source, geometryNote]
        guard strings.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              diameter.valid, length.valid, dimensions.values.allSatisfy({ $0.valid }),
              [coronalOuterDiameter, apicalOuterDiameter].compactMap({ $0 }).allSatisfy({ $0.valid })
        else { return false }
        // The published coronal diameter can exceed the nominal diameter (e.g. DFI/Spiral).
        // Do not clamp a documented dimension to the nominal article label.
        if let coronalOuterDiameter, let apicalOuterDiameter,
           apicalOuterDiameter.mm > coronalOuterDiameter.mm { return false }
        return true
    }
}

public struct ImplantCatalog: Sendable {
    public let entries: [ImplantCatalogEntry]
    public let sources: [String]
    public let pending: [String]

    private struct Payload: Decodable {
        let schemaVersion: Int
        let entries: [ImplantCatalogEntry]
        let sources: [String]
        let pending: [String]
    }
    public init(data: Data) throws {
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard payload.schemaVersion == 1, !payload.entries.isEmpty,
              !payload.sources.isEmpty,
              payload.entries.allSatisfy({ $0.valid }),
              Set(payload.entries.map(\.sku)).count == payload.entries.count
        else { throw ImplantCatalogError.invalidCatalog }
        entries = payload.entries
        sources = payload.sources
        pending = payload.pending
    }
    public static func bundled() throws -> Self {
        guard let url = Bundle.module.url(forResource: "catalog", withExtension: "json")
        else { throw ImplantCatalogError.invalidCatalog }
        return try Self(data: Data(contentsOf: url))
    }
    public func entry(sku: String) throws -> ImplantCatalogEntry {
        guard let entry = entries.first(where: { $0.sku == sku })
        else { throw ImplantCatalogError.unknownSKU }
        return entry
    }
    public func matching(manufacturer: String, family: String, connection: String,
                         diameterMM: Double? = nil, lengthMM: Double? = nil,
                         surface: String? = nil) -> [ImplantCatalogEntry] {
        entries.filter {
            $0.manufacturer == manufacturer && $0.family == family &&
            $0.connection == connection &&
            (diameterMM == nil || $0.diameter.mm == diameterMM) &&
            (lengthMM == nil || $0.length.mm == lengthMM) &&
            (surface == nil || $0.surface == surface)
        }
    }
    // Non inventa un prodotto cartesiano; mantiene famiglia, connessione e trattamento.
    public func alternatives(to sku: String) throws -> [ImplantCatalogEntry] {
        let original = try entry(sku: sku)
        return matching(manufacturer: original.manufacturer, family: original.family,
                        connection: original.connection).filter { $0.surface == original.surface }
    }
    public func nominalEnvelopeEntry(sku: String) throws -> ImplantCatalogEntry {
        let row = try entry(sku: sku)
        guard row.hasNominalEnvelope else { throw ImplantCatalogError.incompleteGeometry }
        return row
    }
}
