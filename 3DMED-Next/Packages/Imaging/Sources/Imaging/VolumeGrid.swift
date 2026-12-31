import Foundation
import Core

// Internal vector operations: all spatial values are LPS mm, not voxel coordinates.
extension LPSPoint {
    static func + (a: Self,b: Self)->Self { .init(a.x+b.x,a.y+b.y,a.z+b.z) }
    static func - (a: Self,b: Self)->Self { .init(a.x-b.x,a.y-b.y,a.z-b.z) }
    static func * (a: Self,b: Double)->Self { .init(a.x*b,a.y*b,a.z*b) }
    func dot(_ b: Self)->Double { x*b.x+y*b.y+z*b.z }
    func cross(_ b: Self)->Self { .init(y*b.z-z*b.y,z*b.x-x*b.z,x*b.y-y*b.x) }
    var norm: Double { hypot(hypot(x,y),z) }
    var unit: Self? { let n=norm; return n.isFinite && n>1e-10 ? self*(1/n) : nil }
}
public enum ImagingError: Error, LocalizedError, Equatable {
    case invalid(String), unsupported(String), missingSlices(expected:Int, found:Int), mixedSeries
    public var errorDescription: String? { switch self {
    case .invalid(let s), .unsupported(let s): return s
    case .missingSlices(let expected,let found): return "Serie incompleta: attese \(expected) sezioni, presenti \(found). Importazione bloccata."
    case .mixedSeries: return "Selezionare una sola serie DICOM e un solo frame di riferimento."
    } }
}
public enum Measurements {
    public static func distanceMM(_ a:LPSPoint,_ b:LPSPoint)->Double? { guard a.isFinite,b.isFinite else {return nil}; let d=(a-b).norm; return d.isFinite ? d : nil }
}
/// Voxel indices and dimensions never leave Imaging; public geometry is patient LPS in mm.
public struct VolumeGrid: Sendable {
    private let width,height,depth:Int
    private let spacing,origin,u,v,n:LPSPoint
    /// Int16 + scala per le TAC importate (metà memoria), Float per i volumi generati.
    private enum Samples: Sendable {
        case float([Float]), scaled([Int16], slope: Float, intercept: Float)
        @inline(__always) subscript(i: Int) -> Float {
            switch self {
            case .float(let v): return v[i]
            case .scaled(let v, let s, let b): return Float(v[i]) * s + b
            }
        }
        var count: Int { switch self { case .float(let v): return v.count; case .scaled(let v,_,_): return v.count } }
    }
    private let values:Samples
    public let intensityRange: ClosedRange<Float>
    init(width:Int,height:Int,depth:Int,spacing:LPSPoint,gridToLPS:RigidTransform,values:[Float]) throws {
        guard gridToLPS.isValid else {throw ImagingError.invalid("Trasformazione non valida")}
        let o=gridToLPS.translation
        try self.init(width:width,height:height,depth:depth,spacing:spacing,origin:o,u:gridToLPS.applying(to:.init(1,0,0))-o,v:gridToLPS.applying(to:.init(0,1,0))-o,values:values)
    }
    init(width:Int,height:Int,depth:Int,spacing:LPSPoint,origin:LPSPoint,u:LPSPoint,v:LPSPoint,values:[Float]) throws {
        guard values.allSatisfy(\.isFinite) else {throw ImagingError.invalid("Geometria o campioni non validi")}
        try self.init(width:width,height:height,depth:depth,spacing:spacing,origin:origin,u:u,v:v,
                      samples:.float(values),range:(values.min() ?? 0)...(values.max() ?? 0))
    }
    /// Campioni DICOM originali con la loro scala: il valore è `raw * slope + intercept`.
    init(width:Int,height:Int,depth:Int,spacing:LPSPoint,origin:LPSPoint,u:LPSPoint,v:LPSPoint,
         raw:[Int16],slope:Double,intercept:Double) throws {
        let s=Float(slope),b=Float(intercept)
        guard s.isFinite,s != 0,b.isFinite,let lo=raw.min(),let hi=raw.max() else {throw ImagingError.invalid("Scala dei campioni non valida")}
        let ends=[Float(lo)*s+b,Float(hi)*s+b]
        try self.init(width:width,height:height,depth:depth,spacing:spacing,origin:origin,u:u,v:v,
                      samples:.scaled(raw,slope:s,intercept:b),range:ends.min()!...ends.max()!)
    }
    private init(width:Int,height:Int,depth:Int,spacing:LPSPoint,origin:LPSPoint,u:LPSPoint,v:LPSPoint,samples values:Samples,range:ClosedRange<Float>) throws {
        let (plane,o1)=width.multipliedReportingOverflow(by:height); let (count,o2)=plane.multipliedReportingOverflow(by:depth)
        guard width>0,height>0,depth>0,!o1,!o2,count==values.count,spacing.isFinite,spacing.x>0,spacing.y>0,spacing.z>0,origin.isFinite,let a=u.unit,let b=v.unit,abs(a.dot(b))<1e-5,let c=a.cross(b).unit,let corrected=c.cross(a).unit else {throw ImagingError.invalid("Geometria o campioni non validi")}
        self.width=width; self.height=height; self.depth=depth; self.spacing=spacing; self.origin=origin; self.u=a; self.v=corrected; self.n=c; self.values=values; self.intensityRange=range
    }
    private func point(_ x:Double,_ y:Double,_ z:Double)->LPSPoint { origin+u*(x*spacing.x)+v*(y*spacing.y)+n*(z*spacing.z) }
    /// Dati dell'acquisizione, da mostrare: passo dei voxel in mm e numero di voxel.
    public var voxelSizeMM: LPSPoint { spacing }
    public var matrix: (columns: Int, rows: Int, slices: Int) { (width, height, depth) }

