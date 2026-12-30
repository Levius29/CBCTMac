import Foundation
import Core

/// Classic, single-frame, native little-endian DICOM. Unsupported syntax fails closed.
public enum DICOMImporter {
    public struct Result: Sendable { public let grid:VolumeGrid; public let warnings:[String]; public let monochromeInverted:Bool }
    private struct Slice {
        let series,study,frame,sop,photo:String
        let rows,cols:Int; let position,u,v:LPSPoint; let rowSpacing,colSpacing:Double
        let declaredSpacing:Double?;let samples:[Float]
    }
    /// URLs are explicitly selected local files. No directory/network discovery, no PHI in diagnostics.
    public static func load(files:[URL]) throws -> Result {
        guard files.count>=2,files.count<=8192,files.allSatisfy(\.isFileURL) else {throw ImagingError.invalid("Selezionare almeno due file DICOM locali")}
        var slices=[Slice](), sampleCount=0
        for url in files {
            let resolved=url.resolvingSymlinksInPath();let resource=try resolved.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
            guard resource.isRegularFile==true,let size=resource.fileSize,size<=128*1024*1024 else{throw ImagingError.invalid("File non regolare o troppo grande")}
            let slice=try parse(Data(contentsOf:resolved,options:.mappedIfSafe));sampleCount+=slice.samples.count
            guard sampleCount<=160_000_000 else{throw ImagingError.invalid("Volume supera il limite di memoria del prototipo")};slices.append(slice)
        }
        return try assemble(slices)
    }
    static func load(data:[Data])throws->Result {guard data.count>=2,data.count<=8192 else{throw ImagingError.invalid("Serie insufficiente")};return try assemble(data.map(parse))}
    private static func assemble(_ input:[Slice])throws->Result {
        let f=input[0];guard let u=f.u.unit,let v=f.v.unit,abs(u.dot(v))<1e-5,let n=u.cross(v).unit else{throw ImagingError.invalid("Orientamento DICOM non valido")}
        guard input.allSatisfy({$0.series==f.series && $0.study==f.study && $0.frame==f.frame}) else{throw ImagingError.mixedSeries}
        guard input.allSatisfy({s in s.rows==f.rows && s.cols==f.cols && s.photo==f.photo && abs(s.rowSpacing-f.rowSpacing)<1e-5 && abs(s.colSpacing-f.colSpacing)<1e-5 && (s.u-u).norm<1e-4 && (s.v-v).norm<1e-4}) else{throw ImagingError.invalid("Geometria, dimensioni o fotometria non uniformi")}
        var warnings=[String](), unique=[String:Slice]();for s in input {if let old=unique[s.sop] {guard old.position==s.position,old.samples==s.samples,old.declaredSpacing==s.declaredSpacing else{throw ImagingError.invalid("SOP duplicato con contenuto diverso")};warnings.append("Scartata copia identica di una sezione.")}else{unique[s.sop]=s}}
        let slices=unique.values.sorted{$0.position.dot(n)<$1.position.dot(n)};guard slices.count>=2 else{throw ImagingError.invalid("Una sola sezione distinta")}
        let origin=slices[0].position,positions=slices.map{($0.position-origin).dot(n)}
        let gaps=zip(positions.dropFirst(),positions).map{$0-$1};guard gaps.allSatisfy({$0.isFinite && $0>1e-5}) else{throw ImagingError.invalid("Posizioni duplicate o non valide")}
        let declared=slices.compactMap(\.declaredSpacing);let sortedGaps=gaps.sorted();let dz=declared.first ?? sortedGaps[sortedGaps.count/2]
        guard dz.isFinite,dz>0,declared.allSatisfy({abs($0-dz)<max(0.001,dz*0.005)}) else{throw ImagingError.invalid("Spaziatura dichiarata incoerente")}
        let tol=max(0.002,dz*0.01)
        for (i,s) in slices.enumerated() {let d=s.position-origin;guard (d-n*positions[i]).norm<tol else{throw ImagingError.invalid("Spostamento laterale delle sezioni: griglia non rigida")}}
        if gaps.contains(where:{abs($0-dz)>tol}) {let count=(positions.last!/dz).rounded()+1; if count.isFinite,count>Double(slices.count),count<Double(Int.max),gaps.allSatisfy({abs($0/dz-($0/dz).rounded())*dz<tol}) {throw ImagingError.missingSlices(expected:Int(count),found:slices.count)};throw ImagingError.invalid("Passo non uniforme o sezioni mancanti; importazione bloccata")}
        guard positions.enumerated().allSatisfy({abs($0.element-Double($0.offset)*dz)<tol}) else{throw ImagingError.invalid("Deriva cumulativa delle posizioni")}
        if declared.isEmpty {warnings.append("Passo dedotto dalle posizioni; omissioni agli estremi o regolarmente spaziate non sono rilevabili senza metadati aggiuntivi.")}
        let grid=try VolumeGrid(width:f.cols,height:f.rows,depth:slices.count,spacing:.init(f.colSpacing,f.rowSpacing,dz),origin:origin,u:u,v:v,values:slices.flatMap(\.samples))
        return .init(grid:grid,warnings:warnings,monochromeInverted:f.photo=="MONOCHROME1")
    }
    private struct Reader {
        let d:Data;var p:Int
        mutating func take(_ n:Int)throws->Data {guard n>=0,p<=d.count,n<=d.count-p else{throw ImagingError.invalid("DICOM troncato")};defer{p+=n};return d.subdata(in:p..<p+n)}
        mutating func u16()throws->Int {let a=try take(2);return Int(a[0])|Int(a[1])<<8}
        mutating func u32()throws->Int {let a=try take(4);return Int(a[0])|Int(a[1])<<8|Int(a[2])<<16|Int(a[3])<<24}
        mutating func header(explicit:Bool)throws->(Int,Int) {let g=try u16(),e=try u16(),tag=g<<16|e
            if !explicit || g==0xfffe{return(tag,try u32())}
            let vr=String(decoding:try take(2),as:UTF8.self);guard vr.count==2,vr.utf8.allSatisfy({$0>=65 && $0<=90}) else{throw ImagingError.invalid("VR DICOM non valido")}
            if ["OB","OD","OF","OL","OV","OW","SQ","SV","UC","UN","UR","UT","UV"].contains(vr) {let reserved=try u16();guard reserved==0 else{throw ImagingError.invalid("Header DICOM non valido")};return(tag,try u32())};return(tag,try u16())
        }
        mutating func skipUndefined(explicit:Bool,end:Int,depth:Int=0)throws {guard depth<32 else{throw ImagingError.invalid("Sequenza troppo annidata")};while p<d.count {let (tag,len)=try header(explicit:explicit);if tag==end {guard len==0 else{throw ImagingError.invalid("Delimitatore non valido")};return};guard tag != 0xfffee00d,tag != 0xfffee0dd else{throw ImagingError.invalid("Delimitatore inatteso")};if len==0xffffffff{try skipUndefined(explicit:explicit,end:tag==0xfffee000 ? 0xfffee00d:0xfffee0dd,depth:depth+1)}else{guard len<=d.count-p else{throw ImagingError.invalid("Sequenza troncata")};p+=len}};throw ImagingError.invalid("Sequenza senza delimitatore")}
    }
    private static func parse(_ data:Data)throws->Slice {
        guard data.count>=132,String(decoding:data[128..<132],as:UTF8.self)=="DICM" else{throw ImagingError.unsupported("Richiesto DICOM Part 10 con preambolo")}
        var r=Reader(d:data,p:132);var ts:String?
        func str(_ d:Data)->String {String(decoding:d,as:UTF8.self).trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\0")))}
        while r.p+4<=data.count,data[r.p]==2,data[r.p+1]==0 {let (tag,len)=try r.header(explicit:true);let value=try r.take(len);if tag==0x00020010{ts=str(value)}}
        guard let ts, ["1.2.840.10008.1.2","1.2.840.10008.1.2.1"].contains(ts) else{throw ImagingError.unsupported("Transfer Syntax non supportata: disponibili native Little Endian esplicita e implicita")}
        let explicit=ts.hasSuffix(".1");var tags=[Int:Data]()
        let wanted:Set<Int>=[0x00080018,0x0020000d,0x0020000e,0x00200052,0x00200032,0x00200037,0x00280030,0x00180088,0x00280010,0x00280011,0x00280002,0x00280004,0x00280008,0x00280100,0x00280101,0x00280102,0x00280103,0x00281052,0x00281053,0x7fe00010]
        while r.p<data.count {let (tag,len)=try r.header(explicit:explicit)
            if len==0xffffffff {guard tag != 0x7fe00010,!wanted.contains(tag) else{throw ImagingError.unsupported("Pixel incapsulati o geometria non supportata")};try r.skipUndefined(explicit:explicit,end:0xfffee0dd)}
            else if wanted.contains(tag){guard tags[tag]==nil else{throw ImagingError.invalid("Tag DICOM duplicato")};tags[tag]=try r.take(len)}else{guard len<=data.count-r.p else{throw ImagingError.invalid("DICOM troncato")};r.p+=len}
        }
        func s(_ t:Int)->String? {tags[t].map(str)}
        func us(_ t:Int)->Int? {guard let d=tags[t],d.count==2 else{return nil};return Int(d[0])|Int(d[1])<<8}
        func numbers(_ t:Int,_ count:Int)->[Double]? {guard let st=s(t) else{return nil};let items=st.split(separator:"\\",omittingEmptySubsequences:false);let n=items.compactMap{Double($0.trimmingCharacters(in:.whitespaces))};return items.count==count && n.count==count && n.allSatisfy(\.isFinite) ? n:nil}
        func number(_ t:Int,_ fallback:Double)throws->Double {guard tags[t] != nil else{return fallback};guard let v=numbers(t,1)?.first else{throw ImagingError.invalid("Valore numerico DICOM non valido")};return v}
        guard let series=s(0x0020000e),!series.isEmpty,let study=s(0x0020000d),!study.isEmpty,let frame=s(0x00200052),!frame.isEmpty,let sop=s(0x00080018),!sop.isEmpty,let pos=numbers(0x00200032,3),let orientation=numbers(0x00200037,6),let sp=numbers(0x00280030,2),sp.allSatisfy({$0>0}),let rows=us(0x00280010),let cols=us(0x00280011),rows>0,cols>0,rows<=8192,cols<=8192 else{throw ImagingError.invalid("Identità o geometria DICOM assente")}
        let u=LPSPoint(orientation[0],orientation[1],orientation[2]),v=LPSPoint(orientation[3],orientation[4],orientation[5]);guard abs(u.norm-1)<1e-4,abs(v.norm-1)<1e-4,abs(u.dot(v))<1e-5 else{throw ImagingError.invalid("Coseni direttori non ortonormali")}
        guard s(0x00280008)==nil || s(0x00280008)=="1",us(0x00280002)==1,let photo=s(0x00280004),["MONOCHROME1","MONOCHROME2"].contains(photo),let bits=us(0x00280100),[8,16].contains(bits),let stored=us(0x00280101),stored>0,stored<=bits,let high=us(0x00280102),high>=stored-1,high<bits,let signed=us(0x00280103),[0,1].contains(signed),let pixels=tags[0x7fe00010] else{throw ImagingError.unsupported("Richieste immagini monocromatiche native single-frame 8/16 bit")}
        let count=rows*cols,bytes=bits/8,required=count*bytes;guard pixels.count==required || (required%2==1 && pixels.count==required+1) else{throw ImagingError.invalid("Lunghezza Pixel Data non valida")}
        let slope=try number(0x00281053,1),intercept=try number(0x00281052,0);guard slope != 0 else{throw ImagingError.invalid("Rescale slope nullo")}
        let mask=(1<<stored)-1,shift=high-stored+1,signBit=1<<(stored-1);var samples=[Float]();samples.reserveCapacity(count)
        for i in 0..<count {let j=i*bytes;let raw=Int(pixels[j]) | (bytes==2 ? Int(pixels[j+1])<<8:0);var x=(raw>>shift)&mask;if signed==1 && x&signBit != 0{x-=1<<stored};let value=Float(Double(x)*slope+intercept);guard value.isFinite else{throw ImagingError.invalid("Rescale non finito")};samples.append(value)}
        let dz=tags[0x00180088] == nil ? nil : try number(0x00180088,0);if let dz, dz<=0{throw ImagingError.invalid("SpacingBetweenSlices non positivo")}
        return .init(series:series,study:study,frame:frame,sop:sop,photo:photo,rows:rows,cols:cols,position:.init(pos[0],pos[1],pos[2]),u:u,v:v,rowSpacing:sp[0],colSpacing:sp[1],declaredSpacing:dz,samples:samples)
    }
}
