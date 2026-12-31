import Foundation

// JPEG 2000 in Swift puro, per i fotogrammi DICOM in scala di grigi.
//
// # Perché non si usa il decoder del sistema
//
// ImageIO legge i JPEG 2000 ma li restituisce a **otto bit**, anche quando il file ne ha dodici o
// sedici: provato su immagini di valore noto, 371 diventa 255. L'immagine si vedrebbe, e ogni
// densità sarebbe sbagliata senza alcun segno. Qui si decodifica il dato intero, e i test lo
// confrontano campione per campione con quello compresso da OpenJPEG.
//
// # Che cosa copre
//
// La Parte 1 dello standard (ITU-T T.800) per una componente: 5/3 reversibile e 9/7, riquadri,
// livelli di qualità, i cinque ordini di progressione, precinti e tutti gli stili dei blocchi.
// Regioni d'interesse, cambi d'ordine e intestazioni spostate si rifiutano per nome: non si
// restituisce mai un'immagine approssimata.

public struct JPEG2000Decoder: PixelDecoder {

    public init() {}

    public func canDecode(_ transferSyntax: TransferSyntax) -> Bool {
        switch transferSyntax {
        case .jpeg2000Lossless, .jpeg2000: return true
        default: return false
        }
    }

    public func decode(
        _ data: Data, frameIndex: Int, descriptor: PixelDescriptor, transferSyntax: TransferSyntax
    ) throws -> DecodedFrame {
        guard canDecode(transferSyntax) else {
            throw PixelDecodingError.unsupportedTransferSyntax(transferSyntax)
        }
        _ = try PixelSampleNormalizer.validate(descriptor, frameIndex: frameIndex)

        var codestream = try J2KCodestream(bytes: [UInt8](data))
        let image = try codestream.decode()
        guard image.width == descriptor.columns, image.height == descriptor.rows else {
            throw PixelDecodingError.malformedCompressedData(
                "JPEG 2000 di \(image.width)×\(image.height), attesi "
                    + "\(descriptor.columns)×\(descriptor.rows)")
        }
        // Per le regole di segno e di bit vale il descrittore DICOM, come per ogni altra sintassi.
        let words = image.samples.map { UInt16(truncatingIfNeeded: $0) }
        return PixelSampleNormalizer.normalize(words, descriptor: descriptor)
    }
}

private func malformed(_ detail: String) -> PixelDecodingError {
    .malformedCompressedData("JPEG 2000: \(detail)")
}

private func ceilDiv(_ a: Int, _ b: Int) -> Int { a >= 0 ? (a + b - 1) / b : -(-a / b) }
private func ceilShift(_ a: Int, _ s: Int) -> Int { (a + (1 << s) - 1) >> s }

// MARK: - Codestream

private struct J2KCodingStyle {
    var usesSOP = false
    var usesEPH = false
    var progression = 0
    var layers = 1
    var levels = 0
    var blockWidthExponent = 6
    var blockHeightExponent = 6
    var blockStyle = 0
    var isReversible = true
    /// Esponenti dei precinti per risoluzione, 15 se non dichiarati.
    var precincts: [(x: Int, y: Int)] = []
}

private struct J2KQuantization {
    var style = 0
    var guardBits = 0
    var steps: [(exponent: Int, mantissa: Int)] = []
}

private struct J2KCodestream {
    let bytes: [UInt8]
    private var width = 0, height = 0
    private var x0 = 0, y0 = 0, x1 = 0, y1 = 0
    private var tileWidth = 0, tileHeight = 0, tileX0 = 0, tileY0 = 0
    private var precision = 0
    private var isSigned = false
    private var coding = J2KCodingStyle()
    private var quantization = J2KQuantization()

    init(bytes: [UInt8]) throws {
        // Il flusso può stare nudo o dentro un contenitore JP2: comincia comunque da SOC e SIZ.
        guard
            let start = (0..<max(bytes.count - 3, 0)).first(where: {
                bytes[$0] == 0xFF && bytes[$0 + 1] == 0x4F && bytes[$0 + 2] == 0xFF
                    && bytes[$0 + 3] == 0x51
            })
        else { throw malformed("manca l'inizio del flusso") }
        self.bytes = start == 0 ? bytes : Array(bytes[start...])
    }

    private func u8(_ at: Int) throws -> Int {
        guard at >= 0, at < bytes.count else { throw malformed("dati troncati") }
        return Int(bytes[at])
    }
    private func u16(_ at: Int) throws -> Int { try u8(at) << 8 | u8(at + 1) }
    private func u32(_ at: Int) throws -> Int { try u16(at) << 16 | u16(at + 2) }

    private struct TileData {
        var coding: J2KCodingStyle
        var quantization: J2KQuantization
        var bytes: [UInt8] = []
    }

