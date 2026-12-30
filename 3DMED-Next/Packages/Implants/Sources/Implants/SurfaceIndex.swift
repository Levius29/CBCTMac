import Foundation
import Core

/// Triangoli in LPS ordinati in un albero di scatole. Costruirlo costa una volta sola; ogni misura
/// guarda poi soltanto le facce vicine, anche con una mandibola segmentata da centinaia di migliaia di facce.
struct SurfaceIndex: Sendable {
    enum Failure: Error { case missingMesh, invalidGeometry, openSurface }

    private struct Box: Sendable {
        var lo = V3(repeating: .infinity), hi = V3(repeating: -.infinity)
        init() {}
        init(_ t: SurfaceTriangle) { include(t.a); include(t.b); include(t.c) }
        mutating func include(_ p: V3) { lo = pointwiseMin(lo, p); hi = pointwiseMax(hi, p) }
        var size: V3 { hi - lo }
        func distance(to other: Box) -> Double {
            length(pointwiseMax(V3.zero, pointwiseMax(lo - other.hi, other.lo - hi)))
        }
    }
    /// Il figlio sinistro segue il padre; `right` è zero nelle foglie.
    private struct Node: Sendable { var box: Box, first: Int, count: Int, right: Int }

    /// Sotto questa distanza due superfici si considerano a contatto: è rumore di calcolo, non una tolleranza clinica.
    static let contactMM = 1e-9
    private static let leafSize = 4

    let triangles: [SurfaceTriangle]
    /// Un punto per ogni parte sconnessa: basta a sapere se l'intera parte sta dentro un'altra superficie.
    let seeds: [V3]
    private let nodes: [Node]

    /// Superficie chiusa e orientata in modo coerente: ogni lato va percorso tante volte in un verso quante nell'altro.
    /// È la condizione per cui «dentro» e «fuori» hanno senso. Non esclude autointersezioni.
    init(closed object: Object3D) throws {
        guard let mesh = object.mesh, !mesh.triangles.isEmpty else { throw Failure.missingMesh }
        guard object.transform.isValid, mesh.isValid else { throw Failure.invalidGeometry }
        struct Edge: Hashable { let lo, hi: Int }
        var balance: [Edge: Int] = [:]
        balance.reserveCapacity(mesh.triangles.count * 3 / 2)
        for t in mesh.triangles {
            for (p, q) in [(t.a, t.b), (t.b, t.c), (t.c, t.a)] {
                balance[Edge(lo: min(p, q), hi: max(p, q)), default: 0] += p < q ? 1 : -1
            }
        }
        guard balance.values.allSatisfy({ $0 == 0 }) else { throw Failure.openSurface }
        try Task.checkCancellation()
        let vertices = mesh.vertices.map { object.transform.applying(to: $0).vector }
        let faces = mesh.triangles.map { SurfaceTriangle(a: vertices[$0.a], b: vertices[$0.b], c: vertices[$0.c]) }
        try self.init(faces: faces, seeds: Self.seeds(mesh.triangles, vertices))
    }
    /// Linea tracciata: segmenti senza spessore. Serve solo alla distanza, non ha un interno.
    init(line points: [LPSPoint], transform: RigidTransform) throws {
        guard transform.isValid, points.allSatisfy(\.isFinite) else { throw Failure.invalidGeometry }
        let p = points.map { transform.applying(to: $0).vector }
        let faces = zip(p, p.dropFirst()).filter { $0 != $1 }.map { SurfaceTriangle(a: $0, b: $1, c: $1) }
        guard !faces.isEmpty else { throw Failure.missingMesh }
        try self.init(faces: faces, seeds: [])
    }

