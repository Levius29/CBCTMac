import XCTest
import Core
@testable import Imaging

extension ImagingTests {
    func sample() throws -> DICOMImporter.Result {
        try DICOMImporter.load(data: [dicom(z: 0, id: 1), dicom(z: 1.5, id: 2), dicom(z: 3, id: 3)])
    }

    func testSavedVolumeReadsBackIdentical() throws {
        let original = try sample()
        let copy = try VolumeArchive.decode(try VolumeArchive.encode(original))
        XCTAssertEqual(copy.monochromeInverted, original.monochromeInverted)
        XCTAssertEqual(copy.warnings, original.warnings)
        XCTAssertEqual(copy.grid.intensityRange, original.grid.intensityRange)
        XCTAssertEqual(copy.grid.matrix.slices, original.grid.matrix.slices)
        XCTAssertEqual(copy.grid.voxelSizeMM, original.grid.voxelSizeMM)
        for (a, b) in zip(copy.grid.boundsCornersMM, original.grid.boundsCornersMM) {
            XCTAssertEqual(Measurements.distanceMM(a, b) ?? 1, 0, accuracy: 1e-9)
        }
        let c = original.grid.centerMM
        for p in [c, .init(c.x + 0.3, c.y - 0.2, c.z + 0.4)] {
            XCTAssertEqual(copy.grid.interpolated(at: p), original.grid.interpolated(at: p))
        }
    }

    func testDamagedFileIsRefused() throws {
        let data = try VolumeArchive.encode(try sample())
        XCTAssertThrowsError(try VolumeArchive.decode(data.dropLast(2)))
        XCTAssertThrowsError(try VolumeArchive.decode(Data("qualcosa d'altro".utf8)))
        XCTAssertThrowsError(try VolumeArchive.decode(Data()))
    }
}

extension ImagingTests {
    private func emptyFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testCaseFolderKeepsImagesAndSameVolume() throws {
        let exam = try sample()
        var value = Case(name: "Prova")
        value.volume = Volume(name: "CBCT", localAsset: "volume.3dvol")
        let destination = try emptyFolder().appendingPathComponent("prova.3dmed", isDirectory: true)
        try CaseFolder.write(value, exam: exam, to: destination)
        var opened = try CaseFolder.read(destination)
        XCTAssertEqual(opened.value.volume, value.volume)
        XCTAssertEqual(opened.exam?.grid.intensityRange, exam.grid.intensityRange)
        // Risalvare senza immagini in memoria non le deve perdere.
        value.name = "Prova due"
        try CaseFolder.write(value, exam: nil, to: destination)
        opened = try CaseFolder.read(destination)
        XCTAssertEqual(opened.value.name, "Prova due")
        XCTAssertNotNil(opened.exam)
    }

    func testCaseFolderNeverReplacesAnUnrelatedFolder() throws {
        let other = try emptyFolder()
        try Data("foto".utf8).write(to: other.appendingPathComponent("foto.txt"))
        XCTAssertThrowsError(try CaseFolder.write(Case(), exam: nil, to: other))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.appendingPathComponent("foto.txt").path))
    }

    func testFailedSaveLeavesPreviousCaseUntouched() throws {
        let destination = try emptyFolder().appendingPathComponent("caso.3dmed", isDirectory: true)
        try CaseFolder.write(Case(name: "Prima"), exam: nil, to: destination)
        struct Failure: Error {}
        XCTAssertThrowsError(try CaseFolder.write(Case(name: "Dopo"), exam: nil, to: destination) { _ in throw Failure() })
        XCTAssertEqual(try CaseFolder.read(destination).value.name, "Prima")
    }
}
