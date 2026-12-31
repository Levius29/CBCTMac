import Foundation

// Assemblaggio del volume da una serie scansionata.
//
// È l'anello che collega il parser alla geometria: prende una `ScannedSeries`, ordina le slice
// con `SliceSorter`, decodifica i pixel e produce un `Volume` pronto per il rendering e le
// misure.
//
// Tre trappole vivono qui, e nessuna delle tre si manifesta come un errore visibile:
//
//  1. La compensazione dell'intercetta per i dati senza segno a 16 bit. Se si dimentica, tutte
//     le densità risultano spostate di una costante e l'immagine resta identica.
//  2. Il rescale che varia fra slice. È raro ma capita, e ignorarlo produrrebbe un volume con
//     scale diverse cucite insieme: si riporta tutto su una sola.
//  3. L'ordine dei campioni, che deve corrispondere a quello che `Volume` si aspetta.

// MARK: - Avanzamento

/// Stato del caricamento, per la barra di avanzamento.
public struct VolumeLoadProgress: Hashable, Sendable {
    public let completedSlices: Int
    public let totalSlices: Int

    public var fraction: Double {
        guard totalSlices > 0 else { return 0 }
        return Double(completedSlices) / Double(totalSlices)
    }
}

// MARK: - Esito

public struct VolumeLoadResult: Sendable {
    public let volume: Volume
    /// Anomalie geometriche riscontrate: spaziatura non uniforme, duplicati, slice singola.
    public let geometryIssues: [VolumeGeometryIssue]
    /// Avvisi non geometrici, in italiano e pronti per la UI.
    public let warnings: [String]
    /// Immagini della serie che non si sono lette e sono state riempite per interpolazione.
    public let unreadableSlices: Int

    public init(volume: Volume, geometryIssues: [VolumeGeometryIssue], warnings: [String],
                unreadableSlices: Int = 0) {
        self.unreadableSlices = unreadableSlices
        self.volume = volume
        self.geometryIssues = geometryIssues
        self.warnings = warnings
    }
}

// MARK: - Errori

public enum VolumeBuildError: Error, Hashable, Sendable {
    case noInstances
    case missingGeometry(sopInstanceUID: String)
    case missingImageDimensions
    case missingPixelSpacing
    case missingPixelData(sopInstanceUID: String)
    case unsupportedCompression(TransferSyntax)
    case sliceDecodingFailed(sopInstanceUID: String, reason: String)
    case inconsistentSliceSize(expected: Int, found: Int, sopInstanceUID: String)

    public var localizedDescription: String {
        switch self {
        case .noInstances:
            return "La serie non contiene immagini."
        case .missingGeometry(let uid):
            return "L'immagine \(uid) non ha posizione o orientamento: "
                + "senza, non è collocabile nel volume."
        case .missingImageDimensions:
            return "La serie non dichiara righe e colonne."
        case .missingPixelSpacing:
            return "La serie non dichiara la spaziatura dei pixel: "
                + "le misure sarebbero prive di significato."
        case .missingPixelData(let uid):
            return "L'immagine \(uid) non contiene dati pixel."
        case .unsupportedCompression(let syntax):
            return "Immagini compresse con \(syntax.displayName): nessun decoder disponibile."
        case .sliceDecodingFailed(let uid, let reason):
            return "Decodifica fallita per l'immagine \(uid): \(reason)"
        case .inconsistentSliceSize(let expected, let found, let uid):
            return "L'immagine \(uid) ha \(found) campioni invece dei \(expected) attesi: "
                + "le immagini della serie non hanno tutte le stesse dimensioni."
        }
    }
}

// MARK: - Costruttore

public enum VolumeBuilder {

