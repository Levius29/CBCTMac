import Core
import Foundation
import XCTest
@testable import Segmentation

final class SegmentationTests: XCTestCase {
    func testNativeLabelsAndBrushValidation() throws {
        XCTAssertEqual(DentalClass.allCases.map(\.rawValue), [1,2,3,4,5])
        XCTAssertEqual(DentalClass.mandibularCanal.coreLabel, .nerve)
        XCTAssertEqual(DentalClass.upperSkull.coreLabel, .bone)
        XCTAssertEqual(DentalClass.lowerTeeth.coreLabel, .tooth)
        XCTAssertThrowsError(try DentalBrush(center: .zero, radiusMM: 0, label: .mandible))
        XCTAssertThrowsError(try DentalBrush(center: LPSPoint(.nan, 0, 0), radiusMM: 1, label: .mandible))
    }

    private func fixture(slow: Bool = false) throws -> (URL, DentalSegmentationEngine, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let script = directory.appendingPathComponent("worker.sh")
        let input = directory.appendingPathComponent("synthetic.nii.gz")
        try Data().write(to: input)
        let body = slow ? """
        #!/bin/sh
        printf inference > progress.txt
        exec /bin/sleep 60
        """ : """
        #!/bin/sh
        printf surfaces > progress.txt
        touch mask.nii.gz
        x=1
        for arg in "$@"; do if [ "$arg" = --mask ]; then x=1.5; fi; done
        cat > surfaces.json <<EOF
        [{"label":1,"mesh":null},{"label":2,"mesh":{"vertices":[{"x":$x,"y":2,"z":3},{"x":2,"y":2,"z":3},{"x":1,"y":3,"z":3}],"triangles":[{"a":0,"b":1,"c":2}]}},{"label":3,"mesh":null},{"label":4,"mesh":null},{"label":5,"mesh":null}]
        EOF
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        return (directory, try DentalSegmentationEngine(python: URL(fileURLWithPath: "/bin/sh"),
                worker: script, modelFolder: directory, workspace: directory), input)
    }

    func testReviewAndStoreUndo() async throws {
        let (directory, engine, input) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        var c = Case()
        let volume = Volume()
        c.volume = volume
        var store = try CaseStore(c)
        let proposal = try await engine.segment(input: input, caseID: c.id, volume: volume) { _ in }
        XCTAssertEqual(proposal.surfaces.count, 5)
        XCTAssertNil(proposal.surfaces.last?.mesh)
        XCTAssertThrowsError(try proposal.publish(to: &store, acknowledgedReview: false))
        XCTAssertFalse(store.canUndo)
        try proposal.publish(to: &store, acknowledgedReview: true)
        XCTAssertEqual(store.value.segmentedStructures.count, 1)
        XCTAssertEqual(store.value.segmentedStructures.first?.geometry.mesh?.vertices.first, LPSPoint(1,2,3))
        XCTAssertThrowsError(try proposal.publish(to: &store, acknowledgedReview: true))
        let strokes = [try DentalBrush(center: .zero, radiusMM: 1, label: .mandible)]
        let refined = try await engine.refine(proposal, strokes: strokes) { _ in }
        XCTAssertEqual(refined.preview().map(\.id), proposal.preview().map(\.id))
        try refined.publish(to: &store, acknowledgedReview: true, replacing: proposal)
        XCTAssertEqual(store.value.segmentedStructures.first?.geometry.mesh?.vertices.first, LPSPoint(1.5,2,3))
        XCTAssertThrowsError(try refined.publish(to: &store, acknowledgedReview: true, replacing: proposal))
        store.undo()
        XCTAssertEqual(store.value.segmentedStructures.first?.geometry.mesh?.vertices.first, LPSPoint(1,2,3))
        store.undo()
        XCTAssertTrue(store.value.segmentedStructures.isEmpty)
        store.redo()
        XCTAssertEqual(store.value.segmentedStructures.count, 1)
        store.redo()
        XCTAssertEqual(store.value.segmentedStructures.first?.geometry.mesh?.vertices.first, LPSPoint(1.5,2,3))
        try store.edit { $0.volume = Volume() }
        XCTAssertThrowsError(try proposal.publish(to: &store, acknowledgedReview: true))
    }

    func testCancelledJobDoesNotReturnProposal() async throws {
        let (directory, engine, input) = try fixture(slow: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let started = expectation(description: "worker reached inference")
        let job = Task {
            try await engine.segment(input: input, caseID: UUID(), volume: Volume()) {
                if $0 == .inference { started.fulfill() }
            }
        }
        await fulfillment(of: [started], timeout: 5)
        job.cancel()
        do {
            _ = try await job.value
            XCTFail("Cancelled job returned a proposal")
        } catch is CancellationError {}
        let contents = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(Set(contents), Set(["worker.sh", "synthetic.nii.gz"]))
    }
}
