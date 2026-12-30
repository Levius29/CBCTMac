import Foundation

/// The sole mutation boundary for the active case. Value snapshots include all derived state.
public struct CaseStore: Sendable {
    public private(set) var value: Case
    private var undoStack: [Case] = []
    private var redoStack: [Case] = []
    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public init(_ value: Case = Case()) throws { try value.validate(); self.value = value }

    /// A single logical edit is atomic, including all dependency invalidations.
    public mutating func edit(_ change: (inout Case) throws -> Void) throws {
        var candidate = value
        try change(&candidate)
        guard candidate.id == value.id else { throw CaseError.invalid("Non si può sostituire l'identità del caso") }
        Self.invalidate(previous: value, next: &candidate)
        try candidate.validate()
        guard candidate != value else { return }
        undoStack.append(value); value = candidate; redoStack.removeAll()
    }
    public mutating func undo() { guard let snapshot = undoStack.popLast() else { return }; redoStack.append(value); value = snapshot }
    public mutating func redo() { guard let snapshot = redoStack.popLast() else { return }; undoStack.append(value); value = snapshot }
    private static func changed<T: Identifiable & Equatable>(_ old: [T], _ new: [T]) -> Set<T.ID> {
        let oldIDs = Set(old.map(\.id)), newIDs = Set(new.map(\.id))
        var result = oldIDs.symmetricDifference(newIDs)
        for item in old where new.first(where: { $0.id == item.id }) != item { result.insert(item.id) }
        return result
    }
    private static func invalidate(previous: Case, next: inout Case) {
        let volumeChanged = previous.volume != next.volume
        if let a=previous.faceAlignment, next.faceAlignment == a {
            let scans=changed(previous.scans,next.scans)
            if volumeChanged || scans.contains(a.faceID) || scans.contains(a.intraoralID) { next.faceAlignment=nil }
        }
        let movedScans = invalidateRegistrations(previous: previous, next: &next, volumeChanged: volumeChanged)
        let implants = changed(previous.implants, next.implants)
        for i in next.muas.indices where volumeChanged || implants.contains(next.muas[i].implantID) {
            next.muas[i].state = .needsRebuild
        }
        let muas = changed(previous.muas, next.muas)
        // Propagate even when a MUA was already stale and its value did not change.
        let impactedMUAs = Set(next.muas.filter { $0.state == .needsRebuild }.map(\.id)).union(muas)
        for i in next.bars.indices where volumeChanged || !impactedMUAs.isDisjoint(with: next.bars[i].muaIDs) {
            next.bars[i].state = .needsRebuild
        }
        for i in next.guides.indices where volumeChanged || movedScans || !implants.isDisjoint(with: next.guides[i].implantIDs) {
            next.guides[i].state = .needsRebuild
        }
    }
    /// Marks registrations that no longer match their inputs, following scan-to-scan references.
    /// Returns whether a dental scan already in the case moved, disappeared or was registered again:
    /// guides rest on those surfaces but do not record which one, so all of them must be rebuilt.
    private static func invalidateRegistrations(previous: Case, next: inout Case, volumeChanged: Bool) -> Bool {
        let after=Dictionary(next.scans.map { ($0.id,$0) }, uniquingKeysWith: { first,_ in first })
        let old=Dictionary((previous.scanRegistrations ?? []).map { ($0.scanID,$0) }, uniquingKeysWith: { first,_ in first })
        var records=next.scanRegistrations ?? []
        records.removeAll { old[$0.scanID]?.id == $0.id && after[$0.scanID] == nil }
        let fresh=Dictionary(records.map { ($0.scanID,$0.id) }, uniquingKeysWith: { first,_ in first })
        var moved=Set(previous.scans.filter { after[$0.id]?.geometry != $0.geometry || fresh[$0.id] != old[$0.id]?.id }.map(\.id))
        let surfaces=changed(previous.teeth,next.teeth).union(changed(previous.segmentedStructures,next.segmentedStructures))
        for i in records.indices {
            guard let before=old[records[i].scanID], before.id == records[i].id else { continue }
            if before.state == .needsRebuild || volumeChanged || moved.contains(records[i].scanID) ||
                (records[i].target == .surface && records[i].targetID.map(surfaces.contains) == true) {
                records[i].state = .needsRebuild; moved.insert(records[i].scanID)
            }
        }
        func store() { if next.scanRegistrations != nil || !records.isEmpty { next.scanRegistrations=records } }
        store()
        var changedAgain=true
        while changedAgain {
            changedAgain=false
            for i in records.indices where records[i].state == .current && records[i].target == .scan && old[records[i].scanID]?.id == records[i].id {
                guard let reference=records[i].targetID, moved.contains(reference) || !next.isRegistered(scanID: reference) else { continue }
                records[i].state = .needsRebuild; moved.insert(records[i].scanID); changedAgain=true
            }
            store()
        }
        // An already stale record is not a new change: it must not invalidate guides at every edit.
        return previous.scans.contains { scan in
            guard scan.kind == nil || scan.kind == .intraoral else { return false }
            return after[scan.id]?.geometry != scan.geometry || fresh[scan.id] != old[scan.id]?.id ||
                records.contains { $0.scanID == scan.id && $0.state != old[scan.id]?.state }
        }
    }
    public func exportMesh(for id: UUID) throws -> Mesh { try value.exportMesh(for: id) }
}
