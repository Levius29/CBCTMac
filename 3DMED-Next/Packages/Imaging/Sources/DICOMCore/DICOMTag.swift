import Foundation

/// Identificatore di un attributo DICOM, composto da gruppo ed elemento.
public struct DICOMTag: Hashable, Sendable, Comparable, CustomStringConvertible {
    public let group: UInt16
    public let element: UInt16

    public init(group: UInt16, element: UInt16) {
        self.group = group
        self.element = element
    }

    public static func < (lhs: DICOMTag, rhs: DICOMTag) -> Bool {
        if lhs.group != rhs.group {
            return lhs.group < rhs.group
        }
        return lhs.element < rhs.element
    }

    public var description: String {
        String(format: "(%04X,%04X)", Int(group), Int(element))
    }
}

/// Value Representation DICOM.
///
/// Il VR determina sia l'interpretazione dei byte sia la forma dell'header Explicit VR.
public enum VR: String, Sendable {
    case AE
    case AS
    case AT
    case CS
    case DA
    case DS
    case DT
    case FL
    case FD
    case IS
    case LO
    case LT
    case OB
    case OD
    case OF
    case OL
    case OV
    case OW
    case PN
    case SH
    case SL
    case SQ
    case SS
    case ST
    case SV
    case TM
    case UC
    case UI
    case UL
    case UN
    case UR
    case US
    case UT
    case UV

    /// Vero per i VR il cui header esplicito usa due byte riservati e una lunghezza a 32 bit.
    public var usesLongLength: Bool {
        switch self {
        case .OB, .OD, .OF, .OL, .OV, .OW, .SQ, .UC, .UN, .UR, .UT, .SV, .UV:
            return true
        default:
            return false
        }
    }

    /// Vero per i VR rappresentati come testo nel file.
    public var isStringLike: Bool {
        switch self {
        case .AE, .AS, .CS, .DA, .DS, .DT, .IS, .LO, .LT, .PN, .SH, .ST, .TM, .UC,
             .UI, .UR, .UT:
            return true
        default:
            return false
        }
    }
}

/// Tag usati dal progetto e tabella minima per la lettura Implicit VR.
public enum DICOMTags: Sendable {
    public static let fileMetaGroupLength = DICOMTag(group: 0x0002, element: 0x0000)
    public static let mediaStorageSOPClassUID = DICOMTag(group: 0x0002, element: 0x0002)
    /// UID di istanza **nel gruppo meta**. Da non confondere con `sopInstanceUID`, che è
    /// (0008,0018) e vive nel dataset: scriverne uno al posto dell'altro produce un file che
    /// un parser rigoroso rifiuta, ed è giusto che lo rifiuti.
    public static let mediaStorageSOPInstanceUID = DICOMTag(group: 0x0002, element: 0x0003)
    public static let transferSyntaxUID = DICOMTag(group: 0x0002, element: 0x0010)

    // Gruppo 0004: la directory di un file-set, cioè il DICOMDIR. Vedi `DICOMDIRWriter`.
    public static let fileSetID = DICOMTag(group: 0x0004, element: 0x1130)
    public static let offsetOfFirstRootRecord = DICOMTag(group: 0x0004, element: 0x1200)
    public static let offsetOfLastRootRecord = DICOMTag(group: 0x0004, element: 0x1202)
    public static let fileSetConsistencyFlag = DICOMTag(group: 0x0004, element: 0x1212)
    public static let directoryRecordSequence = DICOMTag(group: 0x0004, element: 0x1220)
    public static let offsetOfNextRecord = DICOMTag(group: 0x0004, element: 0x1400)
    public static let recordInUseFlag = DICOMTag(group: 0x0004, element: 0x1410)
    public static let offsetOfLowerLevelEntity = DICOMTag(group: 0x0004, element: 0x1420)
    public static let directoryRecordType = DICOMTag(group: 0x0004, element: 0x1430)
    public static let referencedFileID = DICOMTag(group: 0x0004, element: 0x1500)
    public static let referencedSOPClassUIDInFile = DICOMTag(group: 0x0004, element: 0x1510)
    public static let referencedSOPInstanceUIDInFile = DICOMTag(group: 0x0004, element: 0x1511)
    public static let referencedTransferSyntaxUIDInFile = DICOMTag(group: 0x0004, element: 0x1512)

