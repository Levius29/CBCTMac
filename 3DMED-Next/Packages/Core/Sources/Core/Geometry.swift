import Foundation

/// Millimetres in patient coordinates: +X left, +Y posterior, +Z superior.
public struct LPSPoint: Codable, Equatable, Sendable {
    public var x, y, z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    public static let zero = Self(0, 0, 0)
    public var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
}
/// Proper rigid transform from object-local millimetres to volume LPS; unit quaternion (x,y,z,w).
public struct RigidTransform: Codable, Equatable, Sendable {
    public var translation: LPSPoint
    public var qx, qy, qz, qw: Double
    public init(translation: LPSPoint = .zero, qx: Double = 0, qy: Double = 0, qz: Double = 0, qw: Double = 1) {
        self.translation = translation; self.qx = qx; self.qy = qy; self.qz = qz; self.qw = qw
    }
    public static let identity = Self()
    public var isValid: Bool { translation.isFinite && [qx,qy,qz,qw].allSatisfy(\.isFinite) && abs(qx*qx+qy*qy+qz*qz+qw*qw-1) < 1e-9 }
    public func applying(to p: LPSPoint) -> LPSPoint {
        let tx = 2 * (qy*p.z-qz*p.y), ty = 2 * (qz*p.x-qx*p.z), tz = 2 * (qx*p.y-qy*p.x)
        return .init(p.x+qw*tx+qy*tz-qz*ty+translation.x, p.y+qw*ty+qz*tx-qx*tz+translation.y, p.z+qw*tz+qx*ty-qy*tx+translation.z)
    }
}
public struct Triangle: Codable, Equatable, Sendable {
    public var a,b,c: Int
    public init(_ a: Int,_ b: Int,_ c: Int) { self.a=a; self.b=b; self.c=c }
}
/// Mesh vertices in object-local millimetres (not voxel indices).
public struct Mesh: Codable, Equatable, Sendable {
    public var vertices: [LPSPoint]
    public var triangles: [Triangle]
    public init(vertices: [LPSPoint], triangles: [Triangle]) { self.vertices=vertices; self.triangles=triangles }
    public var isValid: Bool { vertices.allSatisfy(\.isFinite) && triangles.allSatisfy { t in [t.a,t.b,t.c].allSatisfy { vertices.indices.contains($0) } && t.a != t.b && t.b != t.c && t.a != t.c } }
}
public struct Object3D: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var mesh: Mesh?
    public var transform: RigidTransform
    public init(id: UUID = UUID(), mesh: Mesh? = nil, transform: RigidTransform = .identity) { self.id=id; self.mesh=mesh; self.transform=transform }
}
public protocol SpatialObject: Codable, Equatable, Identifiable, Sendable where ID == UUID {
    var geometry: Object3D { get set }
}
public extension SpatialObject { var id: UUID { geometry.id } }
