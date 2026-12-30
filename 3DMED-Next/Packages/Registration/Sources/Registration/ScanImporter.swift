import Foundation
import Core

public enum ScanUnit: Double, CaseIterable, Sendable { case millimetre = 1, centimetre = 10, metre = 1000, inch = 25.4 }
public enum ScanFormat: String, Sendable { case stl, ply, obj }
public enum ScanImporter {
    /// These formats have no dependable standard physical unit. Never guess.
    public static func load(url: URL, unit: ScanUnit?) throws -> Scan {
        guard url.isFileURL, let format=ScanFormat(rawValue:url.pathExtension.lowercased()) else { throw RegistrationFailure.unsupportedFormat }
        guard let unit else { throw RegistrationFailure.unitRequired }
        return try decode(Data(contentsOf:url),format:format,unit:unit,name:url.deletingPathExtension().lastPathComponent)
    }
    public static func decode(_ data: Data, format: ScanFormat, unit: ScanUnit?, name: String = "Scan") throws -> Scan {
        guard let unit else { throw RegistrationFailure.unitRequired }
        var mesh: Mesh
        switch format {
        case .stl: mesh=try stl(data)
        case .obj: mesh=try obj(data)
        case .ply: mesh=try ply(data)
        }
        mesh.vertices=mesh.vertices.map {$0*unit.rawValue}
        guard mesh.isValid, !mesh.triangles.isEmpty else { throw RegistrationFailure.invalidMesh }
        return Scan(geometry:.init(mesh:mesh),name:name)
    }
    private static func lines(_ data: Data) throws -> [String] {
        guard let s=String(data:data,encoding:.utf8) else { throw RegistrationFailure.malformedFile }
        return s.components(separatedBy:.newlines)
    }
    private static func tokens(_ s: String) -> [Substring] { s.split(whereSeparator:{$0.isWhitespace}) }
    private static func point(_ a: [Substring]) throws -> LPSPoint {
        guard a.count>=3, let x=Double(a[0]),let y=Double(a[1]),let z=Double(a[2]),[x,y,z].allSatisfy(\.isFinite) else { throw RegistrationFailure.malformedFile }
        return .init(x,y,z)
    }
    private static func appendFace(_ ids: [Int], to faces: inout [Triangle]) throws {
        // Refuse n-gons rather than silently triangulate concave or nonplanar anatomy.
        guard ids.count == 3 else { throw RegistrationFailure.unsupportedFormat }
        faces.append(.init(ids[0],ids[1],ids[2]))
    }
    private static func obj(_ data: Data) throws -> Mesh {
        var vertices=[LPSPoint](), faces=[Triangle]()
        for line in try lines(data) {
            let a=tokens(String(line.prefix(while:{$0 != "#"})))
            guard let key=a.first else {continue}
            if key=="v" { guard a.count == 4 else {throw RegistrationFailure.unsupportedFormat}; vertices.append(try point(Array(a.dropFirst()))) }
            else if key=="f" {
                let ids=try a.dropFirst().map { item -> Int in
                    guard let head=item.split(separator:"/",omittingEmptySubsequences:false).first,let i=Int(head),i != 0 else {throw RegistrationFailure.malformedFile}
                    let index=i>0 ? i-1 : vertices.count+i
                    guard vertices.indices.contains(index) else {throw RegistrationFailure.malformedFile}
                    return index
                }
                try appendFace(ids,to:&faces)
            }
        }
        return .init(vertices:vertices,triangles:faces)
    }
    private static func stl(_ data: Data) throws -> Mesh {
        let bytes=[UInt8](data)
        func u32(_ i:Int)->UInt32 { UInt32(bytes[i]) | UInt32(bytes[i+1])<<8 | UInt32(bytes[i+2])<<16 | UInt32(bytes[i+3])<<24 }
        var vertices=[LPSPoint](), faces=[Triangle]()
        if bytes.count>=84 {
            let count=Int(u32(80))
            if count <= (bytes.count-84)/50 && 84+count*50==bytes.count {
                for f in 0..<count {
                    let i=84+f*50+12, base=vertices.count
                    for j in 0..<3 {
                        let k=i+j*12
                        vertices.append(.init(Double(Float(bitPattern:u32(k))),Double(Float(bitPattern:u32(k+4))),Double(Float(bitPattern:u32(k+8)))))
                    }
                    faces.append(.init(base,base+1,base+2))
                }
                return .init(vertices:vertices,triangles:faces)
            }
        }
        var facet=false, count=0
        for line in try lines(data) {
            let a=tokens(line); guard let key=a.first else {continue}
            switch key {
            case "facet": guard !facet else {throw RegistrationFailure.malformedFile}; facet=true; count=0
            case "vertex": guard facet, count<3, a.count==4 else {throw RegistrationFailure.malformedFile}; vertices.append(try point(Array(a.dropFirst()))); count+=1
            case "endfacet": guard facet,count==3 else {throw RegistrationFailure.malformedFile}; let n=vertices.count; faces.append(.init(n-3,n-2,n-1));facet=false
            case "solid","endsolid","outer","endloop": break
            default: throw RegistrationFailure.malformedFile
            }
        }
        guard !facet else {throw RegistrationFailure.malformedFile}
        return .init(vertices:vertices,triangles:faces)
    }
    private struct Property { let type:String; let name:String; let listType:String? }
    private struct Element { let name:String; let count:Int; var properties:[Property] }
    private static func ply(_ data: Data) throws -> Mesh {
        let bytes=[UInt8](data)
        var offset=0, header=[String]()
        while offset<bytes.count {
            let start=offset
            while offset<bytes.count && bytes[offset] != 10 {offset+=1}
            guard offset<bytes.count, let line=String(bytes:bytes[start..<offset],encoding:.ascii) else {throw RegistrationFailure.malformedFile}
            offset+=1; let clean=line.trimmingCharacters(in:.whitespacesAndNewlines);header.append(clean)
            if clean=="end_header" {break}
        }
        guard header.first=="ply",header.last=="end_header",header.count>=3 else {throw RegistrationFailure.malformedFile}
        var encoding="", elements=[Element]()
        for line in header.dropFirst() {
            let a=tokens(line);guard let key=a.first else {continue}
            switch key {
            case "format": guard a.count==3,a[2]=="1.0",encoding.isEmpty else {throw RegistrationFailure.unsupportedFormat};encoding=String(a[1])
            case "element": guard a.count==3,let n=Int(a[2]),n>=0,n<=bytes.count else {throw RegistrationFailure.malformedFile}; elements.append(.init(name:String(a[1]),count:n,properties:[]))
            case "property":
                guard !elements.isEmpty else {throw RegistrationFailure.malformedFile}
                let p:Property
                if a.count==3 {p = .init(type:String(a[1]),name:String(a[2]),listType:nil)}
                else if a.count==5,a[1]=="list" {p = .init(type:String(a[2]),name:String(a[4]),listType:String(a[3]))}
                else {throw RegistrationFailure.malformedFile}
                elements[elements.count-1].properties.append(p)
            case "comment","obj_info","end_header":break
            default:throw RegistrationFailure.unsupportedFormat
            }
        }
        guard ["ascii","binary_little_endian","binary_big_endian"].contains(encoding) else {throw RegistrationFailure.unsupportedFormat}
        var ascii=[Substring](), cursor=0
        if encoding=="ascii" {
            guard let s=String(bytes:bytes[offset...],encoding:.ascii) else {throw RegistrationFailure.malformedFile}
            ascii=tokens(s)
        }
        func scalar(_ type:String) throws -> Double {
            let size:Int
            switch type {
            case "char","int8","uchar","uint8":size=1
            case "short","int16","ushort","uint16":size=2
            case "int","int32","uint","uint32","float","float32":size=4
            case "double","float64":size=8
            default:throw RegistrationFailure.unsupportedFormat
            }
            if encoding=="ascii" {
                guard cursor<ascii.count,let v=Double(ascii[cursor]),v.isFinite else {throw RegistrationFailure.malformedFile};cursor+=1;return v
            }
            guard offset<=bytes.count-size else {throw RegistrationFailure.malformedFile}
            var raw:UInt64=0
            for i in 0..<size { let shift=encoding=="binary_little_endian" ? i*8 : (size-1-i)*8;raw |= UInt64(bytes[offset+i])<<shift }
            offset+=size
            switch type {
            case "char","int8":return Double(Int8(bitPattern:UInt8(raw)))
            case "short","int16":return Double(Int16(bitPattern:UInt16(raw)))
            case "int","int32":return Double(Int32(bitPattern:UInt32(raw)))
            case "float","float32":return Double(Float(bitPattern:UInt32(raw)))
            case "double","float64":return Double(bitPattern:raw)
            default:return Double(raw)
            }
        }
        func integer(_ v:Double) throws -> Int {
            guard v.isFinite,v>=0,v<=Double(bytes.count),v.rounded()==v else {throw RegistrationFailure.malformedFile};return Int(v)
        }
        var vertices=[LPSPoint](),faces=[Triangle]()
        for e in elements {
            guard !e.properties.isEmpty || e.count==0 else {throw RegistrationFailure.malformedFile}
            for _ in 0..<e.count {
                var coords=[String:Double](), ids:[Int]?=nil
                for p in e.properties {
                    if let item=p.listType {
                        let n=try integer(scalar(p.type))
                        var values=[Int]()
                        for _ in 0..<n {
                            let v=try scalar(item)
                            if e.name=="face" && ["vertex_indices","vertex_index"].contains(p.name) {values.append(try integer(v))}
                        }
                        if e.name=="face" && ["vertex_indices","vertex_index"].contains(p.name) {ids=values}
                    } else {let v=try scalar(p.type); if e.name=="vertex" {coords[p.name]=v}}
                }
                if e.name=="vertex" {
                    guard let x=coords["x"],let y=coords["y"],let z=coords["z"] else {throw RegistrationFailure.malformedFile}
                    vertices.append(.init(x,y,z))
                } else if e.name=="face" {guard let ids else {throw RegistrationFailure.malformedFile};try appendFace(ids,to:&faces)}
            }
        }
        guard encoding=="ascii" ? cursor==ascii.count : offset==bytes.count else {throw RegistrationFailure.malformedFile}
        return .init(vertices:vertices,triangles:faces)
    }
}
