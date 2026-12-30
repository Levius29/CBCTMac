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
        for i in next.guides.indices where volumeChanged || !implants.isDisjoint(with: next.guides[i].implantIDs) {
            next.guides[i].state = .needsRebuild
        }
    }
    public func exportMesh(for id: UUID) throws -> Mesh { try value.exportMesh(for: id) }
}