    /// Costruisce un volume da una serie scansionata.
    ///
    /// - Parameters:
    ///   - series: la serie, con le istanze in ordine qualunque. L'ordinamento avviene qui,
    ///     tramite `SliceSorter`, e mai per `InstanceNumber`.
    ///   - decoder: decodificatore dei pixel. Il predefinito gestisce sintassi native, RLE e
    ///     JPEG Lossless.
    ///   - progress: chiamato dopo ogni slice; utile per una barra di avanzamento.
    public static func build(
        series: ScannedSeries,
        decoder: any PixelDecoder = CompositePixelDecoder(),
        progress: (@Sendable (VolumeLoadProgress) -> Void)? = nil
    ) throws -> VolumeLoadResult {

        guard !series.instances.isEmpty else { throw VolumeBuildError.noInstances }

        var warnings: [String] = []

        // 1. Le fette che stanno insieme. Una serie può contenere anche uno scout o un'anteprima:
        //    si tiene il gruppo più numeroso con le stesse dimensioni, la stessa spaziatura e lo
        //    stesso orientamento, e si dice quante immagini restano fuori.
        let group = try SliceGroup.largest(in: series)
        if group.excludedCount > 0 {
            warnings.append(
                "Lasciate fuori \(group.excludedCount) immagini della serie con dimensioni, "
                    + "spaziatura o orientamento diversi: di solito sono scout o anteprime.")
        }
        if group.positionsWereDeduced {
            warnings.append(
                "Il file non scrive la posizione di ogni fetta: sono dedotte dalla prima "
                    + "posizione e dalla spaziatura. Controllare sulle viste sagittale e "
                    + "coronale che l'esame non sia capovolto.")
        }
        let columns = group.key.columns
        let rows = group.key.rows
        let slices = group.slices

        // 2. Ordinamento per proiezione sulla normale, mai per InstanceNumber.
        let sorted = try SliceSorter.sort(
            slices: slices.enumerated().map { index, slice in
                SliceDescriptor(
                    positionMM: slice.positionMM, orientation: group.orientation,
                    sourceIndex: index)
            },
            columnCount: columns,
            rowCount: rows,
            pixelSpacingMM: (row: group.spacing.rowMM, column: group.spacing.columnMM),
            fallbackSliceSpacingMM: series.sliceThicknessMM ?? 1.0)

        let geometry = sorted.geometry
        let pixelsPerSlice = columns * rows
        let totalSlices = sorted.order.count

        // 3. Allocazione. Su una CBCT tipica sono centinaia di megabyte: una sola volta,
        //    riempita per slice.
        var samples = [Int16](repeating: 0, count: pixelsPerSlice * geometry.sliceCount)

        // 4. Decodifica, su tutti i processori. Ogni file si legge **una volta sola**, anche
        //    quando contiene tutte le fette: un multiframe da mezzo gigabyte riletto per ciascuno
        //    dei suoi cinquecento fotogrammi non finirebbe più. I file da una fetta si dividono
        //    fra i processori; di un multiframe si dividono i fotogrammi.
        var framesByInstance: [Int: [(slot: Int, frame: Int)]] = [:]
        var instanceOrder: [Int] = []
        for (position, sourceIndex) in sorted.order.enumerated() {
            let slice = slices[sourceIndex]
            if framesByInstance[slice.instance] == nil { instanceOrder.append(slice.instance) }
            framesByInstance[slice.instance, default: []].append(
                (slot: sorted.slots[position], frame: slice.frame))
        }

        let decoded = ConcurrentSlots<SliceOutcome>(count: geometry.sliceCount)
        let counter = LockedCounter()
        samples.withUnsafeMutableBufferPointer { buffer in
            let destination = SliceDestination(base: buffer.baseAddress!, stride: pixelsPerSlice)

            @Sendable func load(
                _ instance: ScannedInstance, _ frames: [(slot: Int, frame: Int)]
            ) {
                let source: SliceSource
                do {
                    source = try SliceSource(
                        instance: instance, series: series, columns: columns, rows: rows,
                        decoder: decoder)
                } catch {
                    for item in frames {
                        decoded[item.slot] = .failed(buildError(error, instance: instance))
                        counter.increment {
                            progress?(.init(completedSlices: $0, totalSlices: totalSlices))
                        }
                    }
                    return
                }
                DispatchQueue.concurrentPerform(iterations: frames.count) { index in
                    let item = frames[index]
                    do {
                        decoded[item.slot] = .decoded(
                            try source.decode(frame: item.frame, into: destination, slot: item.slot))
                    } catch {
                        decoded[item.slot] = .failed(
                            buildError(error, instance: instance, frame: item.frame))
                    }
                    counter.increment {
                        progress?(.init(completedSlices: $0, totalSlices: totalSlices))
                    }
                }
            }

            let singles = instanceOrder.filter { framesByInstance[$0]?.count == 1 }
            let multiples = instanceOrder.filter { (framesByInstance[$0]?.count ?? 0) > 1 }
            let singleFrames = singles.map { framesByInstance[$0] ?? [] }
            DispatchQueue.concurrentPerform(iterations: singles.count) { index in
                load(series.instances[singles[index]], singleFrames[index])
            }
            for index in multiples { load(series.instances[index], framesByInstance[index] ?? []) }
        }

        // 5. Una fetta illeggibile su cinquecento non deve costare l'esame: il suo posto si
        //    tratta come quello di una fetta mancante, e lo si dice. Se sono molte il problema è
        //    un altro — un formato non gestito, un disco che cede — e si riporta l'errore.
        var infos: [Int: DecodedSlice] = [:]
        var failures: [VolumeBuildError] = []
        for (slot, outcome) in decoded.all.enumerated() {
            switch outcome {
            case .decoded(let info): infos[slot] = info
            case .failed(let error): failures.append(error)
            case nil: break
            }
        }
        if let first = failures.first {
            guard !infos.isEmpty, failures.count <= max(totalSlices / 20, 1), totalSlices >= 8 else {
                throw first
            }
            warnings.append(
                "\(failures.count) immagini della serie non si leggono; al loro posto c'è un vuoto "
                    + "o un'interpolazione. La prima: \(first.localizedDescription)")
        }
        guard let reference = infos.min(by: { $0.key < $1.key })?.value else {
            throw VolumeBuildError.noInstances
        }

        // 6. I pixel di riempimento, quelli fuori dal campo circolare: valgono spesso migliaia di
        //    livelli sotto l'aria e trascinano con sé la finestra automatica.
        if let padding = reference.paddingSample,
            infos.values.allSatisfy({ $0.paddingSample == padding })
        {
            neutralisePadding(padding, in: &samples)
        }

        // 7. Rescale. L'intercetta comprende già la traslazione dei dati senza segno a 16 bit:
        //    `densità = v·slope + intercetta` con `v = s + 32768`, da cui
        //    `intercetta += 32768 · slope`. Dimenticarla sposta l'intera scala di una costante
        //    lasciando l'immagine identica.
        //
        //    Se varia fra le fette si riportano tutte sulla stessa scala. Prima si usava quello
        //    della prima per tutte, con un avviso: due scale cucite insieme, e nessun segno sulla
        //    fetta sbagliata.
        var scale = reference.scale
        if infos.values.contains(where: { !$0.scale.matches(scale) }) {
            scale = unifyScales(
                infos.mapValues(\.scale), in: &samples, pixelsPerSlice: pixelsPerSlice)
            warnings.append(
                "Le immagini della serie dichiarano scale di densità diverse: sono state riportate "
                    + "tutte alla stessa.")
        }

        // 8. I posti vuoti, in fondo: si interpola fra valori già sulla stessa scala.
        fillMissingSlots(
            present: Set(infos.keys), sliceCount: geometry.sliceCount,
            in: &samples, pixelsPerSlice: pixelsPerSlice)

        let volume = try Volume(
            geometry: geometry,
            samples: samples,
            rescaleSlope: scale.slope,
            rescaleIntercept: scale.intercept,
            densityUnit: reference.densityUnit)

        return VolumeLoadResult(
            volume: volume,
            geometryIssues: sorted.issues,
            warnings: warnings,
            unreadableSlices: failures.count)
    }

