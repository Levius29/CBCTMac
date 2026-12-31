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
    /// Confirmed general registrations, at most one per scan; nil in cases that never had one.
    public var scanRegistrations: [ScanRegistration]?
    public var segmentedStructures: [SegmentedStructure] = []
    public var guides: [Guide] = []
    /// Misure prese sulle sezioni; nil nei casi che non ne hanno mai avute.
    public var measures: [CaseMeasure]?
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
        let readings = measures ?? []
        guard Set(readings.map(\.id)).count == readings.count,
              readings.allSatisfy({ (2...3).contains($0.points.count) && $0.points.allSatisfy(\.isFinite) }) else {
            throw CaseError.invalid("Misura non valida")
        }
        try validateRegistrations()
        let implantsByID = Set(implants.map(\.id)); let validMUAs = Set(muas.filter { $0.state == .current }.map(\.id))
        for m in muas where m.state == .current { guard implantsByID.contains(m.implantID) else { throw CaseError.invalid("MUA senza impianto") } }
        for b in bars { guard Set(b.muaIDs).count == b.muaIDs.count else { throw CaseError.invalid("MUA duplicato nella barra") }; if b.state == .current { guard !b.muaIDs.isEmpty, Set(b.muaIDs).isSubset(of: validMUAs) else { throw CaseError.invalid("Barra con MUA non validi") } } }
        for g in guides { guard Set(g.implantIDs).count == g.implantIDs.count else { throw CaseError.invalid("Impianto duplicato nella dima") }; if g.state == .current { guard !g.implantIDs.isEmpty, Set(g.implantIDs).isSubset(of: implantsByID) else { throw CaseError.invalid("Dima senza impianti validi") } } }
    }
    /// True only while a confirmed registration still matches the scan, its reference and the volume.
    public func isRegistered(scanID: UUID) -> Bool {
        guard let scan=scans.first(where: { $0.id == scanID }) else { return false }
        if scanRegistrations?.contains(where: { $0.scanID == scanID && $0.state == .current }) == true { return true }
        switch scan.kind {
        case .facial: return faceAlignment?.faceID == scanID
        case .intraoral: return faceAlignment?.intraoralID == scanID
        case .dentalProposal:
            // A proposal has no fit of its own: it is valid only in the pose of its registered reference.
            guard let reference=scans.first(where: { $0.id == scan.referenceScanID }), reference.kind != .dentalProposal else { return false }
            return reference.geometry.transform == scan.geometry.transform && isRegistered(scanID: reference.id)
        case nil: return false
        }
    }
    private func validateRegistrations() throws {
        let records=scanRegistrations ?? []
        guard Set(records.map(\.scanID)).count == records.count, records.allSatisfy(\.hasValidMetrics) else {
            throw CaseError.invalid("Registrazione duplicata o con residui non validi")
        }
        let current=Dictionary(uniqueKeysWithValues: records.filter { $0.state == .current }.map { ($0.scanID,$0) })
        for record in records {
            guard let scan=scans.first(where: { $0.id == record.scanID }) else { throw CaseError.invalid("Registrazione senza scansione") }
            // Missing references are allowed only while the registration must be redone.
            guard record.state == .current else { continue }
            guard volume?.id == record.volumeID, scan.kind != .dentalProposal, scan.geometry.mesh?.triangles.isEmpty == false else {
                throw CaseError.invalid("Registrazione non coerente con volume o scansione")
            }
            switch record.target {
            case .volume:
                guard record.targetID == nil else { throw CaseError.invalid("Riferimento di registrazione non valido") }
            case .surface:
                guard let id=record.targetID, teeth.contains(where: { $0.id == id }) || segmentedStructures.contains(where: { $0.id == id }) else {
                    throw CaseError.invalid("Superficie di riferimento mancante")
                }
            case .scan:
                guard let id=record.targetID, isRegistered(scanID: id) else { throw CaseError.invalid("Scansione di riferimento non registrata") }
                var next=record.targetID, visited: Set<UUID>=[record.scanID]
                while let step=next {
                    guard visited.insert(step).inserted else { throw CaseError.invalid("Riferimento circolare fra scansioni") }
                    next=current[step].flatMap { $0.target == .scan ? $0.targetID : nil }
                }
            }
        }
    }
    /// Central export gate. No exporter may bypass it.
    func exportMesh(for id: UUID) throws -> Mesh {
        try validate()
        let scanCandidates: [(Object3D, Bool)] = scans.map { scan in
            // Scans without a role predate registrations: blocked only once a registration has gone stale.
            let ready=isRegistered(scanID: scan.id) || (scan.kind == nil && scanRegistrations?.contains { $0.scanID == scan.id } != true)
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
