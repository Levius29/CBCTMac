import Foundation

public struct PlacedImplant: Identifiable, Equatable, Sendable {
    public let id: UUID
    public fileprivate(set) var sku: String
    public fileprivate(set) var pose: ImplantPose
}
public struct ImplantPlan: Sendable {
    public let catalog: ImplantCatalog
    private struct State: Equatable, Sendable {
        var implants: [PlacedImplant]=[]
        var selected: UUID?
    }
    private var state=State()
    private var past: [State]=[]
    private var future: [State]=[]
    public init(catalog: ImplantCatalog) {self.catalog=catalog}
    public var implants: [PlacedImplant] {state.implants}
    public var selectedID: UUID? {state.selected}
    public var canUndo: Bool {!past.isEmpty}
    public var canRedo: Bool {!future.isEmpty}
    private mutating func commit(_ next: State) {
        guard next != state else {return}
        past.append(state); state=next; future=[]
    }
    public mutating func select(_ id: UUID?) throws {
        guard id == nil || state.implants.contains(where:{$0.id==id}) else {throw ImplantError.missingSelection}
        state.selected=id
    }
    @discardableResult public mutating func add(sku: String, pose: ImplantPose) throws -> UUID {
        let entry=try catalog.entry(sku)
        guard entry.missingGeometry.isEmpty else {throw ImplantError.missingGeometry}
        let item=PlacedImplant(id:UUID(),sku:sku,pose:pose)
        var next=state; next.implants.append(item);next.selected=item.id;commit(next)
        return item.id
    }
    private func index(_ id: UUID) throws -> Int {
        guard let i=state.implants.firstIndex(where:{$0.id==id}) else {throw ImplantError.missingSelection}
        return i
    }
    public mutating func setPose(_ id: UUID, _ pose: ImplantPose) throws {
        let i=try index(id);var next=state;next.implants[i].pose=pose;commit(next)
    }
    public mutating func move(_ id: UUID,to position: PointMM) throws {
        let old=state.implants[try index(id)].pose
        try setPose(id,ImplantPose(platformMM:position,axis:old.axis,rollRadians:old.rollRadians))
    }
    public mutating func incline(_ id: UUID,axis: PointMM) throws {
        let old=state.implants[try index(id)].pose
        try setPose(id,ImplantPose(platformMM:old.platformMM,axis:axis,rollRadians:old.rollRadians))
    }
    public mutating func rotate(_ id: UUID,radians: Double) throws {
        let old=state.implants[try index(id)].pose
        try setPose(id,ImplantPose(platformMM:old.platformMM,axis:old.axis,rollRadians:radians))
    }
    public mutating func resize(_ id: UUID,to sku: String) throws {
        let i=try index(id),old=try catalog.entry(state.implants[i].sku),new=try catalog.entry(sku)
        guard old.manufacturer==new.manufacturer && old.family==new.family else {throw ImplantError.unknownSKU}
        guard new.missingGeometry.isEmpty else {throw ImplantError.missingGeometry}
        var next=state;next.implants[i].sku=sku;commit(next)
    }
    public mutating func remove(_ id: UUID) throws {
        let i=try index(id);var next=state;next.implants.remove(at:i)
        if next.selected==id {next.selected=nil};commit(next)
    }
    public mutating func undo() {if let previous=past.popLast(){future.append(state);state=previous}}
    public mutating func redo() {if let next=future.popLast(){past.append(state);state=next}}
    public func surface(_ id: UUID) throws -> ImplantSurface {
        let item=state.implants[try index(id)]
        return try ImplantSurface(entry:catalog.entry(item.sku),pose:item.pose)
    }
    public func closestOther(to id: UUID) throws -> SurfaceDistance.Result? {
        let target=try surface(id).faces
        let results=try implants.filter{$0.id != id}.map {
            SurfaceDistance.between(target,try surface($0.id).faces)
        }
        guard results.allSatisfy({$0 != nil}) else {return nil}
        return results.compactMap{$0}.min {
            if $0.overlapsOrTouches != $1.overlapsOrTouches {return $0.overlapsOrTouches}
            return $0.surfaceMM < $1.surfaceMM
        }
    }
    // Nervo come superficie chiusa in Patient LPS, non come asse senza raggio.
    public func distanceToNerve(_ id: UUID, nerve: [Face]?) throws -> SurfaceDistance.Result? {
        guard let nerve else {return nil}
        return SurfaceDistance.between(try surface(id).faces,nerve)
    }
}