    // MARK: Errori

    @Sendable private static func buildError(
        _ error: Error, instance: ScannedInstance, frame: Int? = nil
    ) -> VolumeBuildError {
        if let error = error as? VolumeBuildError { return error }
        let reason =
            (error as? PixelDecodingError)?.localizedDescription
            ?? (error as? DICOMParsingError)?.localizedDescription
            ?? String(describing: error)
        return .sliceDecodingFailed(
            sopInstanceUID: instance.sopInstanceUID,
            reason: frame.map { instance.frameCount > 1
                ? "fotogramma \($0 + 1) di \(instance.frameCount): \(reason)" : reason } ?? reason)
    }

    // MARK: Riempimento, scala, vuoti

    /// Porta i pixel di riempimento al valore più basso dell'immagine vera.
    ///
    /// Solo se il riempimento sta **fuori** dall'intervallo degli altri: alcuni apparecchi
    /// dichiarano un valore che è anche un dato, e quello non si tocca.
    static func neutralisePadding(_ padding: Int16, in samples: inout [Int16]) {
        samples.withUnsafeMutableBufferPointer { buffer in
            var low = Int16.max
            var high = Int16.min
            var found = false
            for value in buffer {
                if value == padding { found = true; continue }
                if value < low { low = value }
                if value > high { high = value }
            }
            guard found, low <= high, padding < low || padding > high else { return }
            for index in buffer.indices where buffer[index] == padding { buffer[index] = low }
        }
    }

