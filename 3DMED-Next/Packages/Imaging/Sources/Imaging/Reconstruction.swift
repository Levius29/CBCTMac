import Foundation
import Core

public enum AnatomicalView: String, CaseIterable, Sendable { case axial, coronal, sagittal }
public struct WindowLevel: Sendable {
    public let center,width:Double
    public init(center:Double,width:Double) throws { guard center.isFinite,width.isFinite,width>=1 else {throw ImagingError.invalid("Finestra non valida")}; self.center=center;self.width=width }
    public func gray(_ value:Float?)->UInt8 { guard let value,value.isFinite else{return 0}; let x=Double(value)-center+0.5; if width==1 {return x>0 ? 255:0}; return UInt8((max(0,min(1,x/(width-1)+0.5))*255).rounded()) }
}
public struct OrientationLabels: Equatable, Sendable {
    public let left,right,top,bottom:String
    init(rightAxis:LPSPoint,downAxis:LPSPoint) { left=Self.label(rightAxis * -1);right=Self.label(rightAxis);top=Self.label(downAxis * -1);bottom=Self.label(downAxis) }
    static func label(_ p:LPSPoint)->String {
        let parts: [(Double,String,Int)] = [(abs(p.x),p.x>=0 ? "L":"R",0),(abs(p.y),p.y>=0 ? "P":"A",1),(abs(p.z),p.z>=0 ? "S":"I",2)]
        let filtered = parts.filter { $0.0 > 1e-5 }
        let ordered = filtered.sorted { a,b in
            if a.0 == b.0 { return a.2 < b.2 }; return a.0 > b.0
        }
        return ordered.map { $0.1 }.joined()
    }
}
public struct Plane: Sendable {
    public let centerMM,rightAxis,downAxis:LPSPoint
    public let widthMM,heightMM:Double
    public var labels:OrientationLabels {.init(rightAxis:rightAxis,downAxis:downAxis)}
    public var normal:LPSPoint {rightAxis.cross(downAxis)}
    public init(centerMM:LPSPoint,rightAxis:LPSPoint,downAxis:LPSPoint,widthMM:Double,heightMM:Double) throws {
        guard centerMM.isFinite,widthMM.isFinite,heightMM.isFinite,widthMM>0,heightMM>0,let r=rightAxis.unit,let d=downAxis.unit,abs(r.dot(d))<1e-6 else {throw ImagingError.invalid("Piano non ortonormale")}
        self.centerMM=centerMM;self.rightAxis=r;self.downAxis=d;self.widthMM=widthMM;self.heightMM=heightMM
    }
    public init(_ view:AnatomicalView,through center:LPSPoint,widthMM:Double,heightMM:Double) throws {
        let axes:(LPSPoint,LPSPoint)
        switch view {case .axial:axes=(.init(1,0,0),.init(0,1,0));case .coronal:axes=(.init(1,0,0),.init(0,0,-1));case .sagittal:axes=(.init(0,1,0),.init(0,0,-1))}
        try self.init(centerMM:center,rightAxis:axes.0,downAxis:axes.1,widthMM:widthMM,heightMM:heightMM)
    }
    public func point(horizontalMM:Double,verticalMM:Double)->LPSPoint {centerMM+rightAxis*horizontalMM+downAxis*verticalMM}
    public func point(u:Double,v:Double)->LPSPoint {point(horizontalMM:(u-0.5)*widthMM,verticalMM:(v-0.5)*heightMM)}
    public func fitted(to volume:VolumeGrid) throws ->Plane { let corners=volume.boundsCornersMM; let w=2*(corners.map{abs(($0-centerMM).dot(rightAxis))}.max() ?? 1),h=2*(corners.map{abs(($0-centerMM).dot(downAxis))}.max() ?? 1); return try .init(centerMM:centerMM,rightAxis:rightAxis,downAxis:downAxis,widthMM:max(w,0.001),heightMM:max(h,0.001)) }
}
/// Output pixels, not volume voxel indices. nil means outside sampled volume.
public struct ReconstructedImage: Sendable {
    public let width,height:Int
    public let values:[Float?]
    public func grayscale(_ wl:WindowLevel,inverted:Bool = false)->[UInt8] {values.map { value in guard value != nil else { return 0 }; let gray=wl.gray(value); return inverted ? 255-gray : gray }}
}
public enum SlabMode:Sendable {case mean,maximum,minimum}
public enum Reconstruction {
    static func checkedPixels(_ w:Int,_ h:Int)throws {guard w>0,h>0,w<=4096,h<=4096,w*h<=4_194_304 else{throw ImagingError.invalid("Dimensioni immagine non valide")}}
    public static func slice(_ volume:VolumeGrid,plane:Plane,width:Int,height:Int)throws->ReconstructedImage {
        try checkedPixels(width,height); var values=[Float?]();values.reserveCapacity(width*height)
        for y in 0..<height { for x in 0..<width {values.append(volume.interpolated(at:plane.point(u:(Double(x)+0.5)/Double(width),v:(Double(y)+0.5)/Double(height))))} }
        return .init(width:width,height:height,values:values)
    }
    public static func panoramic(_ volume:VolumeGrid,arch:PreparedArch,width:Int,height:Int,heightMM:Double,thicknessMM:Double=0,mode:SlabMode = .maximum)throws->ReconstructedImage {
        try checkedPixels(width,height);guard heightMM.isFinite,heightMM>0,thicknessMM.isFinite,thicknessMM>=0,thicknessMM<=100 else{throw ImagingError.invalid("Dimensioni panorex non valide")}
        // Precompute one arc lookup and one normal per column, not per pixel.
        let columns=try (0..<width).map{try arch.sample(atMM:(Double($0)+0.5)/Double(width)*arch.lengthMM)}
        let steps=ceil(thicknessMM/volume.minimumSpacingMM);guard steps<=128 else{throw ImagingError.invalid("Slab troppo denso")}; let count=thicknessMM==0 ? 1 : max(2,Int(steps)+1)
        let offsets=(0..<count).map{count==1 ? 0 : (Double($0)/Double(count-1)-0.5)*thicknessMM}
        var values=[Float?]();values.reserveCapacity(width*height)
        for y in 0..<height {let z=(0.5-(Double(y)+0.5)/Double(height))*heightMM
            for c in columns {let p=c.point+LPSPoint(0,0,z);var total=0.0;var extreme:Float?;var valid=0
                for offset in offsets {if let v=volume.interpolated(at:p+c.outward*offset) {valid+=1;total+=Double(v);if let e=extreme {extreme=mode == .minimum ? min(e,v):max(e,v)} else {extreme=v}}}
                values.append(valid==0 ? nil : (mode == .mean ? Float(total/Double(valid)):extreme))
            }
        }
        return .init(width:width,height:height,values:values)
    }
}
/// Immutable polyline in patient space; canonical direction from smaller X to larger X.
public struct PreparedArch: Sendable {
    public struct Sample: Sendable {public let point,tangent,outward:LPSPoint}
    private let points:[LPSPoint], cumulative:[Double], tangents:[LPSPoint]
    public let lengthMM:Double
    public init(_ curve:ArchCurve)throws {
        guard curve.geometry.transform.isValid else{throw ImagingError.invalid("Trasformazione arcata non valida")}
        var p=curve.points.map{curve.geometry.transform.applying(to:$0)}
        guard p.count>=2,p.allSatisfy(\.isFinite),let first=p.first,let last=p.last,abs(first.x-last.x)>1e-6 else{throw ImagingError.invalid("Estremi arcata senza direzione laterale distinguibile")}
        if first.x>last.x {p.reverse()}
        var clean=[p[0]];for q in p.dropFirst(){if (q-clean[clean.count-1]).norm>1e-8{clean.append(q)}}
        var s=[0.0],t=[LPSPoint]();for i in 1..<clean.count {let d=clean[i]-clean[i-1];guard let h=LPSPoint(d.x,d.y,0).unit,d.norm.isFinite else{throw ImagingError.invalid("Segmento arcata verticale o non valido")};s.append(s[i-1]+d.norm);t.append(h)}
        guard let len=s.last,len.isFinite,len>0 else{throw ImagingError.invalid("Arcata degenere")};points=clean;cumulative=s;tangents=t;lengthMM=len
    }
    public func sample(atMM s:Double)throws->Sample {guard s.isFinite,s>=0,s<=lengthMM else{throw ImagingError.invalid("Posizione fuori arcata")}
        var lo=0,hi=cumulative.count-1;while hi-lo>1 {let m=(hi+lo)/2;if cumulative[m]<=s{lo=m}else{hi=m}}
        let f=(s-cumulative[lo])/(cumulative[lo+1]-cumulative[lo]);let t=tangents[lo];return .init(point:points[lo]+(points[lo+1]-points[lo])*f,tangent:t,outward:.init(t.y,-t.x,0))
    }
    /// Nearest station in the horizontal LPS plane; a projection, not a unique anatomical depth.
    public func closestStationMM(to p:LPSPoint)->Double? {
        guard p.isFinite else{return nil}
        var best=Double.infinity,station=0.0
        for i in 0..<tangents.count {
            let a=points[i],b=points[i+1],dx=b.x-a.x,dy=b.y-a.y
            let den=dx*dx+dy*dy
            guard den>0 else{continue}
            let t=max(0,min(1,((p.x-a.x)*dx+(p.y-a.y)*dy)/den))
            let ex=p.x-a.x-t*dx,ey=p.y-a.y-t*dy
            let error=ex*ex+ey*ey
            if error<best {best=error;station=cumulative[i]+t*(cumulative[i+1]-cumulative[i])}
        }
        return best.isFinite ? station:nil
    }
    public func crossSection(atMM s:Double,widthMM:Double,heightMM:Double)throws->Plane {let c=try sample(atMM:s);return try .init(centerMM:c.point,rightAxis:c.outward,downAxis:.init(0,0,-1),widthMM:widthMM,heightMM:heightMM)}
    public func panoramicPoint(arcMM:Double,verticalOffsetMM:Double)throws->LPSPoint {let p=try sample(atMM:arcMM).point;guard verticalOffsetMM.isFinite else{throw ImagingError.invalid("Offset non valido")};return p+LPSPoint(0,0,verticalOffsetMM)}
}
