import Foundation
import Core

enum DesignInput {
    enum Failure: Error, LocalizedError {
        case invalid
        var errorDescription: String? { "Inserire tutti i valori numerici richiesti, in mm e coordinate esplicite." }
    }
    static func scalar(_ text:String) throws -> Double {
        guard let v=Double(text.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:",",with:".")),
              v.isFinite else{throw Failure.invalid}
        return v
    }
    static func numbers(_ text:String,count:Int) throws -> [Double] {
        let fields=text.split(whereSeparator:{$0.isWhitespace || $0==";"})
        guard fields.count==count else{throw Failure.invalid}
        return try fields.map{try scalar(String($0))}
    }
    static func point(_ text:String) throws -> LPSPoint {
        let a=try numbers(text,count:3)
        return .init(a[0],a[1],a[2])
    }
    static func points(_ text:String) throws -> [LPSPoint] {
        try text.split(whereSeparator:{$0.isNewline}).filter{!$0.trimmingCharacters(in:.whitespaces).isEmpty}
            .map{try point(String($0))}
    }
}
