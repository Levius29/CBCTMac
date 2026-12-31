#if os(macOS)
import SwiftUI
import Core
import Imaging
import Implants
import Registration

/// Un riquadro 2D: sezione anatomica, panoramica o sezione dell'arcata, collegato agli altri.
@MainActor struct SlicePane: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var viewer: ViewerState
    let pane: PaneID
    @StateObject private var renderer = SliceRenderer()
    @State private var gesture: DragKind?
    @State private var outline: ScanOutline?

    /// I contorni delle scansioni, con il piano su cui sono stati tagliati.
    private struct ScanOutline { let origin, normal: LPSPoint; let segments: [SectionSegment] }

    private enum DragKind {
        case click(CGPoint)
        case focus, pan, contrast
        case archPoint(index: Int, origin: LPSPoint, start: LPSPoint)
        case nervePoint(id: UUID, index: Int, origin: LPSPoint, start: LPSPoint)
        case implant(Implant, start: LPSPoint, rotating: Bool)
    }

    init(workspace: Workspace, viewer: ViewerState, pane: PaneID) {
        self.workspace = workspace; self.viewer = viewer; self.pane = pane
    }

    private var grid: VolumeGrid? { workspace.exam?.grid }
    private var implants: [Implant] { workspace.store.value.implants }

    private var archControl: [LPSPoint] {
        if let editing = viewer.editing, editing.id == workspace.store.value.archCurves.first?.id { return editing.points }
        if viewer.tool == .arch, !viewer.draft.isEmpty { return viewer.draft }
        guard let curve = workspace.store.value.archCurves.first else { return [] }
        return curve.points.map { curve.geometry.transform.applying(to: $0) }
    }
    private func nerveControl(_ nerve: Nerve) -> [LPSPoint] {
        if let editing = viewer.editing, editing.id == nerve.id { return editing.points }
        return nerve.points.map { nerve.geometry.transform.applying(to: $0) }
    }
    private var selectedImplant: Implant? { implants.first { $0.id == workspace.selectedObject } }

    var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { proxy in content(size: proxy.size) }
            if case .cross(let k) = pane {
                Text(offsetLabel(k)).font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(k == 0 ? Lime.accent : Lime.secondary)
                    .frame(maxWidth: .infinity).frame(height: 20).background(Lime.surface)
            }
        }
        .modifier(PaneCard(active: pane == .cross(0)))
    }

    private func offsetLabel(_ k: Int) -> String {
        let text = k == 0 ? "0,0" : String(format: "%+.1f", Double(k) * viewer.crossSpacing)
        return text.replacingOccurrences(of: ".", with: ",") + " mm"
    }

    /// Sposta il cursore lungo l'arcata di un intervallo tra sezioni.
    private func step(_ direction: Double) {
        guard let grid, let arch = PaneGeometry.arch(archControl, in: grid) else { return }
        let focus = workspace.focusLPS ?? grid.centerMM
        guard let station = arch.closestStationMM(to: focus),
              let sample = try? arch.sample(atMM: min(arch.lengthMM, max(0, station + direction * viewer.crossSpacing))) else { return }
        move(to: LPSPoint(sample.point.x, sample.point.y, focus.z), grid: grid)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "cube").font(.system(size: 11)).foregroundStyle(Lime.secondary)
            Text(pane.title).font(.system(size: 12, weight: .semibold))
            Spacer()
            if pane == .cross(0) {
                Button { step(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(.plain).help("Sezione precedente")
                Button { step(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(.plain).help("Sezione successiva")
            }
            if (viewer.zoom[pane] ?? 1) != 1 || viewer.pan[pane] != nil {
                Button("Adatta") { viewer.zoom[pane] = nil; viewer.pan[pane] = nil }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Lime.accent)
            }
            Button { viewer.maximized = viewer.maximized == pane ? nil : pane } label: {
                Image(systemName: viewer.maximized == pane ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(Lime.secondary)
            .help(viewer.maximized == pane ? "Torna ai riquadri" : "Ingrandisci")
        }
        .padding(.horizontal, 10).frame(height: 28).background(Lime.surface)
    }

    @ViewBuilder private func content(size: CGSize) -> some View {
        if let grid {
            let focus = workspace.focusLPS ?? grid.centerMM
            let control = archControl
            let arch = PaneGeometry.arch(control, in: grid)
            if let geometry = PaneGeometry.make(pane: pane, size: size, grid: grid, focus: focus, arch: arch,
                                                implant: selectedImplant, viewer: viewer) {
                picture(geometry: geometry, size: size, grid: grid, focus: focus, control: control)
            } else {
                Text(arch == nil ? "Traccia l'arcata nella fase Denti" : "Vista non disponibile")
                    .font(.system(size: 12)).foregroundStyle(Lime.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func picture(geometry: PaneGeometry, size: CGSize, grid: VolumeGrid, focus: LPSPoint,
                         control: [LPSPoint]) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black
            if let image = renderer.image {
                Image(decorative: image, scale: 1).resizable().interpolation(.medium)
                    .frame(width: geometry.rect.width, height: geometry.rect.height)
                    .offset(x: geometry.rect.minX, y: geometry.rect.minY)
            }
            PaneOverlayView(overlay: marks(geometry: geometry, size: size, focus: focus, control: control))
            orientation(geometry)
            MouseSurface { handle($0, geometry: geometry, grid: grid) }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
        .task(id: renderKey(geometry)) { render(geometry, grid: grid) }
        .task(id: outlineKey(geometry)) { await updateOutline(geometry) }
    }

    private func orientation(_ geometry: PaneGeometry) -> some View {
        let labels = geometry.plane?.labels
        return ZStack {
            VStack { Text(labels?.top ?? ""); Spacer(); Text(labels?.bottom ?? "") }
            HStack { Text(labels?.left ?? "R"); Spacer(); Text(labels?.right ?? "L") }
        }
        .font(.system(size: 11, weight: .bold)).foregroundStyle(Lime.reference)
        .padding(4).allowsHitTesting(false)
    }

    private func marks(geometry: PaneGeometry, size: CGSize, focus: LPSPoint, control: [LPSPoint]) -> PaneOverlay {
        var result = PaneOverlay()
        let c = workspace.store.value
        result.crosshair(focus, pane: pane, geometry: geometry, size: size)
        if pane == .axial, !control.isEmpty {
            result.arch(control, focus: focus, geometry: geometry, handles: viewer.tool == .arch)
        }
        for nerve in c.nerves {
            result.nerve(nerveControl(nerve), radiusMM: ViewerState.radius(of: nerve), geometry: geometry,
                         handles: viewer.tool == .nerve)
        }
        if viewer.tool == .nerve, !viewer.draft.isEmpty {
            result.nerve(viewer.draft, radiusMM: viewer.nerveDiameter / 2, geometry: geometry, handles: true)
        }
        for stored in c.implants {
            let shown = viewer.implantPreview?.id == stored.id ? viewer.implantPreview ?? stored : stored
            let selected = workspace.selectedObject == stored.id
            result.implant(shown, catalog: viewer.catalog, geometry: geometry, selected: selected,
                           handles: viewer.tool == .implant && selected)
        }
        if viewer.showScanContours, let outline, let plane = geometry.plane, outline.normal == plane.normal,
           abs(plane.project(outline.origin).offsetMM) < 1e-6 {
            var path = Path()
            for segment in outline.segments {
                guard let a = geometry.screen(segment.a)?.point, let b = geometry.screen(segment.b)?.point else { continue }
                path.move(to: a); path.addLine(to: b)
            }
            result.strokes.append(PaneOverlay.Stroke(path: path,
                color: workspace.registrationPreview == nil ? Color.green : Lime.reference, width: 1))
        }
        for m in workspace.store.value.measures ?? [] { result.measure(m.points, text: m.text, geometry: geometry, color: .white) }
        if viewer.tool == .distance || viewer.tool == .angle, !viewer.draft.isEmpty {
            result.measure(viewer.draft, text: nil, geometry: geometry, color: Lime.accent)
        }
        return result
    }

    private func outlineKey(_ g: PaneGeometry) -> [Double] {
        guard viewer.showScanContours, let plane = g.plane else { return [] }
        var key = [plane.centerMM.x, plane.centerMM.y, plane.centerMM.z, plane.normal.x, plane.normal.y, plane.normal.z]
        for scan in workspace.sectionScans {
            let t = scan.transform
            key += [t.translation.x, t.translation.y, t.translation.z, t.qx, t.qy, t.qz, t.qw,
                    Double(scan.mesh?.vertices.count ?? 0), Double(scan.id.hashValue)]
        }
        return key
    }

    private func updateOutline(_ g: PaneGeometry) async {
        guard viewer.showScanContours, let plane = g.plane, !workspace.sectionScans.isEmpty else { outline = nil; return }
        let scans = workspace.sectionScans, origin = plane.centerMM, normal = plane.normal
        let segments = await Task.detached(priority: .userInitiated) {
            scans.flatMap { object -> [SectionSegment] in
                guard let mesh = object.mesh else { return [] }
                return (try? ScanSections.contour(mesh: mesh, pose: object.transform, origin: origin, normal: normal)) ?? []
            }
        }.value
        guard !Task.isCancelled else { return }
        outline = ScanOutline(origin: origin, normal: normal, segments: segments)
    }

    private func pixelSize(_ rect: CGRect, limit: CGFloat) -> (Int, Int) {
        let scale = min(1, limit / max(rect.width, rect.height))
        return (max(1, Int(rect.width * scale)), max(1, Int(rect.height * scale)))
    }

    /// Tutto ciò che cambia l'immagine; il resto (cursore, segni) si ridisegna senza ricalcolarla.
    private func renderKey(_ g: PaneGeometry) -> [Double] {
        var key = [viewer.windowCenter, viewer.windowWidth]
        if let plane = g.plane {
            for p in [plane.centerMM, plane.rightAxis, plane.downAxis] { key += [p.x, p.y, p.z] }
            let px = pixelSize(g.rect, limit: 640)
            key += [plane.widthMM, plane.heightMM, Double(px.0), Double(px.1)]
        } else if let arch = g.arch {
            let px = pixelSize(g.rect, limit: 900)
            key += [viewer.slabMM, g.heightMM, arch.lengthMM, Double(px.0), Double(px.1)]
            for f in [0.0, 0.25, 0.5, 0.75, 1.0] {
                if let s = try? arch.sample(atMM: f * arch.lengthMM) { key += [s.point.x, s.point.y] }
            }
        }
        return key
    }

    private func render(_ g: PaneGeometry, grid: VolumeGrid) {
        let center = viewer.windowCenter, width = viewer.windowWidth, slab = viewer.slabMM
        let inverted = workspace.exam?.monochromeInverted ?? false
        if let plane = g.plane {
            let px = pixelSize(g.rect, limit: 640)
            renderer.submit {
                guard let slice = try? Reconstruction.slice(grid, plane: plane, width: px.0, height: px.1) else { return nil }
                return SliceRenderer.bitmap(slice, center: center, width: width, inverted: inverted)
            }
        } else if let arch = g.arch {
            let px = pixelSize(g.rect, limit: 900), height = g.heightMM
            renderer.submit {
                guard let image = try? Reconstruction.panoramic(grid, arch: arch, width: px.0, height: px.1,
                        heightMM: height, thicknessMM: slab, mode: .mean) else { return nil }
                return SliceRenderer.bitmap(image, center: center, width: width, inverted: inverted)
            }
        }
    }

    // MARK: - Mouse e rotella

    private func handle(_ action: PointerAction, geometry: PaneGeometry, grid: VolumeGrid) {
        switch action {
        case .down(let e): down(e, geometry: geometry, grid: grid)
        case .drag(let e): drag(e, geometry: geometry, grid: grid)
        case .up(let e): up(e, geometry: geometry, grid: grid)
        case .magnify(let amount): viewer.zoomBy(max(0.5, 1 + Double(amount)), in: pane)
        case .scroll(let steps, let zoomDelta):
            if zoomDelta != 0 { viewer.zoomBy(exp(Double(zoomDelta) * 0.01), in: pane) }
            if steps != 0 { scroll(steps, geometry: geometry, grid: grid) }
        }
    }

    private func move(to point: LPSPoint?, grid: VolumeGrid) {
        guard let point, grid.interpolated(at: point) != nil else { return }
        workspace.focusLPS = point
    }

    private func scroll(_ steps: Int, geometry: PaneGeometry, grid: VolumeGrid) {
        let focus = workspace.focusLPS ?? grid.centerMM
        switch pane {
        case .axial, .coronal, .sagittal:
            guard let plane = geometry.plane else { return }
            move(to: focus.moved(plane.normal, by: Double(steps) * grid.minimumSpacingMM), grid: grid)
        default:
            guard let arch = PaneGeometry.arch(archControl, in: grid), let station = arch.closestStationMM(to: focus),
                  let sample = try? arch.sample(atMM: min(arch.lengthMM, max(0, station + Double(steps) * 0.5))) else { return }
            move(to: LPSPoint(sample.point.x, sample.point.y, focus.z), grid: grid)
        }
    }

    private func nearest(_ points: [LPSPoint], to q: CGPoint, geometry: PaneGeometry, radius: CGFloat = 9) -> Int? {
        var best: (Int, CGFloat)?
        for (i, p) in points.enumerated() {
            guard let s = geometry.screen(p), abs(s.offsetMM) < 4 else { continue }
            let d = hypot(s.point.x - q.x, s.point.y - q.y)
            if d <= radius, d < (best?.1 ?? .infinity) { best = (i, d) }
        }
        return best?.0
    }

    /// Impianto sotto il puntatore: `rotating` se si è preso l'apice.
    private func implant(at q: CGPoint, geometry: PaneGeometry) -> (Implant, Bool)? {
        let ordered = implants.sorted { a, _ in a.id == workspace.selectedObject }
        for implant in ordered {
            guard let top = geometry.screen(implant.geometry.transform.translation),
                  let tip = geometry.screen(ImplantPlanning.apex(of: implant)) else { continue }
            // Si prende solo ciò che la sezione attraversa: non un impianto proiettato da lontano.
            let near = top.offsetMM * tip.offsetMM <= 0 || min(abs(top.offsetMM), abs(tip.offsetMM)) <= implant.diameterMM
            guard near || implant.id == workspace.selectedObject else { continue }
            let a = top.point, b = tip.point
            if hypot(b.x - q.x, b.y - q.y) <= 9 { return (implant, true) }
            let ab = CGPoint(x: b.x - a.x, y: b.y - a.y)
            let length = max(1, ab.x * ab.x + ab.y * ab.y)
            let t = max(0, min(1, ((q.x - a.x) * ab.x + (q.y - a.y) * ab.y) / length))
            let reach = CGFloat(max(7, implant.diameterMM / geometry.mmPerPoint / 2))
            if hypot(a.x + ab.x * t - q.x, a.y + ab.y * t - q.y) <= reach { return (implant, false) }
        }
        return nil
    }

    private func down(_ e: PointerEvent, geometry: PaneGeometry, grid: VolumeGrid) {
        if e.button == 1 { gesture = .contrast; return }
        if e.button == 2 || e.option { gesture = .pan; return }
        switch viewer.tool {
        case .navigate:
            if e.clicks == 2 { viewer.maximized = viewer.maximized == pane ? nil : pane; gesture = nil; return }
            if let hit = implant(at: e.point, geometry: geometry) { workspace.selectedObject = hit.0.id }
            gesture = .focus
            move(to: geometry.world(e.point), grid: grid)
        case .pan: gesture = .pan
        case .contrast: gesture = .contrast
        case .distance, .angle: gesture = .click(e.point)
        case .arch:
            if viewer.draft.isEmpty, pane == .axial, let i = nearest(archControl, to: e.point, geometry: geometry),
               let curve = workspace.store.value.archCurves.first, let start = geometry.world(e.point) {
                let points = archControl
                viewer.editing = (curve.id, points); gesture = .archPoint(index: i, origin: points[i], start: start)
            } else {
                gesture = .click(e.point)
            }
        case .nerve:
            if viewer.draft.isEmpty {
                for nerve in workspace.store.value.nerves {
                    let points = nerveControl(nerve)
                    if let i = nearest(points, to: e.point, geometry: geometry), let start = geometry.world(e.point) {
                        viewer.editing = (nerve.id, points)
                        gesture = .nervePoint(id: nerve.id, index: i, origin: points[i], start: start)
                        return
                    }
                }
            }
            gesture = .click(e.point)
        case .implant:
            if let hit = implant(at: e.point, geometry: geometry), let start = geometry.world(e.point) {
                workspace.selectedObject = hit.0.id
                gesture = .implant(hit.0, start: start, rotating: hit.1)
            } else {
                gesture = .click(e.point)
            }
        }
    }

    private func drag(_ e: PointerEvent, geometry: PaneGeometry, grid: VolumeGrid) {
        switch gesture {
        case .focus: move(to: geometry.world(e.point), grid: grid)
        case .pan:
            let old = viewer.pan[pane] ?? .zero
            let scale = CGFloat(geometry.mmPerPoint)
            viewer.pan[pane] = CGSize(width: old.width - e.delta.width * scale,
                                      height: old.height - e.delta.height * scale)
        case .contrast:
            let step = max(1, viewer.windowWidth / 300)
            viewer.windowWidth = max(1, viewer.windowWidth + Double(e.delta.width) * step)
            viewer.windowCenter += Double(e.delta.height) * step
        case .archPoint(let i, let origin, let start), .nervePoint(_, let i, let origin, let start):
            guard var editing = viewer.editing, editing.points.indices.contains(i),
                  let now = geometry.world(e.point) else { return }
            // Si applica lo spostamento, non la posizione: il punto resta alla sua profondità.
            editing.points[i] = origin.adding(now.vector(from: start))
            viewer.editing = editing
        case .implant(let original, let start, let rotating):
            guard let now = geometry.world(e.point) else { return }
            let delta = now.vector(from: start)
            var changed = original
            if rotating {
                let apex = ImplantPlanning.apex(of: original).adding(delta)
                let axis = apex.vector(from: original.geometry.transform.translation)
                guard let pose = ImplantPlanning.aligned(original.geometry.transform, axisToward: axis) else { return }
                changed.geometry.transform = pose
            } else {
                changed.geometry.transform.translation = original.geometry.transform.translation.adding(delta)
            }
            viewer.implantPreview = changed
        case .click(let start):
            if hypot(e.point.x - start.x, e.point.y - start.y) > 4 { gesture = nil }
        case nil: break
        }
    }

    private func up(_ e: PointerEvent, geometry: PaneGeometry, grid: VolumeGrid) {
        defer { gesture = nil; viewer.editing = nil; viewer.implantPreview = nil }
        switch gesture {
        case .archPoint(let i, let origin, _):
            if let editing = viewer.editing, editing.points.indices.contains(i), editing.points[i] != origin {
                workspace.setArch(editing.points)
            }
        case .nervePoint(let id, let i, let origin, _):
            if let editing = viewer.editing, editing.points.indices.contains(i), editing.points[i] != origin {
                viewer.replaceNerve(id, points: editing.points, in: workspace)
            }
        case .implant(let original, _, _):
            guard let preview = viewer.implantPreview, preview != original else { return }
            workspace.performStoreEdit { try ImplantPlanning.setPose(original.id, pose: preview.geometry.transform, store: &$0) }
        case .click:
            guard let p = geometry.world(e.point), grid.interpolated(at: p) != nil else { return }
            clicked(p)
        default: break
        }
    }

    private func clicked(_ p: LPSPoint) {
        switch viewer.tool {
        case .distance, .angle:
            guard pane != .panorex else { return }
            viewer.draft.append(p)
            if viewer.draft.count == (viewer.tool == .angle ? 3 : 2) {
                let measure = CaseMeasure(points: viewer.draft)
                if workspace.performStoreEdit({ store in try store.edit { $0.measures = ($0.measures ?? []) + [measure] } }) { viewer.draft = [] }
            }
        case .arch:
            if pane == .axial { viewer.draft.append(p) }
        case .nerve:
            viewer.draft.append(p); workspace.focusLPS = p
        case .implant:
            viewer.addImplant(at: p, in: workspace)
        case .navigate, .pan, .contrast:
            break
        }
    }
}
#endif