    mutating func decode() throws -> (samples: [Int32], width: Int, height: Int) {
        var cursor = 2
        var tiles: [Int: TileData] = [:]

        scan: while true {
            // Un flusso senza EOC è fuori standard ma si trova: i dati ci sono tutti.
            if cursor + 1 >= bytes.count, !tiles.isEmpty { break }
            let marker = try u16(cursor)
            if marker == 0xFFD9 { break }
            let length = try u16(cursor + 2)
            guard length >= 2 else { throw malformed("segmento di lunghezza \(length)") }
            let body = cursor + 4
            let end = cursor + 2 + length
            switch marker {
            case 0xFF51: try readSize(body)
            case 0xFF52: try readCoding(body, end: end, into: &coding)
            case 0xFF5C: try readQuantization(body, end: end, into: &quantization)
            case 0xFF90:
                let index = try u16(body)
                let partLength = try u32(body + 2)
                let partEnd = partLength == 0 ? bytes.count : cursor + partLength
                guard partEnd > end, partEnd <= bytes.count else {
                    throw malformed("riquadro \(index) troncato")
                }
                var tile = tiles[index] ?? TileData(coding: coding, quantization: quantization)
                var inner = end
                while try u16(inner) != 0xFF93 {
                    let innerMarker = try u16(inner)
                    let innerLength = try u16(inner + 2)
                    let innerEnd = inner + 2 + innerLength
                    switch innerMarker {
                    case 0xFF52: try readCoding(inner + 4, end: innerEnd, into: &tile.coding)
                    case 0xFF5C:
                        try readQuantization(inner + 4, end: innerEnd, into: &tile.quantization)
                    default: try rejectUnsupported(innerMarker)
                    }
                    guard innerLength >= 2, innerEnd < partEnd else {
                        throw malformed("intestazione del riquadro \(index)")
                    }
                    inner = innerEnd
                }
                var dataEnd = partEnd
                if partLength == 0, dataEnd >= 2, bytes[dataEnd - 2] == 0xFF,
                    bytes[dataEnd - 1] == 0xD9
                {
                    dataEnd -= 2
                }
                tile.bytes.append(contentsOf: bytes[(inner + 2)..<max(dataEnd, inner + 2)])
                tiles[index] = tile
                cursor = partEnd
                continue scan
            default: try rejectUnsupported(marker)
            }
            cursor = end
        }

        guard width > 0, height > 0, !tiles.isEmpty else { throw malformed("nessuna immagine") }
        let across = ceilDiv(x1 - tileX0, tileWidth)
        let down = ceilDiv(y1 - tileY0, tileHeight)
        guard tiles.count == across * down else {
            throw malformed("\(tiles.count) riquadri su \(across * down)")
        }

        var output = [Int32](repeating: 0, count: width * height)
        let offset: Int32 = isSigned ? 0 : 1 << Int32(precision - 1)
        let low: Int32 = isSigned ? -(1 << Int32(precision - 1)) : 0
        let high: Int32 = low + Int32((1 << precision) - 1)
        for (index, data) in tiles {
            guard index < across * down else { throw malformed("riquadro \(index)") }
            let p = index % across
            let q = index / across
            let tile = J2KTile(
                x0: max(tileX0 + p * tileWidth, x0), y0: max(tileY0 + q * tileHeight, y0),
                x1: min(tileX0 + (p + 1) * tileWidth, x1),
                y1: min(tileY0 + (q + 1) * tileHeight, y1),
                precision: precision, coding: data.coding, quantization: data.quantization)
            let samples = try tile.decode(data.bytes)
            let tileWide = tile.x1 - tile.x0
            for y in 0..<(tile.y1 - tile.y0) {
                let target = (tile.y0 - y0 + y) * width + tile.x0 - x0
                for x in 0..<tileWide {
                    output[target + x] = min(max(samples[y * tileWide + x] + offset, low), high)
                }
            }
        }
        return (output, width, height)
    }

    private func rejectUnsupported(_ marker: Int) throws {
        switch marker {
        case 0xFF53, 0xFF5D: throw malformed("parametri per componente non gestiti")
        case 0xFF5E: throw malformed("regioni d'interesse non gestite")
        case 0xFF5F: throw malformed("cambio dell'ordine di progressione non gestito")
        case 0xFF60, 0xFF61: throw malformed("intestazioni dei pacchetti separate non gestite")
        default: break
        }
    }

    private mutating func readSize(_ at: Int) throws {
        x1 = try u32(at + 2)
        y1 = try u32(at + 6)
        x0 = try u32(at + 10)
        y0 = try u32(at + 14)
        tileWidth = try u32(at + 18)
        tileHeight = try u32(at + 22)
        tileX0 = try u32(at + 26)
        tileY0 = try u32(at + 30)
        let components = try u16(at + 34)
        guard components == 1 else { throw malformed("\(components) componenti, attesa una") }
        let depth = try u8(at + 36)
        isSigned = depth & 0x80 != 0
        precision = (depth & 0x7F) + 1
        let step = (try u8(at + 37), try u8(at + 38))
        width = x1 - x0
        height = y1 - y0
        guard step == (1, 1), precision <= 16, width > 0, height > 0, width <= 65535,
            height <= 65535, tileWidth > 0, tileHeight > 0, tileX0 <= x0, tileY0 <= y0,
            tileX0 + tileWidth > x0, tileY0 + tileHeight > y0
        else { throw malformed("dimensioni o profondità non gestite") }
    }

    private func readCoding(_ at: Int, end: Int, into style: inout J2KCodingStyle) throws {
        let flags = try u8(at)
        style.usesSOP = flags & 2 != 0
        style.usesEPH = flags & 4 != 0
        style.progression = try u8(at + 1)
        style.layers = try u16(at + 2)
        style.levels = try u8(at + 5)
        style.blockWidthExponent = (try u8(at + 6) & 15) + 2
        style.blockHeightExponent = (try u8(at + 7) & 15) + 2
        style.blockStyle = try u8(at + 8)
        style.isReversible = try u8(at + 9) == 1
        guard style.levels <= 32, style.progression <= 4, style.layers > 0,
            style.blockWidthExponent <= 10, style.blockHeightExponent <= 10,
            style.blockWidthExponent + style.blockHeightExponent <= 12
        else { throw malformed("stile di codifica non valido") }
        style.precincts = try (0...style.levels).map { level in
            guard flags & 1 != 0 else { return (15, 15) }
            let value = try u8(at + 10 + level)
            return (value & 15, value >> 4)
        }
        guard zip(style.precincts.indices, style.precincts).allSatisfy({
            $0 == 0 || ($1.x > 0 && $1.y > 0)
        }) else { throw malformed("precinti non validi") }
    }

