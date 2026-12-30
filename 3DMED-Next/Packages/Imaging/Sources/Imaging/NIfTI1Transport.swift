import Foundation

/// Private-to-Imaging transport for the offline segmentation worker. NIfTI-1
/// Float32, RAS scanner affine, no identifying metadata. Gzip stored blocks
/// avoid a new runtime dependency and a second whole-volume allocation.
enum NIfTI1Transport {
    enum Failure: Error, LocalizedError {
        case invalidGeometry, precision, file
        var errorDescription: String? {
            switch self {
            case .invalidGeometry: return "Geometria NIfTI non valida."
            case .precision: return "Precisione affine NIfTI-1 insufficiente."
            case .file: return "Destinazione NIfTI non valida o già esistente."
            }
        }
    }
    private static let crcTable: [UInt32] = (0..<256).map { i in
        var x=UInt32(i)
        for _ in 0..<8 { x=(x & 1)==0 ? x>>1 : (x>>1)^0xedb88320 }
        return x
    }
    private static func put<T:FixedWidthInteger>(_ x:T,at offset:Int,in data:inout Data) {
        var v=x.littleEndian
        withUnsafeBytes(of:&v) { data.replaceSubrange(offset..<(offset+$0.count),with:$0) }
    }
    private static func putFloat(_ x:Double,at offset:Int,in data:inout Data) {
        put(Float(x).bitPattern,at:offset,in:&data)
    }
    private static func header(dimensions d:[Int],spacing:[Double],rasAffine a:[Double],count:Int) throws -> Data {
        guard d.count==3,spacing.count==3,a.count==12,
              d.allSatisfy({$0>0 && $0<=Int(Int16.max)}),spacing.allSatisfy({$0.isFinite && $0>0}),
              a.allSatisfy(\.isFinite),a.map(Float.init).allSatisfy(\.isFinite),
              spacing.map(Float.init).allSatisfy({$0.isFinite && $0>0}) else {throw Failure.invalidGeometry}
        let (plane,o1)=d[0].multipliedReportingOverflow(by:d[1]);let (total,o2)=plane.multipliedReportingOverflow(by:d[2])
        guard !o1,!o2,total==count,total<=160_000_000 else{throw Failure.invalidGeometry}
        // NIfTI-1 sform is Float32. Reject loss of spatial precision at any corner.
        for x in [0,d[0]-1] { for y in [0,d[1]-1] { for z in [0,d[2]-1] {
            let q=[Double(x),Double(y),Double(z),1.0]
            for row in 0..<3 {
                var error=0.0
                for col in 0..<4 {let v=a[row*4+col];error+=(Double(Float(v))-v)*q[col]}
                guard abs(error)<=0.001 else {throw Failure.precision}
            }
        }}}
        var h=Data(repeating:0,count:352)
        put(Int32(348),at:0,in:&h)
        put(Int16(3),at:40,in:&h)
        for i in 0..<7 {put(Int16(i<3 ? d[i]:1),at:42+2*i,in:&h)}
        put(Int16(16),at:70,in:&h) // Float32
        put(Int16(32),at:72,in:&h)
        putFloat(1,at:76,in:&h)
        for i in 0..<3 {putFloat(spacing[i],at:80+4*i,in:&h)}
        putFloat(352,at:108,in:&h);putFloat(1,at:112,in:&h)
        h[123]=2 // millimetres
        put(Int16(1),at:254,in:&h) // scanner anatomical sform, qform absent
        for i in 0..<12 {putFloat(a[i],at:280+4*i,in:&h)}
        h.replaceSubrange(344..<348,with:[0x6e,0x2b,0x31,0]) // n+1\0
        return h
    }
    static func write(dimensions:[Int],spacing:[Double],rasAffine:[Double],values:[Float],to url:URL) throws {
        let header=try header(dimensions:dimensions,spacing:spacing,rasAffine:rasAffine,count:values.count)
        guard url.isFileURL,url.lastPathComponent.hasSuffix(".nii.gz"),values.allSatisfy(\.isFinite) else {throw Failure.file}
        let fm=FileManager.default
        guard !fm.fileExists(atPath:url.path) else{throw Failure.file}
        let temporary=url.deletingLastPathComponent().appendingPathComponent(".nifti-"+UUID().uuidString)
        guard fm.createFile(atPath:temporary.path,contents:nil,attributes:[.posixPermissions:0o600]) else{throw Failure.file}
        defer {try? fm.removeItem(at:temporary)}
        let handle=try FileHandle(forWritingTo:temporary)
        defer {try? handle.close()}
        try handle.write(contentsOf:Data([0x1f,0x8b,8,0,0,0,0,0,0,255]))
        var crc=UInt32.max,size:UInt32=0
        func block(_ data:Data) throws {
            guard data.count<=65535 else{throw Failure.file}
            let n=UInt16(data.count),inverse = ~n
            var prefix=Data([0,0,0,0,0]) // BFINAL=0, stored block
            put(n,at:1,in:&prefix);put(inverse,at:3,in:&prefix)
            try handle.write(contentsOf:prefix);try handle.write(contentsOf:data)
            for b in data {crc=(crc>>8)^crcTable[Int((crc^UInt32(b)) & 255)]}
            size &+= UInt32(data.count)
        }
        try block(header)
        let chunk=16_383
        for start in stride(from:0,to:values.count,by:chunk) {
            try Task.checkCancellation()
            let bits=values[start..<min(start+chunk,values.count)].map{$0.bitPattern.littleEndian}
            try block(bits.withUnsafeBytes{Data($0)})
        }
        try handle.write(contentsOf:Data([1,0,0,255,255])) // final empty stored block
        var footer=Data(repeating:0,count:8)
        put(~crc,at:0,in:&footer);put(size,at:4,in:&footer)
        try handle.write(contentsOf:footer);try handle.close()
        try Task.checkCancellation()
        // moveItem refuses an existing destination; a partial file is never published.
        try fm.moveItem(at:temporary,to:url)
    }
}
