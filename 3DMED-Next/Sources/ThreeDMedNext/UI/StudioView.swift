#if os(macOS)
import SwiftUI
import Core
import Imaging
import Implants

enum StudioPhase: String, CaseIterable, Identifiable {
    case exam = "Esame", teeth = "Denti", implants = "Impianti", mua = "MUA", bar = "Barra", guide = "Dima"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .exam: return "cube"
        case .teeth: return "mouth"
        case .implants: return "screwdriver"
        case .mua: return "cylinder.split.1x2"
        case .bar: return "point.3.connected.trianglepath.dotted"
        case .guide: return "shippingbox"
        }
    }
    var tools: [ViewerTool] {
        switch self {
        case .exam: return [.navigate, .pan, .contrast, .distance, .angle]
        case .teeth: return [.navigate, .pan, .contrast, .distance, .angle, .arch, .nerve]
        case .implants: return [.navigate, .pan, .contrast, .distance, .angle, .nerve, .implant]
        case .mua, .bar, .guide: return []
        }
    }
}

/// La schermata di lavoro: barra in alto, strumenti a sinistra, viste al centro, fase a destra.
@MainActor struct StudioView: View {
    @ObservedObject var workspace: Workspace
    @StateObject private var viewer = ViewerState()
    @State private var phase: StudioPhase = .exam
    @State private var generalRegistration = false

    init(workspace: Workspace) { self.workspace = workspace }

