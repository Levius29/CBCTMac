import Foundation
import Core

/// Quale punto dell'impianto resta fermo quando se ne cambia l'asse.
public enum ImplantPivot: String, CaseIterable, Sendable { case platform, apex }

public struct ImplantPlacement: Equatable, Sendable {
    public let sku: String
    public let pose: RigidTransform
    public init(sku: String, pose: RigidTransform) { self.sku = sku; self.pose = pose }
}

/// Relazione fra gli assi di due impianti. L'angolo è fra impianti, non fra MUA.
public struct ImplantPair: Equatable, Sendable {
    public let first, second: UUID
    public let divergenceDegrees: Double
    public let platformDistanceMM, apexDistanceMM: Double
    /// Apici rivolti in versi opposti, come fra due arcate: la divergenza non è un disparallelismo.
    public var opposed: Bool { divergenceDegrees > 90 }
}

/// Direzioni orizzontali in cui leggere l'inclinazione: quelle dell'arcata nel punto, o quelle del paziente.
public struct ImplantReferenceFrame: Equatable, Sendable {
    /// Lungo l'arcata, verso la sinistra del paziente se si usa il verso canonico di PreparedArch.
    public let along: LPSPoint
    public let outward: LPSPoint
    public static let patient = ImplantReferenceFrame(uncheckedAlong: .init(1, 0, 0), outward: .init(0, -1, 0))

    private init(uncheckedAlong along: LPSPoint, outward: LPSPoint) { self.along = along; self.outward = outward }
    /// nil se le direzioni non sono orizzontali e perpendicolari fra loro.
    public init?(along: LPSPoint, outward: LPSPoint) {
        guard let a = unit(along), let o = unit(outward),
              abs(a.z) < 1e-6, abs(o.z) < 1e-6, abs(dot(a, o)) < 1e-6 else { return nil }
        self.along = a.lps; self.outward = o.lps
    }
}

/// Di quanto l'apice pende rispetto alla verticale, letto in due sezioni perpendicolari:
/// quella tangente all'arcata e quella trasversale. Positivo verso `along` e verso `outward`.
public struct ImplantInclination: Equatable, Sendable {
    public var alongDegrees, outwardDegrees: Double
    public init(alongDegrees: Double, outwardDegrees: Double) {
        self.alongDegrees = alongDegrees; self.outwardDegrees = outwardDegrees
    }
}

private func unit(_ p: LPSPoint) -> V3? {
    let v = p.vector, n = length(v)
    guard p.isFinite, n.isFinite, n > 1e-12 else { return nil }
    return v / n
}

/// Rotazione pura; la traslazione si calcola a parte dal punto tenuto fermo.
private struct Rotation {
    var q: SIMD4<Double>

    init(_ t: RigidTransform) { q = SIMD4(t.qx, t.qy, t.qz, t.qw) }
    init(axis: V3, radians: Double) {
        let v = axis * sin(radians / 2)
        q = SIMD4(v.x, v.y, v.z, cos(radians / 2))
    }
    /// Rotazione più breve da `a` a `b`, versori: nessuna torsione attorno all'asse.
    init(from a: V3, to b: V3) {
        let sum = length(a + b), v = cross(a, b) / sum
        q = SIMD4(v.x, v.y, v.z, sum / 2)
    }
    func after(_ first: Rotation) -> Rotation {
        let a = q, b = first.q
        var result = self
        result.q = SIMD4(a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
                         a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
                         a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
                         a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z)
        return result
    }
    /// Normalizzato a ogni passo: mille ritocchi non allontanano il quaternione dall'unità.
    func placed(at p: V3) -> RigidTransform {
        let n = (q * q).sum().squareRoot()
        return RigidTransform(translation: p.lps, qx: q.x / n, qy: q.y / n, qz: q.z / n, qw: q.w / n)
    }
}

private extension RigidTransform {
    /// Direzione locale portata in LPS senza sottrarre traslazioni grandi.
    func direction(_ local: LPSPoint) -> V3 { RigidTransform(qx: qx, qy: qy, qz: qz, qw: qw).applying(to: local).vector }
    var apical: V3 { direction(.init(0, 0, 1)) }

