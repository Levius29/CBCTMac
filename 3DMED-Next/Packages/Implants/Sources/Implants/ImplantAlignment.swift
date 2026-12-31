import Core

public extension ImplantPlanning {
    /// Ruota la posa quel tanto che basta perché l'asse dell'impianto guardi verso `direction`.
    /// La piattaforma resta ferma: è il gesto di trascinare l'apice.
    static func aligned(_ pose: RigidTransform, axisToward direction: LPSPoint) -> RigidTransform? {
        let tip = pose.applying(to: .init(0, 0, 1)), o = pose.translation
        let a = SIMD3(tip.x - o.x, tip.y - o.y, tip.z - o.z)
        var b = SIMD3(direction.x, direction.y, direction.z)
        let length = (b * b).sum().squareRoot()
        guard length > 1e-9, length.isFinite else { return nil }
        b /= length
        func cross(_ u: SIMD3<Double>, _ v: SIMD3<Double>) -> SIMD3<Double> {
            .init(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x)
        }
        var xyz = cross(a, b), w = 1 + (a * b).sum()
        if w < 1e-9 { // direzioni opposte: un asse perpendicolare qualsiasi
            xyz = cross(a, abs(a.x) < 0.9 ? .init(1, 0, 0) : .init(0, 1, 0)); w = 0
        }
        let x = xyz.x, y = xyz.y, z = xyz.z
        var q = SIMD4(w * pose.qx + x * pose.qw + y * pose.qz - z * pose.qy,
                      w * pose.qy - x * pose.qz + y * pose.qw + z * pose.qx,
                      w * pose.qz + x * pose.qy - y * pose.qx + z * pose.qw,
                      w * pose.qw - x * pose.qx - y * pose.qy - z * pose.qz)
        q /= (q * q).sum().squareRoot()
        let result = RigidTransform(translation: o, qx: q.x, qy: q.y, qz: q.z, qw: q.w)
        return result.isValid ? result : nil
    }
}
