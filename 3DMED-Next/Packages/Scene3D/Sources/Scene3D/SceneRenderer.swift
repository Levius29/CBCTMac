#if os(macOS)
import Foundation
import Core
import Metal
import MetalKit
import ImageIO
import QuartzCore
import simd

public enum SceneFailure: Error, LocalizedError {
    case unavailable, invalidGeometry, gpu
    public var errorDescription: String? {
        switch self {
        case .unavailable: return "Metal non disponibile o memoria GPU insufficiente."
        case .invalidGeometry: return "Geometria di visualizzazione non valida."
        case .gpu: return "Rendering Metal non riuscito."
        }
    }
}

/// Display-only transport. Imaging owns the texture layout and clinical samples.
/// The four points are physical LPS corners of the texture extent.
public struct SceneVolume {
    public let texture: MTLTexture
    public let corner, xCorner, yCorner, zCorner: LPSPoint
    public let minimumSpacingMM: Double
    public init(texture: MTLTexture, corner: LPSPoint, xCorner: LPSPoint, yCorner: LPSPoint, zCorner: LPSPoint, minimumSpacingMM: Double) {
        self.texture=texture; self.corner=corner; self.xCorner=xCorner; self.yCorner=yCorner; self.zCorner=zCorner; self.minimumSpacingMM=minimumSpacingMM
    }
}
/// Per-corner OBJ UVs, ordered like the flattened triangle list. Materials are
/// renderer-owned display data; no dependency on FaceScan or Core schema changes.
public struct SceneTextureMaterial: Equatable {
    public let diffuseImage: Data
    public let uv: [SIMD2<Double>]
    public init(diffuseImage: Data, uv: [SIMD2<Double>]) { self.diffuseImage=diffuseImage;self.uv=uv }
}
public struct SceneItem: Equatable {
    public let geometry: Object3D
    public let color: SIMD4<Float>
    public let material: SceneTextureMaterial?
    public init(_ geometry: Object3D, color: SIMD4<Float>, material: SceneTextureMaterial? = nil) {
        self.geometry=geometry; self.color=color;self.material=material
    }
    public static func items(in c: Case) -> [Self] {
        let titanium=SIMD4<Float>(0.74,0.75,0.78,1), ivory=SIMD4<Float>(0.93,0.88,0.74,1), stale=SIMD4<Float>(1,0.35,0.12,1)
        let violet=SIMD4<Float>(0.72,0.42,1,1)
        var result:[Self]=[]
        result += c.implants.map{Self($0.geometry,color:titanium)}
        result += c.teeth.map{Self($0.geometry,color:ivory)}
        result += c.muas.map{Self($0.geometry,color:$0.state == .current ? titanium:stale)}
        result += c.bars.map{Self($0.geometry,color:$0.state == .current ? titanium:stale)}
        result += c.guides.map{Self($0.geometry,color:$0.state == .current ? SIMD4<Float>(0.92,0.93,0.9,1):stale)}
        result += c.scans.map{Self($0.geometry,color:ivory)}
        result += c.segmentedStructures.map{Self($0.geometry,color:$0.label == .nerve ? violet:ivory)}
        result += c.nerves.map{Self($0.geometry,color:violet)}
        return result
    }
}
public enum ScenePreset: String, CaseIterable {
    case anterior="Anteriore", posterior="Posteriore", left="Sinistra", right="Destra", superior="Superiore", inferior="Inferiore"
}
public struct SceneHit {
    public let id: UUID?
    public let point: LPSPoint
}
public struct SceneClip: Equatable {
    public var point, normal: LPSPoint
    public init(point:LPSPoint,normal:LPSPoint) { self.point=point; self.normal=normal }
}
private func d(_ p:LPSPoint)->SIMD3<Double> { .init(p.x,p.y,p.z) }
private func f(_ p:SIMD3<Double>)->SIMD3<Float> { .init(Float(p.x),Float(p.y),Float(p.z)) }
private func xyz(_ p:SIMD4<Float>)->SIMD3<Float> { .init(p.x,p.y,p.z) }
private func h(_ p:SIMD3<Float>,_ w:Float=1)->SIMD4<Float> { .init(p.x,p.y,p.z,w) }

