import Core
#if os(macOS)
import MetalKit
import SwiftUI

/// Native Metal surface, not a medical volume renderer yet.
public struct MetalViewport: NSViewRepresentable {
    public init() {}
    public func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.clearColor = MTLClearColor(red: 0.045, green: 0.055, blue: 0.075, alpha: 1)
        view.enableSetNeedsDisplay = true
        view.isPaused = true
        view.delegate = context.coordinator
        return view
    }
    public func updateNSView(_ nsView: MTKView, context: Context) { nsView.needsDisplay = true }
    public func makeCoordinator() -> Renderer { Renderer() }
    public final class Renderer: NSObject, MTKViewDelegate {
        public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
        public func draw(in view: MTKView) {
            guard let drawable = view.currentDrawable, let descriptor = view.currentRenderPassDescriptor,
                  let queue = view.device?.makeCommandQueue(), let buffer = queue.makeCommandBuffer(),
                  let encoder = buffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }
            encoder.endEncoding(); buffer.present(drawable); buffer.commit()
        }
    }
}
#else
public enum MetalViewportUnavailable {}
#endif
