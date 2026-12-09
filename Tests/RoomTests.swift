import XCTest
import SceneKit
@testable import GridRoom

final class RoomTests: XCTestCase {
    func testCorrectionsUseMillimetresAfterCenteringAndBeforeProjection() {
        var center = SeatedCenter()
        center.begin(at: 0)
        center.advance(at: 2,eyeX: 1.1,lastTracked: 2)
        var tuning = RoomTuning()
        tuning.offset(.horizontal,to: 25)
        tuning.offset(.height,to: -10)
        tuning.offset(.depth,to: 50)
        tuning.setSensitivity(1.5)
        let eye = tuning.apply(to: center.viewpoint(SIMD3(1.5,3,4)),metresPerUnit: 0.05)
        XCTAssertEqual(eye.x,1.1,accuracy: 0.0001)
        XCTAssertEqual(eye.y,2.8,accuracy: 0.0001)
        XCTAssertEqual(eye.z,5,accuracy: 0.0001)
        var projection = FoldProjection(aspect: 0.5,seam: 0,opening: .pi/2)
        projection.trackedEye = eye
        XCTAssertEqual(projection.eye,eye)
        projection.opening = .pi
        XCTAssertEqual(projection.eye,SIMD3(0,3,0))
    }

    func testTuningLimitsStorageAndReset() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var tuning = RoomTuning()
        tuning.offset(.depth,to: 999)
        tuning.offset(.height,to: -999)
        tuning.setSensitivity(5)
        XCTAssertEqual(tuning.millimetres,SIMD3(0,-150,150))
        XCTAssertEqual(tuning.sensitivity,2)
        XCTAssertGreaterThan(tuning.apply(to: .zero,metresPerUnit: 0.05).y,0)
        tuning.save(to: defaults)
        XCTAssertEqual(RoomTuning.load(from: defaults),tuning)
        RoomTuning().save(to: defaults)
        XCTAssertEqual(RoomTuning.load(from: defaults),RoomTuning())
    }

    func testRaisedOpeningProjectsToTheFourGlassCorners() throws {
        for degrees: Float in [65,90,132,163,175] {
            for seam: Float in [-0.19,0.12] {
                var p = FoldProjection(aspect: 0.72,seam: seam,opening: degrees * .pi/180)
                for eye in [SIMD3<Float>(-1.2,2.3,3.2), SIMD3(1.1,3.6,4.7)] {
                    p.trackedEye = eye
                    let room = RoomGeometry(p)
                    let node = SCNNode()
                    node.camera = SCNCamera()
                    p.configureRoomCamera(node,upper: true)
                    let clip = simd_float4x4(try XCTUnwrap(node.camera).projectionTransform)
                    let view = node.simdWorldTransform.inverse
                    for side: Float in [-1,1] {
                        for top in [false,true] {
                            let edge = SIMD3(side*room.halfWidth,0,0) + (top ? room.upperEdge : .zero)
                            let q = clip * view * SIMD4(edge,1)
                            XCTAssertEqual(q.x/q.w,side,accuracy: 0.0001)
                            XCTAssertEqual(q.y/q.w,top ? 1 : -1,accuracy: 0.0001)
                        }
                    }
                }
            }
        }
    }

    private func renderedPoint(_ world: SIMD3<Float>, projection: FoldProjection,
                               upper: Bool) throws -> SIMD2<Float> {
        let camera = SCNCamera()
        camera.zNear = 0.02
        let node = SCNNode()
        node.camera = camera
        projection.configureRoomCamera(node,upper: upper)
        let clip = simd_float4x4(camera.projectionTransform) * node.simdWorldTransform.inverse * SIMD4(world,1)
        XCTAssertGreaterThan(clip.w,0)
        let local = SIMD2(0.5+0.5*clip.x/clip.w,0.5-0.5*clip.y/clip.w)
        let split = (1-projection.seam)/2
        if projection.isFlat { return local }
        return SIMD2(local.x, upper ? local.y*split : split+local.y*(1-split))
    }

    func testLowerGlassShowsEyeDependentParallaxAboveAFixedFootprint() throws {
        var p = FoldProjection(aspect: 0.6,seam: 0.1,opening: .pi/2)
        let floor = SIMD3<Float>(0.08,0,0.67)
        let roof = floor + SIMD3(0,RoomGeometry.hover+2*RoomGeometry.cubeHalf,0)
        var roofX: [Float] = []
        for x: Float in [-1.2,0,1.2] {
            let eye = SIMD3(x,3.1,3.8)
            p.trackedEye = eye
            let foot = try renderedPoint(floor,projection: p,upper: false)
            XCTAssertEqual(foot.x,(1+floor.x/p.aspect)/2,accuracy: 0.0001)
            XCTAssertEqual(foot.y,(1-p.seam+floor.z)/2,accuracy: 0.0001)
            let top = try renderedPoint(roof,projection: p,upper: false)
            let glass = eye + (roof-eye)*(eye.y/(eye.y-roof.y))
            XCTAssertEqual(top.x,(1+glass.x/p.aspect)/2,accuracy: 0.0001)
            XCTAssertEqual(top.y,(1-p.seam+glass.z)/2,accuracy: 0.0001)
            XCTAssertGreaterThan(foot.y-top.y,0.1)
            roofX.append(top.x)
        }
        XCTAssertGreaterThan(roofX[0]-roofX[1],0.07)
        XCTAssertGreaterThan(roofX[1]-roofX[2],0.07)
        p.opening = .pi
        for x: Float in [-1.2,1.2] {
            p.trackedEye = SIMD3(x,3.1,3.8)
            let top = try renderedPoint(roof,projection: p,upper: false)
            let foot = try renderedPoint(floor,projection: p,upper: false)
            XCTAssertEqual(top.x,foot.x,accuracy: 0.0001)
            XCTAssertEqual(top.y,foot.y,accuracy: 0.0001)
        }
    }

    func testBothRenderedViewsMeetAtTheGrabbedPointOnTheHinge() throws {
        for degrees: Float in [72,90,130,168,176] {
            var p = FoldProjection(aspect: 0.7,seam: -0.12,opening: degrees * .pi/180)
            for x: Float in [-1.3,0.8] {
                p.trackedEye = SIMD3(x,3.1,4)
                let split = (1-p.seam)/2
                for offset: Float in [-0.002,0,0.002] {
                    let finger = SIMD2(0.41, split+offset)
                    let height: Float = 0.2
                    let hit = try XCTUnwrap(p.tablePosition(for: finger,atHeight: height))
                    let world = SIMD3(hit.x,height,hit.y)
                    for upper in (offset == 0 ? [true,false] : [offset < 0]) {
                        let rendered = try renderedPoint(world,projection: p,upper: upper)
                        XCTAssertEqual(rendered.x,finger.x,accuracy: 0.0001)
                        XCTAssertEqual(rendered.y,finger.y,accuracy: 0.0001)
                    }
                }
            }
        }
    }

    func testDragInvertsTheHoveredAnchorAcrossTheFold() throws {
        for degrees: Float in [65,90,132,169,177,180] {
            for seam: Float in [-0.1,0,0.12] {
                var p = FoldProjection(aspect: 0.6,seam: seam,opening: degrees * .pi/180)
                for eye in [SIMD3<Float>(-1.1,2.6,3.8), SIMD3(0.9,4.1,5.0)] {
                    p.trackedEye = eye
                    for z: Float in [-0.51,-0.24,-0.11,-0.0001,0,0.0001,0.22,0.59] {
                        for height in [RoomGeometry.hover,RoomGeometry.hover+RoomGeometry.cubeHalf*2] {
                            let screen = try XCTUnwrap(p.stagePoint(SIMD3(0.15,height,z)))
                            let restored = try XCTUnwrap(p.tablePosition(for: screen,atHeight: height))
                            XCTAssertEqual(restored.x,0.15,accuracy: 0.0001)
                            XCTAssertEqual(restored.y,z,accuracy: 0.0001)
                        }
                    }
                }
            }
        }
    }
}
