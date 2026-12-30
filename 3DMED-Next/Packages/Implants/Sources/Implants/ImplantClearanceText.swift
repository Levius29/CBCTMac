import Foundation
import Core

extension ImplantClearance {
    /// Una riga pronta per l'interfaccia. Il testo descrive la geometria, non esprime un giudizio clinico.
    public struct Line: Equatable, Sendable, Identifiable {
        public let category: Category
        public let text: String
        /// Contatto o sovrapposizione con qualcosa che non è osso.
        public let interference: Bool
        /// Punto della struttura più vicino all'impianto, da portare al centro delle viste.
        public let focusLPS: LPSPoint?
        public var id: Category { category }
    }
}

extension ImplantClearance.Reason {
    var text: String {
        switch self {
        case .noStructure: return "nessuna struttura nel caso"
        case .missingMesh: return "superficie assente"
        case .invalidGeometry: return "geometria non valida"
        case .openSurface: return "superficie aperta"
        case .tracedLineOnly: return "si conosce solo la linea tracciata"
        case .unverifiedEnvelope: return "involucro non corrispondente al catalogo"
        }
    }
}

extension ImplantClearance.Report {
    /// Una riga per ogni categoria, anche quando il dato manca.
    public var lines: [ImplantClearance.Line] { ImplantClearance.Category.allCases.map(line) }

    private func line(_ category: ImplantClearance.Category) -> ImplantClearance.Line {
        func joined(_ reasons: Set<ImplantClearance.Reason>) -> String { reasons.map(\.text).sorted().joined(separator: ", ") }
        switch summary(category) {
        case .noObjects:
            return .init(category: category, text: "nessun altro impianto", interference: false, focusLPS: nil)
        case .undeterminable(let reasons):
            let traced = items(category).compactMap { item -> ImplantClearance.Measurement? in
                guard case .tracedLineOnly(let m) = item.outcome else { return nil }
                return m
            }.min { $0.surfaceMM < $1.surfaceMM }
            let distance = traced.map { ", a \(millimetres($0.surfaceMM))" } ?? ""
            return .init(category: category, text: "non determinabile: " + joined(reasons) + distance,
                         interference: false, focusLPS: traced?.targetPointLPS)
        case .measured(let nearest, let unmeasured):
            guard case .measured(let m) = nearest.outcome else {
                return .init(category: category, text: "non determinabile", interference: false, focusLPS: nil)
            }
            let rest = unmeasured.isEmpty ? "" : " · altre non misurate: " + joined(unmeasured)
            return .init(category: category, text: describe(m, category) + rest,
                         interference: category != .bone && m.overlaps, focusLPS: m.targetPointLPS)
        }
    }
    private func describe(_ m: ImplantClearance.Measurement, _ category: ImplantClearance.Category) -> String {
        guard category == .bone else { return m.overlaps ? "contatto o sovrapposizione" : millimetres(m.surfaceMM) }
        if m.surfacesMeet { return "l'impianto attraversa la superficie" }
        return m.implantInsideTarget ? "impianto interno, superficie più vicina a \(millimetres(m.surfaceMM))"
            : "impianto esterno, a \(millimetres(m.surfaceMM))"
    }
    /// Troncato, non arrotondato: 1,999 mm non deve apparire come 2,00.
    private func millimetres(_ value: Double) -> String {
        String(format: "%.2f mm", ((value * 100 + 1e-6).rounded(.down)) / 100)
    }
}
