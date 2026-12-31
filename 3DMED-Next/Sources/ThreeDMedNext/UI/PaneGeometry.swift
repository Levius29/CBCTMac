#if os(macOS)
import SwiftUI
import Core
import Imaging
import Implants

/// Lega i punti a schermo di un riquadro ai millimetri del paziente.
struct PaneGeometry {
    /// Dove va l'immagine, in punti del riquadro. Per le sezioni piane è tutto il riquadro.
    let rect: CGRect
    let plane: Plane?
    let arch: PreparedArch?
    let heightMM: Double
    let mmPerPoint: Double

    func screen(_ p: LPSPoint) -> (point: CGPoint, offsetMM: Double)? {
        if let plane {
            let q = plane.project(p)
            return (CGPoint(x: rect.minX + CGFloat(q.u) * rect.width, y: rect.minY + CGFloat(q.v) * rect.height), q.offsetMM)
        }
        guard let arch, let s = arch.closestStationMM(to: p), let sample = try? arch.sample(atMM: s) else { return nil }
        let v = 0.5 - (p.z - sample.point.z) / heightMM
        return (CGPoint(x: rect.minX + CGFloat(s / arch.lengthMM) * rect.width, y: rect.minY + CGFloat(v) * rect.height), 0)
    }

    func world(_ q: CGPoint) -> LPSPoint? {
        let u = Double((q.x - rect.minX) / rect.width), v = Double((q.y - rect.minY) / rect.height)
        if let plane { return plane.point(u: u, v: v) }
        guard let arch, u >= 0, u <= 1 else { return nil }
        return try? arch.panoramicPoint(arcMM: u * arch.lengthMM, verticalOffsetMM: (0.5 - v) * heightMM)
    }

    /// L'arcata usata per panoramica e sezioni: curva morbida, portata a metà altezza del volume.
    static func arch(_ control: [LPSPoint], in grid: VolumeGrid) -> PreparedArch? {
        guard control.count >= 2 else { return nil }
        let z = grid.centerMM.z
        let points = SmoothCurve.through(control, samplesPerSpan: 12).map { LPSPoint($0.x, $0.y, z) }
        return try? PreparedArch(ArchCurve(points: points))
    }

    /// Altezza che copre tutto il volume attorno al suo centro.
    static func fullHeight(_ grid: VolumeGrid) -> Double {
        let range = grid.extent(along: .init(0, 0, 1))
        return max(1, 2 * max(abs(range.lowerBound), abs(range.upperBound)))
    }

    @MainActor static func make(pane: PaneID, size: CGSize, grid: VolumeGrid, focus: LPSPoint,
                                arch: PreparedArch?, implant: Implant?, viewer: ViewerState) -> PaneGeometry? {
        guard size.width > 20, size.height > 20 else { return nil }
        let zoom = viewer.zoom[pane] ?? 1, pan = viewer.pan[pane] ?? .zero
        let height = fullHeight(grid)

        if pane == .panorex {
            guard let arch else { return nil }
            let viewWidth = Double(size.width), viewHeight = Double(size.height)
            let scale: Double = min(viewWidth / arch.lengthMM, viewHeight / height) * zoom
            let w: Double = arch.lengthMM * scale, h: Double = height * scale
            let x: Double = (viewWidth - w) / 2 - Double(pan.width) * scale
            let y: Double = (viewHeight - h) / 2 - Double(pan.height) * scale
            let rect = CGRect(x: x, y: y, width: w, height: h)
            return PaneGeometry(rect: rect, plane: nil, arch: arch, heightMM: height, mmPerPoint: 1 / scale)
        }

        guard let base = basePlane(pane: pane, grid: grid, focus: focus, arch: arch, implant: implant, height: height,
                                   spacing: viewer.crossSpacing),
              let plane = try? base.viewport(width: Double(size.width), height: Double(size.height), zoom: zoom,
                                             panRightMM: Double(pan.width), panDownMM: Double(pan.height)) else { return nil }
        return PaneGeometry(rect: CGRect(origin: .zero, size: size), plane: plane, arch: nil,
                            heightMM: plane.heightMM, mmPerPoint: plane.widthMM / Double(size.width))
    }

    private static func basePlane(pane: PaneID, grid: VolumeGrid, focus: LPSPoint, arch: PreparedArch?,
                                  implant: Implant?, height: Double, spacing: Double) -> Plane? {
        switch pane {
        case .axial: return try? Plane.anatomical(.axial, at: focus, in: grid)
        case .coronal: return try? Plane.anatomical(.coronal, at: focus, in: grid)
        case .sagittal: return try? Plane.anatomical(.sagittal, at: focus, in: grid)
        case .volume, .panorex: return nil
        case .cross(let k):
            guard let arch else { return nil }
            let station = (arch.closestStationMM(to: focus) ?? arch.lengthMM / 2) + Double(k) * spacing
            return try? arch.crossSection(atMM: min(arch.lengthMM, max(0, station)), widthMM: 30, heightMM: height)
        case .buccolingual, .mesiodistal:
            let sample = arch.flatMap { a in
                a.closestStationMM(to: implant?.geometry.transform.translation ?? focus).flatMap { try? a.sample(atMM: $0) }
            }
            let outward = sample?.outward ?? LPSPoint(0, -1, 0)
            let tangent = sample?.tangent ?? LPSPoint(1, 0, 0)
            let side = pane == .buccolingual ? outward : tangent
            if let implant {
                // La sezione contiene l'asse dell'impianto, con il lato superiore in alto.
                let axis = ImplantPlanning.axis(of: implant)
                let down = axis.z > 0 ? LPSPoint(-axis.x, -axis.y, -axis.z) : axis
                let center = implant.geometry.transform.translation.moved(axis, by: implant.lengthMM / 2)
                return try? Plane.containing(down: down, side: side, center: center,
                                             widthMM: 30, heightMM: max(40, implant.lengthMM * 2.5))
            }
            let center = sample.map { LPSPoint($0.point.x, $0.point.y, grid.centerMM.z) } ?? focus
            return try? Plane.containing(down: .init(0, 0, -1), side: side, center: center,
                                         widthMM: 40, heightMM: height)
        }
    }
}
#endif
