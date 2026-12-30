#if os(macOS)
import SwiftUI
import AppKit
import Core
import Imaging
import Implants
import Registration

/// Reference CPU viewer. Clinical state is written only through Workspace/CaseStore.
@MainActor struct ExamView: View {
    @ObservedObject var workspace: Workspace
    private enum Mode: String, CaseIterable { case axial="Assiale", coronal="Coronale", sagittal="Sagittale", oblique="Obliqua", panorex="Panorex", cross="Trasversale" }
    @State private var mode:Mode = .axial
    @State private var center = LPSPoint.zero
    @State private var angle = 0.0
    @State private var wlCenter = 0.0
    @State private var wlWidth = 1.0
    @State private var arcPosition = 0.5
    @State private var thickness = 0.0
    @State private var drawing = false
    @State private var draft:[LPSPoint] = []
    @State private var measure = false
    @State private var measured:[LPSPoint] = []
    @State private var image:CGImage?
    @State private var labels:OrientationLabels?
    @State private var plane:Plane?
    @State private var aspect = 1.0
    @State private var renderError:String?
    @State private var prepared:PreparedArch?
    @State private var implantCatalog: ImplantCatalog?
    @State private var catalogLoadError: String?
    @State private var showImplantContours = true
    @State private var showScanContours = true
    @State private var scanContours: ScanContours?
    @State private var scanContourJob: Task<Void,Never>?
    /// Kept with the plane it was cut on: a late result is never drawn on another section.
    private struct ScanContours { let origin,normal: LPSPoint; let segments: [SectionSegment] }
    private var outlines: [ImplantMPRContour] {
        guard showImplantContours, mode != .panorex, let plane, let implantCatalog else { return [] }
        return workspace.store.value.implants.compactMap { implant in
            guard let cut = try? ImplantSections.intersect(implant, originMM:plane.centerMM, normal:plane.normal, catalog:implantCatalog) else { return nil }
            return ImplantMPRContour(id:implant.id, section:cut)
        }
    }
    private var unavailableContours: Int {
        guard showImplantContours, mode != .panorex, plane != nil, implantCatalog != nil else { return 0 }
        return workspace.store.value.implants.count - outlines.count
    }
    private struct ImplantMPRContour: Identifiable {
        let id: UUID
        let section: ImplantSection
    }
    private var activeCurve:ArchCurve? { workspace.store.value.archCurves.first }
    var body: some View {
        VStack(spacing:8) {
            HStack {
                Button("Importa serie DICOM…") { workspace.importDICOM() }.disabled(workspace.loading || workspace.store.value.volume != nil)
                if workspace.loading { ProgressView().controlSize(.small) }
                Spacer(); Text("Ricostruzione CPU · prototipo").font(.caption)
            }
            if let result=workspace.exam {
                Picker("Vista",selection:$mode) { ForEach(Mode.allCases,id:\.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                HStack { Text("Livello"); Slider(value:$wlCenter,in:levelRange(result.grid)); Text(String(format:"%.0f",wlCenter)); Text("Finestra"); Slider(value:$wlWidth,in:1...max(2,Double(result.grid.intensityRange.upperBound)-Double(result.grid.intensityRange.lowerBound)+1)); Text(String(format:"%.0f",wlWidth)) }.font(.caption)
                if mode == .panorex || mode == .cross {
                    if mode == .cross { HStack { Text("Posizione arcata"); Slider(value:Binding(get:{arcPosition},set:{setArcPosition($0)}),in:0...1) } }
                    else { HStack { Text("Spessore MIP"); Slider(value:$thickness,in:0...10); Text(String(format:"%.1f mm",thickness));Text("Cursore proiettato sul centro dell’arcata").font(.caption) } }
                } else {
                    HStack { Text("Sezione"); Slider(value:sectionOffset(result.grid),in:offsetRange(result.grid)); Text(String(format:"%.1f mm",sectionOffset(result.grid).wrappedValue)); if mode == .oblique { Text("Inclinazione"); Slider(value:$angle,in:-80...80) } }
                }
                if !workspace.store.value.implants.isEmpty {
                    HStack {
                        Toggle("Contorni impianti",isOn:$showImplantContours).disabled(mode == .panorex)
                        if mode == .panorex {
                            Text("Solo sezioni piane").foregroundStyle(.secondary)
                        } else if showImplantContours {
                            Text("Involucro nominale, non CAD").foregroundStyle(.secondary)
                        }
                    }.font(.caption)
                    if showImplantContours && mode != .panorex {
                        if let catalogLoadError { Text(catalogLoadError).font(.caption).foregroundStyle(.orange) }
                        else if unavailableContours > 0 {
                            Text("Contorni non disponibili: \(unavailableContours). Identità o geometria non coerenti con il catalogo.").font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
                scanOutlineToggle
                if let image {
                    GeometryReader { geo in
                        let w=min(geo.size.width,geo.size.height*aspect),h=w/aspect
                        ZStack {
                            Color.black
                            Image(decorative:image,scale:1).resizable().interpolation(.none).frame(width:w,height:h)
                                .overlay { GeometryReader { im in
                                    Path { path in
                                        guard let plane else{return};let points=drawing ? draft:measured
                                        for (i,p) in points.enumerated(){ let q=screen(p,plane:plane,size:im.size);if i==0{path.move(to:q)}else{path.addLine(to:q)};path.addEllipse(in:CGRect(x:q.x-2,y:q.y-2,width:4,height:4));path.move(to:q) }
                                    }.stroke(.yellow,lineWidth:1.5)
                                    scanOutline(in:im.size)
                                    if let plane {
                                        ForEach(outlines) { outline in
                                            Path { path in
                                                let points=outline.section.verticesMM.map { screen($0,plane:plane,size:im.size) }
                                                guard let first=points.first else { return }
                                                if points.count == 1 {
                                                    path.addEllipse(in:CGRect(x:first.x-2,y:first.y-2,width:4,height:4))
                                                } else {
                                                    path.move(to:first)
                                                    for point in points.dropFirst() { path.addLine(to:point) }
                                                    if outline.section.isClosed { path.closeSubpath() }
                                                }
                                            }.stroke(workspace.selectedObject == outline.id ? Color.yellow : Color.cyan,
                                                     lineWidth:workspace.selectedObject == outline.id ? 2.5 : 1.5)
                                        }
                                    }
                                    if let plane,let p=workspace.focusLPS {
                                        let n=plane.normal
                                        let distance=abs((p.x-plane.centerMM.x)*n.x+(p.y-plane.centerMM.y)*n.y+(p.z-plane.centerMM.z)*n.z)
                                        if distance < (workspace.exam?.grid.minimumSpacingMM ?? 1)*0.5 {
                                            let q=screen(p,plane:plane,size:im.size)
                                            Path { path in
                                                path.move(to:CGPoint(x:q.x-8,y:q.y));path.addLine(to:CGPoint(x:q.x+8,y:q.y))
                                                path.move(to:CGPoint(x:q.x,y:q.y-8));path.addLine(to:CGPoint(x:q.x,y:q.y+8))
                                            }.stroke(.green,lineWidth:1.5)
                                        }
                                    }
                                    if mode == .panorex,let prepared,let p=workspace.focusLPS,let grid=workspace.exam?.grid,
                                       let s=prepared.closestStationMM(to:p),let a=try? prepared.sample(atMM:s) {
                                        let height=max(1,offsetRange(grid).upperBound)
                                        let q=CGPoint(x:s/prepared.lengthMM*im.size.width,y:(0.5-(p.z-a.point.z)/height)*im.size.height)
                                        Path { path in
                                            path.move(to:CGPoint(x:q.x-8,y:q.y));path.addLine(to:CGPoint(x:q.x+8,y:q.y))
                                            path.move(to:CGPoint(x:q.x,y:q.y-8));path.addLine(to:CGPoint(x:q.x,y:q.y+8))
                                        }.stroke(.green,lineWidth:1.5)
                                    }
                                }.clipped().allowsHitTesting(false) }
                                .gesture(DragGesture(minimumDistance:0).onEnded { v in pick(u:v.location.x/w,v:v.location.y/h) })
                            if let labels { VStack { Text(labels.top);Spacer();Text(labels.bottom) }.padding(4);HStack {Text(labels.left);Spacer();Text(labels.right)}.padding(4) }
                            else if mode == .panorex { HStack {Text("R →");Spacer();Text("← L")}.padding(4) }
                        }.frame(width:w,height:h).foregroundStyle(.white).position(x:geo.size.width/2,y:geo.size.height/2)
                    }.frame(minHeight:200)
                } else { Text(renderError ?? "Seleziona o traccia la curva d’arcata").frame(maxWidth:.infinity,maxHeight:.infinity) }
                HStack {
                    Button(drawing ? "Salva curva" : "Traccia arcata") { if drawing { if draft.count>=2 {workspace.setArch(draft);drawing=false;draft=[]} } else {mode = .axial;drawing=true;measure=false;draft=[]} }.disabled(drawing && draft.count<2)
                    if drawing {Button("Annulla tracciato") { drawing=false;draft=[] }}
                    Toggle("Misura",isOn:$measure).disabled(mode == .panorex || drawing).onChange(of:measure){_ in measured=[]}
                    if measured.count==2,let mm=Measurements.distanceMM(measured[0],measured[1]) {Text(String(format:"%.2f mm",mm)).monospacedDigit()}
                    Spacer()
                    if let prepared {Text(String(format:"Arcata %.1f mm",prepared.lengthMM)).font(.caption)}
                }
                ForEach(Array(result.warnings.enumerated()),id:\.offset) { _,warning in Text(warning).font(.caption).foregroundStyle(.orange) }
                if let renderError {Text(renderError).font(.caption).foregroundStyle(.orange)}
            } else { Text("Seleziona i file di una sola serie. Le immagini rimangono in memoria per la sessione.").foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity) }
        }.padding()
        .onChange(of:workspace.store.value.volume?.id) { _ in reset() }
        .onChange(of:workspace.sectionScans) { _,_ in updateScanContours(plane) }
        .onChange(of:showScanContours) { _,_ in updateScanContours(plane) }
        .onDisappear { scanContourJob?.cancel() }
        .onChange(of:activeCurve) { _ in prepare();refresh() }
        .onChange(of:mode) { _ in measured=[];measure=false;syncArcPosition();refresh() }
        .onChange(of:workspace.focusLPS) { _ in if !drawing && !measure {syncArcPosition();refresh()} }.onChange(of:angle) { _ in measured=[];refresh() }
        .onChange(of:wlCenter) { _ in refresh() }.onChange(of:wlWidth) { _ in refresh() }
        .onChange(of:arcPosition) { _ in measured=[];refresh() }.onChange(of:thickness) { _ in refresh() }
        .onAppear { reset(); loadImplantCatalog() }
    }
    private func loadImplantCatalog() {
        do { implantCatalog=try AppImplantCatalog.load();catalogLoadError=nil }
        catch { implantCatalog=nil;catalogLoadError="Catalogo impianti non disponibile: \(error.localizedDescription)" }
    }
    @ViewBuilder private var scanOutlineToggle: some View {
        if !workspace.sectionScans.isEmpty && mode != .panorex {
            Toggle(workspace.registrationPreview == nil ? "Contorni scansioni":"Contorno dell'anteprima",isOn:$showScanContours).font(.caption)
        }
    }
    @ViewBuilder private func scanOutline(in size: CGSize) -> some View {
        if showScanContours,let plane,let cut=scanContours,cut.origin == plane.centerMM,cut.normal == plane.normal {
            let color: Color=workspace.registrationPreview == nil ? .green:.orange
            Path { path in
                for s in cut.segments { path.move(to:screen(s.a,plane:plane,size:size));path.addLine(to:screen(s.b,plane:plane,size:size)) }
            }.stroke(color,lineWidth:1)
        }
    }
    private func updateScanContours(_ plane: Plane?) {
        scanContourJob?.cancel()
        guard showScanContours,let plane else{scanContours=nil;return}
        let scans=workspace.sectionScans,origin=plane.centerMM,normal=plane.normal
        guard !scans.isEmpty else{scanContours=nil;return}
        scanContourJob=Task {
            let segments=await Task.detached(priority:.userInitiated) {
                scans.flatMap { object -> [SectionSegment] in
                    guard let mesh=object.mesh else{return []}
                    return (try? ScanSections.contour(mesh:mesh,pose:object.transform,origin:origin,normal:normal)) ?? []
                }
            }.value
            guard !Task.isCancelled else{return}
            scanContours=ScanContours(origin:origin,normal:normal,segments:segments)
        }
    }
    private func levelRange(_ g:VolumeGrid)->ClosedRange<Double> {let r=g.intensityRange;return Double(r.lowerBound)...max(Double(r.lowerBound)+1,Double(r.upperBound))}
    private func offsetRange(_ g:VolumeGrid)->ClosedRange<Double> {let d=g.boundsCornersMM.compactMap{Measurements.distanceMM(center,$0)}.max() ?? 1;return -max(1,d)...max(1,d)}
    private func syncArcPosition() {
        guard mode == .cross,let p=workspace.focusLPS,let prepared else{return}
        if let plane {
            let n=plane.normal,delta=(p.x-plane.centerMM.x)*n.x+(p.y-plane.centerMM.y)*n.y+(p.z-plane.centerMM.z)*n.z
            if abs(delta)<1e-6{return}
        }
        if let s=prepared.closestStationMM(to:p) {arcPosition=s/prepared.lengthMM}
    }
    private func setArcPosition(_ f:Double) {
        arcPosition=f
        guard let prepared,let p=try? prepared.sample(atMM:f*prepared.lengthMM).point else{return}
        workspace.focusLPS=p;refresh()
    }
    private func sectionOffset(_ grid:VolumeGrid)->Binding<Double> {
        let n:LPSPoint
        switch mode {
        case .axial:n = .init(0,0,1)
        case .coronal:n = .init(0,1,0)
        case .sagittal:n = .init(-1,0,0)
        default:let a=angle*Double.pi/180;n = .init(0,cos(a),sin(a))
        }
        let base=grid.centerMM
        func value(_ p:LPSPoint)->Double {(p.x-base.x)*n.x+(p.y-base.y)*n.y+(p.z-base.z)*n.z}
        return Binding(get:{value(workspace.focusLPS ?? base)},set:{ v in
            let p=workspace.focusLPS ?? base, delta=v-value(p)
            workspace.focusLPS = .init(p.x+delta*n.x,p.y+delta*n.y,p.z+delta*n.z)
            measured=[];refresh()
        })
    }
    private func reset() { image=nil;measured=[];draft=[];drawing=false; if let g=workspace.exam?.grid { center=g.centerMM;if workspace.focusLPS == nil {workspace.focusLPS=center};let r=levelRange(g);wlCenter=(r.lowerBound+r.upperBound)/2;wlWidth=max(1,r.upperBound-r.lowerBound) };prepare();refresh() }
    private func prepare() { prepared=activeCurve.flatMap{try? PreparedArch($0)} }
    private func screen(_ p:LPSPoint,plane:Plane,size:CGSize)->CGPoint {let dx=p.x-plane.centerMM.x,dy=p.y-plane.centerMM.y,dz=p.z-plane.centerMM.z;let a=plane.rightAxis,b=plane.downAxis;return CGPoint(x:(0.5+(dx*a.x+dy*a.y+dz*a.z)/plane.widthMM)*size.width,y:(0.5+(dx*b.x+dy*b.y+dz*b.z)/plane.heightMM)*size.height)}
    private func pick(u:Double,v:Double) {guard u>=0,u<=1,v>=0,v<=1 else{return};
        if mode == .panorex,let prepared,let g=workspace.exam?.grid {
            if let p=try? prepared.panoramicPoint(arcMM:u*prepared.lengthMM,verticalOffsetMM:(0.5-v)*max(1,offsetRange(g).upperBound)),g.interpolated(at:p) != nil {workspace.focusLPS=p}
            return
        }
        guard let plane else{return};let p=plane.point(u:u,v:v);guard workspace.exam?.grid.interpolated(at:p) != nil else{return};if drawing && mode == .axial {draft.append(p)}else if measure {if measured.count==2 {measured=[]};measured.append(p)} else {workspace.focusLPS=p} }
    private func refresh() {
        guard let result=workspace.exam else{image=nil;return};let g=result.grid
        do {
            let wl=try WindowLevel(center:wlCenter,width:wlWidth);let rec:ReconstructedImage
            if mode == .panorex {guard let prepared else {image=nil;return};let height=max(1,offsetRange(g).upperBound);aspect=prepared.lengthMM/height;let h=max(1,min(320,Int(320/max(aspect,0.01))));rec=try Reconstruction.panoramic(g,arch:prepared,width:320,height:h,heightMM:height,thicknessMM:thickness);plane=nil;labels=nil}
            else {
                let p:Plane
                if mode == .cross {guard let prepared else{image=nil;return};p=try prepared.crossSection(atMM:arcPosition*prepared.lengthMM,widthMM:35,heightMM:45)}
                else {let base:Plane
                    if mode == .oblique {let r=angle*Double.pi/180;base=try Plane(centerMM:center,rightAxis:.init(1,0,0),downAxis:.init(0,sin(r),-cos(r)),widthMM:1,heightMM:1)}
                    else {let a:AnatomicalView = mode == .axial ? .axial:(mode == .coronal ? .coronal:.sagittal);base=try Plane(a,through:center,widthMM:1,heightMM:1)}
                    let c=workspace.focusLPS ?? center;p=try Plane(centerMM:c,rightAxis:base.rightAxis,downAxis:base.downAxis,widthMM:1,heightMM:1).fitted(to:g)
                }
                plane=p;updateScanContours(p);labels=p.labels;aspect=p.widthMM/p.heightMM;let w=max(1,min(320,Int(320*min(1,aspect)))),h=max(1,min(320,Int(320/min(max(aspect,1),320))));rec=try Reconstruction.slice(g,plane:p,width:w,height:h)
            }
            let data=Data(rec.grayscale(wl,inverted:result.monochromeInverted));guard let provider=CGDataProvider(data:data as CFData) else{throw ImagingError.invalid("Immagine non disponibile")}
            image=CGImage(width:rec.width,height:rec.height,bitsPerComponent:8,bitsPerPixel:8,bytesPerRow:rec.width,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGBitmapInfo(rawValue:0),provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent);renderError=nil
        } catch {image=nil;renderError=error.localizedDescription}
    }
}
#endif