    private func readQuantization(_ at: Int, end: Int, into q: inout J2KQuantization) throws {
        let value = try u8(at)
        q.style = value & 31
        q.guardBits = value >> 5
        q.steps = []
        var cursor = at + 1
        while cursor < end {
            if q.style == 0 {
                q.steps.append((try u8(cursor) >> 3, 0))
                cursor += 1
            } else {
                let step = try u16(cursor)
                q.steps.append((step >> 11, step & 0x7FF))
                cursor += 2
            }
        }
        guard q.style <= 2, !q.steps.isEmpty else { throw malformed("quantizzazione non valida") }
    }
}

// MARK: - Riquadro

private final class J2KBlock {
    let x: Int
    let y: Int
    let width: Int
    let height: Int
    var isIncluded = false
    var zeroPlanes = 0
    var lengthBits = 3
    /// Tratti codificati a sé: i byte e quante passate contengono.
    var segments: [(bytes: [UInt8], passes: Int, maximum: Int)] = []

    init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

private final class J2KPrecinctBand {
    let blocks: [J2KBlock]
    var inclusion: J2KTagTree
    var zeroPlanes: J2KTagTree

    init(blocks: [J2KBlock], across: Int, down: Int) {
        self.blocks = blocks
        inclusion = J2KTagTree(width: across, height: down)
        zeroPlanes = J2KTagTree(width: across, height: down)
    }
}

private struct J2KBand {
    let orientation: Int  // 0 LL, 1 HL, 2 LH, 3 HH
    let x0: Int
    let y0: Int
    let x1: Int
    let y1: Int
    let planes: Int
    let step: Float
}

private struct J2KResolution {
    let x0: Int
    let y0: Int
    let x1: Int
    let y1: Int
    let bands: [J2KBand]
    /// Precinti in ordine di riga; per ciascuno, una voce per banda.
    let precincts: [(x: Int, y: Int, bands: [J2KPrecinctBand])]
}

private struct J2KTile {
    let x0: Int
    let y0: Int
    let x1: Int
    let y1: Int
    let precision: Int
    let coding: J2KCodingStyle
    let quantization: J2KQuantization

    func decode(_ data: [UInt8]) throws -> [Int32] {
        let resolutions = try (0...coding.levels).map(makeResolution)
        try readPackets(data, resolutions: resolutions)
        return coding.isReversible
            ? try reconstruct(resolutions, as: Int32.self)
            : try reconstruct(resolutions, as: Float.self)
    }

    private func makeResolution(_ r: Int) throws -> J2KResolution {
        let shift = coding.levels - r
        let rx0 = ceilShift(x0, shift), ry0 = ceilShift(y0, shift)
        let rx1 = ceilShift(x1, shift), ry1 = ceilShift(y1, shift)

        let orientations = r == 0 ? [0] : [1, 2, 3]
        let depth = r == 0 ? coding.levels : coding.levels - r + 1
        let bands = try orientations.map { orientation -> J2KBand in
            let xo = orientation & 1
            let yo = orientation >> 1
            let half = depth > 0 ? 1 << (depth - 1) : 0
            let index = r == 0 ? 0 : 3 * (r - 1) + orientation
            var step: (exponent: Int, mantissa: Int)
            if quantization.style == 1 {
                step = quantization.steps[0]
                step.exponent -= r == 0 ? 0 : r - 1
            } else {
                guard index < quantization.steps.count else {
                    throw malformed("manca il passo di quantizzazione della banda \(index)")
                }
                step = quantization.steps[index]
            }
            let planes = quantization.guardBits + step.exponent - 1
            guard planes >= 0, planes <= 30 else { throw malformed("\(planes) piani di bit") }
            let gain = orientation == 0 ? 0 : (orientation == 3 ? 2 : 1)
            let size =
                Foundation.pow(2.0, Double(precision + gain - step.exponent))
                * (1 + Double(step.mantissa) / 2048)
            return J2KBand(
                orientation: orientation,
                x0: ceilShift(x0 - half * xo, depth), y0: ceilShift(y0 - half * yo, depth),
                x1: ceilShift(x1 - half * xo, depth), y1: ceilShift(y1 - half * yo, depth),
                planes: planes, step: Float(size))
        }

        guard rx1 > rx0, ry1 > ry0 else {
            return J2KResolution(x0: rx0, y0: ry0, x1: rx1, y1: ry1, bands: bands, precincts: [])
        }
        let ppx = coding.precincts[r].x, ppy = coding.precincts[r].y
        // Fuori dalla risoluzione minima un precinto copre metà delle colonne in ogni banda.
        let bandPPX = r == 0 ? ppx : ppx - 1
        let bandPPY = r == 0 ? ppy : ppy - 1
        let cbw = min(coding.blockWidthExponent, bandPPX)
        let cbh = min(coding.blockHeightExponent, bandPPY)

        var precincts: [(x: Int, y: Int, bands: [J2KPrecinctBand])] = []
        for py in (ry0 >> ppy)..<ceilShift(ry1, ppy) {
            for px in (rx0 >> ppx)..<ceilShift(rx1, ppx) {
                let perBand = bands.map { band -> J2KPrecinctBand in
                    let left = max(px << bandPPX, band.x0)
                    let right = min((px + 1) << bandPPX, band.x1)
                    let top = max(py << bandPPY, band.y0)
                    let bottom = min((py + 1) << bandPPY, band.y1)
                    guard right > left, bottom > top else {
                        return J2KPrecinctBand(blocks: [], across: 0, down: 0)
                    }
                    let columns = (left >> cbw)..<ceilShift(right, cbw)
                    let rows = (top >> cbh)..<ceilShift(bottom, cbh)
                    var blocks: [J2KBlock] = []
                    for row in rows {
                        for column in columns {
                            let bx = max(column << cbw, left), by = max(row << cbh, top)
                            blocks.append(
                                J2KBlock(
                                    x: bx, y: by,
                                    width: min((column + 1) << cbw, right) - bx,
                                    height: min((row + 1) << cbh, bottom) - by))
                        }
                    }
                    return J2KPrecinctBand(
                        blocks: blocks, across: columns.count, down: rows.count)
                }
                // La posizione sulla griglia di riferimento, per gli ordini che vanno per luogo.
                precincts.append(
                    (
                        x: max((px << ppx) << shift, x0), y: max((py << ppy) << shift, y0),
                        bands: perBand
                    ))
            }
        }
        return J2KResolution(x0: rx0, y0: ry0, x1: rx1, y1: ry1, bands: bands, precincts: precincts)
    }