    public static let studyDate = DICOMTag(group: 0x0008, element: 0x0020)
    public static let studyTime = DICOMTag(group: 0x0008, element: 0x0030)
    public static let accessionNumber = DICOMTag(group: 0x0008, element: 0x0050)
    public static let institutionName = DICOMTag(group: 0x0008, element: 0x0080)
    public static let stationName = DICOMTag(group: 0x0008, element: 0x1010)
    public static let sopClassUID = DICOMTag(group: 0x0008, element: 0x0016)
    public static let sopInstanceUID = DICOMTag(group: 0x0008, element: 0x0018)
    public static let modality = DICOMTag(group: 0x0008, element: 0x0060)
    public static let manufacturer = DICOMTag(group: 0x0008, element: 0x0070)
    public static let manufacturerModelName = DICOMTag(group: 0x0008, element: 0x1090)
    public static let studyDescription = DICOMTag(group: 0x0008, element: 0x1030)
    public static let seriesDescription = DICOMTag(group: 0x0008, element: 0x103E)

    public static let patientName = DICOMTag(group: 0x0010, element: 0x0010)
    public static let patientID = DICOMTag(group: 0x0010, element: 0x0020)
    public static let patientBirthDate = DICOMTag(group: 0x0010, element: 0x0030)
    public static let patientSex = DICOMTag(group: 0x0010, element: 0x0040)

    public static let sliceThickness = DICOMTag(group: 0x0018, element: 0x0050)
    public static let kvp = DICOMTag(group: 0x0018, element: 0x0060)
    public static let deviceSerialNumber = DICOMTag(group: 0x0018, element: 0x1000)
    public static let softwareVersions = DICOMTag(group: 0x0018, element: 0x1020)
    public static let protocolName = DICOMTag(group: 0x0018, element: 0x1030)
    public static let exposureTime = DICOMTag(group: 0x0018, element: 0x1150)
    public static let xRayTubeCurrent = DICOMTag(group: 0x0018, element: 0x1151)
    public static let exposure = DICOMTag(group: 0x0018, element: 0x1152)
    public static let spacingBetweenSlices = DICOMTag(group: 0x0018, element: 0x0088)

    public static let studyInstanceUID = DICOMTag(group: 0x0020, element: 0x000D)
    public static let seriesInstanceUID = DICOMTag(group: 0x0020, element: 0x000E)
    public static let studyID = DICOMTag(group: 0x0020, element: 0x0010)
    public static let seriesNumber = DICOMTag(group: 0x0020, element: 0x0011)
    public static let instanceNumber = DICOMTag(group: 0x0020, element: 0x0013)
    public static let imagePositionPatient = DICOMTag(group: 0x0020, element: 0x0032)
    public static let imageOrientationPatient = DICOMTag(group: 0x0020, element: 0x0037)
    public static let frameOfReferenceUID = DICOMTag(group: 0x0020, element: 0x0052)

    public static let samplesPerPixel = DICOMTag(group: 0x0028, element: 0x0002)
    public static let photometricInterpretation = DICOMTag(group: 0x0028, element: 0x0004)
    public static let pixelPaddingValue = DICOMTag(group: 0x0028, element: 0x0120)
    public static let numberOfFrames = DICOMTag(group: 0x0028, element: 0x0008)
    public static let rows = DICOMTag(group: 0x0028, element: 0x0010)
    public static let columns = DICOMTag(group: 0x0028, element: 0x0011)
    public static let pixelSpacing = DICOMTag(group: 0x0028, element: 0x0030)
    public static let bitsAllocated = DICOMTag(group: 0x0028, element: 0x0100)
    public static let bitsStored = DICOMTag(group: 0x0028, element: 0x0101)
    public static let highBit = DICOMTag(group: 0x0028, element: 0x0102)
    public static let pixelRepresentation = DICOMTag(group: 0x0028, element: 0x0103)
    public static let windowCenter = DICOMTag(group: 0x0028, element: 0x1050)
    public static let windowWidth = DICOMTag(group: 0x0028, element: 0x1051)
    public static let rescaleIntercept = DICOMTag(group: 0x0028, element: 0x1052)
    public static let rescaleSlope = DICOMTag(group: 0x0028, element: 0x1053)
    public static let rescaleType = DICOMTag(group: 0x0028, element: 0x1054)