    func oriented(to target: V3, lengthMM: Double, keeping pivot: ImplantPivot) -> RigidTransform {
        let axis = apical
        // Stesso asse: si restituisce la posa identica, così non nasce una modifica che invalida i MUA.
        if dot(axis, target) > 0, length(cross(axis, target)) < 1e-12 { return self }
        let current = Rotation(self)
        let turned: Rotation
        if length(axis + target) > 1e-3 {
            turned = Rotation(from: axis, to: target).after(current)
        } else {
            // Verso quasi opposto: il piano di rotazione non è definito. Si ribalta attorno al +X locale,
            // che resta fermo, e poi si completa con una rotazione piccola.
            let flip = Rotation(axis: direction(.init(1, 0, 0)), radians: .pi)
            turned = Rotation(from: -axis, to: target).after(flip.after(current))
        }
        let origin = translation.vector
        let fixed = pivot == .platform ? origin : origin + (axis - target) * lengthMM
        return turned.placed(at: fixed)
    }
}

extension ImplantPlanning {
    /// Un'operazione su uno o più impianti è una sola transazione, quindi un solo passo di Annulla.
    private static func update(_ ids: [UUID], store: inout CaseStore, _ change: (inout Implant) throws -> Void) throws {
        try store.edit { c in
            for id in Set(ids) {
                guard let i = c.implants.firstIndex(where: { $0.id == id }) else { throw ImplantPlanningError.missingImplant }
                try change(&c.implants[i])
                guard c.implants[i].geometry.transform.isValid else { throw ImplantPlanningError.invalidPose }
            }
        }
    }
    private static func implant(_ id: UUID, _ store: CaseStore) throws -> Implant {
        guard let implant = store.value.implants.first(where: { $0.id == id }) else { throw ImplantPlanningError.missingImplant }
        return implant
    }

    // MARK: Asse

    /// Porta l'asse apicale nella direzione data senza far girare la connessione attorno all'asse.
    public static func setAxis(_ ids: [UUID], direction: LPSPoint, keeping pivot: ImplantPivot = .platform, store: inout CaseStore) throws {
        guard let target = unit(direction) else { throw ImplantPlanningError.invalidPose }
        try update(ids, store: &store) {
            $0.geometry.transform = $0.geometry.transform.oriented(to: target, lengthMM: $0.lengthMM, keeping: pivot)
        }
    }
    /// La piattaforma resta dov'è; l'apice punta verso `point`, senza raggiungerlo se la lunghezza è diversa.
    public static func aimApex(_ id: UUID, at point: LPSPoint, store: inout CaseStore) throws {
        let p = try implant(id, store).geometry.transform.translation
        try setAxis([id], direction: .init(point.x - p.x, point.y - p.y, point.z - p.z), store: &store)
    }
    /// Rende paralleli all'impianto di riferimento. Ognuno mantiene il proprio verso: un impianto
    /// dell'altra arcata non viene ribaltato.
    public static func align(_ ids: [UUID], to reference: UUID, keeping pivot: ImplantPivot = .platform, store: inout CaseStore) throws {
        let axis = try implant(reference, store).geometry.transform.apical
        try update(ids, store: &store) {
            let target = dot($0.geometry.transform.apical, axis) < 0 ? -axis : axis
            $0.geometry.transform = $0.geometry.transform.oriented(to: target, lengthMM: $0.lengthMM, keeping: pivot)
        }
    }

    // MARK: Profondità e spostamento

    /// Positivo verso l'apice, lungo l'asse di ciascun impianto.
    public static func advance(_ ids: [UUID], byMM distance: Double, store: inout CaseStore) throws {
        try update(ids, store: &store) {
            let t = $0.geometry.transform
            $0.geometry.transform.translation = (t.translation.vector + t.apical * distance).lps
        }
    }
    public static func translate(_ ids: [UUID], by offset: LPSPoint, store: inout CaseStore) throws {
        try update(ids, store: &store) {
            $0.geometry.transform.translation = ($0.geometry.transform.translation.vector + offset.vector).lps
        }
    }

    // MARK: Rotazione sull'asse

    /// Angolo del riferimento della connessione (+X locale) rispetto a una direzione, attorno all'asse apicale.
    /// nil se la direzione è parallela all'asse.
    public static func rollDegrees(of implant: Implant, relativeTo direction: LPSPoint) -> Double? {
        let t = implant.geometry.transform, axis = t.apical
        guard let d = unit(direction) else { return nil }
        let flat = d - axis * dot(d, axis)
        guard length(flat) > 1e-9 else { return nil }
        let x = t.direction(.init(1, 0, 0))
        return atan2(dot(cross(flat, x), axis), dot(flat, x)) * 180 / .pi
    }
    public static func setRoll(_ id: UUID, degrees: Double, relativeTo direction: LPSPoint, store: inout CaseStore) throws {
        guard degrees.isFinite, let current = rollDegrees(of: try implant(id, store), relativeTo: direction) else {
            throw ImplantPlanningError.invalidPose
        }
        try rotate(id, radians: (degrees - current) * .pi / 180, store: &store)
    }

