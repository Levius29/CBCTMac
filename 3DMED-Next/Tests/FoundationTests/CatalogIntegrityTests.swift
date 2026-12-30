import Foundation
import XCTest
import Core
import Implants
import Prosthetics

/// I cataloghi nel bundle sono trascrizioni di Dati/impianti_mua.json: qui si confrontano riga per riga.
final class CatalogIntegrityTests: XCTestCase {
    private struct Source: Decodable {
        struct Row: Decodable {
            let codice: String, codice_neoporos: String?, linea: String, connessione: String
            let diametro_nominale_mm: Diameter, lunghezza_nominale_mm: Double
            let diametro_testa_A_mm: Double?, diametro_apice_B_mm: Double?, diametro_punta_C_mm: Double?
        }
        struct Abutment: Decodable {
            let codice: String, connessione: String
            let piattaforma_mm: Double, angolo_gradi: Double, altezza_gengivale_mm: Double
            let altezza_totale_mm: Double?, altezza_lato_lungo_mm: Double?
        }
        /// Il catalogo scrive anche «3.7N»: la lettera è una denominazione, non una quota.
        struct Diameter: Decodable {
            let mm: Double
            init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                if let n = try? c.decode(Double.self) { mm = n; return }
                let text = try c.decode(String.self)
                guard text.hasSuffix("N"), let n = Double(text.dropLast()) else {
                    throw DecodingError.dataCorruptedError(in: c, debugDescription: "Diametro non riconosciuto: \(text)")
                }
                mm = n
            }
        }
        let impianti: [Row], mua: [Abutment]
    }
    private let connections = ["AB-CS": "CS", "AB-CHC": "CHC", "AB-IH": "IH", "ND-GM": "GM", "ND-NGM": "NGM"]

    private func source() throws -> Source {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(Source.self, from: Data(contentsOf: root.appendingPathComponent("Dati/impianti_mua.json")))
    }
    private func resolver(_ catalog: ImplantCatalog) -> CoreMUAAdapter.ResolveIdentity {
        { sku in
            let row = try catalog.entry(sku: sku)
            return .init(sku: row.sku, manufacturer: row.manufacturer, family: row.family,
                         connection: row.connection, diameterMM: row.diameter.mm, lengthMM: row.length.mm)
        }
    }

    func testImplantCatalogMatchesSource() throws {
        let catalog = try ImplantCatalog.bundled()
        let byReference = Dictionary(uniqueKeysWithValues: catalog.entries.map { ($0.reference, $0) })
        var codes = Set<String>()
        for row in try source().impianti {
            for code in [row.codice, row.codice_neoporos].compactMap({ $0 }) {
                XCTAssertTrue(codes.insert(code).inserted, "REF ripetuta nella fonte: \(code)")
                let entry = try XCTUnwrap(byReference[code], code)
                XCTAssertEqual(entry.family, row.linea, code)
                XCTAssertEqual(entry.connection, connections[row.connessione], code)
                XCTAssertEqual(entry.diameter.mm, row.diametro_nominale_mm.mm, code)
                XCTAssertEqual(entry.length.mm, row.lunghezza_nominale_mm, code)
                XCTAssertEqual(entry.dimensions["A"]?.mm, row.diametro_testa_A_mm, code)
                XCTAssertEqual(entry.dimensions["B"]?.mm, row.diametro_apice_B_mm, code)
                XCTAssertEqual(entry.dimensions["C"]?.mm, row.diametro_punta_C_mm, code)
            }
        }
        XCTAssertEqual(codes, Set(byReference.keys), "Il catalogo non deve contenere REF estranee alla fonte")
    }

    func testMUACatalogMatchesSource() throws {
        let items = try MUACatalog.bundled().planning.items
        let rows = try source().mua
        XCTAssertEqual(items.count, rows.count)
        for row in rows {
            let matches = items.filter { $0.id.hasSuffix("-MUA-" + row.codice) }
            XCTAssertEqual(matches.count, 1, row.codice)
            let item = try XCTUnwrap(matches.first, row.codice)
            XCTAssertEqual(item.connection.interface, connections[row.connessione], row.codice)
            XCTAssertEqual(item.diameterMM, row.piattaforma_mm, row.codice)
            XCTAssertEqual(item.angleDegrees, row.angolo_gradi, row.codice)
            XCTAssertEqual(item.cuffHeightMM, row.altezza_gengivale_mm, row.codice)
            XCTAssertEqual(item.totalHeightMM, row.altezza_totale_mm, row.codice)
            XCTAssertEqual(item.longSideHeightMM, row.altezza_lato_lungo_mm, row.codice)
        }
    }

    /// Ogni impianto inseribile nell'app deve avere MUA, e solo della propria connessione.
    func testInsertableImplantsGetOnlyTheirOwnConnection() throws {
        let catalog = try ImplantCatalog.bundled()
        let mua = try MUACatalog.bundled().planning
        for entry in catalog.entries where entry.hasNominalEnvelope {
            var store = try CaseStore()
            let id = try ImplantPlanning.add(sku: entry.sku, pose: .identity, catalog: catalog, store: &store)
            let items = try CoreMUAAdapter.compatibleItems(for: id, in: store.value, catalog: mua, resolve: resolver(catalog))
            XCTAssertFalse(items.isEmpty, entry.sku)
            XCTAssertTrue(items.allSatisfy { $0.connection.interface == entry.connection && $0.connection.manufacturer == "Alpha-Bio" }, entry.sku)
        }
    }

    /// Una linea nuova nel catalogo va aggiunta all'adapter, oppure esclusa qui di proposito.
    func testEveryCatalogLineIsKnownToTheMUAAdapter() throws {
        let catalog = try ImplantCatalog.bundled()
        var rejected = Set<String>()
        for entry in catalog.entries {
            let implant = Implant(diameterMM: entry.diameter.mm, lengthMM: entry.length.mm, catalogSKU: entry.sku)
            do { _ = try CoreMUAAdapter.pose(of: implant, resolve: resolver(catalog)) }
            catch CoreMUAAdapter.Failure.unsupportedConnection { rejected.insert(entry.family) }
        }
        XCTAssertEqual(rejected, ["Helix GM Narrow"])
    }
}