    // MARK: Pacchetti

    private func readPackets(_ data: [UInt8], resolutions: [J2KResolution]) throws {
        var reader = J2KPacketReader(data: data, coding: coding)
        let layers = 0..<coding.layers

        switch coding.progression {
        case 0:  // livello, risoluzione, precinto
            for layer in layers {
                for resolution in resolutions {
                    for precinct in resolution.precincts {
                        try reader.read(precinct.bands, layer: layer)
                    }
                }
            }
        case 1:  // risoluzione, livello, precinto
            for resolution in resolutions {
                for layer in layers {
                    for precinct in resolution.precincts {
                        try reader.read(precinct.bands, layer: layer)
                    }
                }
            }
        case 2:  // risoluzione, luogo, livello
            for resolution in resolutions {
                for precinct in resolution.precincts {
                    for layer in layers { try reader.read(precinct.bands, layer: layer) }
                }
            }
        default:  // luogo, risoluzione, livello; con una componente 3 e 4 coincidono
            var places: [(y: Int, x: Int, r: Int, p: Int)] = []
            for (r, resolution) in resolutions.enumerated() {
                for (p, precinct) in resolution.precincts.enumerated() {
                    places.append((precinct.y, precinct.x, r, p))
                }
            }
            places.sort { $0 < $1 }
            for place in places {
                for layer in layers {
                    try reader.read(
                        resolutions[place.r].precincts[place.p].bands, layer: layer)
                }
            }
        }
    }

    // MARK: Ricostruzione

    private func reconstruct<Sample: J2KSample>(
        _ resolutions: [J2KResolution], as type: Sample.Type
    ) throws -> [Int32] {
        var image: [Sample] = []
        var coder = J2KBlockDecoder()

        for (r, resolution) in resolutions.enumerated() {
            let width = resolution.x1 - resolution.x0
            let height = resolution.y1 - resolution.y0
            var plane = [Sample](repeating: 0, count: max(width * height, 0))
            guard !plane.isEmpty else { image = []; continue }

            // Le bande si scrivono già intercalate: pari dalle basse frequenze, dispari dalle alte.
            if r > 0 {
                let previous = resolutions[r - 1]
                let wide = previous.x1 - previous.x0
                for y in previous.y0..<previous.y1 {
                    for x in previous.x0..<previous.x1 {
                        plane[(2 * y - resolution.y0) * width + 2 * x - resolution.x0] =
                            image[(y - previous.y0) * wide + x - previous.x0]
                    }
                }
            }
            for precinct in resolution.precincts {
                for (index, content) in precinct.bands.enumerated() {
                    let band = resolution.bands[index]
                    let xo = band.orientation & 1, yo = band.orientation >> 1
                    let scale = r == 0 ? 1 : 2
                    for block in content.blocks where !block.segments.isEmpty {
                        try coder.decode(
                            block, orientation: band.orientation, planes: band.planes,
                            style: coding.blockStyle)
                        for y in 0..<block.height {
                            let row =
                                ((block.y + y) * scale + yo - resolution.y0) * width
                                - resolution.x0 + xo
                            for x in 0..<block.width {
                                plane[row + (block.x + x) * scale] = Sample(
                                    halves: coder.value(x: x, y: y), step: band.step)
                            }
                        }
                    }
                }
            }
            if r > 0 {
                inverseTransform(
                    &plane, width: width, height: height, x0: resolution.x0, y0: resolution.y0)
            }
            image = plane
        }
        return image.map(\.rounded32)
    }

