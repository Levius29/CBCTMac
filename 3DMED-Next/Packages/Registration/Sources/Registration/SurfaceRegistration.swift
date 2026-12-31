import Foundation
import Core

public enum RegistrationFailure: Error, Equatable, LocalizedError {
    case invalidMesh, invalidSelection, invalidSettings, insufficientOverlap, stalePreview, missingVolume, unsupportedFormat, malformedFile, unitRequired
    case mirroredCorrespondences, referenceNotRegistered, unreliable
    public var errorDescription: String? {
        switch self {
        case .invalidMesh: return "Superficie non valida o vuota."
        case .invalidSelection: return "La regione scelta è vuota o non appartiene alla superficie."
        case .invalidSettings: return "Parametri di calcolo non validi."
        case .insufficientOverlap: return "La scansione e il riferimento non si sovrappongono abbastanza: controllare i reperi."
        case .stalePreview: return "Il caso è cambiato dopo il calcolo: ricalcolare la proposta."
        case .missingVolume: return "Serve una TAC caricata."
        case .unsupportedFormat: return "Formato non supportato."
        case .malformedFile: return "File incompleto o danneggiato."
        case .unitRequired: return "Dichiarare l'unità di misura del file."
        case .mirroredCorrespondences: return "I reperi corrispondono solo specchiando la scansione: destra e sinistra scambiate, oppure file speculare."
        case .referenceNotRegistered: return "La scansione di riferimento non ha una registrazione valida."
        case .unreliable: return "Registrazione inaffidabile: non può essere confermata."
        }
    }
}