    /// Riporta ogni fetta su una scala comune, e la restituisce.
    ///
    /// Il passo è il più fine fra quelli dichiarati, purché l'intervallo di densità entri nei
    /// 65535 livelli disponibili; altrimenti si allarga quanto basta.
    static func unifyScales(
        _ scales: [Int: DensityScale], in samples: inout [Int16], pixelsPerSlice: Int
    ) -> DensityScale {
        samples.withUnsafeMutableBufferPointer { buffer in
            var low = Double.infinity
            var high = -Double.infinity
            for (slot, scale) in scales {
                let slice = buffer[(slot * pixelsPerSlice)..<((slot + 1) * pixelsPerSlice)]
                guard let a = slice.min(), let b = slice.max() else { continue }
                let ends = [scale.density(a), scale.density(b)]
                low = min(low, ends[0], ends[1])
                high = max(high, ends[0], ends[1])
            }
            let finest = scales.values.map { abs($0.slope) }.min() ?? 1
            let slope = max(finest, (high - low) / 65534)
            let common = DensityScale(slope: slope, intercept: low + 32767 * slope)
            for (slot, scale) in scales {
                for index in (slot * pixelsPerSlice)..<((slot + 1) * pixelsPerSlice) {
                    let density = scale.density(buffer[index])
                    buffer[index] = Int16(
                        clamping: Int(((density - common.intercept) / slope).rounded()))
                }
            }
            return common
        }
    }

    /// Oltre questa lunghezza un vuoto non si interpola: sarebbe anatomia inventata.
    static let maximumInterpolatedSlices = 3

    /// Riempie i posti senza immagine: interpolati quelli brevi, neri quelli lunghi.
    static func fillMissingSlots(
        present: Set<Int>, sliceCount: Int, in samples: inout [Int16], pixelsPerSlice: Int
    ) {
        guard present.count < sliceCount, let darkest = samples.min() else { return }
        samples.withUnsafeMutableBufferPointer { buffer in
            var slot = 0
            while slot < sliceCount {
                guard !present.contains(slot) else { slot += 1; continue }
                var end = slot
                while end < sliceCount, !present.contains(end) { end += 1 }
                let interpolates =
                    slot > 0 && end < sliceCount && end - slot <= maximumInterpolatedSlices
                for missing in slot..<end {
                    let base = missing * pixelsPerSlice
                    let t = Double(missing - slot + 1) / Double(end - slot + 1)
                    for pixel in 0..<pixelsPerSlice {
                        guard interpolates else { buffer[base + pixel] = darkest; continue }
                        let a = Double(buffer[(slot - 1) * pixelsPerSlice + pixel])
                        let b = Double(buffer[end * pixelsPerSlice + pixel])
                        buffer[base + pixel] = Int16(clamping: Int((a + (b - a) * t).rounded()))
                    }
                }
                slot = end
            }
        }
    }

    // MARK: Descrittore