    /// Contrasto di partenza in GV: taglia lo 0,5% di voxel più scuri e più chiari,
    /// così un solo artefatto metallico non appiattisce tutto il resto.
    public func suggestedWindow() -> (center: Double, width: Double) {
        let step = max(1, values.count / 200_000)
        let sample = stride(from: 0, to: values.count, by: step).map { values[$0] }.sorted()
        guard let first = sample.first, let last = sample.last else { return (0, 1) }
        let low = Double(sample.count > 200 ? sample[sample.count / 200] : first)
        let high = Double(sample.count > 200 ? sample[sample.count - 1 - sample.count / 200] : last)
        return ((low + high) / 2, max(1, high - low))
    }
    public var centerMM:LPSPoint { point(Double(width-1)/2,Double(height-1)/2,Double(depth-1)/2) }
    public var boundsCornersMM:[LPSPoint] { [-0.5,Double(width)-0.5].flatMap { x in [-0.5,Double(height)-0.5].flatMap { y in [-0.5,Double(depth)-0.5].map { z in point(x,y,z) } } } }
    public var minimumSpacingMM:Double { min(spacing.x,spacing.y,spacing.z) }
    private func coords(_ p:LPSPoint)->LPSPoint { let d=p-origin; return .init(d.dot(u)/spacing.x,d.dot(v)/spacing.y,d.dot(n)/spacing.z) }
    private func value(_ x:Int,_ y:Int,_ z:Int)->Double { Double(values[(z*height+y)*width+x]) }
    /// Local, private worker handoff. No voxel indices or affine are returned.
    /// Caller supplies a new path in a private non-synchronized job directory.
    /// Intensities are the original rescaled DICOM samples, not display values or assumed HU.
    public func writeSegmentationNIfTI(to url: URL) throws {
        let x=u*spacing.x,y=v*spacing.y,z=n*spacing.z
        // NIfTI uses RAS; DICOM uses LPS. Voxel (0,0,0) is the centre at origin.
        let affine=[-x.x,-y.x,-z.x,-origin.x,
                    -x.y,-y.y,-z.y,-origin.y,
                     x.z, y.z, z.z, origin.z]
        try NIfTI1Transport.write(dimensions:[width,height,depth],
            spacing:[spacing.x,spacing.y,spacing.z],rasAffine:affine,values:allSamples(),to:url)
    }
    /// Tutto ciò che serve per scrivere il volume su disco e ricostruirlo identico (vedi VolumeArchive).
    var storage: (spacing: LPSPoint, origin: LPSPoint, u: LPSPoint, v: LPSPoint,
                  raw: [Int16]?, floats: [Float]?, slope: Float, intercept: Float) {
        switch values {
        case .float(let v_): return (spacing, origin, u, v, nil, v_, 1, 0)
        case .scaled(let raw, let slope, let intercept): return (spacing, origin, u, v, raw, nil, slope, intercept)
        }
    }
    private func allSamples()->[Float] {
        if case .float(let v)=values { return v }
        return (0..<values.count).map { values[$0] }
    }
    public func sample(at p:LPSPoint)->Float? { // nearest, retained for contract compatibility
        guard p.isFinite else{return nil}; let c=coords(p)
        let x=c.x.rounded(),y=c.y.rounded(),z=c.z.rounded()
        guard x>=0,y>=0,z>=0,x<Double(width),y<Double(height),z<Double(depth) else{return nil}
        return Float(value(Int(x),Int(y),Int(z)))
    }
    public func interpolated(at p:LPSPoint)->Float? {
        guard p.isFinite else{return nil}; let c=coords(p)
        guard c.x >= -0.5,c.y >= -0.5,c.z >= -0.5,c.x <= Double(width)-0.5,c.y <= Double(height)-0.5,c.z <= Double(depth)-0.5 else{return nil}
        let x=max(0,min(Double(width-1),c.x)),y=max(0,min(Double(height-1),c.y)),z=max(0,min(Double(depth-1),c.z))
        let i=Int(x),j=Int(y),k=Int(z),i1=min(i+1,width-1),j1=min(j+1,height-1),k1=min(k+1,depth-1)
        let a=x-Double(i),b=y-Double(j),d=z-Double(k)
        func mix(_ l:Double,_ r:Double,_ t:Double)->Double {l+(r-l)*t}
        let lo=mix(mix(value(i,j,k),value(i1,j,k),a),mix(value(i,j1,k),value(i1,j1,k),a),b)
        let hi=mix(mix(value(i,j,k1),value(i1,j,k1),a),mix(value(i,j1,k1),value(i1,j1,k1),a),b)
        return Float(mix(lo,hi,d))
    }
}

