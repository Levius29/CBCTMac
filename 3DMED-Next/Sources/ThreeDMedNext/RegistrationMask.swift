import Foundation

/// Explicit, bounded mask parser for the registration UI. Empty input never
/// becomes a full-surface selection; ranges are checked before expansion.
enum RegistrationMask {
    enum Failure: Error, LocalizedError {
        case invalid
        var errorDescription: String? { "Maschera non valida: usare indici a base zero, intervalli o 'tutti'." }
    }
    static func indices(_ text:String,count:Int,allowEmpty:Bool) throws -> Set<Int> {
        guard count>=0 else{throw Failure.invalid}
        let input=text.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        if input.isEmpty { if allowEmpty{return []};throw Failure.invalid }
        if input=="tutti" { guard count>0 else{throw Failure.invalid};return Set(0..<count) }
        var result=Set<Int>()
        for term in input.split(separator:",",omittingEmptySubsequences:false) {
            let parts=term.split(separator:"-",omittingEmptySubsequences:false)
            guard (1...2).contains(parts.count),
                  let lo=Int(parts[0].trimmingCharacters(in:.whitespaces)),
                  let hi=Int(parts[parts.count-1].trimmingCharacters(in:.whitespaces)),
                  lo>=0,lo<=hi,hi<count else{throw Failure.invalid}
            result.formUnion(lo...hi)
        }
        guard !result.isEmpty || allowEmpty else{throw Failure.invalid}
        return result
    }
}
