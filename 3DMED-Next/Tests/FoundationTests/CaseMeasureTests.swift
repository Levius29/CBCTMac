import Foundation
import Testing
import Core

@Suite struct CaseMeasureTests {
    private let line = CaseMeasure(points: [LPSPoint(0, 0, 0), LPSPoint(3, 4, 0)])

    @Test func measuresSurviveEncodingAndUndo() throws {
        var store = try CaseStore()
        try store.edit { $0.measures = [line] }
        let read = try JSONDecoder().decode(Case.self, from: JSONEncoder().encode(store.value))
        #expect(read.measures == [line])
        store.undo()
        #expect(store.value.measures == nil)
    }

    /// I casi salvati prima delle misure devono restare leggibili.
    @Test func caseWithoutMeasuresStillDecodes() throws {
        let data = try JSONEncoder().encode(Case())
        #expect(!String(decoding: data, as: UTF8.self).contains("measures"))
        #expect(try JSONDecoder().decode(Case.self, from: data).measures == nil)
    }

    @Test func rejectsMalformedMeasure() throws {
        var store = try CaseStore()
        #expect(throws: CaseError.self) { try store.edit { $0.measures = [CaseMeasure(points: [LPSPoint(0, 0, 0)])] } }
    }
}