    // MARK: Lettura

    /// Arcata dedotta dal verso dell'apice; nil per un asse orizzontale. Non è salvata nel caso.
    public static func jaw(of implant: Implant) -> ImplantJaw? {
        let z = implant.geometry.transform.apical.z
        return abs(z) < 1e-9 ? nil : (z > 0 ? .maxilla : .mandible)
    }
    public static func inclination(of axis: LPSPoint, in frame: ImplantReferenceFrame) -> ImplantInclination? {
        guard let a = unit(axis), abs(a.z) > 1e-9 else { return nil }
        func degrees(_ side: Double) -> Double { atan2(side, abs(a.z)) * 180 / .pi }
        return .init(alongDegrees: degrees(dot(a, frame.along.vector)), outwardDegrees: degrees(dot(a, frame.outward.vector)))
    }
    public static func axis(for inclination: ImplantInclination, jaw: ImplantJaw, in frame: ImplantReferenceFrame) throws -> LPSPoint {
        let angles = [inclination.alongDegrees, inclination.outwardDegrees]
        guard angles.allSatisfy({ $0.isFinite && abs($0) < 90 }) else { throw ImplantPlanningError.invalidPose }
        let t = angles.map { tan($0 * .pi / 180) }
        let v = frame.along.vector * t[0] + frame.outward.vector * t[1] + V3(0, 0, jaw == .maxilla ? 1 : -1)
        return (v / length(v)).lps
    }
    /// Tutte le coppie, nell'ordine del caso; con `ids` solo quelle interne al gruppo.
    public static func pairs(in c: Case, among ids: Set<UUID>? = nil) -> [ImplantPair] {
        let implants = c.implants.filter { ids?.contains($0.id) ?? true }
        return implants.indices.flatMap { i in
            implants[(i + 1)...].map { other in
                let a = implants[i], u = a.geometry.transform.apical, v = other.geometry.transform.apical
                return ImplantPair(first: a.id, second: other.id,
                                   divergenceDegrees: atan2(length(cross(u, v)), dot(u, v)) * 180 / .pi,
                                   platformDistanceMM: length(a.geometry.transform.translation.vector - other.geometry.transform.translation.vector),
                                   apexDistanceMM: length(apex(of: a).vector - apex(of: other).vector))
            }
        }
    }

    // MARK: Più impianti

    /// Tutti o nessuno.
    @discardableResult public static func add(_ placements: [ImplantPlacement], catalog: ImplantCatalog, store: inout CaseStore) throws -> [UUID] {
        let implants = try placements.map { p -> Implant in
            let row = try catalog.nominalEnvelopeEntry(sku: p.sku)
            guard p.pose.isValid else { throw ImplantPlanningError.invalidPose }
            return Implant(geometry: .init(mesh: try nominalMesh(row), transform: p.pose),
                           diameterMM: row.diameter.mm, lengthMM: row.length.mm, catalogSKU: p.sku)
        }
        try store.edit { $0.implants += implants }
        return implants.map(\.id)
    }
    /// Stesso articolo e stesso orientamento, quindi parallelo all'originale.
    @discardableResult public static func duplicate(_ id: UUID, at platform: LPSPoint, store: inout CaseStore) throws -> UUID {
        let original = try implant(id, store)
        var pose = original.geometry.transform
        pose.translation = platform
        guard pose.isValid else { throw ImplantPlanningError.invalidPose }
        let copy = Implant(geometry: .init(mesh: original.geometry.mesh, transform: pose), diameterMM: original.diameterMM,
                           lengthMM: original.lengthMM, catalogSKU: original.catalogSKU)
        try store.edit { $0.implants.append(copy) }
        return copy.id
    }
    public static func remove(_ ids: [UUID], store: inout CaseStore) throws {
        guard Set(ids).isSubset(of: store.value.implants.map(\.id)) else { throw ImplantPlanningError.missingImplant }
        try store.edit { $0.implants.removeAll { ids.contains($0.id) } }
    }
}