/// Explicit selections: scan vertices on teeth, target triangles on teeth in LPS.
/// Exclusion indices must be supplied by the caller for known metal artifacts.
public struct DentalSelection: Sendable {
    public let scanVertices, targetTriangles, excludedScanVertices, excludedTargetTriangles: Set<Int>
    public init(scanVertices: Set<Int>, targetTriangles: Set<Int>, excludedScanVertices: Set<Int> = [], excludedTargetTriangles: Set<Int> = []) {
        self.scanVertices = scanVertices; self.targetTriangles = targetTriangles
        self.excludedScanVertices = excludedScanVertices; self.excludedTargetTriangles = excludedTargetTriangles
    }
}
/// Statistics of unsigned residuals, mm. Percentiles use linear interpolation.
public struct ResidualDistribution: Equatable, Sendable {
    public let count: Int
    public let meanMM, rmsMM, medianMM, p90MM, p95MM, maxMM: Double
    private let sorted: [Double]
    public init?(_ values: [Double]) {
        guard !values.isEmpty, values.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
        let s=values.sorted(), n=Double(s.count)
        func percentile(_ q: Double) -> Double {
            let x=q*(n-1), i=Int(x); return i+1 < s.count ? s[i]+(s[i+1]-s[i])*(x-Double(i)) : s[i]
        }
        sorted=s;count=s.count;meanMM=s.reduce(0,+)/n;rmsMM=(s.reduce(0) { $0+$1*$1 }/n).squareRoot()
        medianMM=percentile(0.5);p90MM=percentile(0.9);p95MM=percentile(0.95);maxMM=s[s.count-1]
        guard meanMM.isFinite, rmsMM.isFinite else { return nil }
    }
    /// Counts below the first edge, between edges, and from the last edge up. Edges must be ascending.
    public func histogram(edgesMM edges: [Double]) -> [Int] {
        var counts=[Int](repeating:0,count:edges.count+1)
        for v in sorted { counts[edges.firstIndex { v < $0 } ?? edges.count] += 1 }
        return counts
    }
}
/// Reasons not to trust a fit. A low residual alone proves nothing: a plane fits a plane anywhere.
public enum RegistrationIssue: Equatable, Sendable {
    case notConverged
    case insufficientOverlap(fraction: Double)
    /// Residual growth, mm per mm, along the least constrained motion.
    case underconstrained(constraint: Double)
    /// Another pose this far away explains the data equally well.
    case ambiguous(distanceMM: Double)
    /// Scan triangles wind the opposite way to the reference; handled, but worth checking the export.
    case reversedNormals
    public var isBlocking: Bool { self != .reversedNormals }
    public var message: String {
        switch self {
        case .notConverged: return "Il calcolo non si è stabilizzato: controllare i reperi iniziali."
        case .insufficientOverlap(let f): return String(format:"Solo il %.0f%% della regione scelta ha un riscontro nel riferimento.",f*100)
        case .underconstrained(let c): return String(format:"Geometria insufficiente: spostando la scansione di 1 mm nella direzione più libera l'errore cambia di soli %.2f mm. Includere altri denti o superfici.",c)
        case .ambiguous(let d): return String(format:"Esiste un'altra posizione ugualmente valida, distante fino a %.2f mm. Aggiungere reperi o ampliare la regione.",d)
        case .reversedNormals: return "La scansione ha le facce orientate al contrario rispetto al riferimento: gestito, ma verificare l'esportazione."
        }
    }
}
public struct SurfaceReport: Sendable {
    /// Every measured vertex of the selection, outliers included.
    public let distribution: ResidualDistribution
    /// Only vertices with a valid counterpart: the quality of the fit where the surfaces overlap.
    public let overlapDistribution: ResidualDistribution
    /// One entry per scan vertex; nil means outside the selection, or without a measurable counterpart.
    public let distancesMM: [Double?]
    /// Fraction of the selection with a valid counterpart, 0...1.
    public let overlap: Double
    public let inlierCount: Int
    /// Residual growth, mm per mm, along the least constrained motion; 0 = free to slide.
    public let constraint: Double
    /// Residual where the surfaces overlap divided by `constraint`: how far the scan could slide along
    /// its freest motion before the error would show. Covers the selected region only; it grows with
    /// distance from it. A geometric estimate, not an accuracy guarantee.
    public var uncertaintyMM: Double { constraint > 0 ? overlapDistribution.rmsMM/constraint : .infinity }
    /// Farthest equally good pose found by restarting, mm.
    public let ambiguityMM: Double
    /// Farthest movement of a selected point between the starting pose and the result, mm.
    public let correctionMM: Double
    public let iterations: Int
    public let converged: Bool
    public let issues: [RegistrationIssue]
    public let transform: RigidTransform
    public var meanMM: Double { distribution.meanMM }
    public var maxMM: Double { distribution.maxMM }
    public var rmsMM: Double { distribution.rmsMM }
    public var isReliable: Bool { !issues.contains(where:\.isBlocking) }
    /// Fixed legend selected by caller, not a clinical tolerance. Gray = excluded.
    public func colors(scaleMM: Double) -> [ResidualColor] {
        distancesMM.map { value in
            guard let d = value, scaleMM.isFinite, scaleMM > 0 else { return .init(r: 0.5,g: 0.5,b: 0.5) }
            let t = min(1,max(0,d/scaleMM))
            return .init(r: min(1,2*t),g: min(1,2*(1-t)),b: 0)
        }
    }
}
public struct ResidualColor: Equatable, Sendable {
    public let r,g,b: Double
}
public enum SurfaceRegistration {
    /// Mesh to mesh with explicit masks; same engine and report as the general form below.
    public static func refine(scan: Mesh, targetLPS: Mesh, selection: DentalSelection,
                              initial: RigidTransform, cutoffMM: Double = 2,
                              maxIterations: Int = 100, toleranceMM: Double = 0.0001) throws -> SurfaceReport {
        guard selection.excludedScanVertices.allSatisfy(scan.vertices.indices.contains),
              selection.excludedTargetTriangles.allSatisfy(targetLPS.triangles.indices.contains) else { throw RegistrationFailure.invalidSelection }
        var o=RegistrationOptions();o.cutoffMM=cutoffMM;o.maxIterations=maxIterations;o.toleranceMM=toleranceMM
        return try refine(scan:scan,vertices:selection.scanVertices.subtracting(selection.excludedScanVertices),
                          reference:.surface(targetLPS,triangles:selection.targetTriangles.subtracting(selection.excludedTargetTriangles)),
                          initial:initial,options:o)
    }
    /// Refines `initial` (scan-local mm to LPS) on the selected scan vertices. The scan is never modified.
    /// Synchronous and cancellable: call it from a background task.
    /// Throws when no fit exists; a fit that exists but cannot be trusted is returned with its `issues`.
    public static func refine(scan: Mesh, vertices: Set<Int>, reference: RegistrationReference,
                              initial: RigidTransform, options: RegistrationOptions = .init()) throws -> SurfaceReport {
        try Task.checkCancellation()
        guard scan.isValid, initial.isValid else { throw RegistrationFailure.invalidMesh }
        guard options.isValid else { throw RegistrationFailure.invalidSettings }
        guard vertices.count >= 3, vertices.allSatisfy(scan.vertices.indices.contains) else { throw RegistrationFailure.invalidSelection }
        let normals=Welding(scan.vertices).normals(of:scan), indices=vertices.sorted()
        var selected=indices.map { SamplePoint(position:Vec(scan.vertices[$0]),normal:normals[$0]) }
        var sample=RobustICP.thin(selected,to:options.sampleLimit)
        let (source,reversed)=try source(for:reference,sample:sample,initial:initial,options:options)
        if reversed {
            selected=selected.map { .init(position:$0.position,normal:$0.normal.map { -$0 }) }
            sample=sample.map { .init(position:$0.position,normal:$0.normal.map { -$0 }) }
        }
        let icp=RobustICP(source:source,options:options)
        let first=try icp.run(sample,from:initial,capture:options.capture)
        let (best,ambiguity)=try icp.explore(RobustICP.thin(sample,to:min(800,options.sampleLimit)),around:first.pose)
        let outcome=try icp.run(sample,from:best,capture:options.cutoffMM)
        let constraint=icp.constraint(sample,outcome.pose)?.weakest ?? 0

        var distances=[Double?](repeating:nil,count:scan.vertices.count), all=[Double](), overlapping=[Double]()
        let pose=Pose(outcome.pose)
        for (k,i) in indices.enumerated() {
            if k % 4096 == 0 { try Task.checkCancellation() }
            let p=pose.applying(selected[k].position), n=selected[k].normal.map(pose.rotating)
            guard let d=source.distance(p,normal:n,within:options.cutoffMM) else { continue }
            distances[i]=d;all.append(d)
            if source.match(p,normal:n,within:options.cutoffMM) != nil { overlapping.append(d) }
        }
        guard let distribution=ResidualDistribution(all), let overlapDistribution=ResidualDistribution(overlapping) else { throw RegistrationFailure.insufficientOverlap }
        let overlap=Double(overlapping.count)/Double(indices.count)
        var issues=[RegistrationIssue]()
        if !outcome.converged { issues.append(.notConverged) }
        if overlap < options.minimumOverlap { issues.append(.insufficientOverlap(fraction:overlap)) }
        if constraint < options.minimumConstraint { issues.append(.underconstrained(constraint:constraint)) }
        if ambiguity > options.ambiguityMM { issues.append(.ambiguous(distanceMM:ambiguity)) }
        if reversed { issues.append(.reversedNormals) }
        return .init(distribution:distribution,overlapDistribution:overlapDistribution,distancesMM:distances,overlap:overlap,
                     inlierCount:overlapping.count,constraint:constraint,ambiguityMM:ambiguity,
                     correctionMM:RobustICP.displacement(initial,outcome.pose,sample),iterations:first.iterations+outcome.iterations,
                     converged:outcome.converged,issues:issues,transform:outcome.pose)
    }
    /// Builds the reference and decides, by majority at the starting pose, whether the scan winds the other way.
    private static func source(for reference: RegistrationReference, sample: [SamplePoint], initial: RigidTransform,
                               options: RegistrationOptions) throws -> (any CorrespondenceSource,Bool) {
        let pose=Pose(initial)
        let placed=sample.compactMap { s in s.normal.map { (p:pose.applying(s.position),n:pose.rotating($0)) } }
        switch reference {
        case .surface(let mesh,let triangles):
            guard mesh.isValid else { throw RegistrationFailure.invalidMesh }
            guard triangles.allSatisfy(mesh.triangles.indices.contains), let tree=try TriangleTree(mesh,triangles:triangles) else {
                throw RegistrationFailure.invalidSelection
            }
            let votes=placed.reduce(0.0) { sum,q in
                guard let hit=tree.nearest(q.p,within:options.capture), !hit.onBoundary else { return sum }
                return sum+(q.n.dot(hit.normal) < 0 ? -1 : 1)
            }
            return (SurfaceSource(tree:tree,minimumCosine:cos(options.maximumNormalAngleDegrees*Double.pi/180)),votes < 0)
        case .volume(let volume,let minimum):
            guard volume.spacingMM.isFinite, volume.spacingMM > 0, minimum.map({ $0.isFinite && $0 > 0 }) ?? true else { throw RegistrationFailure.invalidSettings }
            var edges=EdgeSource(volume:volume,minimumContrast:0)
            func contrasts(_ sign: Double) -> [Double] { placed.compactMap { edges.edge($0.p,$0.n*sign,within:options.capture)?.contrast }.sorted() }
            let outward=contrasts(1), inward=contrasts(-1), reversed=inward.reduce(0,+) > outward.reduce(0,+)
            let found=reversed ? inward : outward
            guard found.count >= 3 else { throw RegistrationFailure.insufficientOverlap }
            edges.minimumContrast=minimum ?? 0.35*found[found.count*9/10]
            return (edges,reversed)
        }
    }
}
public struct SectionSegment: Equatable, Sendable { public let a,b: LPSPoint }
public enum ScanSections {
    /// Intersection of the transformed triangle mesh with an arbitrary LPS plane.
    /// Coplanar faces are skipped (ambiguous section); segments are not stitched.
    public static func contour(mesh: Mesh, pose: RigidTransform, origin: LPSPoint, normal: LPSPoint) throws -> [SectionSegment] {
        guard mesh.isValid, pose.isValid, origin.isFinite, let n=normal.normalized else { throw RegistrationFailure.invalidMesh }
        let vertices=mesh.vertices.map { pose.applying(to:$0) }
        let eps=1e-8
        var output=[SectionSegment]()
        for t in mesh.triangles {
            let p=[vertices[t.a],vertices[t.b],vertices[t.c]], d=p.map { ($0-origin).dot(n) }
            if d.allSatisfy({abs($0)<=eps}) { continue }
            var hits=[LPSPoint]()
            for i in 0..<3 {
                let j=(i+1)%3
                if abs(d[i])<=eps { hits.append(p[i]) }
                if (d[i] > eps && d[j] < -eps) || (d[i] < -eps && d[j] > eps) {
                    hits.append(p[i]+(p[j]-p[i])*(d[i]/(d[i]-d[j])))
                }
            }
            if hits.count==2, hits[0].distance(to:hits[1])>eps { output.append(.init(a:hits[0],b:hits[1])) }
        }
        return output
    }
}
/// Reserved extension point only; facial scans are not accepted by dental registration.
public enum RegistrationScanKind: Sendable { case intraoral, facialReserved }
