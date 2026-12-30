import Foundation
import Core
#if canImport(ImageIO)
import ImageIO
#endif

/// Self-contained versioned local asset: geometry, UV corner indices and material images.
/// Core stores only its relative filename. The case JSON format is unchanged.
public struct FaceAsset: Codable, Equatable, Sendable {
    private let version: Int
    public let scanID: UUID
    public let mesh: Mesh
    public let coordinates: [UV]
    public let uvTriangles: [Triangle]
    public let materialNames: [String]
    public let textures: [String: Data]

    public init(face: TexturedFace, scanID: UUID) throws {
        version=1; self.scanID=scanID; mesh=face.mesh; coordinates=face.coordinates
        uvTriangles=face.uvTriangles; materialNames=face.materialNames; textures=face.textures
        try validate()
    }
    public var filename: String { scanID.uuidString.lowercased()+".faceasset" }
    public func validate() throws {
        guard version == 1, mesh.isValid, !mesh.triangles.isEmpty,
              coordinates.allSatisfy({ $0.u.isFinite && $0.v.isFinite }),
              uvTriangles.count == mesh.triangles.count,
              uvTriangles.allSatisfy({ t in [t.a,t.b,t.c].allSatisfy { coordinates.indices.contains($0) } }),
              materialNames.count == mesh.triangles.count,
              materialNames.allSatisfy({ !$0.isEmpty && textures[$0]?.isEmpty == false }) else {
            throw FaceScanError.invalid("Invalid face asset or unsupported asset version")
        }
    }
    public func validate(for scan: Scan) throws {
        try validate()
        guard scan.id == scanID, scan.geometry.mesh == mesh, scan.localAsset == filename,
              scan.geometry.transform.isValid else { throw FaceScanError.invalid("Asset does not match the scan") }
    }
    #if canImport(ImageIO)
    /// Decode-check every referenced image on macOS, with a pixel limit before decompression.
    public func validateImages(maximumPixels: Int = 64_000_000) throws {
        guard maximumPixels > 0 else { throw FaceScanError.invalid("Invalid image limit") }
        for name in Set(materialNames) {
            guard let data=textures[name], let source=CGImageSourceCreateWithData(data as CFData,nil),
                  let properties=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
                  let w=properties[kCGImagePropertyPixelWidth] as? Int,
                  let h=properties[kCGImagePropertyPixelHeight] as? Int,
                  w > 0, h > 0, w <= maximumPixels/h,
                  CGImageSourceCreateImageAtIndex(source,0,nil) != nil else {
                throw FaceScanError.invalid("Unsupported or oversized texture")
            }
        }
    }
    #endif
}
public enum FaceAssetStore {
    private static func location(_ directory: URL, filename: String) throws -> URL {
        guard directory.isFileURL,
              !filename.isEmpty, !filename.contains("/"), !filename.contains("\\"), !filename.contains(":"),
              filename.hasSuffix(".faceasset") else { throw FaceScanError.invalid("Invalid local face asset path") }
        let root=directory.resolvingSymlinksInPath().standardizedFileURL
        guard try root.resourceValues(forKeys:[.isDirectoryKey]).isDirectory == true else {
            throw FaceScanError.invalid("Asset directory does not exist")
        }
        let url=root.appendingPathComponent(filename)
        // Reject symlinks even when their target is within the directory.
        guard url.resolvingSymlinksInPath().standardizedFileURL.path == url.path else {
            throw FaceScanError.invalid("Asset symlink")
        }
        return url
    }
    /// Write before committing the Scan. Never replace an existing asset belonging to a saved case.
    public static func save(_ asset: FaceAsset, to directory: URL) throws {
        try asset.validate()
        #if canImport(ImageIO)
        try asset.validateImages()
        #endif
        let url=try location(directory,filename:asset.filename)
        guard !FileManager.default.fileExists(atPath:url.path) else {
            throw FaceScanError.invalid("Face asset already exists")
        }
        let encoder=PropertyListEncoder(); encoder.outputFormat = .binary
        let data=try encoder.encode(asset)
        // Exclusive destination creation avoids replacing an existing case asset.
        // Write temporary file in the same directory; move publishes the complete asset.
        let temp=url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString+".tmp")
        defer { try? FileManager.default.removeItem(at:temp) }
        try data.write(to:temp,options:[.atomic])
        try FileManager.default.moveItem(at:temp,to:url)
    }
    public static func load(for scan: Scan, from directory: URL) throws -> FaceAsset {
        let expected=scan.id.uuidString.lowercased()+".faceasset"
        guard scan.localAsset == expected else { throw FaceScanError.invalid("Invalid face asset reference") }
        let url=try location(directory,filename:expected)
        guard try url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else {
            throw FaceScanError.invalid("Missing face asset")
        }
        let value=try PropertyListDecoder().decode(FaceAsset.self,from:Data(contentsOf:url))
        try value.validate(for:scan)
        #if canImport(ImageIO)
        try value.validateImages()
        #endif
        return value
    }
    /// A single CaseStore mutation; asset stays available for undo/redo.
    /// On transaction failure, remove only the newly created file.
    public static func insert(_ face: TexturedFace, name: String, into store: inout CaseStore,
                              directory: URL) throws -> UUID {
        let id=UUID(), asset=try FaceAsset(face:face,scanID:id)
        let scan=Scan(geometry:Object3D(id:id,mesh:face.mesh),name:name,localAsset:asset.filename,kind:.facial)
        try save(asset,to:directory)
        do { try store.edit { $0.scans.append(scan) } }
        catch {
            if let url=try? location(directory,filename:asset.filename) { try? FileManager.default.removeItem(at:url) }
            throw error
        }
        return id
    }
}
