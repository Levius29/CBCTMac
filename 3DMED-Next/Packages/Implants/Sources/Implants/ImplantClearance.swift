import Foundation
import Core

/// Distanze geometriche fra un impianto e ciò che esiste nel caso. Millimetri, non giudizi:
/// nessuna soglia, nessun «sicuro». Ciò che manca nel caso resta «non determinabile».
public enum ImplantClearance {
    public enum Category: String, CaseIterable, Sendable { case implant, nerve, tooth, bone }

    public struct Target: Hashable, Sendable {
        public let category: Category
        public let objectID: UUID
    }
    public enum Reason: String, Hashable, Sendable {
        /// Nessuna struttura di questo tipo nel caso: non dimostra che l'anatomia sia assente.
        case noStructure
        case missingMesh, invalidGeometry, openSurface
        /// Si conosce la linea tracciata, non la parete del canale.
        case tracedLineOnly
        /// Articolo sconosciuto, o mesh salvata diversa dall'involucro di catalogo.
        case unverifiedEnvelope
    }
    public struct Measurement: Equatable, Sendable {
        /// Distanza fra le superfici; zero se si toccano o si attraversano.
        public let surfaceMM: Double
        /// Estremi del segmento più corto, per mostrarlo nelle viste.
        public let implantPointLPS, targetPointLPS: LPSPoint
        public let implantInsideTarget: Bool
        /// Almeno una parte sconnessa della struttura è tutta dentro l'impianto.
        public let targetInsideImplant: Bool
        public var surfacesMeet: Bool { surfaceMM <= SurfaceIndex.contactMM }
        /// Per l'osso è la condizione voluta; per nervo, dente o altro impianto è un'interferenza.
        public var overlaps: Bool { surfacesMeet || implantInsideTarget || targetInsideImplant }
    }
    public enum Outcome: Equatable, Sendable {
        case measured(Measurement)
        case tracedLineOnly(Measurement)
        case undeterminable(Reason)
    }
    public struct Item: Equatable, Sendable {
        public let target: Target
        public let outcome: Outcome
    }
    public enum Summary: Equatable, Sendable {
        /// Solo per gli altri impianti: se non ce ne sono lo si sa con certezza.
        case noObjects
        case undeterminable(Set<Reason>)
        /// La struttura più vicina, sovrapposizioni per prime, e i motivi per cui altre non sono state misurate.
        case measured(nearest: Item, unmeasured: Set<Reason>)
    }
    public struct Report: Equatable, Sendable {
        public let implantID: UUID
        public let items: [Item]
        /// Il cerchio è reso con lati piatti: per ogni impianto coinvolto una distanza può risultare
        /// più grande del vero al massimo di questa quota.
        public let facetingBoundMM: Double
        let implantVerified: Bool

        public func items(_ category: Category) -> [Item] { items.filter { $0.target.category == category } }

        public func summary(_ category: Category) -> Summary {
            guard implantVerified else { return .undeterminable([.unverifiedEnvelope]) }
            let found = items(category)
            guard !found.isEmpty else { return category == .implant ? .noObjects : .undeterminable([.noStructure]) }
            var measured: [(Item, Measurement)] = [], reasons: Set<Reason> = []
            for item in found {
                switch item.outcome {
                case .measured(let m): measured.append((item, m))
                case .tracedLineOnly: reasons.insert(.tracedLineOnly)
                case .undeterminable(let reason): reasons.insert(reason)
                }
            }
            let nearest = measured.min { a, b in
                a.1.overlaps == b.1.overlaps ? a.1.surfaceMM < b.1.surfaceMM : a.1.overlaps
            }
            guard let nearest else { return .undeterminable(reasons) }
            return .measured(nearest: nearest.0, unmeasured: reasons)
        }
    }

    /// Ciò da cui dipende una misura. Se cambia, il risultato precedente non vale più.
    public struct Inputs: Equatable, Sendable {
        let implants: [Implant], nerves: [Nerve], teeth: [Tooth], structures: [SegmentedStructure]
        public init(_ c: Case) {
            implants = c.implants; nerves = c.nerves; teeth = c.teeth; structures = c.segmentedStructures
        }
    }

    /// Calcolo diretto, annullabile. Dall'interfaccia conviene `ImplantClearanceEngine`.
    public static func report(for id: UUID, in c: Case, catalog: ImplantCatalog) throws -> Report {
        var cache = SurfaceCache()
        return try report(for: id, in: c, catalog: catalog, cache: &cache)
    }

