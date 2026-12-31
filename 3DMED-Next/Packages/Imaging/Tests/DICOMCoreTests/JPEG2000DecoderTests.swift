import Foundation
import Testing

@testable import DICOMCore

// I campioni di riferimento sono compressi da OpenJPEG, un'altra implementazione dello standard:
// un errore nostro nella decodifica non può compensarsi con lo stesso errore nella codifica.
//
// L'immagine è una formula, scritta uguale qui e nello script che ha prodotto i file.

@Suite("JPEG 2000")
struct JPEG2000DecoderTests {

    private static let width = 70
    private static let height = 53

    private func fixture(_ name: String) throws -> Data {
        let url = try #require(
            Bundle.module.url(forResource: "Fixtures/jpeg2000", withExtension: nil))
        return try Data(contentsOf: url.appendingPathComponent(name))
    }

    private func expected(bits: Int, signed: Bool) -> [Int] {
        let levels = 1 << bits
        return (0..<Self.height).flatMap { y in
            (0..<Self.width).map { x in
                let value = (x * x * 3 + y * y * 5 + ((x * 31) ^ (y * 17)) * (levels / 2048)) % levels
                return signed ? value - levels / 2 : value
            }
        }
    }

    private func decode(_ name: String, bits: Int, signed: Bool) throws -> [Int] {
        let descriptor = PixelDescriptor(
            columns: Self.width, rows: Self.height, bitsAllocated: 16, bitsStored: bits,
            highBit: bits - 1, isSigned: signed)
        let frame = try JPEG2000Decoder().decode(
            try fixture(name + ".j2k"), frameIndex: 0, descriptor: descriptor,
            transferSyntax: .jpeg2000Lossless)
        return frame.samples.map { Int($0) + Int(frame.interceptAdjustment) }
    }

    @Test(
        "Senza perdita, ogni campione torna identico",
        arguments: [
            ("u12", 12, false), ("u16", 16, false), ("s16", 16, true), ("s12", 12, true),
            // Livelli di qualità, riquadri, precinti, origine non nulla, ordini di progressione.
            ("layers", 12, false), ("tiles", 16, false), ("precincts", 12, false),
            ("offset", 12, false),
            // Ogni stile dei blocchi, da solo e tutti insieme.
            ("style1", 16, false), ("style2", 16, false), ("style4", 16, false),
            ("style5", 16, false), ("style8", 16, false), ("style32", 16, false),
            ("style63", 16, false),
        ])
    func losslessIsExact(_ name: String, _ bits: Int, _ signed: Bool) throws {
        #expect(try decode(name, bits: bits, signed: signed) == expected(bits: bits, signed: signed))
    }

    @Test(
        "Con perdita, il risultato è quello di OpenJPEG",
        arguments: ["lossy", "lossy-reversible"])
    func lossyMatchesReference(_ name: String) throws {
        let bytes = [UInt8](try fixture(name + ".expected"))
        let reference = stride(from: 0, to: bytes.count, by: 2).map {
            Int(bytes[$0]) | Int(bytes[$0 + 1]) << 8
        }
        let decoded = try decode(name, bits: 12, signed: false)
        let worst = zip(decoded, reference).map { abs($0 - $1) }.max() ?? .max
        #expect(decoded.count == reference.count)
        #expect(worst <= 1, "scarto massimo \(worst)")
    }

    @Test("Un file troncato fallisce, non restituisce un'immagine a metà")
    func truncatedThrows() throws {
        let data = try fixture("u12.j2k")
        let descriptor = PixelDescriptor(
            columns: Self.width, rows: Self.height, bitsAllocated: 16, bitsStored: 12, highBit: 11,
            isSigned: false)
        for count in [0, 10, 60, data.count / 2] {
            #expect(throws: PixelDecodingError.self) {
                _ = try JPEG2000Decoder().decode(
                    Data(data.prefix(count)), frameIndex: 0, descriptor: descriptor,
                    transferSyntax: .jpeg2000Lossless)
            }
        }
    }
}