    // I gruppi funzionali dei file multiframe (Enhanced CT e simili): è lì che un file unico
    // tiene ciò che nella forma classica sta al primo livello — spaziatura, orientamento,
    // posizione di ciascun fotogramma, rescale. Vedi `FrameLayout`.
    public static let sharedFunctionalGroupsSequence = DICOMTag(group: 0x5200, element: 0x9229)
    public static let perFrameFunctionalGroupsSequence = DICOMTag(
        group: 0x5200, element: 0x9230)
    public static let pixelMeasuresSequence = DICOMTag(group: 0x0028, element: 0x9110)
    public static let planePositionSequence = DICOMTag(group: 0x0020, element: 0x9113)
    public static let planeOrientationSequence = DICOMTag(group: 0x0020, element: 0x9116)
    public static let pixelValueTransformationSequence = DICOMTag(
        group: 0x0028, element: 0x9145)

    public static let pixelData = DICOMTag(group: 0x7FE0, element: 0x0010)
    public static let item = DICOMTag(group: 0xFFFE, element: 0xE000)
    public static let itemDelimitation = DICOMTag(group: 0xFFFE, element: 0xE00D)
    public static let sequenceDelimitation = DICOMTag(group: 0xFFFE, element: 0xE0DD)

    /// Deduce il VR dei soli tag necessari al progetto.
    ///
    /// In Implicit VR un dizionario completo sarebbe molto più ampio. I tag ignoti restano
    /// `UN`, così i loro byte vengono conservati senza inventare un'interpretazione.
    internal static func inferredVR(for tag: DICOMTag) -> VR {
        switch tag {
        case fileMetaGroupLength:
            return .UL
        case mediaStorageSOPClassUID, transferSyntaxUID, sopClassUID, sopInstanceUID,
             studyInstanceUID, seriesInstanceUID, frameOfReferenceUID:
            return .UI
        case modality, photometricInterpretation, patientSex:
            return .CS
        case manufacturer, manufacturerModelName, studyDescription, seriesDescription,
             patientID, rescaleType, institutionName, stationName, protocolName,
             deviceSerialNumber, softwareVersions, accessionNumber:
            return .LO
        case studyDate, patientBirthDate:
            return .DA
        case studyTime:
            return .TM
        case patientName:
            return .PN
        case seriesNumber, instanceNumber, numberOfFrames:
            return .IS
        case imagePositionPatient, imageOrientationPatient, pixelSpacing, windowCenter,
             windowWidth, rescaleIntercept, rescaleSlope, sliceThickness,
             spacingBetweenSlices, kvp, exposureTime, xRayTubeCurrent, exposure:
            return .DS
        case samplesPerPixel, rows, columns, bitsAllocated, bitsStored, highBit,
             pixelRepresentation:
            return .US
        case pixelData:
            // Per il dataset implicito il progetto tratta sempre PixelData come Other Word.
            return .OW
        case sharedFunctionalGroupsSequence, perFrameFunctionalGroupsSequence,
             pixelMeasuresSequence, planePositionSequence, planeOrientationSequence,
             pixelValueTransformationSequence:
            // In Implicit VR una sequenza a lunghezza definita è indistinguibile da un blob:
            // senza questa riga la geometria di un multiframe implicito andrebbe persa.
            return .SQ
        default:
            return .UN
        }
    }
}