    static func report(for id: UUID, in c: Case, catalog: ImplantCatalog, cache: inout SurfaceCache) throws -> Report {
        guard let implant = c.implants.first(where: { $0.id == id }) else { throw ImplantPlanningError.missingImplant }
        try Task.checkCancellation()
        guard ImplantPlanning.envelopeStatus(of: implant, catalog: catalog) == .current else {
            return Report(implantID: id, items: [], facetingBoundMM: 0, implantVerified: false)
        }
        let surface = try cache.surface(implant.geometry)
        var items: [Item] = []
        func add(_ category: Category, _ object: Object3D, _ outcome: () throws -> Outcome) throws {
            try Task.checkCancellation()
            items.append(Item(target: Target(category: category, objectID: object.id), outcome: try outcome()))
        }
        func measured(_ object: Object3D) throws -> Outcome {
            do { return .measured(try measure(surface, try cache.surface(object))) }
            catch let failure as SurfaceIndex.Failure { return .undeterminable(Reason(failure)) }
        }
        for other in c.implants where other.id != id {
            try add(.implant, other.geometry) {
                guard ImplantPlanning.envelopeStatus(of: other, catalog: catalog) == .current else { return .undeterminable(.unverifiedEnvelope) }
                return try measured(other.geometry)
            }
        }
        for nerve in c.nerves {
            try add(.nerve, nerve.geometry) {
                let wall = try measured(nerve.geometry)
                guard wall == .undeterminable(.missingMesh),
                      let line = try? SurfaceIndex(line: nerve.points, transform: nerve.geometry.transform) else { return wall }
                return .tracedLineOnly(try measure(surface, line))
            }
        }
        for tooth in c.teeth { try add(.tooth, tooth.geometry) { try measured(tooth.geometry) } }
        for structure in c.segmentedStructures {
            try add(Category(structure.label), structure.geometry) { try measured(structure.geometry) }
        }
        return Report(implantID: id, items: items, facetingBoundMM: ImplantPlanning.facetingBoundMM(implant.diameterMM), implantVerified: true)
    }

    static func measure(_ a: SurfaceIndex, _ b: SurfaceIndex) throws -> Measurement {
        let nearest = try a.nearest(to: b)
        let apart = nearest.distance > SurfaceIndex.contactMM
        // Superfici separate: ogni parte sconnessa è tutta dentro o tutta fuori, basta un suo punto.
        let aInB = apart && !b.seeds.isEmpty ? try a.seeds.contains { try b.contains($0) } : false
        let bInA = apart ? try b.seeds.contains { try a.contains($0) } : false
        return Measurement(surfaceMM: apart ? nearest.distance : 0, implantPointLPS: nearest.first.lps,
                           targetPointLPS: nearest.second.lps, implantInsideTarget: aInB, targetInsideImplant: bInA)
    }
}

private extension ImplantClearance.Category {
    init(_ label: StructureLabel) {
        switch label {
        case .tooth: self = .tooth
        case .bone: self = .bone
        case .nerve: self = .nerve
        }
    }
}
private extension ImplantClearance.Reason {
    init(_ failure: SurfaceIndex.Failure) {
        switch failure {
        case .missingMesh: self = .missingMesh
        case .invalidGeometry: self = .invalidGeometry
        case .openSurface: self = .openSurface
        }
    }
}

/// Gli indici si riusano finché la geometria è la stessa: spostare un impianto non fa reindicizzare l'osso.
struct SurfaceCache: Sendable {
    private var entries: [UUID: (object: Object3D, index: SurfaceIndex)] = [:]

    mutating func surface(_ object: Object3D) throws -> SurfaceIndex {
        if let entry = entries[object.id], entry.object == object { return entry.index }
        let index = try SurfaceIndex(closed: object)
        entries[object.id] = (object, index)
        return index
    }
    mutating func keep(only ids: Set<UUID>) { entries = entries.filter { ids.contains($0.key) } }
}

/// Misura fuori dal MainActor. Annullare il Task interrompe il calcolo; nessuno stato clinico qui dentro.
public actor ImplantClearanceEngine {
    private var cache = SurfaceCache()
    public init() {}

    public func report(for id: UUID, in c: Case, catalog: ImplantCatalog) throws -> ImplantClearance.Report {
        let objects = c.implants.map(\.id) + c.nerves.map(\.id) + c.teeth.map(\.id) + c.segmentedStructures.map(\.id)
        cache.keep(only: Set(objects))
        return try ImplantClearance.report(for: id, in: c, catalog: catalog, cache: &cache)
    }
}
