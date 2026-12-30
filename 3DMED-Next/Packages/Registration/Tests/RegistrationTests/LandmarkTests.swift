import XCTest
import Core
@testable import Registration

final class LandmarkTests: XCTestCase {
    private let source=[LPSPoint(-22,16,1),.init(0,-1,4),.init(22,15,0),.init(-10,3,5),.init(12,4,2)]
    private let known=RigidTransform(axis:.init(1,2,3),degrees:37,translation:.init(12,-40,7))
    private var target: [LPSPoint] { source.map { known.applying(to:$0) } }

    func testExactLandmarksRecoverThePose() throws {
        let fit=try LandmarkRegistration.fit(source:source,target:target)
        XCTAssertLessThan(fit.maxMM,1e-9); XCTAssertNil(fit.suspectPair)
        XCTAssertEqual(fit.residualsMM.count,source.count)
    }
    func testAlmostAlignedLandmarksAreRefused() {
        let line=[LPSPoint(0,0,0),.init(10,0.2,0),.init(20,0,0.1),.init(30,0.1,0)]
        XCTAssertThrowsError(try LandmarkRegistration.fit(source:line,target:line.map { known.applying(to:$0) })) {
            guard case RegistrationError.degenerateConfiguration = $0 else { return XCTFail("\($0)") }
        }
    }
    func testOneWrongPairIsNamed() throws {
        var wrong=target; wrong[3]=wrong[3]+LPSPoint(0,6,2)
        XCTAssertEqual(try LandmarkRegistration.fit(source:source,target:wrong).suspectPair,3)
    }
    func testOrdinaryPickingNoiseNamesNobody() throws {
        var g=Seeded(state:4)
        let noisy=target.map { $0+LPSPoint(g.gaussian(),g.gaussian(),g.gaussian())*0.3 }
        XCTAssertNil(try LandmarkRegistration.fit(source:source,target:noisy).suspectPair)
    }
    func testMirroredCorrespondencesAreRefusedInsteadOfFittedBadly() {
        let mirrored=source.map { known.applying(to:.init(-$0.x,$0.y,$0.z)) }
        XCTAssertThrowsError(try LandmarkRegistration.fit(source:source,target:mirrored)) {
            XCTAssertEqual($0 as? RegistrationFailure,.mirroredCorrespondences)
        }
    }
}
