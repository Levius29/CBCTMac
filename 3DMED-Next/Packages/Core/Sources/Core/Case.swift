import Foundation

public enum CaseError: Error, Equatable, LocalizedError {
    case unsupportedVersion(Int), invalid(String), exportBlocked(UUID)
    public var errorDescription: String? {
        switch self { case .unsupportedVersion(let v): return "Schema non supportato: \(v)"; case .invalid(let s): return s; case .exportBlocked: return "Esportazione bloccata: oggetto non valido o da rifare." }
    }
}
public struct Case: Codable, Equatable, Identifiable, Sendable {
    public static let currentVersion = 1
    public let id: UUID
    public let schemaVersion: Int
    public var name: String
    public var volume: Volume?
    public var archCurves: [ArchCurve] = []
    public var nerves: [Nerve] = []
    public var teeth: [Tooth] = []
    public var implants: [Implant] = []
    public var muas: [MUA] = []
    public var bars: [Bar] = []
    public var scans: [Scan] = []
    public var faceAlignment: FaceAlignment?
    public var segmentedStructures: [SegmentedStructure] = []
    public var guides: [Guide] = []
    public init(id: UUID = UUID(), name: String = "Nuovo caso") { self.id=id; self.name=name; self.schemaVersion=Self.currentVersion }
    public func validate() throws {
        guard schemaVersion == Self.currentVersion else { throw CaseError.unsupportedVersion(schemaVersion) }
        var objects = [Object3D]()
        if let volume { objects.append(volume.geometry); guard volume.geometry.transform == .identity else { throw CaseError.invalid("Il volume è il riferimento LPS e deve avere trasformazione identità") } }
        objects += archCurves.map(\.geometry); objects += nerves.map(\.geometry); objects += teeth.map(\.geometry); objects += implants.map(\.geometry); objects += muas.map(\.geometry); objects += bars.map(\.geometry); objects += scans.map(\.geometry); objects += segmentedStructures.map(\.geometry); objects += guides.map(\.geometry)
        guard Set(objects.map(\.id)).count == objects.count else { throw CaseError.invalid("ID duplicato") }
        guard objects.allSatisfy({ $0.transform.isValid && ($0.mesh?.isValid ?? true) }) else { throw CaseError.invalid("Geometria non valida") }
        guard (archCurves.flatMap(\.points)+nerves.flatMap(\.points)).allSatisfy(\.isFinite) else { throw CaseError.invalid("Punti non finiti") }
        guard implants.allSatisfy({ $0.diameterMM.isFinite && $0.lengthMM.isFinite && $0.diameterMM > 0 && $0.lengthMM > 0 }) else { throw CaseError.invalid("Dimensioni impianto non valide") }
        // Asset references are relative filenames, never absolute paths or URLs.
        for path in [volume?.localAsset].compactMap({$0}) + scans.compactMap(\.localAsset) {
            guard !path.isEmpty, path != ".", path != "..", !path.contains("/"), !path.contains("\\"), !path.contains(":"), !path.contains("\0") else { throw CaseError.invalid("Riferimento asset non locale") }
        }
        if let a=faceAlignment {
            guard volume?.id == a.volumeID, a.faceID != a.intraoralID,
                  scans.contains(where: { $0.id == a.faceID && $0.kind == .facial && $0.geometry.mesh?.triangles.isEmpty == false }),
                  scans.contains(where: { $0.id == a.intraoralID && $0.kind == .intraoral && $0.geometry.mesh?.triangles.isEmpty == false }),
                  [a.oralRMSMM,a.faceRMSMM].allSatisfy({ $0.isFinite && $0 >= 0 }) else {
                throw CaseError.invalid("Registrazione facciale non valida")
            }
        }
        let implantsByID = Set(implants.map(\.id)); let validMUAs = Set(muas.filter { $0.state == .current }.map(\.id))
        for m in muas where m.state == .current { guard implantsByID.contains(m.implantID) else { throw CaseError.invalid("MUA senza impianto") } }
        for b in bars { guard Set(b.muaIDs).count == b.muaIDs.count else { throw CaseError.invalid("MUA duplicato nella barra") }; if b.state == .current { guard !b.muaIDs.isEmpty, Set(b.muaIDs).isSubset(of: validMUAs) else { throw CaseError.invalid("Barra con MUA non validi") } } }
        for g in guides { guard Set(g.implantIDs).count == g.implantIDs.count else { throw CaseError.invalid("Impianto duplicato nella dima") }; if g.state == .current { guard !g.implantIDs.isEmpty, Set(g.implantIDs).isSubset(of: implantsByID) else { throw CaseError.invalid("Dima senza impianti validi") } } }
    }
    /// Central export gate. No exporter may bypass it.
    func exportMesh(for id: UUID) throws -> Mesh {
        try validate()
        let scanCandidates: [(Object3D, Bool)] = scans.map { scan in
            let ready: Bool
            switch scan.kind {
            case nil: ready=true
            case .facial: ready=faceAlignment?.faceID == scan.id
            case .intraoral: ready=faceAlignment?.intraoralID == scan.id
            case .dentalProposal:
                ready=faceAlignment != nil && faceAlignment?.intraoralID == scan.referenceScanID &&
                    scans.contains { $0.id == scan.referenceScanID && $0.geometry.transform == scan.geometry.transform }
            }
            return (scan.geometry,ready)
        }
        let candidates: [(Object3D, Bool)] = implants.map { ($0.geometry, true) } + muas.map { ($0.geometry, $0.state == .current) } + bars.map { ($0.geometry, $0.state == .current) } + guides.map { ($0.geometry, $0.state == .current) } + teeth.map { ($0.geometry, true) } + segmentedStructures.map { ($0.geometry, true) } + scanCandidates + nerves.map { ($0.geometry, true) } + archCurves.map { ($0.geometry, true) }
        guard let (object, ready) = candidates.first(where: { $0.0.id == id }), ready, let mesh = object.mesh, !mesh.triangles.isEmpty else { throw CaseError.exportBlocked(id) }
        return Mesh(vertices: mesh.vertices.map { object.transform.applying(to: $0) }, triangles: mesh.triangles)
    }
}
public enum CaseJSON {
    private struct Header: Decodable { let schemaVersion: Int }
    public static func encode(_ value: Case) throws -> Data {
        try value.validate(); let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; return try encoder.encode(value)
    }
    public static func decode(_ data: Data) throws -> Case {
        let decoder = JSONDecoder(); let version = try decoder.decode(Header.self, from: data).schemaVersion
        guard version == Case.currentVersion else { throw CaseError.unsupportedVersion(version) }
        let result = try decoder.decode(Case.self, from: data); try result.validate(); return result
    }
    public static func save(_ value: Case, to url: URL) throws { guard url.isFileURL else { throw CaseError.invalid("Solo file locali") }; try encode(value).write(to: url, options: .atomic) }
    public static func load(from url: URL) throws -> Case { guard url.isFileURL else { throw CaseError.invalid("Solo file locali") }; return try decode(Data(contentsOf: url)) }
}
