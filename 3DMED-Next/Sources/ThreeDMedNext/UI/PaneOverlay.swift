#if os(macOS)
import SwiftUI
import Core
import Imaging
import Implants

/// Segni disegnati sopra l'immagine, già convertiti in punti del riquadro.
struct PaneOverlay {
    struct Stroke { var path: Path; var color: Color; var width: CGFloat = 1.2; var dash: [CGFloat] = []; var fill = false }
    struct Label { var text: String; var point: CGPoint; var color: Color }
    var strokes: [Stroke] = []
    var labels: [Label] = []

    static func dot(_ p: CGPoint, radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2))
    }
    static func polyline(_ points: [CGPoint], closed: Bool = false) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() { path.addLine(to: point) }
        if closed { path.closeSubpath() }
        return path
    }

    mutating func crosshair(_ focus: LPSPoint, pane: PaneID, geometry: PaneGeometry, size: CGSize) {
        guard let q = geometry.screen(focus)?.point else { return }
        let gap: CGFloat = 10
        var upright = Path()
        upright.move(to: CGPoint(x: q.x, y: 0)); upright.addLine(to: CGPoint(x: q.x, y: q.y - gap))
        upright.move(to: CGPoint(x: q.x, y: q.y + gap)); upright.addLine(to: CGPoint(x: q.x, y: size.height))
        var level = Path()
        if pane == .panorex {
            level.move(to: CGPoint(x: q.x - gap, y: q.y)); level.addLine(to: CGPoint(x: q.x + gap, y: q.y))
        } else {
            level.move(to: CGPoint(x: 0, y: q.y)); level.addLine(to: CGPoint(x: q.x - gap, y: q.y))
            level.move(to: CGPoint(x: q.x + gap, y: q.y)); level.addLine(to: CGPoint(x: size.width, y: q.y))
        }
        // Ogni linea ha il colore del piano che rappresenta: sagittale lime, coronale arancio, assiale bianco.
        let colors: (upright: Color, level: Color)
        switch pane {
        case .axial: colors = (Lime.accent, Lime.reference)
        case .coronal: colors = (Lime.accent, Color.white)
        default: colors = (Lime.reference, Color.white)
        }
        strokes.append(Stroke(path: upright, color: colors.upright.opacity(0.75), width: 0.9))
        strokes.append(Stroke(path: level, color: colors.level.opacity(0.75), width: 0.9))
    }

    /// Arcata sull'assiale: curva, punti da correggere e posizione delle sezioni.
    mutating func arch(_ control: [LPSPoint], focus: LPSPoint, geometry: PaneGeometry, handles: Bool) {
        let curve = SmoothCurve.through(control, samplesPerSpan: 12).compactMap { geometry.screen($0)?.point }
        strokes.append(Stroke(path: Self.polyline(curve), color: handles ? Lime.accent : Lime.reference, width: 1.5))
        if handles {
            for p in control.compactMap({ geometry.screen($0)?.point }) {
                strokes.append(Stroke(path: Self.dot(p, radius: 4), color: Lime.accent, fill: true))
            }
        }
        guard control.count >= 2, let arch = try? PreparedArch(ArchCurve(points: SmoothCurve.through(control, samplesPerSpan: 12))),
              let station = arch.closestStationMM(to: focus), let sample = try? arch.sample(atMM: station),
              let a = geometry.screen(sample.point.moved(sample.outward, by: -12))?.point,
              let b = geometry.screen(sample.point.moved(sample.outward, by: 12))?.point else { return }
        strokes.append(Stroke(path: Self.polyline([a, b]), color: Color.white.opacity(0.8), width: 1))
    }

    mutating func nerve(_ control: [LPSPoint], radiusMM: Double, geometry: PaneGeometry, handles: Bool) {
        let curve = SmoothCurve.through(control, samplesPerSpan: 12)
        let projected = curve.compactMap { geometry.screen($0) }
        if geometry.plane == nil {
            strokes.append(Stroke(path: Self.polyline(projected.map { $0.point }), color: Lime.nerve, width: 2))
        } else {
            // Tratteggiato il percorso proiettato; anello dove il canale attraversa la sezione,
            // tratto pieno dove ci corre dentro.
            strokes.append(Stroke(path: Self.polyline(projected.map { $0.point }), color: Lime.nerve.opacity(0.4), width: 1, dash: [4, 4]))
            let radius = CGFloat(radiusMM / geometry.mmPerPoint)
            for (a, b) in zip(projected, projected.dropFirst()) {
                let inPlane = Double(hypot(b.point.x - a.point.x, b.point.y - a.point.y)) * geometry.mmPerPoint
                let along = abs(a.offsetMM) < 0.6 && abs(b.offsetMM) < 0.6 && abs(b.offsetMM - a.offsetMM) < 0.3 * inPlane
                if along {
                    strokes.append(Stroke(path: Self.polyline([a.point, b.point]), color: Lime.nerve, width: 2))
                } else if (a.offsetMM < 0) != (b.offsetMM < 0) {
                    let t = CGFloat(a.offsetMM / (a.offsetMM - b.offsetMM))
                    let hit = CGPoint(x: a.point.x + (b.point.x - a.point.x) * t, y: a.point.y + (b.point.y - a.point.y) * t)
                    strokes.append(Stroke(path: Self.dot(hit, radius: radius), color: Lime.nerve, width: 1.5))
                }
            }
        }
        if handles {
            for q in control.compactMap({ geometry.screen($0)?.point }) {
                strokes.append(Stroke(path: Self.dot(q, radius: 3.5), color: Lime.nerve, fill: true))
            }
        }
    }

    mutating func implant(_ implant: Implant, catalog: ImplantCatalog?, geometry: PaneGeometry,
                          selected: Bool, handles: Bool) {
        let color = selected ? Lime.accent : Color.white
        let platform = geometry.screen(implant.geometry.transform.translation)
        let apex = geometry.screen(ImplantPlanning.apex(of: implant))
        if let plane = geometry.plane {
            if let catalog,
               let cut = try? ImplantSections.intersect(implant, originMM: plane.centerMM, normal: plane.normal, catalog: catalog) {
                let points = cut.verticesMM.compactMap { geometry.screen($0)?.point }
                strokes.append(Stroke(path: Self.polyline(points, closed: cut.isClosed), color: color, width: selected ? 2 : 1.2))
            }
        } else if let platform, let apex {
            let width = CGFloat(max(2, implant.diameterMM / geometry.mmPerPoint))
            strokes.append(Stroke(path: Self.polyline([platform.point, apex.point]), color: color.opacity(0.55), width: width))
        }
        if handles, let platform, let apex {
            strokes.append(Stroke(path: Self.polyline([platform.point, apex.point]), color: color.opacity(0.7), width: 0.8, dash: [3, 3]))
            strokes.append(Stroke(path: Self.dot(platform.point, radius: 4), color: color, fill: true))
            strokes.append(Stroke(path: Self.dot(apex.point, radius: 5), color: color, width: 1.5))
        }
    }

    /// Una misura compare solo dove tutti i suoi punti stanno sulla sezione.
    mutating func measure(_ points: [LPSPoint], text: String?, geometry: PaneGeometry, color: Color) {
        let projected = points.compactMap { geometry.screen($0) }
        guard geometry.plane != nil, projected.count == points.count, projected.allSatisfy({ abs($0.offsetMM) < 1 }) else { return }
        let q = projected.map { $0.point }
        strokes.append(Stroke(path: Self.polyline(q), color: color, width: 1.5))
        for p in q { strokes.append(Stroke(path: Self.dot(p, radius: 2.5), color: color, fill: true)) }
        if let text, let last = q.last { labels.append(Label(text: text, point: CGPoint(x: last.x + 8, y: last.y - 8), color: color)) }
    }
}

struct PaneOverlayView: View {
    let overlay: PaneOverlay
    var body: some View {
        Canvas { context, _ in
            for s in overlay.strokes {
                if s.fill { context.fill(s.path, with: .color(s.color)) }
                else { context.stroke(s.path, with: .color(s.color), style: StrokeStyle(lineWidth: s.width, lineCap: .round, lineJoin: .round, dash: s.dash)) }
            }
            for l in overlay.labels {
                context.draw(Text(l.text).font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundColor(l.color), at: l.point, anchor: .leading)
            }
        }
        .allowsHitTesting(false)
    }
}
#endif
