import Foundation
import Core

/// I voxel di un caso salvato. Contiene solo immagine e geometria: nessun dato del paziente.
/// Formato: firma, lunghezza dell'intestazione (4 byte), intestazione JSON, campioni little-endian.
public enum VolumeArchive {
    private static let magic = Data("3DMEDVOL1\n".utf8)

    private struct Header: Codable {
        let columns, rows, slices: Int
        let spacing, origin, rowDirection, columnDirection: [Double]
        /// Int16 con scala (TAC importata) oppure Float32 (volume calcolato).
        let integer: Bool
        let slope, intercept: Double
        let inverted: Bool
        let warnings: [String]
    }

    private static let damaged = ImagingError.invalid("Il file delle immagini del caso è incompleto o danneggiato")

    public static func encode(_ result: DICOMImporter.Result) throws -> Data {
        let grid = result.grid, s = grid.storage, m = grid.matrix
        func list(_ p: LPSPoint) -> [Double] { [p.x, p.y, p.z] }
        let header = Header(columns: m.columns, rows: m.rows, slices: m.slices,
                            spacing: list(s.spacing), origin: list(s.origin),
                            rowDirection: list(s.u), columnDirection: list(s.v),
                            integer: s.raw != nil, slope: Double(s.slope), intercept: Double(s.intercept),
                            inverted: result.monochromeInverted, warnings: result.warnings)
        let json = try JSONEncoder().encode(header)
        var data = magic
        data.reserveCapacity(magic.count + 4 + json.count + m.columns * m.rows * m.slices * (s.raw != nil ? 2 : 4))
        withUnsafeBytes(of: UInt32(json.count).littleEndian) { data.append(contentsOf: $0) }
        data.append(json)
        if let raw = s.raw { raw.withUnsafeBytes { data.append(contentsOf: $0) } }
        else if let floats = s.floats { floats.withUnsafeBytes { data.append(contentsOf: $0) } }
        return data
    }

    public static func decode(_ data: Data) throws -> DICOMImporter.Result {
        var offset = data.startIndex
        func take(_ count: Int) throws -> Data {
            guard count >= 0, data.endIndex - offset >= count else { throw damaged }
            defer { offset += count }
            return data[offset..<offset + count]
        }
        guard try take(magic.count) == magic else { throw damaged }
        let length = try take(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        guard length <= 1_000_000, let h = try? JSONDecoder().decode(Header.self, from: try take(length)) else { throw damaged }
        guard h.columns > 0, h.rows > 0, h.slices > 0, h.columns <= 4096, h.rows <= 4096, h.slices <= 8192,
              h.spacing.count == 3, h.origin.count == 3, h.rowDirection.count == 3, h.columnDirection.count == 3
        else { throw damaged }
        let count = h.columns * h.rows * h.slices
        let size = h.integer ? 2 : 4
        guard count <= Int.max / size, data.endIndex - offset == count * size else { throw damaged }
        let payload = try take(count * size)
        func point(_ a: [Double]) -> LPSPoint { .init(a[0], a[1], a[2]) }
        func samples<T: Numeric>(_ type: T.Type) -> [T] {
            var out = [T](repeating: 0, count: count)
            _ = out.withUnsafeMutableBytes { payload.copyBytes(to: $0) }
            return out
        }
        let grid: VolumeGrid
        if h.integer {
            grid = try VolumeGrid(width: h.columns, height: h.rows, depth: h.slices, spacing: point(h.spacing),
                origin: point(h.origin), u: point(h.rowDirection), v: point(h.columnDirection),
                raw: samples(Int16.self), slope: h.slope, intercept: h.intercept)
        } else {
            grid = try VolumeGrid(width: h.columns, height: h.rows, depth: h.slices, spacing: point(h.spacing),
                origin: point(h.origin), u: point(h.rowDirection), v: point(h.columnDirection), values: samples(Float.self))
        }
        return DICOMImporter.Result(grid: grid, warnings: h.warnings, monochromeInverted: h.inverted)
    }
}
