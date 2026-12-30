import XCTest
import Core
@testable import Imaging

final class ImagingTests:XCTestCase {
    func phantom()throws->VolumeGrid {
        var values=[Float]();for z in 0..<7 {for y in 0..<9 {for x in 0..<13 {values.append(Float(100+10*x+3*y+z))}}}
        return try VolumeGrid(width:13,height:9,depth:7,spacing:.init(0.5,1,1.5),gridToLPS:.init(translation:.init(-3,-4,-4.5)),values:values)
    }
    func testCanonicalViewsAndDistances()throws {
        let v=try phantom();let a=try Plane(.axial,through:.zero,widthMM:6,heightMM:8);let c=try Plane(.coronal,through:.zero,widthMM:6,heightMM:9);let s=try Plane(.sagittal,through:.zero,widthMM:8,heightMM:9)
        for p in [a,c] {XCTAssertEqual(p.labels.left,"R");XCTAssertEqual(p.labels.right,"L");let l=p.point(u:0.25,v:0.5),r=p.point(u:0.75,v:0.5);XCTAssertLessThan(l.x,r.x);XCTAssertLessThan(try XCTUnwrap(v.interpolated(at:l)),try XCTUnwrap(v.interpolated(at:r)));XCTAssertEqual(try XCTUnwrap(Measurements.distanceMM(l,r)),3,accuracy:0.0001)}
        XCTAssertEqual(s.labels.left,"A");XCTAssertEqual(s.labels.right,"P");XCTAssertEqual(s.labels.top,"S");XCTAssertEqual(s.labels.bottom,"I")
        let rs=try Plane(.sagittal,through:.init(-2,0,0),widthMM:8,heightMM:9),ls=try Plane(.sagittal,through:.init(2,0,0),widthMM:8,heightMM:9)
        let ri=try Reconstruction.slice(v,plane:rs,width:5,height:5),li=try Reconstruction.slice(v,plane:ls,width:5,height:5);XCTAssertLessThan(try XCTUnwrap(ri.values[12]),try XCTUnwrap(li.values[12]))
    }
    func testOblique()throws {
        let v=try phantom(), p=try Plane(centerMM:.zero,rightAxis:.init(1,1,0),downAxis:.init(0,0,-1),widthMM:4,heightMM:6)
        XCTAssertTrue(p.labels.left.contains("R"));XCTAssertTrue(p.labels.right.contains("L"));let image=try Reconstruction.slice(v,plane:p,width:5,height:5)
        XCTAssertLessThan(try XCTUnwrap(image.values[10]),try XCTUnwrap(image.values[14]));let a=p.point(u:0.1,v:0.5),b=p.point(u:0.9,v:0.5);XCTAssertEqual(try XCTUnwrap(Measurements.distanceMM(a,b)),3.2,accuracy:0.0001)
    }
    func testArchReversal()throws {
        let v=try phantom(), points:[LPSPoint]=[.init(-2,2,0),.init(-2,-2,0),.init(2,-2,0),.init(2,2,0)]
        let a=try PreparedArch(.init(points:points)),b=try PreparedArch(.init(points:Array(points.reversed())))
        XCTAssertEqual(a.lengthMM,12,accuracy:1e-9);XCTAssertEqual(b.lengthMM,a.lengthMM)
        let p=try Reconstruction.panoramic(v,arch:a,width:12,height:5,heightMM:6),q=try Reconstruction.panoramic(v,arch:b,width:12,height:5,heightMM:6);XCTAssertEqual(p.values,q.values);XCTAssertLessThan(try XCTUnwrap(p.values[24]),try XCTUnwrap(p.values[35]))
        for t in [1.0,6.0,11.0] {let p=try a.crossSection(atMM:t,widthMM:2,heightMM:6),q=try b.crossSection(atMM:t,widthMM:2,heightMM:6);XCTAssertEqual(p.labels,q.labels);XCTAssertEqual(p.rightAxis,q.rightAxis);XCTAssertEqual(try Reconstruction.slice(v,plane:p,width:5,height:5).values,try Reconstruction.slice(v,plane:q,width:5,height:5).values);XCTAssertEqual(try XCTUnwrap(Measurements.distanceMM(p.point(u:0.25,v:0.5),p.point(u:0.75,v:0.5))),1,accuracy:1e-9)}
        XCTAssertEqual(try a.crossSection(atMM:1,widthMM:2,heightMM:6).labels.right,"R");XCTAssertEqual(try a.crossSection(atMM:11,widthMM:2,heightMM:6).labels.right,"L")
    }
    func testKnownLandmarksFromImageWithinOneVoxel()throws {
        // Two separate asymmetric markers at physical positions (-2,0,0) and (1,0,0).
        var values=Array(repeating:Float(0),count:13*9*7)
        values[(3*9+4)*13+2]=90;values[(3*9+4)*13+8]=180
        let g=try VolumeGrid(width:13,height:9,depth:7,spacing:.init(0.5,1,1.5),gridToLPS:.init(translation:.init(-3,-4,-4.5)),values:values)
        for view in [AnatomicalView.axial,.coronal] {
            let plane=try Plane(view,through:.zero,widthMM:6.5,heightMM:9)
            let image=try Reconstruction.slice(g,plane:plane,width:13,height:9)
            let left=try XCTUnwrap(image.values.indices.filter{image.values[$0]==90}.first)
            let right=try XCTUnwrap(image.values.indices.filter{image.values[$0]==180}.first)
            let a=plane.point(u:(Double(left%13)+0.5)/13,v:(Double(left/13)+0.5)/9)
            let b=plane.point(u:(Double(right%13)+0.5)/13,v:(Double(right/13)+0.5)/9)
            XCTAssertLessThan(a.x,b.x);XCTAssertEqual(try XCTUnwrap(Measurements.distanceMM(a,b)),3,accuracy:g.minimumSpacingMM)
        }
    }
    func testWindowLevel()throws {let w=try WindowLevel(center:50,width:101);XCTAssertEqual(w.gray(nil),0);XCTAssertEqual(w.gray(0),1);XCTAssertEqual(w.gray(100),255);XCTAssertThrowsError(try WindowLevel(center:0,width:0))}
    func dicom(z:Double,id:Int,series:String="1.2.3",slope:Double=2,intercept:Double=10,implicit:Bool=false,orientation:String="0\\1\\0\\-1\\0\\0",declared:Bool=true)->Data {
        func le(_ n:Int,_ count:Int)->Data {Data((0..<count).map{UInt8(truncatingIfNeeded:n>>($0*8))})}
        var d=Data(repeating:0,count:128);d.append(Data("DICM".utf8))
        func element(_ tag:Int,_ vr:String,_ value:Data,_ exp:Bool=true){d.append(le(tag>>16,2));d.append(le(tag&65535,2));if exp{d.append(Data(vr.utf8));if ["OW","OB"].contains(vr){d.append(le(0,2));d.append(le(value.count,4))}else{d.append(le(value.count,2))}}else{d.append(le(value.count,4))};d.append(value)}
        func st(_ tag:Int,_ vr:String,_ v:String,_ exp:Bool=true){var data=Data(v.utf8);if data.count%2==1{data.append(vr=="UI" ? 0:32)};element(tag,vr,data,exp)}
        st(0x00020010,"UI",implicit ? "1.2.840.10008.1.2":"1.2.840.10008.1.2.1")
        func text(_ tag:Int,_ vr:String,_ v:String){st(tag,vr,v,!implicit)};func us(_ tag:Int,_ v:Int){element(tag,"US",le(v,2),!implicit)}
        text(0x00080018,"UI","1.2.4.\(id)");text(0x0020000d,"UI","1.2.5");text(0x0020000e,"UI",series);text(0x00200052,"UI","1.2.6");text(0x00200032,"DS","4\\-3\\\(z)");text(0x00200037,"DS",orientation);text(0x00280030,"DS","2\\0.5");if declared{text(0x00180088,"DS","1.5")}
        us(0x00280010,2);us(0x00280011,3);us(0x00280002,1);text(0x00280004,"CS","MONOCHROME2");us(0x00280100,16);us(0x00280101,12);us(0x00280102,11);us(0x00280103,1);text(0x00281052,"DS",String(intercept));text(0x00281053,"DS",String(slope))
        var pixel=Data();for n in [-10,2,3,4,5,6]{pixel.append(le(n&4095,2))};element(0x7fe00010,"OW",pixel,!implicit);return d
    }
    func testDICOMOrderOrientationRescale()throws {
        let d0=dicom(z:0,id:1),d1=dicom(z:1.5,id:2,slope:3,intercept:1,implicit:true),d2=dicom(z:3,id:3)
        let r=try DICOMImporter.load(data:[d2,d0,d1]);XCTAssertEqual(r.grid.sample(at:.init(4,-3,0)),-10);XCTAssertEqual(r.grid.sample(at:.init(4,-2.5,0)),14);XCTAssertEqual(r.grid.sample(at:.init(2,-3,0)),18);XCTAssertEqual(r.grid.sample(at:.init(4,-3,1.5)),-29)
        XCTAssertEqual(try XCTUnwrap(r.grid.interpolated(at:.init(4,-3,0.75))),-19.5,accuracy:0.001)
    }
    func testSegmentationNIfTIAsymmetricRASAndSamples() throws {
        let result=try DICOMImporter.load(data:[dicom(z:0,id:1),dicom(z:1.5,id:2,slope:3,intercept:1)])
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer{try? FileManager.default.removeItem(at:dir)}
        let url=dir.appendingPathComponent("synthetic.nii.gz")
        try result.grid.writeSegmentationNIfTI(to:url)
        XCTAssertThrowsError(try result.grid.writeSegmentationNIfTI(to:url))
        let gz=try Data(contentsOf:url)
        XCTAssertEqual(Array(gz.prefix(3)),[0x1f,0x8b,8])
        // The dependency-free writer uses byte-aligned stored DEFLATE blocks.
        var position=10,payload=Data(),final=false
        while !final {
            guard position+5<=gz.count else { XCTFail("Truncated gzip");return }
            final=gz[position]==1
            XCTAssertTrue(gz[position]==0 || final)
            let n=Int(gz[position+1])|Int(gz[position+2])<<8
            let inverse=Int(gz[position+3])|Int(gz[position+4])<<8
            XCTAssertEqual(n^inverse,65535)
            position+=5
            guard position+n<=gz.count else{XCTFail("Truncated block");return}
            payload.append(gz[position..<(position+n)]);position+=n
        }
        XCTAssertEqual(position+8,gz.count)
        XCTAssertEqual(payload.count,352+12*4)
        guard payload.count==400 else{return}
        func f32(_ i:Int)->Float {
            Float(bitPattern:UInt32(payload[i])|UInt32(payload[i+1])<<8|UInt32(payload[i+2])<<16|UInt32(payload[i+3])<<24)
        }
        XCTAssertEqual(payload[40],3);XCTAssertEqual(payload[42],3)
        XCTAssertEqual(payload[44],2);XCTAssertEqual(payload[46],2)
        XCTAssertEqual(payload[70],16);XCTAssertEqual(payload[72],32);XCTAssertEqual(payload[123],2)
        XCTAssertEqual(payload[254],1);XCTAssertEqual(f32(108),352)
        let expected:[Float]=[0,2,0,-4,-0.5,0,0,3,0,0,1.5,0]
        for (i,v) in expected.enumerated(){XCTAssertEqual(f32(280+4*i),v,accuracy:1e-6)}
        XCTAssertEqual(f32(352),-10);XCTAssertEqual(f32(356),14)
        XCTAssertEqual(f32(364),18);XCTAssertEqual(f32(376),-29)
    }
    func testDICOMRejectsGapMixedTruncatedAndConflictingOrientation()throws {
        let a=dicom(z:0,id:1),b=dicom(z:3,id:3);XCTAssertThrowsError(try DICOMImporter.load(data:[a,b])){XCTAssertEqual($0 as? ImagingError,.missingSlices(expected:3,found:2))}
        XCTAssertThrowsError(try DICOMImporter.load(data:[a,dicom(z:1.5,id:2,series:"1.2.99")])){XCTAssertEqual($0 as? ImagingError,.mixedSeries)}
        XCTAssertThrowsError(try DICOMImporter.load(data:[a,Data(dicom(z:1.5,id:2).dropLast())]));XCTAssertThrowsError(try DICOMImporter.load(data:[a,dicom(z:1.5,id:2,orientation:"1\\0\\0\\0\\1\\0")]))
    }
    func testDuplicateAndUnknownSpacing()throws {let a=dicom(z:0,id:1,declared:false),b=dicom(z:1.5,id:2,declared:false);let r=try DICOMImporter.load(data:[b,a,a]);XCTAssertEqual(r.warnings.count,2);XCTAssertThrowsError(try DICOMImporter.load(data:[a,dicom(z:0,id:3),b]))}
}