#if os(macOS)
import Metal

public extension VolumeGrid {
    /// Display-only GPU transport. No clinical voxel indices or dimensions escape Imaging.
    /// Texture intensities are normalized to 0...1, not Hounsfield units.
    func makeDisplayTexture(device: MTLDevice) throws -> MTLTexture {
        let desc=MTLTextureDescriptor()
        desc.textureType = .type3D;desc.pixelFormat = .r16Float
        desc.width=width;desc.height=height;desc.depth=depth
        desc.storageMode=device.hasUnifiedMemory ? .shared:.managed
        desc.usage = .shaderRead
        guard let texture=device.makeTexture(descriptor:desc) else {throw ImagingError.invalid("Volume troppo grande per la memoria Metal")}
        let lo=Double(intensityRange.lowerBound),span=max(1e-12,Double(intensityRange.upperBound)-lo)
        // Upload one plane at a time: no second full-volume CPU allocation.
        let count=width*height
        var plane=[UInt16](repeating:0,count:count)
        for z in 0..<depth {
            for i in 0..<count {plane[i]=Float16(max(0,min(1,(Double(values[z*count+i])-lo)/span))).bitPattern}
            plane.withUnsafeBytes { bytes in
                texture.replace(region:MTLRegionMake3D(0,0,z,width,height,1),mipmapLevel:0,slice:0,withBytes:bytes.baseAddress!,bytesPerRow:width*2,bytesPerImage:count*2)
            }
        }
        return texture
    }
}
#endif
