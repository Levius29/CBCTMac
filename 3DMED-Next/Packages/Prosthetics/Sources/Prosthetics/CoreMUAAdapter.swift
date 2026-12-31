import Foundation
import Core

/// Read-only bridge to the shared Core case. No dependency on Implants and no parallel case store.
public enum CoreMUAAdapter {
    public enum Failure: Error, Equatable, Sendable {
        case missingImplant, missingSKU, inconsistentIdentity, unsupportedConnection, duplicateImplant
    }
    /// The app supplies this from ImplantCatalog.entry(sku:), not from nominal diameter.
    public struct ImplantIdentity: Sendable {
        public let sku: String, manufacturer: String, family: String, connection: String
        public let diameterMM: Double, lengthMM: Double
        public init(sku: String, manufacturer: String, family: String, connection: String, diameterMM: Double, lengthMM: Double) {
            self.sku=sku; self.manufacturer=manufacturer; self.family=family; self.connection=connection
            self.diameterMM=diameterMM; self.lengthMM=lengthMM
        }
    }
    public typealias ResolveIdentity = (String) throws -> ImplantIdentity
    /// Resolves identity exactly; unknown and legacy SKUs fail closed.
    public static func pose(of implant: Implant, resolve: ResolveIdentity) throws -> MUAPlanning.ImplantPose {
        guard let sku=implant.catalogSKU, !sku.isEmpty else { throw Failure.missingSKU }
        let row=try resolve(sku)
        guard row.sku == sku, row.diameterMM == implant.diameterMM, row.lengthMM == implant.lengthMM,
              row.diameterMM.isFinite, row.diameterMM > 0, row.lengthMM.isFinite, row.lengthMM > 0
        else { throw Failure.inconsistentIdentity }
        let manufacturer: String
        switch (row.manufacturer, row.family, row.connection) {
        case ("Alpha-Bio Tec.", "MultiNeO", "CS"), ("Alpha-Bio Tec.", "MultiNeO", "CHC"),
             ("Alpha-Bio Tec.", "MultiNeO", "IH"), ("Alpha-Bio Tec.", "MultiNeO NiNA", "CS"),
             ("Alpha-Bio Tec.", "MultiNeO NiNA", "CHC"),
             ("Alpha-Bio Tec.", "DFI", "CS"), ("Alpha-Bio Tec.", "DFI", "IH"),
             ("Alpha-Bio Tec.", "SPIRAL", "IH"), ("Alpha-Bio Tec.", "ICE", "IH"),
             ("Alpha-Bio Tec.", "NICE", "CHC"):
            manufacturer = "Alpha-Bio"
        case ("Neodent", "Helix GM", "GM"), ("Neodent", "Drive GM", "GM"), ("Neodent", "Titamax GM", "GM"):
            manufacturer = "Neodent"
        default: throw Failure.unsupportedConnection
        }
        let t=implant.geometry.transform
        guard t.isValid else { throw MUAPlanning.Failure.invalidPose }
        // Rotate a vector without subtracting large translations (precision).
        let rotation=RigidTransform(qx:t.qx,qy:t.qy,qz:t.qz,qw:t.qw)
        func vector(_ p:LPSPoint)->MUAPlanning.Vector { .init(p.x,p.y,p.z) }
        return try .init(id:implant.id, connection:.init(manufacturer:manufacturer,interface:row.connection),
                         platform:vector(t.translation), apical:vector(rotation.applying(to:.init(0,0,1))),
                         radialZero:vector(rotation.applying(to:.init(1,0,0))))
    }
    /// Transient immutable draft; not a persisted Core.MUA. Index settings are carried with the selection.
    public struct Draft: Sendable {
        public let selection: MUAPlanning.Selection
        public let indexing: MUAPlanning.Indexing
        public init(selection: MUAPlanning.Selection, indexing: MUAPlanning.Indexing) {
            self.selection=selection; self.indexing=indexing
        }
    }
    public enum Review: Sendable {
        case available(MUAPlanning.Axis)
        case requiresReselection
        case unresolvedImplant
    }
    public static func review(_ draft: Draft, in snapshot: Case, catalog: MUAPlanning.Catalog, resolve: ResolveIdentity) -> Review {
        guard let implant=snapshot.implants.first(where: {$0.id == draft.selection.implantID}),
              let p=try? pose(of:implant,resolve:resolve) else { return .unresolvedImplant }
        guard let axis=try? catalog.axis(for:draft.selection,on:p,indexing:draft.indexing) else { return .requiresReselection }
        return .available(axis)
    }
    public static func compatibleItems(for implantID: UUID, in snapshot: Case, catalog: MUAPlanning.Catalog,
                                       resolve: ResolveIdentity) throws -> [MUAPlanning.CatalogItem] {
        guard let implant=snapshot.implants.first(where: {$0.id == implantID}) else { throw Failure.missingImplant }
        return catalog.compatible(with:try pose(of:implant,resolve:resolve))
    }
    public struct OptimizationTarget: Sendable {
        public let implantID: UUID, indexing: MUAPlanning.Indexing
        public let allowedItemIDs: Set<String>?
        public init(implantID: UUID, indexing: MUAPlanning.Indexing, allowedItemIDs: Set<String>? = nil) {
            self.implantID=implantID; self.indexing=indexing; self.allowedItemIDs=allowedItemIDs
        }
    }
    public struct Suggestion: Sendable {
        public let implantIDs: [UUID]
        public let proposal: MUAPlanning.Proposal
    }
    public static func optimize(_ targets: [OptimizationTarget], in snapshot: Case, catalog: MUAPlanning.Catalog,
                                nodeBudget: Int = 1_000_000, resolve: ResolveIdentity) throws -> Suggestion {
        let ids=targets.map(\.implantID)
        guard Set(ids).count == ids.count else { throw Failure.duplicateImplant }
        let requests=try targets.map { t -> MUAPlanning.Request in
            guard let implant=snapshot.implants.first(where: {$0.id == t.implantID}) else { throw Failure.missingImplant }
            return .init(pose:try pose(of:implant,resolve:resolve),indexing:t.indexing,allowedItemIDs:t.allowedItemIDs)
        }
        return .init(implantIDs:ids,proposal:try MUAPlanning.optimize(requests,catalog:catalog,nodeBudget:nodeBudget))
    }
    public struct PairDivergence: Sendable {
        public let first: UUID, second: UUID, degrees: Double
    }
    /// Recompute from the current snapshot; never use cached axes after an implant edit.
    public static func divergences(_ drafts: [Draft], in snapshot: Case, catalog: MUAPlanning.Catalog,
                                   resolve: ResolveIdentity) throws -> [PairDivergence] {
        let ids=drafts.map { $0.selection.implantID }
        guard Set(ids).count == ids.count else { throw Failure.duplicateImplant }
        let axes=try drafts.map { draft -> MUAPlanning.Axis in
            guard let implant=snapshot.implants.first(where: {$0.id == draft.selection.implantID}) else { throw Failure.missingImplant }
            return try catalog.axis(for:draft.selection,on:pose(of:implant,resolve:resolve),indexing:draft.indexing)
        }
        var result=[PairDivergence]()
        for i in axes.indices {
            for j in 0..<i {
                result.append(.init(first:ids[j],second:ids[i],degrees:try MUAPlanning.divergence(axes[j].direction,axes[i].direction)))
            }
        }
        return result
    }
}
