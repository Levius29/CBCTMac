import XCTest
import Foundation
import Core
import Imaging
import Implants

extension ImagingTests {
    /// Exercises the public, file-based importer and the canonical planning and
    /// persistence APIs. A synthetic stale guide is a gate test, not generation.
    func testWorkspaceDICOMToImplantAndMetadataRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let files = try [2,0,1].map { index -> URL in
            let url = directory.appendingPathComponent("synthetic-\(index).dcm")
            try dicom(z: Double(index)*1.5, id: index+1).write(to: url)
            return url
        }
        let imported = try DICOMImporter.load(files: files)
        let point = LPSPoint(4,-3,1.5)
        XCTAssertEqual(imported.grid.interpolated(at: point), -10)
        let volume = Volume(name: "Synthetic CBCT (session)")
        var store = try CaseStore()
        try store.edit { $0.volume = volume }
        let catalog = try ImplantCatalog.bundled()
        let id = try ImplantPlanning.add(sku: "ABT-1930",
            pose: ImplantPlanning.initialPose(at: point, jaw: .mandible),
            catalog: catalog, store: &store)
        let implant = try XCTUnwrap(store.value.implants.first)
        XCTAssertEqual(implant.geometry.transform.translation, point)
        XCTAssertEqual(ImplantPlanning.apex(of: implant).z, point.z-implant.lengthMM, accuracy: 1e-9)
        let mesh = try store.exportMesh(for: id)
        XCTAssertEqual(mesh.triangles.count, 256)
        XCTAssertEqual(mesh.vertices[128], point)

        let guide = Guide(implantIDs: [id])
        try store.edit { $0.guides.append(guide) }
        XCTAssertEqual(store.value.guides[0].state, .needsRebuild)
        XCTAssertThrowsError(try store.exportMesh(for: guide.id))
        let snapshot = store.value
        let destination = directory.appendingPathComponent("case.json")
        try CaseJSON.save(snapshot, to: destination)
        var reopened = try CaseStore(CaseJSON.load(from: destination))
        XCTAssertEqual(reopened.value, snapshot)
        XCTAssertEqual(try reopened.exportMesh(for: id), mesh)
        XCTAssertFalse(reopened.canUndo)
        XCTAssertNil(reopened.value.volume?.localAsset, "DICOM bytes are not yet persisted by schema 1 workflow")
        XCTAssertThrowsError(try reopened.exportMesh(for: guide.id))
        try ImplantPlanning.move(id, platform: .init(4,-2,1.5), store: &reopened)
        XCTAssertEqual(reopened.value.guides[0].state, .needsRebuild)
        reopened.undo()
        XCTAssertEqual(reopened.value, snapshot)
    }
}
