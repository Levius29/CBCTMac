import XCTest
import Core
@testable import Imaging

/// L'apertura da cartella deve dare la stessa geometria e gli stessi valori del lettore di prima.
extension ImagingTests {
    private func folder(_ files: [(String, Data)]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, data) in files { try data.write(to: dir.appendingPathComponent(name)) }
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }
    private func series() -> [Data] {
        [dicom(z: 0, id: 1), dicom(z: 1.5, id: 2, implicit: true), dicom(z: 3, id: 3)]
    }
    private func assertSameAsStrictReader(_ result: DICOMImporter.Result) throws {
        let reference = try DICOMImporter.load(data: series())
        XCTAssertEqual(result.grid.intensityRange, reference.grid.intensityRange)
        for p in reference.grid.boundsCornersMM + [LPSPoint(4, -3, 0), LPSPoint(2, -3, 0), LPSPoint(4, -2.5, 1.5)] {
            XCTAssertEqual(result.grid.sample(at: p), reference.grid.sample(at: p), "\(p)")
        }
        XCTAssertEqual(result.grid.boundsCornersMM, reference.grid.boundsCornersMM)
    }
    func testFolderImportMatchesStrictReader() throws {
        let files = series()
        let dir = try folder([("c", files[2]), ("a", files[0]), ("b", files[1])])
        let choices = try DICOMImporter.scan(at: dir)
        XCTAssertEqual(choices.map(\.sliceCount), [3])
        try assertSameAsStrictReader(try DICOMImporter.load(choices[0]))
    }
    func testPickingOneSliceOpensItsSeries() throws {
        let files = series()
        let dir = try folder([("a", files[0]), ("b", files[1]), ("c", files[2])])
        let choices = try DICOMImporter.scan(at: dir.appendingPathComponent("b"))
        XCTAssertEqual(choices.map(\.sliceCount), [3])
    }
    func testMissingSliceStaysBlocked() throws {
        let dir = try folder([("a", dicom(z: 0, id: 1)), ("b", dicom(z: 1.5, id: 2)), ("c", dicom(z: 3, id: 3)), ("e", dicom(z: 6, id: 5))])
        let choice = try XCTUnwrap(try DICOMImporter.scan(at: dir).first)
        XCTAssertThrowsError(try DICOMImporter.load(choice))
    }
    func testFolderWithoutImagesExplainsWhy() throws {
        let dir = try folder([("note.txt", Data("ciao".utf8))])
        XCTAssertThrowsError(try DICOMImporter.scan(at: dir))
    }
}