/// Render state only: never mutates CaseStore or clinical coordinates.
public final class SceneRenderer {
    public let device: MTLDevice
    private let queue: MTLCommandQueue
    private let meshes, composite: MTLRenderPipelineState
    private let depth: MTLDepthStencilState
    private var volume: SceneVolume?
    private var origin=SIMD3<Double>.zero
    private var radius:Float=50, volumeRadius:Float=50, stepMM:Float=0.25
    private var worldToTex=matrix_identity_float4x4
    private var forward=SIMD3<Float>(0,1,0), up=SIMD3<Float>(0,0,1)
    private struct Vertex { var position: SIMD4<Float>; var uv: SIMD2<Float> }
    private var buffers:[(MTLBuffer,Int,UInt32,SIMD4<Float>,MTLTexture)]=[]
    private var needsPeeling=false
    // Bounded depth peeling: nearest eight surface fragments per pixel.
    private static let peelCount=8
    private lazy var whiteTexture: MTLTexture? = {
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:1,height:1,mipmapped:false)
        d.storageMode=device.hasUnifiedMemory ? .shared:.managed; d.usage = .shaderRead
        guard let texture=device.makeTexture(descriptor:d) else{return nil}
        var pixel:UInt32=0xffffffff
        texture.replace(region:MTLRegionMake2D(0,0,1,1),mipmapLevel:0,withBytes:&pixel,bytesPerRow:4)
        return texture
    }()
    private var ids:[UUID]=[]
    private var targets: Targets?
    private var lastInverse=matrix_identity_float4x4
    private var valid=false
    public var opacity:Float=1
    public var threshold:Float=0.65 // normalized display values, never HU
    public var zoom:Float=1
    public var clip:SceneClip?
    public var focus:LPSPoint?
    public var selected:UUID?
    public private(set) var gpuMilliseconds:Double=0

    private struct Uniforms {
        var worldToClip,clipToWorld,worldToTex:simd_float4x4
        var clipPlane,params,cursor:SIMD4<Float>
        var peelInfo:SIMD4<UInt32>
    }
    private struct Material { var color:SIMD4<Float>; var id,selected,peel:UInt32 }
    private struct Targets {
        let color,meshDepth,meshID,z,output,pickID,pickDepth:MTLTexture
        let colors,depths,objectIDs:MTLTexture
        let previousDepth:MTLTexture
    }
    public init(device:MTLDevice) throws {
        self.device=device
        guard let q=device.makeCommandQueue() else {throw SceneFailure.unavailable};queue=q
        let lib=try device.makeLibrary(source:Self.shader,options:nil)
        let m=MTLRenderPipelineDescriptor()
        m.vertexFunction=lib.makeFunction(name:"meshV");m.fragmentFunction=lib.makeFunction(name:"meshF")
        m.colorAttachments[0].pixelFormat = .rgba16Float;m.colorAttachments[1].pixelFormat = .r32Float
        m.colorAttachments[2].pixelFormat = .r32Uint;m.depthAttachmentPixelFormat = .depth32Float
        meshes=try device.makeRenderPipelineState(descriptor:m)
        let c=MTLRenderPipelineDescriptor()
        c.vertexFunction=lib.makeFunction(name:"screenV");c.fragmentFunction=lib.makeFunction(name:"volumeF")
        c.colorAttachments[0].pixelFormat = .bgra8Unorm;c.colorAttachments[1].pixelFormat = .r32Uint
        c.colorAttachments[2].pixelFormat = .r32Float
        composite=try device.makeRenderPipelineState(descriptor:c)
        let dd=MTLDepthStencilDescriptor();dd.depthCompareFunction = .less;dd.isDepthWriteEnabled=true
        guard let ds=device.makeDepthStencilState(descriptor:dd) else{throw SceneFailure.unavailable};depth=ds
    }
    public func setVolume(_ v:SceneVolume?) throws {
        valid=false
        guard let v else {volume=nil;origin = .zero;radius=50;volumeRadius=50;worldToTex=matrix_identity_float4x4;return}
        let a=d(v.corner),x=d(v.xCorner)-a,y=d(v.yCorner)-a,z=d(v.zCorner)-a
        guard v.texture.device.registryID==device.registryID,v.texture.textureType == .type3D,
              v.texture.pixelFormat == .r16Float,
              [v.corner,v.xCorner,v.yCorner,v.zCorner].allSatisfy(\.isFinite),
              v.minimumSpacingMM.isFinite,v.minimumSpacingMM>0,
              simd_length(x)>0,simd_length(y)>0,simd_length(z)>0 else{throw SceneFailure.invalidGeometry}
        let basis=simd_double3x3(columns:(x,y,z))
        guard abs(simd_determinant(basis))>1e-10 else{throw SceneFailure.invalidGeometry}
        let inv=simd_inverse(basis)
        origin=a+(x+y+z)*0.5
        worldToTex=simd_float4x4(columns:(h(f(inv.columns.0),0),h(f(inv.columns.1),0),h(f(inv.columns.2),0),h(f(inv*(origin-a)))))
        // Metà della diagonale più lunga: la sfera che contiene il volume. Con la semisomma dei lati il 3D appariva piccolo.
        let diagonals:[SIMD3<Double>]=[x+y+z,x+y-z,x-y+z,y+z-x]
        volumeRadius=Float(diagonals.map{simd_length($0)}.max() ?? 0)*0.5;radius=volumeRadius
        stepMM=Float(v.minimumSpacingMM*0.5);volume=v
    }
    public func setItems(_ items:[SceneItem]) throws {
        valid=false
        if volume==nil {
            let p=items.flatMap{ item in (item.geometry.mesh?.vertices ?? []).map{d(item.geometry.transform.applying(to:$0))} }
            if let first=p.first {
                var lo=first,hi=first
                for v in p {lo=simd_min(lo,v);hi=simd_max(hi,v)}
                origin=(lo+hi)*0.5;radius=max(1,Float(simd_length(hi-lo))*0.5)
            }
        }
        var result:[(MTLBuffer,Int,UInt32,SIMD4<Float>,MTLTexture)]=[], newIDs:[UUID]=[]
        var texturedPoses:[UUID:RigidTransform]=[:]
        let loader=MTKTextureLoader(device:device)
        guard let white=whiteTexture else{throw SceneFailure.unavailable}
        for item in items {
            let g=item.geometry
            guard let mesh=g.mesh,!mesh.triangles.isEmpty else{continue}
            guard mesh.isValid,g.transform.isValid,newIDs.count<Int(UInt32.max)-1,
                  item.color.x.isFinite,item.color.y.isFinite,item.color.z.isFinite,item.color.w.isFinite,
                  (0...1).contains(item.color.w) else{throw SceneFailure.invalidGeometry}
            if item.color.w==0 {continue}
            let verts=mesh.vertices.map{h(f(d(g.transform.applying(to:$0))-origin))}
            let positions=mesh.triangles.flatMap{[verts[$0.a],verts[$0.b],verts[$0.c]]}
            var data:[Vertex]=[]
            var texture=white
            if let material=item.material {
                guard material.uv.count==positions.count,
                      material.uv.allSatisfy({ Float($0.x).isFinite && Float($0.y).isFinite }),
                      let image=CGImageSourceCreateWithData(material.diffuseImage as CFData,nil),
                      let props=CGImageSourceCopyPropertiesAtIndex(image,0,nil) as? [CFString:Any],
                      let w=props[kCGImagePropertyPixelWidth] as? Int,let ht=props[kCGImagePropertyPixelHeight] as? Int,
                      w>0,ht>0,w<=64_000_000/ht,
                      let cg=CGImageSourceCreateImageAtIndex(image,0,nil) else{throw SceneFailure.invalidGeometry}
                texture=try loader.newTexture(cgImage:cg,options:[.SRGB:false,.origin:MTKTextureLoader.Origin.topLeft])
                data=zip(positions,material.uv).map{Vertex(position:$0.0,uv:.init(Float($0.1.x),1-Float($0.1.y)))}
            } else {
                data=positions.map{Vertex(position:$0,uv:.zero)}
            }
            guard let b=data.withUnsafeBytes({device.makeBuffer(bytes:$0.baseAddress!,length:$0.count,options:.storageModeShared)}) else{throw SceneFailure.unavailable}
            let index:Int
            if let i=newIDs.firstIndex(of:g.id) {
                guard item.material != nil,texturedPoses[g.id]==g.transform else{throw SceneFailure.invalidGeometry}
                index=i
            } else {
                index=newIDs.count;newIDs.append(g.id)
                if item.material != nil{texturedPoses[g.id]=g.transform}
            }
            result.append((b,data.count,UInt32(index+1),item.color,texture))
        }
        if volume != nil {
            radius=volumeRadius
            for item in items { for p in item.geometry.mesh?.vertices ?? [] {
                radius=max(radius,Float(simd_length(d(item.geometry.transform.applying(to:p))-origin)))
            }}
        }
        buffers=result;ids=newIDs;needsPeeling=items.contains { $0.color.w>0 && ($0.color.w<1 || $0.material != nil) }
    }
    public func preset(_ p:ScenePreset) {
        switch p {
        case .anterior: forward = .init(0,1,0);up = .init(0,0,1)
        case .posterior: forward = .init(0,-1,0);up = .init(0,0,1)
        case .left: forward = .init(-1,0,0);up = .init(0,0,1)
        case .right: forward = .init(1,0,0);up = .init(0,0,1)
        case .superior: forward = .init(0,0,-1);up = .init(0,-1,0)
        case .inferior: forward = .init(0,0,1);up = .init(0,-1,0)
        }
    }
    public func rotate(dx:Float,dy:Float) {
        let q=simd_quatf(angle:-dx*0.008,axis:up)
        let r=simd_normalize(simd_cross(forward,up))
        let p=simd_quatf(angle:-dy*0.008,axis:r)
        forward=simd_normalize(p.act(q.act(forward)));up=simd_normalize(p.act(q.act(up)))
    }
    private func uniforms(_ w:Int,_ height:Int,_ peels:Int)->Uniforms {
        let r=simd_normalize(simd_cross(forward,up)),u=simd_cross(r,forward)
        let aspect=Float(w)/Float(height),sy=radius*1.05/max(0.1,min(20,zoom))*max(1,1/aspect),sx=sy*aspect
        let zs=1/(4*radius),v=forward*zs
        let m=simd_float4x4(columns:(.init(r.x/sx,u.x/sy,v.x,0),.init(r.y/sx,u.y/sy,v.y,0),.init(r.z/sx,u.z/sy,v.z,0),.init(0,0,0.5,1)))
        var plane=SIMD4<Float>.zero
        if let clip,clip.point.isFinite,clip.normal.isFinite,simd_length(d(clip.normal))>1e-12 {
            let n=f(simd_normalize(d(clip.normal)));plane=h(n,-simd_dot(n,f(d(clip.point)-origin)))
        }
        var cursor=SIMD4<Float>.zero
        if let focus,focus.isFinite {cursor=m*h(f(d(focus)-origin))}
        return Uniforms(worldToClip:m,clipToWorld:simd_inverse(m),worldToTex:worldToTex,clipPlane:plane,
                        params:.init(max(0,min(1,opacity)),threshold,stepMM,volume == nil ? 0:1),cursor:cursor,peelInfo:.init(UInt32(peels),0,0,0))
    }
    private func allocate(_ w:Int,_ h:Int,_ peels:Int)throws->Targets {
        func tex(_ format:MTLPixelFormat,_ usage:MTLTextureUsage)throws->MTLTexture {
            let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:w,height:h,mipmapped:false)
            d.storageMode = .private;d.usage=usage
            guard let t=device.makeTexture(descriptor:d) else{throw SceneFailure.unavailable};return t
        }
        let both:MTLTextureUsage=[.renderTarget,.shaderRead]
        func array(_ format:MTLPixelFormat)throws->MTLTexture {
            let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:w,height:h,mipmapped:false)
            d.textureType = .type2DArray;d.arrayLength=peels;d.storageMode = .private;d.usage = .shaderRead
            guard let t=device.makeTexture(descriptor:d) else{throw SceneFailure.unavailable};return t
        }
        return try Targets(color:tex(.rgba16Float,both),meshDepth:tex(.r32Float,both),meshID:tex(.r32Uint,both),z:tex(.depth32Float,.renderTarget),output:tex(.bgra8Unorm,.renderTarget),pickID:tex(.r32Uint,.renderTarget),pickDepth:tex(.r32Float,.renderTarget),colors:array(.rgba16Float),depths:array(.r32Float),objectIDs:array(.r32Uint),previousDepth:tex(.r32Float,.shaderRead))
    }
    private lazy var emptyTexture:MTLTexture? = {
        let d=MTLTextureDescriptor();d.textureType = .type3D;d.pixelFormat = .r16Float;d.width=1;d.height=1;d.depth=1
        d.storageMode=device.hasUnifiedMemory ? .shared:.managed;d.usage = .shaderRead
        guard let t=device.makeTexture(descriptor:d) else{return nil}
        var zero:UInt16=0;t.replace(region:MTLRegionMake3D(0,0,0,1,1,1),mipmapLevel:0,slice:0,withBytes:&zero,bytesPerRow:2,bytesPerImage:2);return t
    }()
    /// Synchronous reference implementation. GPU timings exclude texture upload and readback.
    @discardableResult public func render(width:Int,height:Int,drawable:CAMetalDrawable?=nil)throws->MTLTexture {
        valid=false
        guard width>0,height>0,width<=4096,height<=4096 else{throw SceneFailure.invalidGeometry}
        let peels=needsPeeling ? Self.peelCount:1
        if targets?.output.width != width || targets?.output.height != height || targets?.colors.arrayLength != peels {targets=try allocate(width,height,peels)}
        guard let t=targets,let cb=queue.makeCommandBuffer(),let tex=volume?.texture ?? emptyTexture else{throw SceneFailure.unavailable}
        var u=uniforms(width,height,peels)
        for peel in 0..<peels {
        let p=MTLRenderPassDescriptor()
        for (i,tex) in [t.color,t.meshDepth,t.meshID].enumerated() {
            let a=p.colorAttachments[i]!;a.texture=tex;a.loadAction = .clear;a.storeAction = .store;a.clearColor=MTLClearColorMake(i==1 ? 1:0,0,0,0)
        }
        p.depthAttachment.texture=t.z;p.depthAttachment.loadAction = .clear;p.depthAttachment.storeAction = .dontCare;p.depthAttachment.clearDepth=1
        guard let e=cb.makeRenderCommandEncoder(descriptor:p) else{throw SceneFailure.gpu}
        e.setRenderPipelineState(meshes);e.setDepthStencilState(depth)
        e.setVertexBytes(&u,length:MemoryLayout<Uniforms>.stride,index:1);e.setFragmentBytes(&u,length:MemoryLayout<Uniforms>.stride,index:1)
        let sel=selected.flatMap{ids.firstIndex(of:$0)}.map{UInt32($0+1)} ?? 0
        e.setFragmentTexture(t.previousDepth,index:1)
        for (b,n,id,c,texture) in buffers {
            var material=Material(color:c,id:id,selected:sel,peel:UInt32(peel))
            e.setVertexBuffer(b,offset:0,index:0);e.setFragmentBytes(&material,length:MemoryLayout<Material>.stride,index:0)
            e.setFragmentTexture(texture,index:0)
            e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:n)
        };e.endEncoding()
        guard let copy=cb.makeBlitCommandEncoder() else{throw SceneFailure.gpu}
        let o=MTLOrigin(x:0,y:0,z:0), size=MTLSize(width:width,height:height,depth:1)
        for (src,dst) in [(t.color,t.colors),(t.meshDepth,t.depths),(t.meshID,t.objectIDs)] {
            copy.copy(from:src,sourceSlice:0,sourceLevel:0,sourceOrigin:o,sourceSize:size,
                      to:dst,destinationSlice:peel,destinationLevel:0,destinationOrigin:o)
        }
        copy.copy(from:t.meshDepth,sourceSlice:0,sourceLevel:0,sourceOrigin:o,sourceSize:size,
                  to:t.previousDepth,destinationSlice:0,destinationLevel:0,destinationOrigin:o)
        copy.endEncoding()
        }
        let p2=MTLRenderPassDescriptor()
        for (i,tex) in [t.output,t.pickID,t.pickDepth].enumerated(){let a=p2.colorAttachments[i]!;a.texture=tex;a.loadAction = .dontCare;a.storeAction = .store}
        guard let e2=cb.makeRenderCommandEncoder(descriptor:p2) else{throw SceneFailure.gpu}
        e2.setRenderPipelineState(composite);e2.setFragmentBytes(&u,length:MemoryLayout<Uniforms>.stride,index:0)
        for (i,tex) in [tex,t.colors,t.depths,t.objectIDs].enumerated(){e2.setFragmentTexture(tex,index:i)}
        e2.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3);e2.endEncoding()
        if let drawable {
            guard drawable.texture.width==width,drawable.texture.height==height,let b=cb.makeBlitCommandEncoder() else{throw SceneFailure.gpu}
            b.copy(from:t.output,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(x:0,y:0,z:0),sourceSize:MTLSize(width:width,height:height,depth:1),to:drawable.texture,destinationSlice:0,destinationLevel:0,destinationOrigin:MTLOrigin(x:0,y:0,z:0))
            b.endEncoding();cb.present(drawable)
        }
        cb.commit();cb.waitUntilCompleted()
        guard cb.status == .completed else{throw cb.error ?? SceneFailure.gpu}
        gpuMilliseconds=(cb.gpuEndTime-cb.gpuStartTime)*1000;lastInverse=u.clipToWorld;valid=true
        return t.output
    }
    private func read(_ tex:MTLTexture,_ x:Int,_ y:Int)throws->UInt32 {
        guard let b=device.makeBuffer(length:256,options:.storageModeShared),let cb=queue.makeCommandBuffer(),let e=cb.makeBlitCommandEncoder() else{throw SceneFailure.unavailable}
        e.copy(from:tex,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(x:x,y:y,z:0),sourceSize:MTLSize(width:1,height:1,depth:1),to:b,destinationOffset:0,destinationBytesPerRow:256,destinationBytesPerImage:256)
        e.endEncoding();cb.commit();cb.waitUntilCompleted();guard cb.status == .completed else{throw SceneFailure.gpu}
        return b.contents().load(as:UInt32.self)
    }
    public func pixelBGRA(x:Int,y:Int)throws->UInt32? {
        guard valid,let t=targets,x>=0,y>=0,x<t.output.width,y<t.output.height else{return nil}
        return try read(t.output,x,y)
    }
    public func pick(x:Int,y:Int)throws->SceneHit? {
        guard valid,let t=targets,x>=0,y>=0,x<t.output.width,y<t.output.height else{return nil}
        let z=Float(bitPattern:try read(t.pickDepth,x,y))
        guard z.isFinite,z>=0,z<1 else{return nil}
        let id=try read(t.pickID,x,y)
        let p=xyz(lastInverse*SIMD4<Float>((Float(x)+0.5)/Float(t.output.width)*2-1,1-(Float(y)+0.5)/Float(t.output.height)*2,z,1))
        let a=origin+SIMD3<Double>(Double(p.x),Double(p.y),Double(p.z))
        return SceneHit(id:id>0 && Int(id)<=ids.count ? ids[Int(id)-1]:nil,point:.init(a.x,a.y,a.z))
    }
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct U { float4x4 worldToClip,clipToWorld,worldToTex; float4 plane,params,cursor; uint4 peelInfo; };
    struct Mat { float4 color; uint id,selected,peel; };
    struct Vertex { float4 p; float2 uv; };
    struct MV { float4 pos [[position]]; float3 p; float2 uv; };
    vertex MV meshV(uint i [[vertex_id]],constant Vertex* v [[buffer(0)]],constant U& u [[buffer(1)]]) {
        return {u.worldToClip*v[i].p,v[i].p.xyz,v[i].uv};
    }
    struct MO { float4 color [[color(0)]]; float depth [[color(1)]]; uint id [[color(2)]]; };
    fragment MO meshF(MV v [[stage_in]],constant Mat& m [[buffer(0)]],constant U& u [[buffer(1)]],
                      texture2d<float,access::sample> diffuse [[texture(0)]],
                      texture2d<float,access::read> previous [[texture(1)]]) {
        if(dot(u.plane,float4(v.p,1))<0) discard_fragment();
        if(m.peel>0 && v.pos.z<=previous.read(uint2(v.pos.xy)).r+1e-7) discard_fragment();
        constexpr sampler texSampler(coord::normalized,address::clamp_to_edge,filter::linear);
        float4 texel=diffuse.sample(texSampler,v.uv);
        float alpha=m.color.a*texel.a;
        if(alpha<=0.001) discard_fragment();
        float3 n=cross(dfdx(v.p),dfdy(v.p)); float3 direction=(u.clipToWorld*float4(0,0,1,0)).xyz;
        float shade=length(n)>1e-9 ? .45+.55*abs(dot(normalize(n),normalize(direction))):1.;
        float3 base=m.color.rgb*texel.rgb;
        float3 c=m.id==m.selected ? mix(base,float3(1,.8,.05),.8):base;
        return {float4(c*shade,alpha),v.pos.z,m.id};
    }
    struct SV {float4 pos [[position]];float2 ndc;};
    vertex SV screenV(uint i [[vertex_id]]) {
        float2 p=i==0?float2(-1,-1):i==1?float2(3,-1):float2(-1,3);
        return {float4(p,0,1),p};
    }
    struct O {float4 color [[color(0)]];uint id [[color(1)]];float depth [[color(2)]];};
    fragment O volumeF(SV v [[stage_in]],constant U& u [[buffer(0)]],
        texture3d<float,access::sample> vol [[texture(0)]],texture2d_array<float,access::read> color [[texture(1)]],
        texture2d_array<float,access::read> meshDepth [[texture(2)]],texture2d_array<uint,access::read> meshID [[texture(3)]]) {
        constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear);
        uint2 pixel=uint2(v.pos.xy);
        float3 a=(u.clipToWorld*float4(v.ndc,0,1)).xyz,b=(u.clipToWorld*float4(v.ndc,1,1)).xyz;
        float3 ta=(u.worldToTex*float4(a,1)).xyz,tb=(u.worldToTex*float4(b,1)).xyz,d=tb-ta;
        float lo=0,hi=1;
        for(int i=0;i<3;i++) {
            if(abs(d[i])<1e-10){if(ta[i]<0||ta[i]>1)hi=-1;}
            else{float k=-ta[i]/d[i],j=(1-ta[i])/d[i];lo=max(lo,min(k,j));hi=min(hi,max(k,j));}
        }
        float pa=dot(u.plane,float4(a,1)),pd=dot(u.plane,float4(b-a,0));
        if(abs(pd)<1e-10){if(pa<0)hi=-1;}
        else if(pd>0)lo=max(lo,-pa/pd);else hi=min(hi,-pa/pd);
        float trans=1,first=1;uint picked=0;float3 rgb=0;
        float rayMM=length(b-a),step=max(u.params.z/rayMM,1e-7);
        float cursor=lo;
        // Interleave each surface with the volume interval preceding it.
        for(uint layer=0;layer<=u.peelInfo.x && trans>.005;layer++) {
            uint id=layer<u.peelInfo.x?meshID.read(pixel,layer).r:0;
            float mz=id!=0?meshDepth.read(pixel,layer).r:1;
            float end=min(hi,mz);
            if(u.params.w>0 && u.params.x>0 && end>cursor) {
                for(float t=cursor;t<end;) {
                    float dt=min(step,end-t),k=t+dt*.5;
                    float3 tc=ta+d*k;
                    if(vol.sample(s,tc).r>=u.params.y) {
                        if(first==1){first=k;picked=0;}
                        float alpha=u.params.x>=1 ? 1:1-pow(1-u.params.x,dt*rayMM/10.);
                        float3 h=1./float3(vol.get_width(),vol.get_height(),vol.get_depth());
                        float3 g=float3(vol.sample(s,tc+float3(h.x,0,0)).r-vol.sample(s,tc-float3(h.x,0,0)).r,
                                        vol.sample(s,tc+float3(0,h.y,0)).r-vol.sample(s,tc-float3(0,h.y,0)).r,
                                        vol.sample(s,tc+float3(0,0,h.z)).r-vol.sample(s,tc-float3(0,0,h.z)).r)/(2*h);
                        float3 n=(transpose(u.worldToTex)*float4(g,0)).xyz;
                        float shade=length(n)>1e-6?.55+.45*abs(dot(normalize(n),normalize(b-a))):.85;
                        rgb+=trans*alpha*float3(.88,.81,.70)*shade;trans*=1-alpha;
                        if(trans<.005){trans=0;break;}
                    }
                    t+=dt;
                }
            }
            cursor=max(cursor,mz);
            if(id==0 || trans<=.005)break;
            float4 c=color.read(pixel,layer);
            if(picked==0 && trans>.05){first=mz;picked=id;}
            rgb+=trans*c.a*c.rgb;trans*=1-c.a;
        }
        float3 result=rgb+trans*float3(.045,.055,.075);
        // A shared LPS cursor is an explicit overlay, not an implant.
        if(u.cursor.w>0) {
            float2 delta=abs(v.ndc-u.cursor.xy)*float2(color.get_width(),color.get_height())*.5;
            if((delta.x<1 && delta.y<10)||(delta.y<1 && delta.x<10))result=float3(0.2,1,0.3);
        }
        return {float4(result,1),picked,first};
    }
    """
}
#endif
