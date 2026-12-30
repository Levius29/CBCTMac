import Foundation

public enum ImplantError: Error, Equatable {
    case invalidCatalog, unknownSKU, missingGeometry, invalidPose, missingSelection
}

public struct SourcedMeasure: Codable, Equatable, Sendable {
    public let mm: Double
    public let source: String
    public init(mm: Double, source: String) { self.mm = mm; self.source = source }
    var valid: Bool { mm.isFinite && mm > 0 && !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

public struct CatalogEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { sku }
    public let sku: String
    public let manufacturer: String
    public let family: String
    public let diameter: SourcedMeasure
    public let length: SourcedMeasure
    public let platform: SourcedMeasure?
    public let apex: SourcedMeasure?
    // Quota del diametro nominale, se diverso dal diametro della piattaforma.
    public let bodyStation: SourcedMeasure?
    public init(sku: String, manufacturer: String, family: String, diameter: SourcedMeasure,
                length: SourcedMeasure, platform: SourcedMeasure?, apex: SourcedMeasure?,
                bodyStation: SourcedMeasure? = nil) {
        self.sku = sku; self.manufacturer = manufacturer; self.family = family
        self.diameter = diameter; self.length = length; self.platform = platform
        self.apex = apex; self.bodyStation = bodyStation
    }
    public var missingGeometry: [String] {
        var result: [String] = []
        if platform == nil { result.append("diametro piattaforma") }
        if apex == nil { result.append("diametro apicale") }
        if let platform, platform.mm != diameter.mm, bodyStation == nil {
            result.append("quota diametro nominale")
        }
        return result
    }
    var valid: Bool {
        guard ![sku,manufacturer,family].contains(where: {$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty}),
            diameter.valid, length.valid,
            [platform,apex,bodyStation].compactMap({$0}).allSatisfy({$0.valid}) else { return false }
        if let station = bodyStation, station.mm >= length.mm { return false }
        if let apex, apex.mm > diameter.mm { return false }
        if let platform, platform.mm > diameter.mm { return false }
        return true
    }
}

public struct ImplantCatalog: Sendable {
    public let entries: [CatalogEntry]
    public let pending: [String]
    private struct Payload: Decodable {
        let schemaVersion: Int
        let entries: [CatalogEntry]
        let pending: [String]
    }
    public init(entries: [CatalogEntry], pending: [String] = []) throws {
        guard entries.allSatisfy({$0.valid}),
            Set(entries.map(\.sku)).count == entries.count else { throw ImplantError.invalidCatalog }
        self.entries = entries; self.pending = pending
    }
    public init(data: Data) throws {
        let p = try JSONDecoder().decode(Payload.self, from: data)
        guard p.schemaVersion == 1 else { throw ImplantError.invalidCatalog }
        try self.init(entries: p.entries, pending: p.pending)
    }
    public static func bundled() throws -> Self {
        guard let url = Bundle.module.url(forResource: "catalog", withExtension: "json") else {
            throw ImplantError.invalidCatalog
        }
        return try Self(data: Data(contentsOf: url))
    }
    public func entry(_ sku: String) throws -> CatalogEntry {
        guard let row = entries.first(where: {$0.sku == sku}) else { throw ImplantError.unknownSKU }
        return row
    }
    public func alternatives(to sku: String) throws -> [CatalogEntry] {
        let row = try entry(sku)
        return entries.filter {$0.manufacturer == row.manufacturer && $0.family == row.family}
    }
}