    private static let slicePanes: [PaneID] = [.axial, .coronal, .sagittal, .panorex, .buccolingual, .mesiodistal]
        + (-1...1).map { PaneID.cross($0) }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle().fill(Lime.line).frame(height: 1)
            phaseTabs
            Rectangle().fill(Lime.line).frame(height: 1)
            HStack(spacing: 0) {
                if !phase.tools.isEmpty { toolRail }
                canvas
                sidePanel.frame(width: 320)
            }
            statusBar
        }
        .background(Lime.background)
        .tint(Lime.accent)
        .preferredColorScheme(.dark)
        .onAppear { viewer.reset(for: workspace.exam?.grid) }
        .onChange(of: workspace.store.value.volume?.id) { _, _ in viewer.reset(for: workspace.exam?.grid) }
        .onChange(of: workspace.store.value.id) { _, _ in viewer.reset(for: workspace.exam?.grid) }
        .onChange(of: phase) { _, new in enter(new) }
        .alert("Operazione non riuscita", isPresented: Binding(get: { workspace.error != nil }, set: { if !$0 { workspace.error = nil } })) {
            Button("OK") { workspace.error = nil }
        } message: { Text(workspace.error ?? "") }
    }

    private func enter(_ new: StudioPhase) {
        viewer.tool = .navigate; viewer.draft = []; viewer.maximized = nil; viewer.resetViews()
        if new != .exam {
            workspace.setRegistrationScene(nil)
            generalRegistration = false
            if workspace.facePickMode != .combined { workspace.selectPickMode(.combined) }
        }
        if new != .mua { workspace.muaPreviewItems = [] }
        workspace.designPreviewItems = []
    }

    // MARK: - Barre

    private var topBar: some View {
        ZStack {
            HStack(spacing: 7) {
                Image(systemName: "square.3.layers.3d").foregroundStyle(Lime.accent)
                Text("3DMED Next")
            }
            .font(.system(size: 17, weight: .bold))
            HStack(spacing: 8) {
                fileButtons
                undoButtons
                Spacer(minLength: 160)
                TextField("Nome caso", text: caseName).textFieldStyle(.roundedBorder).frame(maxWidth: 170)
            }
        }
        .padding(.horizontal, 12).frame(height: 46).background(Lime.surface)
    }

    private var caseName: Binding<String> {
        Binding(get: { workspace.store.value.name }, set: { name in workspace.edit { $0.name = name } })
    }

    private var phaseTabs: some View {
        HStack(spacing: 0) {
            ForEach(StudioPhase.allCases) { item in
                Button { phase = item } label: {
                    Label(item.rawValue, systemImage: item.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 22).padding(.vertical, 6)
                        .foregroundStyle(phase == item ? Lime.onAccent : Color.white)
                        .background(phase == item ? Lime.accent : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                if item != .guide { Rectangle().fill(Lime.line).frame(width: 1, height: 18) }
            }
        }
        .padding(.horizontal, 12).frame(height: 44).background(Lime.surface)
    }

    private var fileButtons: some View {
        HStack(spacing: 8) {
            Button("Apri TAC") { workspace.importDICOM() }
                .buttonStyle(LimeButtonStyle(filled: workspace.exam == nil))
                .disabled(workspace.loading || workspace.exam != nil)
                .help(workspace.exam == nil ? "Cartella, file DICOM o DICOMDIR" : "Per un'altra TAC apri un nuovo caso")
            Button("Nuovo") { workspace.requestNewCase() }.buttonStyle(LimeButtonStyle()).disabled(workspace.loading)
            Button("Apri caso") { workspace.open() }.buttonStyle(LimeButtonStyle()).disabled(workspace.loading)
            Button("Salva") { workspace.save() }.buttonStyle(LimeButtonStyle()).disabled(workspace.loading)
        }
    }

    private var undoButtons: some View {
        HStack(spacing: 4) {
            Button { workspace.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(LimeButtonStyle()).disabled(!workspace.store.canUndo).help("Annulla")
            Button { workspace.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .buttonStyle(LimeButtonStyle()).disabled(!workspace.store.canRedo).help("Ripristina")
        }
    }

    private var toolRail: some View {
        VStack(spacing: 8) {
            ForEach(phase.tools) { tool in
                Button { viewer.tool = tool } label: {
                    Image(systemName: tool.symbol).font(.system(size: 17))
                        .frame(width: 40, height: 40)
                        .foregroundStyle(viewer.tool == tool ? Lime.onAccent : Color.white)
                        .background(viewer.tool == tool ? Lime.accent : Lime.raised, in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("\(tool.rawValue): \(tool.hint)").disabled(workspace.exam == nil)
            }
            Spacer()
        }
        .padding(.horizontal, 10).padding(.vertical, 12).background(Lime.surface)
    }

    private var statusBar: some View {
        HStack(spacing: 14) {
            if workspace.loading {
                ProgressView().controlSize(.small)
                Text(workspace.loadingStatus ?? "Lettura in corso")
                if !workspace.saving {
                    Button("Annulla") { workspace.cancelImport() }.buttonStyle(.plain).foregroundStyle(Lime.accent)
                }
            } else if !phase.tools.isEmpty {
                Text("\(viewer.tool.rawValue): \(viewer.tool.hint)")
            }
            Spacer()
            if let p = workspace.focusLPS {
                if let value = workspace.exam?.grid.interpolated(at: p) { Text("\(Int(value)) GV") }
                Text(String(format: "LPS %.1f  %.1f  %.1f mm", p.x, p.y, p.z))
            }
            Text("Solo locale · prototipo, non per uso clinico")
        }
        .font(.system(size: 11).monospacedDigit()).foregroundStyle(Lime.secondary)
        .padding(.horizontal, 12).frame(height: 24).background(Lime.surface)
    }

    // MARK: - Viste

    /// Posizione di ogni riquadro. Chi non compare non è a schermo.
    private func layout(_ size: CGSize) -> [PaneID: CGRect] {
        let w = size.width, h = size.height
        func cell(_ x: CGFloat, _ y: CGFloat, _ cw: CGFloat, _ ch: CGFloat) -> CGRect {
            CGRect(x: x * w, y: y * h, width: max(1, cw * w - 8), height: max(1, ch * h - 8))
        }
        let full = CGRect(origin: .zero, size: CGSize(width: max(1, w - 8), height: max(1, h - 8)))
        // In registrazione si vede il 3D; con un'anteprima tornano anche le sezioni, per controllarla.
        if workspace.registrationScene != nil, workspace.registrationPreview == nil { return [.volume: full] }
        if phase.tools.isEmpty { return [.volume: full] }
        guard workspace.exam != nil else { return [.volume: full] }
        let third: CGFloat = 1.0 / 3
        if let big = viewer.maximized {
            if big == .volume {
                return [.volume: cell(0, 0, 1, 0.66), .coronal: cell(0, 0.66, third, 0.34),
                        .axial: cell(third, 0.66, third, 0.34), .sagittal: cell(2 * third, 0.66, third, 0.34)]
            }
            return [big: full]
        }
        switch phase {
        case .exam:
            return [.coronal: cell(0, 0, 0.5, 0.5), .axial: cell(0.5, 0, 0.5, 0.5),
                    .sagittal: cell(0, 0.5, 0.5, 0.5), .volume: cell(0.5, 0.5, 0.5, 0.5)]
        case .teeth:
            var rects: [PaneID: CGRect] = [.panorex: cell(0, 0, 1, 0.55), .axial: cell(0, 0.55, 0.3, 0.45),
                                           .volume: cell(0.72, 0.55, 0.28, 0.45)]
            for k in -1...1 { rects[.cross(k)] = cell(0.3 + CGFloat(k + 1) * 0.14, 0.55, 0.14, 0.45) }
            return rects
        case .implants:
            return [.axial: cell(0, 0, 0.34, 0.6), .buccolingual: cell(0.34, 0, 0.33, 0.6),
                    .mesiodistal: cell(0.67, 0, 0.33, 0.6),
                    .panorex: cell(0, 0.6, 0.5, 0.4), .volume: cell(0.5, 0.6, 0.5, 0.4)]
        case .mua, .bar, .guide:
            return [.volume: full]
        }
    }

    private var canvas: some View {
        GeometryReader { proxy in
            let rects = layout(proxy.size)
            ZStack(alignment: .topLeading) {
                ForEach(Self.slicePanes, id: \.self) { pane in
                    if let r = rects[pane] {
                        SlicePane(workspace: workspace, viewer: viewer, pane: pane)
                            .id(workspace.store.value.volume?.id)
                            .frame(width: r.width, height: r.height)
                            .position(x: r.midX, y: r.midY)
                    }
                }
                // La vista 3D resta sempre la stessa, così il volume non viene ricaricato a ogni cambio di fase.
                volumePane(rects[.volume])
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .clipped()
        }
        // Lo spazio tra riquadri sta a destra e sotto ciascuno: qui si pareggiano gli altri due lati.
        .padding(.leading, 8).padding(.top, 8)
    }

    private func volumePane(_ rect: CGRect?) -> some View {
        let r = rect ?? CGRect(x: 0, y: 0, width: 300, height: 240)
        let compact = r.width < 620 || r.height < 380
        let expandable = workspace.exam != nil && !phase.tools.isEmpty
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "cube").font(.system(size: 11)).foregroundStyle(Lime.secondary)
                Text("3D").font(.system(size: 12, weight: .semibold))
                Spacer()
                if expandable {
                    Button { viewer.maximized = viewer.maximized == .volume ? nil : .volume } label: {
                        Image(systemName: viewer.maximized == .volume ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }
                    .buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(Lime.secondary)
                }
            }
            .padding(.horizontal, 10).frame(height: 28).background(Lime.surface)
            ScenePanel(workspace: workspace, compact: compact,
                       showMUA: phase == .mua, showDesign: phase == .bar || phase == .guide || phase == .teeth)
        }
        .frame(width: r.width, height: r.height)
        .modifier(PaneCard())
        // Quando non serve va fuori schermo: una NSView trasparente prenderebbe comunque i clic.
        .position(x: rect == nil ? -2000 : r.midX, y: rect == nil ? -2000 : r.midY)
        .opacity(rect == nil ? 0 : 1)
        .allowsHitTesting(rect != nil)
    }

    // MARK: - Pannello di destra

    private var sidePanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(phase.rawValue).font(.system(size: 20, weight: .bold))
                if let warning = unfinished {
                    Text(warning).font(.system(size: 12, weight: .semibold)).foregroundStyle(Lime.reference)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Lime.raised, in: RoundedRectangle(cornerRadius: 10))
                }
                if workspace.exam == nil { emptyHint }
                if workspace.exam != nil, phase == .exam { acquisition }
                toolOptions
                if workspace.exam != nil, !phase.tools.isEmpty { contrastControls; volumeControls; measureList }
                phasePanel
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Lime.surface)
    }

    @ViewBuilder private var acquisition: some View {
        if let grid = workspace.exam?.grid {
            let voxel = grid.voxelSizeMM, matrix = grid.matrix
            box("Acquisizione") {
                fact("Voxel", String(format: "%.2f × %.2f × %.2f mm", voxel.x, voxel.y, voxel.z))
                fact("Campo", String(format: "%.1f × %.1f × %.1f cm", voxel.x * Double(matrix.columns) / 10,
                                     voxel.y * Double(matrix.rows) / 10, voxel.z * Double(matrix.slices) / 10))
                fact("Matrice", "\(matrix.columns) × \(matrix.rows) × \(matrix.slices)")
            }
        }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).foregroundStyle(Lime.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.caption)
    }

    private var volumeControls: some View {
        box("Vista 3D") {
            level("Opacità osso", value: $workspace.boneOpacity, range: 0...1,
                  shown: "\(Int(workspace.boneOpacity * 100)) %")
            level("Soglia", value: $workspace.boneThreshold, range: 0...1,
                  shown: "\(Int(workspace.boneThreshold * 100)) %")
        }
    }

    /// Cursore con il suo nome sopra e il valore nel riquadro a destra.
    private func level(_ name: String, value: Binding<Double>, range: ClosedRange<Double>, shown: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.caption)
            HStack(spacing: 8) {
                Slider(value: value, in: range)
                Text(shown).font(.caption.monospacedDigit())
                    .frame(width: 56).padding(.vertical, 3)
                    .background(Lime.background, in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    /// Le fasi non ancora pronte lo dicono in testa al pannello.
    private var unfinished: String? {
        switch phase {
        case .mua: return "Fase non completa: si scelgono i MUA dal catalogo e si calcola la divergenza, ma i componenti 3D non vengono creati né salvati."
        case .bar: return "Fase non ancora utilizzabile: servono i componenti MUA, che l'app non crea ancora."
        case .guide: return "Fase sperimentale: l'anteprima della dima non è verificata e non va fabbricata."
        case .exam, .teeth, .implants: return nil
        }
    }

    private var emptyHint: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Nessuna TAC aperta. Le immagini restano solo in memoria.")
                .font(.system(size: 12)).foregroundStyle(Lime.secondary)
            Button("Apri TAC…") { workspace.importDICOM() }.buttonStyle(LimeButtonStyle(filled: true)).disabled(workspace.loading)
        }
    }

    @ViewBuilder private var toolOptions: some View {
        switch viewer.tool {
        case .arch:
            box("Arcata") {
                Text("Punti: \(viewer.draft.count). Clic sull'assiale, da un lato all'altro.").font(.caption)
                HStack {
                    Button("Salva arcata") { viewer.saveArch(in: workspace) }
                        .buttonStyle(LimeButtonStyle(filled: true)).disabled(viewer.draft.count < 2)
                    Button("Togli ultimo") { _ = viewer.draft.popLast() }.buttonStyle(LimeButtonStyle()).disabled(viewer.draft.isEmpty)
                }
                if viewer.draft.isEmpty, !workspace.store.value.archCurves.isEmpty {
                    Text("Trascina un punto per correggere l'arcata; un clic altrove ne inizia una nuova.")
                        .font(.caption).foregroundStyle(Lime.secondary)
                }
            }
        case .nerve:
            box("Canale mandibolare") {
                Text("Punti: \(viewer.draft.count). Puoi cliccare su qualunque vista 2D.").font(.caption)
                HStack {
                    Button("Salva nervo") { viewer.saveNerve(in: workspace) }
                        .buttonStyle(LimeButtonStyle(filled: true)).disabled(viewer.draft.count < 2)
                    Button("Togli ultimo") { _ = viewer.draft.popLast() }.buttonStyle(LimeButtonStyle()).disabled(viewer.draft.isEmpty)
                }
                level("Diametro canale", value: $viewer.nerveDiameter, range: 1.5...4,
                      shown: String(format: "%.1f mm", viewer.nerveDiameter))
                Text("Il diametro vale per i nervi tracciati da ora.").font(.caption).foregroundStyle(Lime.secondary)
            }
        case .implant:
            box("Nuovo impianto") {
                if let catalog = viewer.catalog {
                    Picker("Articolo", selection: $viewer.sku) {
                        ForEach(catalog.entries.filter { $0.hasNominalEnvelope }) { row in
                            Text("\(row.manufacturer) \(row.family) Ø\(row.diameter.mm, specifier: "%.2f") × \(row.length.mm, specifier: "%.1f")").tag(row.sku)
                        }
                    }
                    .labelsHidden()
                    Picker("Arcata", selection: $viewer.jaw) {
                        Text("Mandibola").tag(ImplantJaw.mandible)
                        Text("Mascella").tag(ImplantJaw.maxilla)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    Text("Clic nel punto della piattaforma. Poi trascina il corpo per spostarlo, l'apice per inclinarlo.")
                        .font(.caption).foregroundStyle(Lime.secondary)
                } else {
                    Text("Catalogo impianti non disponibile").font(.caption).foregroundStyle(Lime.reference)
                }
            }
        case .navigate, .pan, .contrast, .distance, .angle:
            EmptyView()
        }
    }

    private func box<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        let inner = content()
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .bold)).foregroundStyle(Lime.accent)
            inner
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Lime.raised, in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var phasePanel: some View {
        let c = workspace.store.value
        switch phase {
        case .exam:
            if let result = workspace.exam {
                ForEach(Array(result.warnings.enumerated()), id: \.offset) { _, warning in
                    Text(warning).font(.caption).foregroundStyle(Lime.reference)
                }
            }
            if !workspace.sectionScans.isEmpty {
                Toggle(workspace.registrationPreview == nil ? "Contorni scansioni" : "Contorno dell'anteprima",
                       isOn: $viewer.showScanContours)
            }
            Toggle("Registrazione delle scansioni", isOn: $generalRegistration)
                .onChange(of: generalRegistration) { _, active in
                    workspace.setRegistrationScene(nil)
                    if active { workspace.selectPickMode(.combined) }
                }
            if generalRegistration { RegistrationIntegrationPanel(workspace: workspace).id(c.id) }
            else { FaceExamControls(workspace: workspace).id(c.id) }
        case .teeth:
            if workspace.exam != nil {
                box("Ricostruzione curva") {
                    HStack {
                        Button(c.archCurves.isEmpty ? "Traccia curva" : "Modifica curva") { viewer.tool = .arch }
                            .buttonStyle(LimeButtonStyle(filled: true))
                        Button("Togli curva") { workspace.edit { $0.archCurves = [] }; viewer.draft = [] }
                            .buttonStyle(LimeButtonStyle()).disabled(c.archCurves.isEmpty)
                    }
                    level("Spessore panoramica", value: $viewer.slabMM, range: 0...20,
                          shown: String(format: "%.0f mm", viewer.slabMM))
                    level("Intervallo sezioni", value: $viewer.crossSpacing, range: 0.5...5,
                          shown: String(format: "%.1f mm", viewer.crossSpacing))
                }
            }
            nerveList
            Text("Denti: \(c.teeth.count) · Segmenti: \(c.segmentedStructures.count)")
            SegmentationIntegrationPanel(workspace: workspace).id(c.id)
        case .implants:
            nerveList
            ImplantPanel(workspace: workspace)
        case .mua:
            Text("MUA: \(c.muas.count) · Da rifare: \(c.muas.filter { $0.state == .needsRebuild }.count)")
            MUAIntegrationPanel(workspace: workspace)
        case .bar:
            Text("Barre: \(c.bars.count) · Da rifare: \(c.bars.filter { $0.state == .needsRebuild }.count)")
            BarIntegrationPanel(workspace: workspace).id(c.id)
        case .guide:
            Text("Dime: \(c.guides.count) · Da rifare: \(c.guides.filter { $0.state == .needsRebuild }.count)")
            GuideIntegrationPanel(workspace: workspace).id(c.id)
        }
    }

    @ViewBuilder private var nerveList: some View {
        let nerves = workspace.store.value.nerves
        if !nerves.isEmpty {
            box("Nervi tracciati") {
                ForEach(Array(nerves.enumerated()), id: \.element.id) { index, nerve in
                    HStack {
                        Circle().fill(Lime.nerve).frame(width: 8, height: 8)
                        Text("Nervo \(index + 1) · \(side(of: nerve))").font(.caption)
                        Spacer()
                        Button { workspace.edit { c in c.nerves.removeAll { $0.id == nerve.id } } } label: { Image(systemName: "trash") }
                            .buttonStyle(.plain).help("Elimina (si può annullare)")
                    }
                }
            }
        }
    }

    /// In coordinate LPS la x cresce verso la sinistra del paziente.
    private func side(of nerve: Nerve) -> String {
        guard let grid = workspace.exam?.grid, !nerve.points.isEmpty else { return "lato non noto" }
        let mean = nerve.points.map { nerve.geometry.transform.applying(to: $0).x }.reduce(0, +) / Double(nerve.points.count)
        return mean > grid.centerMM.x ? "sinistro" : "destro"
    }

    private var contrastControls: some View {
        box("Finestra / Livello") {
            if let grid = workspace.exam?.grid {
                let low = Double(grid.intensityRange.lowerBound)
                let high = max(low + 1, Double(grid.intensityRange.upperBound))
                level("Livello", value: $viewer.windowCenter, range: low...high, shown: "\(Int(viewer.windowCenter))")
                level("Finestra", value: $viewer.windowWidth, range: 1...max(2, high - low), shown: "\(Int(viewer.windowWidth))")
                HStack {
                    Button("Automatico") { viewer.autoContrast(grid) }.buttonStyle(LimeButtonStyle())
                    Button("Adatta viste") { viewer.resetViews() }.buttonStyle(LimeButtonStyle())
                }
            }
        }
    }

    @ViewBuilder private var measureList: some View {
        let measures = workspace.store.value.measures ?? []
        if !measures.isEmpty {
            box("Misure") {
                ForEach(measures) { m in
                    HStack {
                        Text("\(m.isAngle ? "Angolo" : "Distanza")  \(m.text)").font(.caption.monospacedDigit())
                        Spacer()
                        Button { workspace.edit { $0.measures?.removeAll { $0.id == m.id } } } label: { Image(systemName: "trash") }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
#endif