    private func inverseTransform<Sample: J2KSample>(
        _ plane: inout [Sample], width: Int, height: Int, x0: Int, y0: Int
    ) {
        plane.withUnsafeMutableBufferPointer { buffer in
            for y in 0..<height {
                Sample.synthesize(
                    UnsafeMutableBufferPointer(rebasing: buffer[(y * width)..<((y + 1) * width)]),
                    count: width, lanes: 1, firstIsOdd: x0 & 1 == 1)
            }
            // In verticale tutte le colonne insieme, riga per riga: percorrere la memoria una
            // colonna alla volta costa molto di più del conto.
            Sample.synthesize(buffer, count: height, lanes: width, firstIsOdd: y0 & 1 == 1)
        }
    }
}

// MARK: - Wavelet

private protocol J2KSample: ExpressibleByIntegerLiteral, Sendable {
    /// - Parameter halves: il coefficiente in mezzi, come lo produce il decoder dei blocchi.
    init(halves: Int32, step: Float)
    var rounded32: Int32 { get }
    static func synthesize(
        _ data: UnsafeMutableBufferPointer<Self>, count: Int, lanes: Int, firstIsOdd: Bool)
}

/// Applica `body(centro, prima, dopo)` a una riga ogni due, con riflessione ai bordi.
@inline(__always)
private func liftStep(
    count: Int, start: Int, _ body: (_ centre: Int, _ before: Int, _ after: Int) -> Void
) {
    var index = start
    while index < count {
        let before = index > 0 ? index - 1 : 1
        let after = index + 1 < count ? index + 1 : count - 2
        body(index, before, after)
        index += 2
    }
}

extension Int32: J2KSample {
    init(halves: Int32, step: Float) { self = halves / 2 }
    var rounded32: Int32 { self }

    static func synthesize(
        _ data: UnsafeMutableBufferPointer<Int32>, count: Int, lanes: Int, firstIsOdd: Bool
    ) {
        guard count > 1 else {
            if firstIsOdd { for lane in 0..<lanes { data[lane] /= 2 } }
            return
        }
        let even = firstIsOdd ? 1 : 0
        liftStep(count: count, start: even) { c, a, b in
            for lane in 0..<lanes {
                data[c * lanes + lane] -= (data[a * lanes + lane] + data[b * lanes + lane] + 2) >> 2
            }
        }
        liftStep(count: count, start: 1 - even) { c, a, b in
            for lane in 0..<lanes {
                data[c * lanes + lane] += (data[a * lanes + lane] + data[b * lanes + lane]) >> 1
            }
        }
    }
}

extension Float: J2KSample {
    init(halves: Int32, step: Float) { self = Float(halves) * 0.5 * step }
    var rounded32: Int32 { Int32(self.rounded()) }

    static func synthesize(
        _ data: UnsafeMutableBufferPointer<Float>, count: Int, lanes: Int, firstIsOdd: Bool
    ) {
        guard count > 1 else {
            if firstIsOdd { for lane in 0..<lanes { data[lane] *= 0.5 } }
            return
        }
        let even = firstIsOdd ? 1 : 0
        let k: Float = 1.230174104914001
        for row in 0..<count {
            let factor = row & 1 == even ? k : 1 / k
            for lane in 0..<lanes { data[row * lanes + lane] *= factor }
        }
        let steps: [(start: Int, weight: Float)] = [
            (even, 0.443506852043971), (1 - even, 0.882911075530934),
            (even, -0.052980118572961), (1 - even, -1.586134342059924),
        ]
        for step in steps {
            liftStep(count: count, start: step.start) { c, a, b in
                for lane in 0..<lanes {
                    data[c * lanes + lane] -=
                        step.weight * (data[a * lanes + lane] + data[b * lanes + lane])
                }
            }
        }
    }
}

// MARK: - Intestazioni dei pacchetti

private struct J2KTagTree {
    private struct Level {
        let width: Int
        var value: [Int]
        var isKnown: [Bool]
    }
    private var levels: [Level] = []

    init(width: Int, height: Int) {
        guard width > 0, height > 0 else { return }
        var w = width, h = height
        while true {
            levels.append(
                Level(
                    width: w, value: Array(repeating: 0, count: w * h),
                    isKnown: Array(repeating: false, count: w * h)))
            if w == 1, h == 1 { break }
            w = (w + 1) / 2
            h = (h + 1) / 2
        }
    }

    /// Legge finché il valore della foglia è noto o si sa che è almeno `threshold`.
    /// - Returns: il valore se è noto ed è sotto la soglia.
    mutating func decode(
        x: Int, y: Int, threshold: Int, bit: () throws -> Int
    ) rethrows -> Int? {
        var low = 0
        for depth in levels.indices.reversed() {
            let node = (y >> depth) * levels[depth].width + (x >> depth)
            if levels[depth].value[node] < low { levels[depth].value[node] = low }
            while !levels[depth].isKnown[node], levels[depth].value[node] < threshold {
                if try bit() == 1 {
                    levels[depth].isKnown[node] = true
                } else {
                    levels[depth].value[node] += 1
                }
            }
            low = levels[depth].value[node]
            if !levels[depth].isKnown[node] { return nil }
        }
        return low < threshold ? low : nil
    }
}

private struct J2KPacketReader {
    let data: [UInt8]
    let coding: J2KCodingStyle
    private var position = 0
    private var bitBuffer = 0
    private var bitCount = 0
    private var lastWasFF = false

    init(data: [UInt8], coding: J2KCodingStyle) {
        self.data = data
        self.coding = coding
    }

    private mutating func bit() throws -> Int {
        if bitCount == 0 {
            guard position < data.count else { throw malformed("pacchetti troncati") }
            bitBuffer = Int(data[position])
            position += 1
            // Dopo un FF il primo bit è di riempimento.
            bitCount = lastWasFF ? 7 : 8
            lastWasFF = bitBuffer == 0xFF
        }
        bitCount -= 1
        return (bitBuffer >> bitCount) & 1
    }