    private init(faces: [SurfaceTriangle], seeds: [V3]) throws {
        var order = Array(faces.indices)
        let centers = faces.map { ($0.a + $0.b + $0.c) / 3 }
        var nodes: [Node] = []
        nodes.reserveCapacity(faces.count)
        func build(_ first: Int, _ end: Int) throws {
            if nodes.count % 4096 == 0 { try Task.checkCancellation() }
            var box = Box(), spread = Box()
            for i in order[first..<end] {
                box.include(faces[i].a); box.include(faces[i].b); box.include(faces[i].c)
                spread.include(centers[i])
            }
            let index = nodes.count
            nodes.append(Node(box: box, first: first, count: end - first, right: 0))
            guard end - first > Self.leafSize else { return }
            let size = spread.size
            let axis = size.x >= size.y && size.x >= size.z ? 0 : (size.y >= size.z ? 1 : 2)
            let middle = (spread.lo[axis] + spread.hi[axis]) / 2
            var split = order[first..<end].partition { centers[$0][axis] > middle }
            // Centri tutti coincidenti sull'asse: si divide a metà, altrimenti la ricorsione non avanza.
            if split == first || split == end { split = first + (end - first) / 2 }
            try build(first, split)
            nodes[index].right = nodes.count
            try build(split, end)
        }
        try build(0, faces.count)
        triangles = order.map { faces[$0] }
        self.nodes = nodes
        self.seeds = seeds
    }

    private static func seeds(_ triangles: [Triangle], _ vertices: [V3]) -> [V3] {
        var parent = Array(vertices.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        for t in triangles { parent[root(t.b)] = root(t.a); parent[root(t.c)] = root(t.a) }
        // Solo i vertici usati da una faccia: un vertice isolato non è una parte della superficie.
        return Set(triangles.map { root($0.a) }).sorted().map { vertices[$0] }
    }

    /// Minimo esatto fra le due superfici triangolate, non fra campioni.
    func nearest(to other: SurfaceIndex) throws -> NearestPoints {
        var best = nearestPoints(triangles[0], other.triangles[0])
        var pending = [(0, 0, nodes[0].box.distance(to: other.nodes[0].box))]
        var visited = 0
        while let (i, j, bound) = pending.popLast() {
            visited += 1
            if visited % 1024 == 0 { try Task.checkCancellation() }
            guard bound < best.distance, best.distance > Self.contactMM else { continue }
            let a = nodes[i], b = other.nodes[j]
            if a.right == 0, b.right == 0 {
                for s in a.first..<(a.first + a.count) {
                    let face = triangles[s], box = Box(face)
                    for k in b.first..<(b.first + b.count) {
                        let t = other.triangles[k]
                        guard box.distance(to: Box(t)) < best.distance else { continue }
                        let candidate = nearestPoints(face, t)
                        if candidate.distance < best.distance { best = candidate }
                    }
                }
                continue
            }
            let splitFirst = b.right == 0 || (a.right != 0 && length(a.box.size) >= length(b.box.size))
            let near = splitFirst ? (i + 1, j) : (i, j + 1), far = splitFirst ? (a.right, j) : (i, b.right)
            let nearBound = nodes[near.0].box.distance(to: other.nodes[near.1].box)
            let farBound = nodes[far.0].box.distance(to: other.nodes[far.1].box)
            // La coppia più vicina va in cima alla pila: abbassa subito il minimo e scarta il resto.
            if nearBound < farBound {
                pending.append((far.0, far.1, farBound)); pending.append((near.0, near.1, nearBound))
            } else {
                pending.append((near.0, near.1, nearBound)); pending.append((far.0, far.1, farBound))
            }
        }
        return best
    }

    /// Angolo solido totale: vale anche con cavità interne e con superfici orientate al contrario.
    func contains(_ p: V3) throws -> Bool {
        var angle = 0.0
        for (i, t) in triangles.enumerated() {
            if i % 8192 == 0 { try Task.checkCancellation() }
            let a = t.a - p, b = t.b - p, c = t.c - p
            let la = length(a), lb = length(b), lc = length(c)
            let volume = dot(a, cross(b, c))
            let solid: Double = la * lb * lc + dot(a, b) * lc + dot(b, c) * la + dot(c, a) * lb
            angle += 2 * atan2(volume, solid)
        }
        return abs(angle) > 2 * Double.pi
    }
}

private func pointwiseMin(_ a: V3, _ b: V3) -> V3 { V3(min(a.x, b.x), min(a.y, b.y), min(a.z, b.z)) }
private func pointwiseMax(_ a: V3, _ b: V3) -> V3 { V3(max(a.x, b.x), max(a.y, b.y), max(a.z, b.z)) }
