import Foundation
import Core

/// Geometry-only import for intraoral and external wax-up scans, in explicit source units.
public enum DentalMeshImport {
    public static func load(_ url: URL, millimetresPerUnit scale: Double) throws -> Mesh {
        guard url.isFileURL, scale.isFinite, scale>0 else { throw FaceScanError.invalid("Unità non valide") }
        let bytes=try Data(contentsOf:url)
        var vertices:[LPSPoint]=[], triangles:[Triangle]=[]
        func point(_ x:Double,_ y:Double,_ z:Double)throws->LPSPoint {
            let p=LPSPoint(x*scale,y*scale,z*scale)
            guard p.isFinite else{throw FaceScanError.invalid("Coordinate non finite")};return p
        }
        func number(_ s:Substring)throws->Double {
            guard let x=Double(s),x.isFinite else{throw FaceScanError.invalid("Numero non valido")};return x
        }
        func word(_ i:Int)->UInt32 {
            UInt32(bytes[i]) | UInt32(bytes[i+1])<<8 | UInt32(bytes[i+2])<<16 | UInt32(bytes[i+3])<<24
        }
        switch url.pathExtension.lowercased() {
        case "stl":
            if bytes.count>=84 && UInt64(word(80))*50+84==UInt64(bytes.count) {
                for n in 0..<Int(word(80)) {
                    let start=84+n*50+12, i=vertices.count
                    for k in 0..<3 {
                        let j=start+k*12
                        vertices.append(try point(Double(Float(bitPattern:word(j))),Double(Float(bitPattern:word(j+4))),Double(Float(bitPattern:word(j+8)))))
                    }
                    triangles.append(Triangle(i,i+1,i+2))
                }
            } else {
                guard let text=String(data:bytes,encoding:.utf8),text.trimmingCharacters(in:.whitespacesAndNewlines).hasPrefix("solid") else{throw FaceScanError.invalid("STL non valido")}
                var facet=false, cornerCount=0
                for line in text.split(whereSeparator: \.isNewline) {
                    let f=line.split(whereSeparator: \.isWhitespace)
                    switch f.first {
                    case "facet":
                        guard !facet else{throw FaceScanError.invalid("STL facet")};facet=true;cornerCount=0
                    case "vertex":
                        guard facet,f.count==4,cornerCount<3 else{throw FaceScanError.invalid("STL vertex")}
                        vertices.append(try point(number(f[1]),number(f[2]),number(f[3])));cornerCount+=1
                    case "endfacet":
                        guard facet,cornerCount==3 else{throw FaceScanError.invalid("STL facet")}
                        let i=vertices.count-3;triangles.append(Triangle(i,i+1,i+2));facet=false
                    default:continue
                    }
                }
                guard !facet else{throw FaceScanError.invalid("STL incompleto")}
            }
        case "obj":
            guard let text=String(data:bytes,encoding:.utf8) else{throw FaceScanError.invalid("OBJ non valido")}
            for line in text.split(whereSeparator: \.isNewline) {
                let f=(line.split(separator:"#",maxSplits:1,omittingEmptySubsequences:false).first ?? "").split(whereSeparator: \.isWhitespace)
                switch f.first {
                case "v":
                    guard f.count==4 else{throw FaceScanError.invalid("OBJ vertex")}
                    vertices.append(try point(number(f[1]),number(f[2]),number(f[3])))
                case "f":
                    guard f.count==4 else{throw FaceScanError.unsupported("OBJ triangolato richiesto")}
                    let indices=try f.dropFirst().map { token -> Int in
                        guard let raw=token.split(separator:"/",omittingEmptySubsequences:false).first,let n=Int(raw),n != 0 else{throw FaceScanError.invalid("Indice OBJ")}
                        let i=n>0 ? n-1:vertices.count+n
                        guard vertices.indices.contains(i) else{throw FaceScanError.invalid("Indice OBJ")}
                        return i
                    }
                    triangles.append(Triangle(indices[0],indices[1],indices[2]))
                default:continue
                }
            }
        default:throw FaceScanError.unsupported("STL oppure OBJ")
        }
        let mesh=Mesh(vertices:vertices,triangles:triangles)
        guard mesh.isValid,!triangles.isEmpty else{throw FaceScanError.invalid("Mesh vuota o non valida")}
        return mesh
    }
}