    private mutating func bits(_ count: Int) throws -> Int {
        var value = 0
        for _ in 0..<count { value = value << 1 | (try bit()) }
        return value
    }

    private mutating func passCount() throws -> Int {
        if try bit() == 0 { return 1 }
        if try bit() == 0 { return 2 }
        let two = try bits(2)
        if two < 3 { return 3 + two }
        let five = try bits(5)
        if five < 31 { return 6 + five }
        return 37 + (try bits(7))
    }

    /// Quante passate può contenere il prossimo tratto, secondo lo stile dei blocchi.
    private func segmentCapacity(after block: J2KBlock) -> Int {
        if coding.blockStyle & 4 != 0 { return 1 }
        if coding.blockStyle & 1 != 0 {
            guard let last = block.segments.last else { return 10 }
            return last.maximum == 2 ? 1 : 2
        }
        return .max
    }

    mutating func read(_ bands: [J2KPrecinctBand], layer: Int) throws {
        // Un flusso tagliato a un certo livello di qualità finisce prima: ciò che c'è vale.
        guard position < data.count else { return }
        if position + 6 <= data.count, data[position] == 0xFF, data[position + 1] == 0x91 {
            position += 6
        }
        bitCount = 0
        lastWasFF = false
        var pieces: [(block: J2KBlock, segment: Int, length: Int)] = []

        if try bit() == 1 {
            for band in bands where !band.blocks.isEmpty {
                let across = band.inclusion.leafWidth
                for (index, block) in band.blocks.enumerated() {
                    let x = index % across, y = index / across
                    if block.isIncluded {
                        guard try bit() == 1 else { continue }
                    } else {
                        guard
                            try band.inclusion.decode(
                                x: x, y: y, threshold: layer + 1, bit: { try bit() }) != nil
                        else { continue }
                        var threshold = 1
                        var planes: Int?
                        while planes == nil {
                            planes = try band.zeroPlanes.decode(
                                x: x, y: y, threshold: threshold, bit: { try bit() })
                            threshold += 1
                            guard threshold < 80 else { throw malformed("piani di bit") }
                        }
                        block.zeroPlanes = planes ?? 0
                        block.isIncluded = true
                    }

                    var passes = try passCount()
                    while try bit() == 1 { block.lengthBits += 1 }
                    guard block.lengthBits < 32 else { throw malformed("lunghezza dei blocchi") }
                    while passes > 0 {
                        if block.segments.last.map({ $0.passes >= $0.maximum }) ?? true {
                            block.segments.append(([], 0, segmentCapacity(after: block)))
                        }
                        let current = block.segments.count - 1
                        let taken = min(
                            passes, block.segments[current].maximum - block.segments[current].passes)
                        let extra = Int.bitWidth - 1 - taken.leadingZeroBitCount
                        let length = try bits(block.lengthBits + extra)
                        block.segments[current].passes += taken
                        pieces.append((block, current, length))
                        passes -= taken
                    }
                }
            }
        }
        // Un'intestazione che finisce con FF è seguita da un byte di riempimento.
        if lastWasFF { position += 1 }
        if position + 2 <= data.count, coding.usesEPH, data[position] == 0xFF,
            data[position + 1] == 0x92
        {
            position += 2
        }
        for piece in pieces {
            guard piece.length <= data.count - position else {
                throw malformed("pacchetti troncati")
            }
            piece.block.segments[piece.segment].bytes.append(
                contentsOf: data[position..<(position + piece.length)])
            position += piece.length
        }
    }
}

extension J2KTagTree {
    fileprivate var leafWidth: Int { levels.first?.width ?? 1 }
}

// MARK: - Decoder aritmetico

private struct MQState {
    let qe: UInt32
    let nextMPS: UInt8
    let nextLPS: UInt8
    let switches: Bool
}

private let mqStates: [MQState] = [
    (0x5601, 1, 1, 1), (0x3401, 2, 6, 0), (0x1801, 3, 9, 0), (0x0AC1, 4, 12, 0),
    (0x0521, 5, 29, 0), (0x0221, 38, 33, 0), (0x5601, 7, 6, 1), (0x5401, 8, 14, 0),
    (0x4801, 9, 14, 0), (0x3801, 10, 14, 0), (0x3001, 11, 17, 0), (0x2401, 12, 18, 0),
    (0x1C01, 13, 20, 0), (0x1601, 29, 21, 0), (0x5601, 15, 14, 1), (0x5401, 16, 14, 0),
    (0x5101, 17, 15, 0), (0x4801, 18, 16, 0), (0x3801, 19, 17, 0), (0x3401, 20, 18, 0),
    (0x3001, 21, 19, 0), (0x2801, 22, 19, 0), (0x2401, 23, 20, 0), (0x2201, 24, 21, 0),
    (0x1C01, 25, 22, 0), (0x1801, 26, 23, 0), (0x1601, 27, 24, 0), (0x1401, 28, 25, 0),
    (0x1201, 29, 26, 0), (0x1101, 30, 27, 0), (0x0AC1, 31, 28, 0), (0x09C1, 32, 29, 0),
    (0x08A1, 33, 30, 0), (0x0521, 34, 31, 0), (0x0441, 35, 32, 0), (0x02A1, 36, 33, 0),
    (0x0221, 37, 34, 0), (0x0141, 38, 35, 0), (0x0111, 39, 36, 0), (0x0085, 40, 37, 0),
    (0x0049, 41, 38, 0), (0x0025, 42, 39, 0), (0x0015, 43, 40, 0), (0x0009, 44, 41, 0),
    (0x0005, 45, 42, 0), (0x0001, 45, 43, 0), (0x5601, 46, 46, 0),
].map { MQState(qe: $0.0, nextMPS: $0.1, nextLPS: $0.2, switches: $0.3 == 1) }

// MARK: - Decoder dei blocchi

/// Decodifica un blocco alla volta riusando gli stessi vettori.
private struct J2KBlockDecoder {
    private var width = 0, height = 0, stride = 0
    /// Valore assoluto in mezzi, con cornice di uno.
    private var magnitude: [Int32] = []
    /// 1 significativo, 2 negativo, 4 visitato in questo piano, 8 già raffinato.
    private var flags: [UInt8] = []

