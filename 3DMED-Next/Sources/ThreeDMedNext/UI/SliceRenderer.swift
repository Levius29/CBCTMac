#if os(macOS)
import SwiftUI
import CoreGraphics
import Core
import Imaging

/// Disegna una ricostruzione alla volta fuori dal thread principale: mentre lavora
/// tiene solo l'ultima richiesta, così trascinando non si accumula una coda.
@MainActor final class SliceRenderer: ObservableObject {
    @Published private(set) var image: CGImage?
    private var pending: (@Sendable () -> CGImage?)?
    private var running = false

    func submit(_ job: @escaping @Sendable () -> CGImage?) {
        pending = job
        guard !running else { return }
        running = true
        Task {
            while let next = pending {
                pending = nil
                image = await Task.detached(priority: .userInitiated) { next() }.value
            }
            running = false
        }
    }

    nonisolated static func bitmap(_ source: ReconstructedImage, center: Double, width: Double, inverted: Bool) -> CGImage? {
        guard let level = try? WindowLevel(center: center, width: max(1, width)),
              let provider = CGDataProvider(data: Data(source.grayscale(level, inverted: inverted)) as CFData) else { return nil }
        return CGImage(width: source.width, height: source.height, bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: source.width, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }
}
#endif
