import Foundation
import Core

/// Distanza fra due superfici chiuse, senza contesto di caso o di catalogo.
/// nil = dato mancante o non valido, mai un falso margine positivo. Per il caso intero usare ImplantClearance.
public enum ImplantSurfaceDistance {
    public struct Result: Equatable, Sendable {
        public let surfaceMM: Double
        public let overlapsOrTouches: Bool
    }
    public static func between(_ a: Object3D, _ b: Object3D) -> Result? {
        guard let first = try? SurfaceIndex(closed: a), let second = try? SurfaceIndex(closed: b),
              let m = try? ImplantClearance.measure(first, second) else { return nil }
        return Result(surfaceMM: m.surfaceMM, overlapsOrTouches: m.overlaps)
    }
    /// Un nervo senza mesh chiusa non ha una parete: la distanza non si deduce dalla linea tracciata.
    public static func toNerve(_ implant: Implant, _ nerve: Nerve) -> Result? {
        between(implant.geometry, nerve.geometry)
    }
    public static func toOtherImplant(_ implant: Implant, _ other: Implant) -> Result? {
        guard implant.id != other.id else { return nil }
        return between(implant.geometry, other.geometry)
    }
}
