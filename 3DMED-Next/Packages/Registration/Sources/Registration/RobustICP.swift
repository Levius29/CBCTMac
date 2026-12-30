import Foundation
import Core

/// Numerical parameters of the fit. None of them is a clinical tolerance.
public struct RegistrationOptions: Equatable, Sendable {
    /// Farthest admissible counterpart in the final iterations, mm.
    public var cutoffMM = 2.0
    /// Search distance of the first iterations, wider to absorb landmark error; nil = twice the cutoff.
    public var captureMM: Double?
    public var maxIterations = 100
    /// The fit has converged when no sampled point moves more than this in one step, mm.
    public var toleranceMM = 0.001
    /// Points used while iterating; the report always covers the whole selection.
    public var sampleLimit = 3000
    /// Counterparts facing another way (other side of a thin wall, neighbouring tooth) are rejected.
    public var maximumNormalAngleDegrees = 80.0
    /// Minimum fraction of the selection with a valid counterpart.
    public var minimumOverlap = 0.3
    /// Minimum residual growth, mm per mm of motion, along the least constrained rigid motion.
    /// On synthetic shapes planes, cylinders and spheres stay below 0.015, a single tooth above 0.03.
    public var minimumConstraint = 0.02
    /// Perturbed restarts used to look for a second, equally good pose. 0 disables the check.
    public var restarts = 8
    /// Two equally good poses farther apart than this make the fit ambiguous, mm.
    public var ambiguityMM = 0.25
    public init() {}
    var capture: Double { max(cutoffMM,captureMM ?? 2*cutoffMM) }
    var isValid: Bool {
        [cutoffMM,capture,toleranceMM,minimumOverlap,minimumConstraint,ambiguityMM].allSatisfy { $0.isFinite && $0 > 0 }
            && (1...500).contains(maxIterations) && (6...100_000).contains(sampleLimit) && (0...16).contains(restarts)
            && maximumNormalAngleDegrees.isFinite && (0...180).contains(maximumNormalAngleDegrees)
            && minimumOverlap <= 1 && minimumConstraint < 1
    }
}
struct SamplePoint: Sendable { let position: Vec; let normal: Vec? }

/// Robust distance minimisation: Gauss-Newton on signed distances, Tukey weights scaled by the
/// median residual, shrinking search radius. Increments are rotations about the matched centroid,
/// so no step can introduce scale or reflection.
struct RobustICP {
    let source: any CorrespondenceSource
    let options: RegistrationOptions
    struct Outcome { let pose: RigidTransform; let iterations: Int; let converged: Bool }
    /// Rigid motions ordered from the least to the most constrained.
    struct Constraint { let weakest: Double; let motionCentre, rotation, translation: Vec }

