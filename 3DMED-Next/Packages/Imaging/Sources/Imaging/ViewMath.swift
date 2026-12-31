import Foundation
import Core

/// Matematica delle viste 2D: tutto in mm LPS, verificabile senza interfaccia.
public extension Plane {
    /// La finestra effettivamente a schermo: stesso orientamento, proporzioni della vista.
    /// `self` è il piano adattato al volume; `zoom` e lo spostamento partono da lì.
    func viewport(width: Double, height: Double, zoom: Double, panRightMM: Double, panDownMM: Double) throws -> Plane {
        guard width > 0, height > 0, zoom > 0 else { throw ImagingError.invalid("Vista non valida") }
        let mmPerPoint = max(widthMM / width, heightMM / height) / zoom
        return try Plane(centerMM: centerMM + rightAxis * panRightMM + downAxis * panDownMM,
                         rightAxis: rightAxis, downAxis: downAxis,
                         widthMM: width * mmPerPoint, heightMM: height * mmPerPoint)
    }
    /// Posizione di `p` nella finestra (0…1) e distanza con segno dal piano.
    func project(_ p: LPSPoint) -> (u: Double, v: Double, offsetMM: Double) {
        let d = p - centerMM
        return (0.5 + d.dot(rightAxis) / widthMM, 0.5 + d.dot(downAxis) / heightMM, d.dot(normal))
    }
}

public extension LPSPoint {
    /// Spostato di `mm` lungo `direction` (che deve essere unitario).
    func moved(_ direction: LPSPoint, by mm: Double) -> LPSPoint { self + direction * mm }
    /// La parte di questo vettore lungo `direction`.
    func along(_ direction: LPSPoint) -> Double { dot(direction) }
    func vector(from other: LPSPoint) -> LPSPoint { self - other }
    func adding(_ other: LPSPoint) -> LPSPoint { self + other }
}

public extension Plane {
    /// Sezione anatomica per `focus`, centrata sul volume: cliccare non fa scivolare l'immagine.
    static func anatomical(_ view: AnatomicalView, at focus: LPSPoint, in volume: VolumeGrid) throws -> Plane {
        let c = volume.centerMM
        let base = try Plane(view, through: c, widthMM: 1, heightMM: 1)
        let center = c + base.normal * (focus - c).dot(base.normal)
        return try Plane(centerMM: center, rightAxis: base.rightAxis, downAxis: base.downAxis,
                         widthMM: 1, heightMM: 1).fitted(to: volume)
    }
    /// Sezione che contiene la direzione `down`, con la destra il più possibile verso `side`.
    static func containing(down: LPSPoint, side: LPSPoint, center: LPSPoint,
                           widthMM: Double, heightMM: Double) throws -> Plane {
        guard let d = down.unit else { throw ImagingError.invalid("Direzione non valida") }
        var r = (side - d * side.dot(d)).unit
        if r == nil { r = d.cross(abs(d.x) < 0.9 ? .init(1, 0, 0) : .init(0, 1, 0)).unit }
        guard let right = r else { throw ImagingError.invalid("Direzione non valida") }
        return try Plane(centerMM: center, rightAxis: right, downAxis: d, widthMM: widthMM, heightMM: heightMM)
    }
}

public extension VolumeGrid {
    /// Quanto si può scorrere lungo `normal`, misurato dal centro del volume.
    func extent(along normal: LPSPoint) -> ClosedRange<Double> {
        let c = centerMM
        let values = boundsCornersMM.map { ($0 - c).dot(normal) }
        return (values.min() ?? 0)...(values.max() ?? 0)
    }
}

public extension Measurements {
    /// Angolo in `vertex`, in gradi.
    static func angleDegrees(_ a: LPSPoint, vertex: LPSPoint, _ b: LPSPoint) -> Double? {
        guard let u = (a - vertex).unit, let v = (b - vertex).unit else { return nil }
        return acos(max(-1, min(1, u.dot(v)))) * 180 / .pi
    }
}

