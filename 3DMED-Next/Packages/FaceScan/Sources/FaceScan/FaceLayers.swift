import Foundation
import Core

public enum FaceLayer: String, CaseIterable, Sendable {
    case face, cbct, intraoral, proposedTeeth
}
/// Presentation values only; Scene3D owns depth and alpha compositing.
/// Tooth proposals supplied by the caller must already be in the active case's LPS frame.
public struct FaceLayers: Sendable {
    private var values: [FaceLayer: Double] = [.face: 1, .cbct: 0.25, .intraoral: 1, .proposedTeeth: 1]
    public init() {}
    public func opacity(_ layer: FaceLayer) -> Double { values[layer] ?? 1 }
    public mutating func setOpacity(_ value: Double, for layer: FaceLayer) throws {
        guard value.isFinite, (0...1).contains(value) else { throw FaceScanError.invalid("Opacity must be in 0...1") }
        values[layer] = value
    }
}
