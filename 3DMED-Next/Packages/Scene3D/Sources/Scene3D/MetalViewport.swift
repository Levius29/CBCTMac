import Core
#if os(macOS)
import AppKit
import MetalKit
import SwiftUI

public struct MetalViewport: NSViewRepresentable {
    public var volume:SceneVolume?
    public var volumeID:UUID?
    public var items:[SceneItem]
    public var opacity,threshold:Double
    public var clip:SceneClip?
    public var preset:ScenePreset
    public var presetRevision:Int
    @Binding public var focus:LPSPoint?
    @Binding public var selected:UUID?
    public var onError:(String)->Void
    public init(volume:SceneVolume?,volumeID:UUID?,items:[SceneItem],opacity:Double,threshold:Double,clip:SceneClip?,preset:ScenePreset,presetRevision:Int,focus:Binding<LPSPoint?>,selected:Binding<UUID?>,onError:@escaping(String)->Void) {
        self.volume=volume;self.volumeID=volumeID;self.items=items;self.opacity=opacity;self.threshold=threshold;self.clip=clip;self.preset=preset;self.presetRevision=presetRevision;_focus=focus;_selected=selected;self.onError=onError
    }
    public func makeNSView(context:Context)->InteractiveMetalView {
        let v=InteractiveMetalView(frame:.zero,device:MTLCreateSystemDefaultDevice())
        v.colorPixelFormat = .bgra8Unorm;v.framebufferOnly=false;v.isPaused=true;v.enableSetNeedsDisplay=true
        v.delegate=context.coordinator;v.coordinator=context.coordinator
        if let device=v.device {do{context.coordinator.renderer=try SceneRenderer(device:device)}catch{context.coordinator.report(error)}}
        else {context.coordinator.report(SceneFailure.unavailable)}
        return v
    }
    public func makeCoordinator()->Coordinator {Coordinator(self)}
    public func updateNSView(_ v:InteractiveMetalView,context:Context) {
        let c=context.coordinator;c.parent=self
        guard let r=c.renderer else{return}
        do {
            let changed = c.texture !== volume?.texture || c.volumeID != volumeID
            if changed {try r.setVolume(volume);c.texture=volume?.texture;c.volumeID=volumeID}
            if changed || c.items != items {try r.setItems(items);c.items=items}
            if c.revision != presetRevision {r.preset(preset);c.revision=presetRevision}
            r.opacity=Float(opacity);r.threshold=Float(threshold);r.clip=clip;r.focus=focus;r.selected=selected
            v.needsDisplay=true
        } catch {c.report(error)}
    }
    public final class Coordinator:NSObject,MTKViewDelegate {
        var parent:MetalViewport
        var renderer:SceneRenderer?
        var texture:MTLTexture?
        var volumeID:UUID?
        var items:[SceneItem]=[]
        var revision:Int = -1
        private var lastError:String?
        init(_ parent:MetalViewport){self.parent=parent}
        func report(_ e:Error){let s=e.localizedDescription;guard lastError != s else{return};lastError=s;DispatchQueue.main.async{[weak self] in self?.parent.onError(s)}}
        public func mtkView(_ view:MTKView,drawableSizeWillChange size:CGSize){view.needsDisplay=true}
        public func draw(in view:MTKView) {
            guard let r=renderer,let d=view.currentDrawable else{return}
            do {try r.render(width:d.texture.width,height:d.texture.height,drawable:d);lastError=nil}
            catch{report(error)}
        }
        func pick(_ x:Int,_ y:Int) {
            do {
                let hit=try renderer?.pick(x:x,y:y)
                parent.selected=hit?.id
                if let hit {parent.focus=hit.point}
            }catch{report(error)}
        }
    }
}
public final class InteractiveMetalView:MTKView {
    weak var coordinator:MetalViewport.Coordinator?
    private var start=NSPoint.zero
    private var dragged=false
    public override var acceptsFirstResponder:Bool {true}
    public override func mouseDown(with event:NSEvent){start=convert(event.locationInWindow,from:nil);dragged=false}
    public override func mouseDragged(with event:NSEvent){
        let p=convert(event.locationInWindow,from:nil)
        if hypot(p.x-start.x,p.y-start.y)>3 {dragged=true}
        if dragged{coordinator?.renderer?.rotate(dx:Float(event.deltaX),dy:Float(event.deltaY));needsDisplay=true}
    }
    public override func mouseUp(with event:NSEvent){
        guard !dragged,bounds.width>0,bounds.height>0 else{return}
        let p=convert(event.locationInWindow,from:nil)
        let x=Int((p.x-bounds.minX)/bounds.width*drawableSize.width)
        let y=Int((isFlipped ? p.y-bounds.minY:bounds.maxY-p.y)/bounds.height*drawableSize.height)
        coordinator?.pick(x,y);needsDisplay=true
    }
    public override func scrollWheel(with event:NSEvent){
        if let r=coordinator?.renderer{r.zoom=min(20,max(0.1,r.zoom*exp(Float(event.scrollingDeltaY)*0.015)));needsDisplay=true}
    }
    public override func magnify(with event:NSEvent){
        if let r=coordinator?.renderer{r.zoom=min(20,max(0.1,r.zoom*Float(max(0.1,1+event.magnification))));needsDisplay=true}
    }
}
#else
public enum MetalViewportUnavailable {}
#endif