    private var contexts = [UInt8](repeating: 0, count: 19)
    private var mps = [UInt8](repeating: 0, count: 19)
    private var bytes: [UInt8] = []
    private var position = 0
    private var a: UInt32 = 0, c: UInt32 = 0
    private var count = 0
    private var isRaw = false
    private var rawBuffer = 0, rawCount = 0

    private var orientation = 0
    private var isCausal = false

    func value(x: Int, y: Int) -> Int32 {
        let at = (y + 1) * stride + x + 1
        return flags[at] & 2 != 0 ? -magnitude[at] : magnitude[at]
    }

    mutating func decode(_ block: J2KBlock, orientation: Int, planes: Int, style: Int) throws {
        width = block.width
        height = block.height
        stride = width + 2
        self.orientation = orientation
        isCausal = style & 8 != 0
        let size = stride * (height + 2)
        magnitude = [Int32](repeating: 0, count: size)
        flags = [UInt8](repeating: 0, count: size)
        resetContexts()

        var plane = planes - block.zeroPlanes - 1
        var kind = 2  // la prima passata è sempre di pulizia
        var passIndex = 0
        for segment in block.segments {
            isRaw = style & 1 != 0 && passIndex >= 10 && kind != 2
            start(segment.bytes)
            for _ in 0..<segment.passes {
                guard plane >= 0 else { throw malformed("troppe passate in un blocco") }
                switch kind {
                case 0: significancePass(plane)
                case 1: refinementPass(plane)
                default:
                    cleanupPass(plane)
                    if style & 32 != 0 {
                        for _ in 0..<4 { _ = decodeBit(18) }
                    }
                }
                if style & 2 != 0 { resetContexts() }
                kind += 1
                passIndex += 1
                if kind == 3 {
                    kind = 0
                    plane -= 1
                    for index in flags.indices { flags[index] &= ~4 }
                }
            }
        }
    }

    private mutating func resetContexts() {
        for index in 0..<19 {
            contexts[index] = 0
            mps[index] = 0
        }
        contexts[0] = 4
        contexts[17] = 3
        contexts[18] = 46
    }

    // MARK: Bit

    private mutating func start(_ data: [UInt8]) {
        bytes = data
        bytes.append(0xFF)
        bytes.append(0xFF)
        position = 0
        if isRaw {
            rawBuffer = 0
            rawCount = 0
            return
        }
        c = UInt32(bytes[0]) << 16
        byteIn()
        c <<= 7
        count -= 7
        a = 0x8000
    }

    private mutating func byteIn() {
        if bytes[position] == 0xFF {
            let next = position + 1 < bytes.count ? bytes[position + 1] : 0xFF
            if next > 0x8F {
                c += 0xFF00
                count = 8
            } else {
                position += 1
                c += UInt32(next) << 9
                count = 7
            }
        } else {
            position += 1
            c += UInt32(bytes[position]) << 8
            count = 8
        }
    }

    private mutating func rawBit() -> Int {
        if rawCount == 0 {
            let previous = rawBuffer
            rawBuffer = position < bytes.count - 2 ? Int(bytes[position]) : 0xFF
            position += 1
            rawCount = previous == 0xFF ? 7 : 8
        }
        rawCount -= 1
        return (rawBuffer >> rawCount) & 1
    }

    private mutating func decodeBit(_ context: Int) -> Int {
        let state = mqStates[Int(contexts[context])]
        var decision = Int(mps[context])
        a -= state.qe
        if (c >> 16) < state.qe {
            // Scambio condizionato sul lato basso.
            if a < state.qe {
                contexts[context] = state.nextMPS
            } else {
                decision = 1 - decision
                if state.switches { mps[context] = 1 - mps[context] }
                contexts[context] = state.nextLPS
            }
            a = state.qe
        } else {
            c -= state.qe << 16
            if a & 0x8000 != 0 { return decision }
            if a < state.qe {
                decision = 1 - decision
                if state.switches { mps[context] = 1 - mps[context] }
                contexts[context] = state.nextLPS
            } else {
                contexts[context] = state.nextMPS
            }
        }
        repeat {
            if count == 0 { byteIn() }
            a <<= 1
            c <<= 1
            count -= 1
        } while a & 0x8000 == 0
        return decision
    }

    // MARK: Contesti