    static func pixelDescriptor(
        from dataset: DICOMDataset, columns: Int, rows: Int
    ) -> PixelDescriptor {
        let bitsAllocated = dataset.int(DICOMTags.bitsAllocated) ?? 16
        let bitsStored = dataset.int(DICOMTags.bitsStored) ?? bitsAllocated
        return PixelDescriptor(
            columns: dataset.int(DICOMTags.columns) ?? columns,
            rows: dataset.int(DICOMTags.rows) ?? rows,
            bitsAllocated: bitsAllocated,
            bitsStored: bitsStored,
            highBit: dataset.int(DICOMTags.highBit) ?? (bitsStored - 1),
            isSigned: (dataset.int(DICOMTags.pixelRepresentation) ?? 0) == 1,
            samplesPerPixel: dataset.int(DICOMTags.samplesPerPixel) ?? 1,
            frameCount: dataset.int(DICOMTags.numberOfFrames) ?? 1)
    }

    // MARK: Unità di densità

    /// Decide se i valori vanno etichettati come GV o come HU dichiarati.
    ///
    /// Applica il Contratto 4: su CBCT si scrive **GV**. Una CBCT si dichiara quasi sempre con
    /// `Modality = CT`, quindi la modalità da sola non distingue nulla.
    ///
    /// - Important: `RescaleType = HU` **non basta**, e questo era un difetto vero. La versione
    ///   precedente restituiva `.declaredHounsfield` alla prima riga, appena letto quel tag, e
    ///   così ogni altro controllo — marchio dell'apparecchio, intercetta — non veniva mai
    ///   raggiunto. Molte CBCT scrivono `HU` senza produrre unità Hounsfield, e su uno studio
    ///   reale l'applicazione mostrava «HU» accanto a valori che arrivavano a 6000 con intercetta
    ///   nulla. Sono valori grigi, e chiamarli HU offre un numero apparentemente confrontabile con
    ///   la letteratura.
    ///
    /// Il discriminante affidabile è l'**intercetta**: una TC vera memorizza l'aria intorno a
    /// −1000, e questo richiede un'intercetta ampiamente negativa. Con intercetta nulla la scala è
    /// arbitraria, qualunque cosa dichiari `RescaleType`.
    static func inferDensityUnit(from dataset: DICOMDataset, series: ScannedSeries)
        -> DensityUnit
    {
        // Dal primo livello nella forma classica, dai gruppi funzionali nei multiframe.
        let layout = FrameLayout(dataset: dataset)
        let intercept = layout.rescaleIntercept ?? 0
        let rescaleType = (layout.rescaleType ?? "").uppercased()
        let modality = (series.modality ?? "").uppercased()
        let manufacturer = (dataset.string(DICOMTags.manufacturer) ?? "").uppercased()

        // Marchi noti di apparecchi CBCT. Vengono prima di tutto, `RescaleType` compreso: se
        // l'apparecchio è una CBCT, quello che dichiara sull'unità non cambia la fisica.
        let cbctMakers = [
            "NEWTOM", "IMAGING SCIENCES", "I-CAT", "PLANMECA", "MORITA", "VATECH",
            "CARESTREAM", "SIRONA", "DENTSPLY", "ACTEON", "CEFLA", "MYRAY", "OWANDY",
            "GENORAY", "POINTNIX", "AJAT", "VILLA", "PREXION", "ASAHI", "TROPHY", "INSTRUMENTARIUM",
        ]
        if cbctMakers.contains(where: { manufacturer.contains($0) }) {
            return .greyValue
        }

        // Firma di una TC calibrata: aria a −1000, quindi intercetta ampiamente negativa. La
        // soglia è larga perché non tutte le TC usano esattamente −1024, ma nessuna scala
        // calibrata in Hounsfield può avere intercetta prossima a zero.
        let looksCalibrated = intercept <= -500

        if rescaleType == "HU", looksCalibrated {
            return .declaredHounsfield
        }
        if modality == "CT", abs(intercept + 1024) < 1e-6 {
            return .declaredHounsfield
        }

        return .greyValue
    }
}

// MARK: - Pezzi del caricamento

