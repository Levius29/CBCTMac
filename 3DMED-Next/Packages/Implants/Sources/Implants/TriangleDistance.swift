import Foundation

struct SurfaceTriangle: Sendable {
    let a, b, c: V3
}

/// Coppia di punti più vicini, uno per oggetto. Distanza zero = i due oggetti si toccano o si attraversano.
struct NearestPoints: Sendable {
    let first, second: V3
    let distance: Double

    init(_ first: V3, _ second: V3) {
        self.first = first; self.second = second; distance = length(first - second)
    }
}

private func clampToSegment(_ p: V3, _ a: V3, _ b: V3) -> V3 {
    let v = b - a, squared = dot(v, v)
    guard squared > 0 else { return a }
    return a + v * max(0, min(1, dot(p - a, v) / squared))
}

private func nearestOnSegments(_ a: V3, _ b: V3, _ c: V3, _ d: V3) -> NearestPoints {
    var best = NearestPoints(a, clampToSegment(a, c, d))
    func keep(_ candidate: NearestPoints) { if candidate.distance < best.distance { best = candidate } }
    keep(NearestPoints(b, clampToSegment(b, c, d)))
    keep(NearestPoints(clampToSegment(c, a, b), c))
    keep(NearestPoints(clampToSegment(d, a, b), d))
    let u = b - a, v = d - c, w = a - c
    let uu = dot(u, u), uv = dot(u, v), vv = dot(v, v), uw = dot(u, w), vw = dot(v, w)
    let determinant = uu * vv - uv * uv
    // Segmenti quasi paralleli: il minimo è comunque raggiunto a un estremo, già considerato.
    guard determinant > 1e-20 * uu * vv else { return best }
    let s = (uv * vw - vv * uw) / determinant, t = (uu * vw - uv * uw) / determinant
    if s >= 0, s <= 1, t >= 0, t <= 1 { keep(NearestPoints(a + u * s, c + v * t)) }
    return best
}

/// Proiezione sul piano della faccia, solo se cade all'interno; i bordi li coprono i segmenti.
private struct FacePlane {
    let face: SurfaceTriangle, normal: V3, squaredNormal: Double

    /// nil per facce di area nulla: di loro contano solo i lati.
    init?(_ f: SurfaceTriangle) {
        let u = f.b - f.a, v = f.c - f.a, n = cross(u, v)
        let squared = dot(n, n)
        guard squared > 1e-24 * dot(u, u) * dot(v, v) else { return nil }
        face = f; normal = n; squaredNormal = squared
    }
    func contains(_ q: V3) -> Bool {
        dot(cross(face.b - face.a, q - face.a), normal) >= 0 &&
            dot(cross(face.c - face.b, q - face.b), normal) >= 0 &&
            dot(cross(face.a - face.c, q - face.c), normal) >= 0
    }
    func projection(of p: V3) -> V3? {
        let q = p - normal * (dot(p - face.a, normal) / squaredNormal)
        return contains(q) ? q : nil
    }
    func crossing(_ p: V3, _ q: V3) -> V3? {
        let hp = dot(p - face.a, normal), hq = dot(q - face.a, normal)
        guard (hp <= 0) != (hq <= 0) else { return nil }
        let x = p + (q - p) * (hp / (hp - hq))
        return contains(x) ? x : nil
    }
}

func nearestPoints(_ s: SurfaceTriangle, _ t: SurfaceTriangle) -> NearestPoints {
    // Eseguita milioni di volte: niente array temporanei.
    let plane = FacePlane(s), otherPlane = FacePlane(t)
    if let other = otherPlane, let x = other.crossing(s.a, s.b) ?? other.crossing(s.b, s.c) ?? other.crossing(s.c, s.a) {
        return NearestPoints(x, x)
    }
    if let own = plane, let x = own.crossing(t.a, t.b) ?? own.crossing(t.b, t.c) ?? own.crossing(t.c, t.a) {
        return NearestPoints(x, x)
    }
    var best = nearestOnSegments(s.a, s.b, t.a, t.b)
    func keep(_ candidate: NearestPoints) { if candidate.distance < best.distance { best = candidate } }
    func side(_ p: V3, _ q: V3) {
        keep(nearestOnSegments(p, q, t.a, t.b)); keep(nearestOnSegments(p, q, t.b, t.c)); keep(nearestOnSegments(p, q, t.c, t.a))
    }
    side(s.a, s.b); side(s.b, s.c); side(s.c, s.a)
    func corner(_ p: V3) { if let q = otherPlane?.projection(of: p) { keep(NearestPoints(p, q)) } }
    corner(s.a); corner(s.b); corner(s.c)
    func otherCorner(_ p: V3) { if let q = plane?.projection(of: p) { keep(NearestPoints(q, p)) } }
    otherCorner(t.a); otherCorner(t.b); otherCorner(t.c)
    return best
}
