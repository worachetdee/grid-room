import XCTest
import simd
@testable import GridRoom

final class FaceViewpointTests: XCTestCase {
    private let mount = CameraMount(lens: SIMD2(0,0.8),metresPerUnit: 0.08,
                                    opening: .pi/2,stageRotated: false)

    private func translated(_ x: Float, _ y: Float, _ z: Float) -> simd_float4x4 {
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(x,y,z,1)
        return transform
    }

    func testBlinkFollowsMovingAndTurningFaceAndHandsBackToEyes() throws {
        var tracker = FaceViewpointTracker()
        let id = UUID(), view = matrix_identity_float4x4
        let left = translated(-0.032,0.024,0.032), right = translated(0.032,0.024,0.032)
        var face = translated(0,0.04,-0.5)
        func observe(_ i: Int, closed: Bool) {
            let time = Double(i)/30
            tracker.observe(id: id,face: face,left: left,right: right,eyesClosed: closed,
                            view: view,mount: mount,captured: time,now: time)
        }
        observe(0,closed: false)
        observe(1,closed: false)
        XCTAssertEqual(tracker.state(at: 1.0/30),.following)
        let initial = try XCTUnwrap(tracker.filter.position)
        for i in 2...60 {
            let t = min(1,Float(i-2)/20)
            face = simd_float4x4(simd_quatf(angle: t*0.5,axis: SIMD3(0,1,0)))
            face.columns.3 = SIMD4(t*0.1,0.04,-0.5-t*0.03,1)
            observe(i,closed: true)
            XCTAssertEqual(tracker.state(at: Double(i)/30),.estimatingFace)
        }
        let estimated = try XCTUnwrap(tracker.filter.position)
        let expectedOffset = try XCTUnwrap(CameraMount.eyeOffset(face: face,left: left,right: right,view: view))
        let expected = try XCTUnwrap(mount.tablePosition(of: expectedOffset))
        XCTAssertGreaterThan(simd_distance(initial,estimated)*mount.metresPerUnit,0.10)
        XCTAssertLessThan(simd_distance(expected,estimated)*mount.metresPerUnit,0.002)
        observe(61,closed: false)
        XCTAssertEqual(tracker.state(at: 61.0/30),.following)
        XCTAssertLessThan(simd_distance(estimated,try XCTUnwrap(tracker.filter.position))*mount.metresPerUnit,0.002)
    }

    func testStartsWithFaceOnlyAndTimesOutFromLastRealFrame() throws {
        var tracker = FaceViewpointTracker()
        let id = UUID(), invalidPair = matrix_identity_float4x4
        let face = translated(0.08,0.03,-0.46)
        func observe(_ captured: Double, now: Double) {
            tracker.observe(id: id,face: face,left: invalidPair,right: invalidPair,eyesClosed: false,
                            view: matrix_identity_float4x4,mount: mount,captured: captured,now: now)
        }
        observe(1,now: 1)
        XCTAssertEqual(tracker.state(at: 1),.searching)
        observe(1.04,now: 1.04)
        XCTAssertEqual(tracker.state(at: 1.04),.estimatingFace)
        let position = try XCTUnwrap(tracker.filter.position)
        observe(1.04,now: 1.15)
        observe(1.06,now: 1.55)
        XCTAssertEqual(tracker.state(at: 1.55),.reacquiring)
        XCTAssertEqual(tracker.state(at: 1.85),.holding)
        XCTAssertEqual(tracker.filter.position,position)
        observe(2,now: 2)
        XCTAssertEqual(tracker.state(at: 2),.holding)
        observe(2.04,now: 2.04)
        XCTAssertEqual(tracker.state(at: 2.04),.estimatingFace)
        tracker.interrupt()
        XCTAssertEqual(tracker.state(at: 2.05),.holding)
    }

    func testNewFaceStartsWithItsOwnAnchorAndInvalidPoseCannotRefreshTracking() throws {
        var tracker = FaceViewpointTracker()
        let first = UUID(), second = UUID()
        let left = translated(-0.032,0.035,0.040), right = translated(0.032,0.035,0.040)
        var face = translated(0,0.03,-0.5)
        func observe(_ id: UUID, _ i: Int, closed: Bool) {
            let time = Double(i)/30
            tracker.observe(id: id,face: face,left: left,right: right,eyesClosed: closed,
                            view: matrix_identity_float4x4,mount: mount,captured: time,now: time)
        }
        observe(first,0,closed: false)
        observe(first,1,closed: false)
        observe(second,2,closed: true)
        XCTAssertEqual(tracker.state(at: 2.0/30),.reacquiring)
        for i in 3...30 { observe(second,i,closed: true) }
        let expected = try XCTUnwrap(mount.tablePosition(of: SIMD3(0,0.03,0.5)))
        XCTAssertLessThan(simd_distance(expected,try XCTUnwrap(tracker.filter.position))*mount.metresPerUnit,0.002)
        face.columns.3.x = .nan
        for i in 31...60 { observe(second,i,closed: true) }
        XCTAssertEqual(tracker.state(at: 2),.holding)
        XCTAssertEqual(tracker.filter.lastTracked,1)
    }
}