/// Curva morbida che passa per i punti posati dall'utente (Catmull-Rom centripeta).
public enum SmoothCurve {
    public static func through(_ points: [LPSPoint], samplesPerSpan: Int = 16) -> [LPSPoint] {
        var p = [LPSPoint]()
        for q in points where p.last.map({ (q - $0).norm > 1e-6 }) ?? true { p.append(q) }
        guard p.count > 2, samplesPerSpan > 1 else { return p }
        var out = [p[0]]
        for i in 0..<(p.count - 1) {
            let p1 = p[i], p2 = p[i + 1]
            let p0 = i > 0 ? p[i - 1] : p1 + (p1 - p2)
            let p3 = i + 2 < p.count ? p[i + 2] : p2 + (p2 - p1)
            let t1 = max(sqrt((p1 - p0).norm), 1e-6)
            let t2 = t1 + max(sqrt((p2 - p1).norm), 1e-6)
            let t3 = t2 + max(sqrt((p3 - p2).norm), 1e-6)
            func mix(_ a: LPSPoint, _ b: LPSPoint, _ ta: Double, _ tb: Double, _ t: Double) -> LPSPoint {
                a * ((tb - t) / (tb - ta)) + b * ((t - ta) / (tb - ta))
            }
            for s in 1...samplesPerSpan {
                let t = t1 + (t2 - t1) * Double(s) / Double(samplesPerSpan)
                let a1 = mix(p0, p1, 0, t1, t), a2 = mix(p1, p2, t1, t2, t), a3 = mix(p2, p3, t2, t3, t)
                let b1 = mix(a1, a2, 0, t2, t), b2 = mix(a2, a3, t1, t3, t)
                out.append(mix(b1, b2, t1, t2, t))
            }
        }
        return out
    }
}

/// Tubo chiuso attorno a una spezzata: è la superficie del canale nervoso, usata anche per le distanze.
public enum Tube {
    public static func mesh(along path: [LPSPoint], radiusMM: Double, sides: Int = 12) -> Mesh? {
        var p = [LPSPoint]()
        for q in path where p.last.map({ (q - $0).norm > 1e-6 }) ?? true { p.append(q) }
        guard p.count >= 2, radiusMM > 0, radiusMM.isFinite, sides >= 3 else { return nil }
        var vertices = [LPSPoint](), triangles = [Triangle]()
        var side: LPSPoint?
        for i in p.indices {
            guard let t = (p[min(i + 1, p.count - 1)] - p[max(i - 1, 0)]).unit else { return nil }
            // Trasporta il riferimento precedente per non torcere il tubo.
            var u = side.map { $0 - t * $0.dot(t) }?.unit
            if u == nil { u = t.cross(abs(t.z) < 0.9 ? .init(0, 0, 1) : .init(1, 0, 0)).unit }
            guard let a = u else { return nil }
            side = a
            let b = t.cross(a)
            for k in 0..<sides {
                let angle = 2 * Double.pi * Double(k) / Double(sides)
                vertices.append(p[i] + a * (radiusMM * cos(angle)) + b * (radiusMM * sin(angle)))
            }
        }
        for i in 0..<(p.count - 1) {
            for k in 0..<sides {
                let a = i * sides + k, b = i * sides + (k + 1) % sides, c = a + sides, d = b + sides
                triangles.append(.init(a, b, c)); triangles.append(.init(b, d, c))
            }
        }
        let first = vertices.count; vertices.append(p[0])
        let last = vertices.count; vertices.append(p[p.count - 1])
        let end = (p.count - 1) * sides
        for k in 0..<sides {
            triangles.append(.init(first, (k + 1) % sides, k))
            triangles.append(.init(last, end + k, end + (k + 1) % sides))
        }
        return Mesh(vertices: vertices, triangles: triangles)
    }
}