    /// `facing` is the scan's own normal in place: smoother than the reference facets it is matched to.
    private struct Pair { let p, n, facing: Vec; let r: Double }
    private func pairs(_ points: [SamplePoint],_ pose: Pose, radius: Double) -> [Pair] {
        points.compactMap { s in
            let p=pose.applying(s.position)
            let facing=s.normal.map(pose.rotating)
            return source.match(p,normal:facing,within:radius).map { .init(p:p,n:$0.direction,facing:facing ?? $0.direction,r:$0.residual) }
        }
    }
    private func system(_ pairs: [Pair], facing: Bool = false) -> (a: SymmetricMatrix,b: [Double],centre: Vec,radius: Double)? {
        let magnitude=pairs.map { abs($0.r) }.sorted()
        guard !magnitude.isEmpty else { return nil }
        let limit=max(0.01,4.685*1.4826*magnitude[magnitude.count/2])
        let weights=pairs.map { q -> Double in let u=q.r/limit; return abs(u) < 1 ? (1-u*u)*(1-u*u) : 0 }
        let total=weights.reduce(0,+)
        guard total > 0 else { return nil }
        let centre=zip(pairs,weights).reduce(Vec.zero) { $0+$1.0.p*$1.1 }/total
        let radius=(zip(pairs,weights).reduce(0) { let d=$1.0.p-centre; return $0+d.dot(d)*$1.1 }/total).squareRoot()
        guard radius > 1e-9 else { return nil }
        var a=SymmetricMatrix(6), b=[Double](repeating:0,count:6)
        for (q,w) in zip(pairs,weights) where w > 0 {
            let n=facing ? q.facing : q.n, m=(q.p-centre).cross(n)/radius, j=[m.x,m.y,m.z,n.x,n.y,n.z]
            a.add(j,weight:w)
            for k in 0..<6 { b[k] -= w*q.r*j[k] }
        }
        a.scale(1/total); for k in 0..<6 { b[k] /= total }
        return (a,b,centre,radius)
    }
    func run(_ points: [SamplePoint], from initial: RigidTransform, capture: Double) throws -> Outcome {
        var pose=initial, radius=capture
        for step in 1...options.maxIterations {
            try Task.checkCancellation()
            let matched=pairs(points,Pose(pose),radius:radius)
            guard matched.count >= 3, let s=system(matched) else { throw RegistrationFailure.insufficientOverlap }
            // Motions the surfaces do not constrain get a negligible step instead of a huge one.
            let (values,vectors)=s.a.eigen(), damping=1e-4*s.a.trace/6
            var x=[Double](repeating:0,count:6)
            for (value,v) in zip(values,vectors) {
                let k=zip(v,s.b).reduce(0) { $0+$1.0*$1.1 }/(max(0,value)+damping)
                for i in 0..<6 { x[i] += k*v[i] }
            }
            var rotation=Vec(x[0],x[1],x[2])/s.radius, translation=Vec(x[3],x[4],x[5])
            let shrink=min(1,0.2/max(rotation.length,1e-12),radius/max(translation.length,1e-12))
            // On noisy facets the pairing can flip back and forth between two sets: calm it down.
            let calm=step > 60 ? 0.25 : (step > 30 ? 0.5 : 1)
            rotation*=shrink*calm; translation*=shrink*calm
            let next=RigidTransform(rotation:rotation,about:s.centre,translation:translation).composed(with:pose)
            guard next.isValid else { throw RegistrationFailure.invalidMesh }
            let movement=Self.displacement(pose,next,points)
            pose=next
            if radius <= options.cutoffMM && movement <= options.toleranceMM { return .init(pose:pose,iterations:step,converged:true) }
            radius=max(options.cutoffMM,radius*0.8)
        }
        return .init(pose:pose,iterations:options.maxIterations,converged:false)
    }
    /// How much the residual grows, per mm, along the rigid motion the matched surfaces resist least.
    /// About 0 for a plane sliding on itself, a sphere or a cylinder turning. Measured on the scan
    /// normals: noise on the reference facets would make a featureless surface look constrained.
    func constraint(_ points: [SamplePoint],_ pose: RigidTransform) -> Constraint? {
        guard let s=system(pairs(points,Pose(pose),radius:options.cutoffMM),facing:true) else { return nil }
        let (values,vectors)=s.a.eigen(), v=vectors[0]
        return .init(weakest:max(0,values[0]).squareRoot(),motionCentre:s.centre,
                     rotation:Vec(v[0],v[1],v[2])/s.radius,translation:Vec(v[3],v[4],v[5]))
    }
    /// Mean truncated squared distance; unmatched points count as the truncation. Truncating well below
    /// the cutoff makes "most points exact, some far" beat "all points a little wrong".
    private func cost(_ points: [SamplePoint],_ pose: RigidTransform) -> Double {
        let matched=pairs(points,Pose(pose),radius:options.cutoffMM), limit=options.cutoffMM*options.cutoffMM/16
        return (matched.reduce(0) { $0+min($1.r*$1.r,limit) }+Double(points.count-matched.count)*limit)/Double(points.count)
    }
    /// Restarts from perturbed poses. Returns the best pose found and the distance from it to the
    /// farthest pose that explains the data as well: large when geometry repeats or leaves a motion free.
    func explore(_ points: [SamplePoint], around pose: RigidTransform) throws -> (best: RigidTransform,ambiguityMM: Double) {
        guard options.restarts > 0, !points.isEmpty else { return (pose,0) }
        let base=try attempt(points,from:pose) ?? pose
        let p=Pose(pose), positions=points.map { p.applying($0.position) }
        let centre=positions.reduce(.zero,+)/Double(points.count)
        let radius=max(1e-6,(positions.reduce(0) { let d=$1-centre; return $0+d.dot(d) }/Double(points.count)).squareRoot())
        let shift=min(1,options.cutoffMM/2)
        // Low-discrepancy directions: deterministic, and never aligned with the scan axes.
        func direction(_ i: Int) -> Vec {
            let z=1-2*(Double(i)+0.5)/Double(options.restarts), a=2.399963*Double(i), r=max(0,1-z*z).squareRoot()
            return Vec(r*cos(a),r*sin(a),z)
        }
        var found=[(pose:base,cost:cost(points,base))]
        for k in 0..<options.restarts {
            let start=RigidTransform(rotation:direction(k)*(shift/radius),about:centre,
                                     translation:direction((k*3+1)%options.restarts)*shift).composed(with:base)
            if let other=try attempt(points,from:start) { found.append((other,cost(points,other))) }
        }
        let best=found.min { $0.cost < $1.cost }!
        let spread=found.filter { $0.cost <= 1.1*best.cost+1e-6 }.map { Self.displacement(best.pose,$0.pose,points) }.max() ?? 0
        return (best.pose,spread)
    }
    private func attempt(_ points: [SamplePoint], from start: RigidTransform) throws -> RigidTransform? {
        do { return try run(points,from:start,capture:options.cutoffMM).pose }
        catch is RegistrationFailure { return nil }
    }
    static func displacement(_ a: RigidTransform,_ b: RigidTransform,_ points: [SamplePoint]) -> Double {
        let a=Pose(a), b=Pose(b)
        return points.reduce(0) { max($0,(a.applying($1.position)-b.applying($1.position)).length) }
    }
    /// Evenly spread subset, at most `limit`: scanners put many more vertices on curved areas.
    static func thin(_ points: [SamplePoint], to limit: Int) -> [SamplePoint] {
        guard points.count > limit else { return points }
        var lo=points[0].position, hi=lo
        for p in points { lo=pointwiseMin(lo,p.position); hi=pointwiseMax(hi,p.position) }
        var cell=max(1e-6,(hi-lo).length/(3*Double(limit).squareRoot())), kept=points
        while kept.count > limit {
            var used=Set<SIMD3<Int32>>()
            kept=points.filter { used.insert(SIMD3<Int32>(($0.position-lo)/cell,rounding:.down)).inserted }
            cell*=1.2
        }
        return kept
    }
}
