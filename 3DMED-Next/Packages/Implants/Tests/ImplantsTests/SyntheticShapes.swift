import Foundation
import Core
import Implants

/// Solidi sintetici chiusi, orientati verso l'esterno. Nessun dato di paziente.
enum Shape {
    static func box(from lo: LPSPoint, to hi: LPSPoint) -> Mesh {
        var vertices: [LPSPoint] = []
        for z in [lo.z, hi.z] {
            vertices += [.init(lo.x, lo.y, z), .init(hi.x, lo.y, z), .init(hi.x, hi.y, z), .init(lo.x, hi.y, z)]
        }
        return Mesh(vertices: vertices, triangles: [
            .init(0, 2, 1), .init(0, 3, 2), .init(4, 5, 6), .init(4, 6, 7),
            .init(0, 1, 5), .init(0, 5, 4), .init(1, 2, 6), .init(1, 6, 5),
            .init(2, 3, 7), .init(2, 7, 6), .init(3, 0, 4), .init(3, 4, 7)
        ])
    }
    /// Il raggio passa per i vertici: la superficie triangolata è sempre dentro la sfera.
    static func sphere(center c: LPSPoint, radius r: Double, rings: Int = 12, sides: Int = 24) -> Mesh {
        var vertices = [LPSPoint(c.x, c.y, c.z + r)]
        for ring in 1..<rings {
            let polar = Double.pi * Double(ring) / Double(rings)
            for side in 0..<sides {
                let azimuth = 2 * Double.pi * Double(side) / Double(sides)
                vertices.append(.init(c.x + r * sin(polar) * cos(azimuth), c.y + r * sin(polar) * sin(azimuth), c.z + r * cos(polar)))
            }
        }
        vertices.append(.init(c.x, c.y, c.z - r))
        let south = vertices.count - 1
        var triangles: [Triangle] = []
        for side in 0..<sides {
            let next = (side + 1) % sides
            triangles.append(.init(0, 1 + side, 1 + next))
            for ring in 0..<(rings - 2) {
                let a = 1 + ring * sides + side, b = 1 + ring * sides + next
                triangles += [.init(a, a + sides, b + sides), .init(a, b + sides, b)]
            }
            let last = 1 + (rings - 2) * sides
            triangles.append(.init(last + side, south, last + next))
        }
        return Mesh(vertices: vertices, triangles: triangles)
    }
    static func joined(_ a: Mesh, _ b: Mesh) -> Mesh {
        let n = a.vertices.count
        return Mesh(vertices: a.vertices + b.vertices,
                    triangles: a.triangles + b.triangles.map { Triangle($0.a + n, $0.b + n, $0.c + n) })
    }
    static func reversed(_ mesh: Mesh) -> Mesh {
        Mesh(vertices: mesh.vertices, triangles: mesh.triangles.map { Triangle($0.a, $0.c, $0.b) })
    }
    static func open(_ mesh: Mesh) -> Mesh {
        Mesh(vertices: mesh.vertices, triangles: Array(mesh.triangles.dropLast()))
    }
}

/// Generatore deterministico: un fallimento si riproduce sempre.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// MultiNeO CS 3,75 × 10: A 3,75, B 2,9 mm. REF già nel catalogo.
let standardSKU = "ABT-1930"

func caseWithImplants(_ poses: [RigidTransform], sku: String = standardSKU) throws -> (Case, ImplantCatalog) {
    let catalog = try ImplantCatalog.bundled()
    var store = try CaseStore()
    for pose in poses { _ = try ImplantPlanning.add(sku: sku, pose: pose, catalog: catalog, store: &store) }
    return (store.value, catalog)
}
