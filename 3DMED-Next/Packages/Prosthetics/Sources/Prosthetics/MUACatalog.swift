import Foundation

/// Local catalog, no network. Values are one explicit row per commercial REF.
public struct MUACatalog: Sendable {
    public let planning: MUAPlanning.Catalog
    public let sources: [String]
    public let pending: [String]
    private struct Payload: Decodable {
        let schemaVersion: Int
        let sources: [String]
        let pending: [String]
        let items: [MUAPlanning.CatalogItem]
    }
    public init(data: Data) throws {
        let p = try JSONDecoder().decode(Payload.self, from: data)
        guard p.schemaVersion == 1, !p.items.isEmpty, !p.sources.isEmpty,
              p.sources.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        else { throw MUAPlanning.Failure.invalidCatalog }
        planning = try .init(items: p.items)
        sources = p.sources
        pending = p.pending
    }
    public static func bundled() throws -> Self {
        guard let url = Bundle.module.url(forResource: "alpha_bio_mua_2026", withExtension: "json")
        else { throw MUAPlanning.Failure.invalidCatalog }
        return try Self(data: Data(contentsOf: url))
    }
}