    /// I vicini significativi: orizzontali, verticali, diagonali.
    @inline(__always)
    private func neighbours(_ at: Int, masksBelow: Bool) -> (h: Int, v: Int, d: Int) {
        let above = at - stride, below = at + stride
        let h = Int(flags[at - 1] & 1) + Int(flags[at + 1] & 1)
        var v = Int(flags[above] & 1)
        var d = Int(flags[above - 1] & 1) + Int(flags[above + 1] & 1)
        if !masksBelow {
            v += Int(flags[below] & 1)
            d += Int(flags[below - 1] & 1) + Int(flags[below + 1] & 1)
        }
        return (h, v, d)
    }

    @inline(__always)
    private func zeroContext(_ n: (h: Int, v: Int, d: Int)) -> Int {
        if orientation == 3 {
            let hv = n.h + n.v
            if n.d >= 3 { return 8 }
            if n.d == 2 { return hv >= 1 ? 7 : 6 }
            if n.d == 1 { return hv >= 2 ? 5 : 3 + hv }
            return min(hv, 2)
        }
        let (h, v) = orientation == 1 ? (n.v, n.h) : (n.h, n.v)
        if h == 2 { return 8 }
        if h == 1 { return v >= 1 ? 7 : (n.d >= 1 ? 6 : 5) }
        if v > 0 { return 2 + v }
        return min(n.d, 2)
    }

    private mutating func decodeSign(_ at: Int, masksBelow: Bool) {
        if isRaw {
            if rawBit() == 1 { flags[at] |= 2 }
            return
        }
        func contribution(_ index: Int) -> Int {
            let flag = flags[index]
            return flag & 1 == 0 ? 0 : (flag & 2 != 0 ? -1 : 1)
        }
        let h = min(max(contribution(at - 1) + contribution(at + 1), -1), 1)
        let below = masksBelow ? 0 : contribution(at + stride)
        let v = min(max(contribution(at - stride) + below, -1), 1)
        let flips = h < 0 || (h == 0 && v < 0)
        let context: Int
        switch (flips ? -h : h, flips ? -v : v) {
        case (1, 1): context = 13
        case (1, 0): context = 12
        case (1, -1): context = 11
        case (0, 1): context = 10
        default: context = 9
        }
        if decodeBit(context) ^ (flips ? 1 : 0) == 1 { flags[at] |= 2 }
    }

    /// Un coefficiente diventa significativo: vale uno e mezzo del peso di questo piano.
    @inline(__always)
    private mutating func activate(_ at: Int, plane: Int, masksBelow: Bool) {
        decodeSign(at, masksBelow: masksBelow)
        flags[at] |= 1
        magnitude[at] = 3 << Int32(plane)
    }

    // MARK: Passate

    @inline(__always)
    private mutating func forEachCoefficient(
        _ body: (inout J2KBlockDecoder, _ at: Int, _ masksBelow: Bool) -> Void
    ) {
        var stripe = 0
        while stripe < height {
            let end = min(stripe + 4, height)
            for x in 0..<width {
                for y in stripe..<end {
                    body(&self, (y + 1) * stride + x + 1, isCausal && y == stripe + 3)
                }
            }
            stripe = end
        }
    }

    private mutating func significancePass(_ plane: Int) {
        forEachCoefficient { coder, at, masks in
            guard coder.flags[at] & 1 == 0 else { return }
            let n = coder.neighbours(at, masksBelow: masks)
            guard n.h + n.v + n.d > 0 else { return }
            coder.flags[at] |= 4
            let bit = coder.isRaw ? coder.rawBit() : coder.decodeBit(coder.zeroContext(n))
            if bit == 1 { coder.activate(at, plane: plane, masksBelow: masks) }
        }
    }

    private mutating func refinementPass(_ plane: Int) {
        forEachCoefficient { coder, at, masks in
            guard coder.flags[at] & 5 == 1 else { return }
            let bit: Int
            if coder.isRaw {
                bit = coder.rawBit()
            } else if coder.flags[at] & 8 != 0 {
                bit = coder.decodeBit(16)
            } else {
                let n = coder.neighbours(at, masksBelow: masks)
                bit = coder.decodeBit(n.h + n.v + n.d > 0 ? 15 : 14)
            }
            coder.flags[at] |= 8
            let half: Int32 = 1 << Int32(plane)
            coder.magnitude[at] += bit == 1 ? half : -half
        }
    }

    private mutating func cleanupPass(_ plane: Int) {
        var stripe = 0
        while stripe < height {
            let end = min(stripe + 4, height)
            for x in 0..<width {
                var y = stripe
                var firstIsKnown = false
                // Una colonna intera senza vicini significativi si salta con un bit solo.
                if end - stripe == 4 {
                    var isQuiet = true
                    for row in stripe..<end {
                        let at = (row + 1) * stride + x + 1
                        let n = neighbours(at, masksBelow: isCausal && row == stripe + 3)
                        if flags[at] & 5 != 0 || n.h + n.v + n.d > 0 {
                            isQuiet = false
                            break
                        }
                    }
                    if isQuiet {
                        if decodeBit(17) == 0 { continue }
                        let high = decodeBit(18)
                        y = stripe + (high << 1 | decodeBit(18))
                        firstIsKnown = true
                    }
                }
                while y < end {
                    let at = (y + 1) * stride + x + 1
                    let masks = isCausal && y == stripe + 3
                    if flags[at] & 5 == 0 {
                        if firstIsKnown
                            || decodeBit(zeroContext(neighbours(at, masksBelow: masks))) == 1
                        {
                            activate(at, plane: plane, masksBelow: masks)
                        }
                    }
                    firstIsKnown = false
                    y += 1
                }
            }
            stripe = end
        }
    }
}
