import Foundation
import Core

public enum FaceScanError: LocalizedError, Equatable {
    case invalid(String)
    case unsupported(String)
    case staleRegistration
    public var errorDescription: String? {
        switch self {
        case .invalid(let message), .unsupported(let message): return message
        case .staleRegistration: return "La registrazione è cambiata: ricalcolare la proposta."
        }
    }
}

public struct UV: Codable, Equatable, Sendable {
    public let u, v: Double
    public init(_ u: Double, _ v: Double) { self.u = u; self.v = v }
}
public struct TexturedFace: Equatable, Sendable {
    public let mesh: Mesh
    /// One UV triangle per geometry triangle; OBJ seams preserve distinct UV indices.
    public let coordinates: [UV]
    public let uvTriangles: [Triangle]
    public let materialNames: [String]
    /// Original diffuse image bytes, indexed by material name; not a GPU texture.
    public let textures: [String: Data]
    public func makeScan(name: String, localAsset: String? = nil) -> Scan {
        Scan(geometry: Object3D(mesh: mesh), name: name, localAsset: localAsset)
    }
}

public enum TexturedOBJ {
    private static func fields(_ line: Substring) -> [Substring] {
        let clean = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        return clean.split(whereSeparator: { $0.isWhitespace })
    }
    private static func index(_ s: Substring, count: Int) throws -> Int {
        guard let n = Int(s), n != 0 else { throw FaceScanError.invalid("OBJ index") }
        let i = n > 0 ? n - 1 : count + n
        guard i >= 0, i < count else { throw FaceScanError.invalid("OBJ index out of bounds") }
        return i
    }
    private static func number(_ s: Substring) throws -> Double {
        guard let x = Double(s), x.isFinite else { throw FaceScanError.invalid("Non-finite coordinate") }
        return x
    }
    /// Resolve only relative local paths within the selected OBJ directory, including symlinks.
    private static func resource(_ path: String, relativeTo parent: URL, root: URL) throws -> URL {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains(":"), !path.contains("\\"), !path.contains("\0"),
              !path.split(separator: "/", omittingEmptySubsequences: false).contains("..") else {
            throw FaceScanError.invalid("Unsafe OBJ resource path")
        }
        let url = parent.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
        guard url.path.hasPrefix(root.path + "/"),
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw FaceScanError.invalid("Resource is not a local regular file within the OBJ directory")
        }
        return url
    }
    private static func materials(_ url: URL, root: URL) throws -> [String: Data] {
        var name: String?
        var result: [String: Data] = [:]
        for line in try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline) {
            let f = fields(line)
            guard let tag = f.first else { continue }
            switch tag {
            case "newmtl": name = f.dropFirst().joined(separator: " ")
            case "map_Kd":
                guard let name, !name.isEmpty, f.count > 1, !f[1].hasPrefix("-"), result[name] == nil else {
                    throw FaceScanError.unsupported("Diffuse map options or duplicate map")
                }
                let image = try resource(f.dropFirst().joined(separator: " "), relativeTo: url.deletingLastPathComponent(), root: root)
                let bytes = try Data(contentsOf: image)
                guard !bytes.isEmpty else { throw FaceScanError.invalid("Empty texture") }
                result[name] = bytes
            default: continue
            }
        }
        return result
    }
    /// OBJ has no declared units. Caller must explicitly supply millimetres per source unit.
    /// Supports triangle faces with UVs (and optional normals), negative indices, multiple materials.
    /// Polygon triangulation is intentionally not guessed.
    public static func load(_ url: URL, millimetresPerUnit scale: Double) throws -> TexturedFace {
        guard url.isFileURL, scale.isFinite, scale > 0 else { throw FaceScanError.invalid("Local OBJ and explicit positive unit scale required") }
        let root = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let obj = try resource(url.lastPathComponent, relativeTo: root, root: root)
        var vertices: [LPSPoint] = [], uv: [UV] = [], faces: [Triangle] = [], uvFaces: [Triangle] = []
        var names: [String] = [], textures: [String: Data] = [:]
        var current: String?
        for line in try String(contentsOf: obj, encoding: .utf8).split(whereSeparator: \.isNewline) {
            let f = fields(line)
            guard let tag = f.first else { continue }
            switch tag {
            case "v":
                guard f.count == 4 else { throw FaceScanError.unsupported("OBJ vertex must have exactly XYZ") }
                let p = LPSPoint(try number(f[1])*scale, try number(f[2])*scale, try number(f[3])*scale)
                guard p.isFinite else { throw FaceScanError.invalid("Scaled vertex") }; vertices.append(p)
            case "vt":
                guard f.count == 3 else { throw FaceScanError.unsupported("OBJ UV must have exactly two coordinates") }
                uv.append(UV(try number(f[1]), try number(f[2])))
            case "mtllib":
                let library = try resource(f.dropFirst().joined(separator: " "), relativeTo: root, root: root)
                for (key, value) in try materials(library, root: root) {
                    guard textures[key] == nil else { throw FaceScanError.invalid("Duplicate material") }
                    textures[key] = value
                }
            case "usemtl": current = f.dropFirst().joined(separator: " ")
            case "f":
                guard f.count == 4, let current, !current.isEmpty else {
                    throw FaceScanError.unsupported("Triangulated textured OBJ required")
                }
                var vi: [Int] = [], ti: [Int] = []
                for item in f.dropFirst() {
                    let components = item.split(separator: "/", omittingEmptySubsequences: false)
                    guard (2...3).contains(components.count) else { throw FaceScanError.invalid("Missing UV") }
                    vi.append(try index(components[0], count: vertices.count))
                    ti.append(try index(components[1], count: uv.count))
                }
                faces.append(Triangle(vi[0], vi[1], vi[2]))
                uvFaces.append(Triangle(ti[0], ti[1], ti[2]))
                names.append(current)
            case "vn", "o", "g", "s": continue
            default: throw FaceScanError.unsupported("OBJ directive " + tag)
            }
        }
        let mesh = Mesh(vertices: vertices, triangles: faces)
        guard mesh.isValid, !faces.isEmpty, names.allSatisfy({ textures[$0] != nil }) else {
            throw FaceScanError.invalid("Invalid geometry or missing diffuse texture")
        }
        return TexturedFace(mesh: mesh, coordinates: uv, uvTriangles: uvFaces, materialNames: names, textures: textures)
    }
}
