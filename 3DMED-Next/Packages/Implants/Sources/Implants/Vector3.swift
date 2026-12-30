import Foundation
import Core

/// Vettori interni al modulo, sempre in mm LPS. All'esterno si usa solo LPSPoint.
typealias V3 = SIMD3<Double>

func dot(_ a: V3, _ b: V3) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
func cross(_ a: V3, _ b: V3) -> V3 {
    V3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
func length(_ a: V3) -> Double { dot(a, a).squareRoot() }

extension LPSPoint {
    var vector: V3 { V3(x, y, z) }
}
extension V3 {
    var lps: LPSPoint { LPSPoint(x, y, z) }
}
