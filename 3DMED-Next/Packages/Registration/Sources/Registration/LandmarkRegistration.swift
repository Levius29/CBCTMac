import Foundation
import Core

/// Least-squares fit on corresponding landmarks, with the checks a picked set needs.
public struct LandmarkFit: Equatable, Sendable {
    public let transform: RigidTransform
    public let residualsMM: [Double]
    public let rmsMM, maxMM: Double
    /// Index of the single pair that explains most of the error, when there is a clear one.
    public let suspectPair: Int?
}
public enum LandmarkRegistration {
    /// - Parameter minimumSpread: second principal extent over the first. Below it the rotation about
    ///   the landmarks' own line is left to picking noise. Numerical parameter, not a clinical one.
    public static func fit(source: [LPSPoint], target: [LPSPoint], minimumSpread: Double = 0.1) throws -> LandmarkFit {
        let best=try PointRegistration.align(source:source,target:target)
        for (points,label) in [(source,"sorgente"),(target,"destinazione")] {
            guard spread(points) >= minimumSpread else {
                throw RegistrationError.degenerateConfiguration(detail:"i reperi \(label) sono quasi allineati: aggiungerne uno lontano dalla loro retta")
            }
        }
        // A rotation cannot reproduce a mirrored set. If the reflected source fits far better,
        // the pairs are left/right swapped or one of the two surfaces is mirrored.
        if best.rmsErrorMM > 1,
           let mirrored=try? PointRegistration.align(source:source.map { $0*(-1) },target:target),
           mirrored.rmsErrorMM < 0.3*best.rmsErrorMM { throw RegistrationFailure.mirroredCorrespondences }
        let residuals=zip(source,target).map { best.transform.applying(to:$0).distance(to:$1) }
        return .init(transform:best.transform,residualsMM:residuals,rmsMM:best.rmsErrorMM,maxMM:best.maxErrorMM,
                     suspectPair:suspect(source,target,rms:best.rmsErrorMM))
    }
    private static func suspect(_ source: [LPSPoint],_ target: [LPSPoint], rms: Double) -> Int? {
        guard source.count >= 4, rms > 0.5 else { return nil }
        let without=source.indices.compactMap { i -> (index: Int,rms: Double)? in
            var s=source, t=target; s.remove(at:i); t.remove(at:i)
            return (try? PointRegistration.align(source:s,target:t)).map { (i,$0.rmsErrorMM) }
        }.sorted { $0.rms < $1.rms }
        guard without.count >= 2, without[0].rms < 0.3*rms, without[1].rms > 2*without[0].rms else { return nil }
        return without[0].index
    }
    private static func spread(_ points: [LPSPoint]) -> Double {
        let centre=points.reduce(.zero,+)/Double(points.count)
        var scatter=SymmetricMatrix(3)
        for p in points { let d=p-centre; scatter.add([d.x,d.y,d.z],weight:1) }
        let values=scatter.eigen().values
        return values[2] > 0 ? sqrt(max(0,values[1])/values[2]) : 0
    }
}