/// Densità = campione · slope + intercept, con la traslazione del decoder già compensata.
struct DensityScale: Hashable, Sendable {
    let slope: Double
    let intercept: Double

    func density(_ sample: Int16) -> Double { Double(sample) * slope + intercept }

    func matches(_ other: DensityScale) -> Bool {
        abs(slope - other.slope) <= 1e-9 && abs(intercept - other.intercept) <= 1e-6
    }
}

private struct DecodedSlice: Sendable {
    let scale: DensityScale
    let densityUnit: DensityUnit
    /// Il valore di riempimento, come lo restituisce il decoder. `nil` se non dichiarato.
    let paddingSample: Int16?
}

private enum SliceOutcome: Sendable {
    case decoded(DecodedSlice)
    case failed(VolumeBuildError)
}

/// Dove scrivere le fette. Ogni lavoro scrive solo la propria, quindi non serve un blocco.
private struct SliceDestination: @unchecked Sendable {
    let base: UnsafeMutablePointer<Int16>
    let stride: Int

    func write(_ samples: [Int16], slot: Int) {
        samples.withUnsafeBufferPointer {
            (base + slot * stride).update(from: $0.baseAddress!, count: stride)
        }
    }
}

/// Un file aperto, da cui si decodificano uno o molti fotogrammi.
private struct SliceSource: Sendable {
    let instance: ScannedInstance
    let decodeFrame: @Sendable (Int) throws -> DecodedFrame
    let slope: Double
    let intercept: Double
    let frameScales: [(slope: Double, intercept: Double)]
    let densityUnit: DensityUnit
    let paddingSample: Int16?
    let pixelsPerSlice: Int

    init(
        instance: ScannedInstance, series: ScannedSeries, columns: Int, rows: Int,
        decoder: any PixelDecoder
    ) throws {
        let parsed = try DICOMParser.parse(url: instance.url, depth: .includingPixelData)
        guard let pixels = parsed.dataset[DICOMTags.pixelData], !pixels.value.isEmpty else {
            throw VolumeBuildError.missingPixelData(sopInstanceUID: instance.sopInstanceUID)
        }
        let descriptor = VolumeBuilder.pixelDescriptor(
            from: parsed.dataset, columns: columns, rows: rows)
        // Nei multiframe il rescale sta nei gruppi funzionali: `FrameLayout` lo cerca anche lì.
        let layout = FrameLayout(dataset: parsed.dataset)

        self.instance = instance
        self.pixelsPerSlice = columns * rows
        self.decodeFrame = try decoder.frameReader(
            pixels.value, descriptor: descriptor, transferSyntax: parsed.transferSyntax)
        self.slope = layout.rescaleSlope ?? 1
        self.intercept = layout.rescaleIntercept ?? 0
        self.frameScales = layout.frameRescales
        self.densityUnit = VolumeBuilder.inferDensityUnit(from: parsed.dataset, series: series)
        self.paddingSample = Self.paddingSample(
            in: parsed.dataset, descriptor: descriptor, isBigEndian: parsed.transferSyntax.isBigEndian)
    }

    func decode(frame index: Int, into destination: SliceDestination, slot: Int) throws
        -> DecodedSlice
    {
        let frame = try decodeFrame(index)
        guard frame.samples.count == pixelsPerSlice else {
            throw VolumeBuildError.inconsistentSliceSize(
                expected: pixelsPerSlice, found: frame.samples.count,
                sopInstanceUID: instance.sopInstanceUID)
        }
        destination.write(frame.samples, slot: slot)

        var (slope, intercept) =
            frameScales.indices.contains(index) ? frameScales[index] : (self.slope, self.intercept)
        // Uno slope nullo o illeggibile appiattirebbe la fetta su un valore solo.
        if !slope.isFinite || slope == 0 { slope = 1 }
        if !intercept.isFinite { intercept = 0 }
        return DecodedSlice(
            scale: DensityScale(
                slope: slope, intercept: intercept + frame.interceptAdjustment * slope),
            densityUnit: densityUnit,
            paddingSample: paddingSample)
    }

