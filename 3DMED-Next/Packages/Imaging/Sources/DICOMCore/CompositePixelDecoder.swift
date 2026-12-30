import Foundation

/// Instrada i pixel verso il primo decoder compatibile con la sintassi di trasferimento.
public struct CompositePixelDecoder: PixelDecoder {
    private let decoders: [any PixelDecoder]

    public init(
        decoders: [any PixelDecoder] = [
            NativePixelDecoder(), RLEPixelDecoder(), JPEGLosslessDecoder(),
            JPEG2000Decoder(),
        ]
    ) {
        self.decoders = decoders
    }

    public func canDecode(_ transferSyntax: TransferSyntax) -> Bool {
        for decoder in decoders {
            if decoder.canDecode(transferSyntax) { return true }
        }
        return false
    }

    public func decode(
        _ data: Data,
        frameIndex: Int,
        descriptor: PixelDescriptor,
        transferSyntax: TransferSyntax
    ) throws -> DecodedFrame {
        try frameReader(data, descriptor: descriptor, transferSyntax: transferSyntax)(frameIndex)
    }

    public func frameReader(
        _ data: Data, descriptor: PixelDescriptor, transferSyntax: TransferSyntax
    ) throws -> @Sendable (Int) throws -> DecodedFrame {
        guard let selected = decoders.first(where: { $0.canDecode(transferSyntax) }) else {
            throw PixelDecodingError.unsupportedTransferSyntax(transferSyntax)
        }
        guard transferSyntax.isEncapsulated else {
            return try selected.frameReader(
                data, descriptor: descriptor, transferSyntax: transferSyntax)
        }

        // DICOMParser conserva per contratto l'intervallo fino a subito prima del delimitatore. Il
        // parser degli item, invece, verifica anche il delimitatore: lo si ricostruisce qui senza
        // alterare i byte o gli offset dei frammenti.
        var stream = data
        stream.append(contentsOf: [0xFE, 0xFF, 0xDD, 0xE0, 0, 0, 0, 0])
        let itemStream = stream
        let encapsulated = try EncapsulatedPixelData.parse(itemStream, sourceName: "PixelData")
        let frameCount = max(descriptor.frameCount, 1)
        return { frameIndex in
            // Il decoder di codec riceve esattamente un fotogramma. Passare l'indice originale lo
            // farebbe interpretare una seconda volta come offset dentro quel singolo frame.
            try selected.decode(
                try encapsulated.frameData(
                    itemStream, frameIndex: frameIndex, frameCount: frameCount),
                frameIndex: 0,
                descriptor: descriptor,
                transferSyntax: transferSyntax)
        }
    }
}