    /// Il valore di riempimento passato per la stessa normalizzazione dei pixel, così si può
    /// confrontare coi campioni.
    private static func paddingSample(
        in dataset: DICOMDataset, descriptor: PixelDescriptor, isBigEndian: Bool
    ) -> Int16? {
        guard let value = dataset[DICOMTags.pixelPaddingValue]?.value, value.count >= 2 else {
            return nil
        }
        let first = UInt16(value[value.startIndex])
        let second = UInt16(value[value.startIndex + 1])
        let word = isBigEndian ? (first << 8) | second : (second << 8) | first
        return PixelSampleNormalizer.normalize([word], descriptor: descriptor).samples.first
    }
}

/// Le fette di una serie che possono stare nello stesso volume.
private struct SliceGroup {
    struct Key: Hashable {
        let columns: Int
        let rows: Int
        /// Spaziature in decimillesimi di millimetro: sotto, è rumore di scrittura.
        let rowSpacing: Int
        let columnSpacing: Int
        let orientation: Int
    }

    let key: Key
    let spacing: PixelSpacing
    let orientation: SliceOrientation
    let slices: [(instance: Int, frame: Int, positionMM: Vec3)]
    let excludedCount: Int
    let positionsWereDeduced: Bool

    /// Il gruppo più numeroso. L'errore, quando nessuna immagine è collocabile, dice che cosa
    /// manca: dimensioni, spaziatura o posizione.
    static func largest(in series: ScannedSeries) throws -> SliceGroup {
        var orientations: [SliceOrientation] = []
        var groups: [Key: [(instance: Int, frame: Int, positionMM: Vec3)]] = [:]
        var spacings: [Key: PixelSpacing] = [:]
        var order: [Key] = []
        var firstError: VolumeBuildError?
        var total = 0

        for (index, instance) in series.instances.enumerated() {
            total += instance.frameCount
            guard let columns = instance.columns ?? series.columns,
                let rows = instance.rows ?? series.rows, columns > 0, rows > 0
            else {
                firstError = firstError ?? .missingImageDimensions
                continue
            }
            guard let spacing = instance.pixelSpacingMM ?? series.pixelSpacingMM else {
                // Senza spaziatura si potrebbe comunque mostrare l'immagine, ma ogni misura
                // sarebbe un numero senza unità. Meglio rifiutare che produrre misure false.
                firstError = firstError ?? .missingPixelSpacing
                continue
            }
            let positions =
                instance.frameCount > 1
                ? instance.framePositionsMM : [instance.positionMM].compactMap { $0 }
            guard let orientation = instance.orientation, positions.count == instance.frameCount
            else {
                firstError =
                    firstError ?? .missingGeometry(sopInstanceUID: instance.sopInstanceUID)
                continue
            }

            let orientationIndex =
                orientations.firstIndex {
                    $0.maxDeviation(from: orientation) <= SliceSorter.orientationTolerance
                } ?? orientations.count
            if orientationIndex == orientations.count { orientations.append(orientation) }

            let key = Key(
                columns: columns, rows: rows,
                rowSpacing: Int((spacing.rowMM * 10_000).rounded()),
                columnSpacing: Int((spacing.columnMM * 10_000).rounded()),
                orientation: orientationIndex)
            if groups[key] == nil {
                order.append(key)
                spacings[key] = spacing
            }
            groups[key, default: []].append(
                contentsOf: positions.enumerated().map { (index, $0.offset, $0.element) })
        }

        // A parità di numero vince il primo incontrato, così l'esito non dipende dal dizionario.
        guard
            let key = order.max(by: { (groups[$0]?.count ?? 0) < (groups[$1]?.count ?? 0) }),
            let slices = groups[key], let spacing = spacings[key]
        else { throw firstError ?? .noInstances }

        let used = Set(slices.map(\.instance))
        return SliceGroup(
            key: key, spacing: spacing, orientation: orientations[key.orientation],
            slices: slices, excludedCount: total - slices.count,
            positionsWereDeduced: used.contains {
                series.instances[$0].frameCount > 1 && series.instances[$0].framePositionsAreDeduced
            })
    }
}
