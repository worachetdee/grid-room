import XCTest
import CoreGraphics
import CoreVideo
import ImageIO
import simd
@testable import GridRoom

final class CameraLandmarkTests: XCTestCase {
    func testCameraRaysAgreeAcrossRotationsAndMirroring() {
        let rotations: [(CGImagePropertyOrientation,CGAffineTransform)] = [
            (.up,.identity), (.right,.init(a: 0,b: 1,c: -1,d: 0,tx: 1,ty: 0)),
            (.down,.init(a: -1,b: 0,c: 0,d: -1,tx: 1,ty: 1)),
            (.left,.init(a: 0,b: -1,c: 1,d: 0,tx: 0,ty: 1))
        ]
        let mirror = CGAffineTransform(a: -1,b: 0,c: 0,d: 1,tx: 1,ty: 0)
        for (orientation,rotation) in rotations {
            for reflected in [false,true] {
                let geometry = TrackingImageGeometry(display: rotation.concatenating(reflected ? mirror : .identity),
                    inverseProjection: simd_float4x4(diagonal: SIMD4(1,1,-2,1)),mirroredView: reflected)
                XCTAssertEqual(geometry.orientation,orientation)
                let ray = geometry.ray(at: CGPoint(x: 0.72,y: 0.66))
                XCTAssertEqual(ray.x,-0.44,accuracy: 0.0001)
                XCTAssertEqual(ray.y,0.32,accuracy: 0.0001)
            }
        }
    }

    func testBodyFollowCalibratesShouldersAndCanContinueFromHips() throws {
        var estimator = UpperBodyEstimator()
        func segment(_ x: Float, _ y: Float, _ width: Float) throws -> TorsoSegment {
            try XCTUnwrap(TorsoSegment(SIMD2(x-width/2,y),SIMD2(x+width/2,y)))
        }
        let eye = SIMD3<Float>(0.05,0.15,0.6)
        var pose = UpperBodyPose(shoulders: try segment(0,-0.1,0.6),hips: try segment(0,-0.7,0.4),imageUp: SIMD2(0,1))
        XCTAssertNotNil(estimator.estimate(pose))
        estimator.calibrate(pose,eye: eye)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(estimator.estimate(pose)),eye),0.0001)
        pose.shoulders = nil
        pose.hips = try segment(0.1,-0.7,0.4)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(estimator.estimate(pose)),eye+SIMD3(0.06,0,0)),0.0001)
        XCTAssertNil(UpperBodyEstimator().estimate(pose))
        XCTAssertNil(TorsoSegment(.zero,nil))
    }

    func testFaceOutranksLateBodyAndLensHasItsOwnSource() {
        var tracker = FaceViewpointTracker()
        let mount = CameraMount(lens: SIMD2(0,0.8),metresPerUnit: 0.08,opening: .pi/2,stageRotated: false)
        let id = UUID(), identity = matrix_identity_float4x4
        var face = identity
        face.columns.3 = SIMD4(0,0.02,-0.55,1)
        for t in [1.0,1.04] {
            tracker.observe(id: id,face: face,left: identity,right: identity,eyesClosed: true,
                            view: identity,mount: mount,captured: t,now: t)
        }
        func body(_ t: Double, latency: Double = 0.08) {
            tracker.observeLandmark(SIMD3(0,0.02,0.55),filmingLens: false,mount: mount,captured: t,now: t+latency)
        }
        body(1.1)
        XCTAssertEqual(tracker.state(at: 1.18),.estimatingFace)
        body(1.45)
        body(1.65)
        XCTAssertEqual(tracker.state(at: 1.74),.estimatingBody)
        XCTAssertTrue(EyeAlignment.State.estimatingBody.enabled)
        tracker.observe(id: id,face: face,left: identity,right: identity,eyesClosed: true,
                        view: identity,mount: mount,captured: 1.75,now: 1.76)
        body(1.74)
        XCTAssertEqual(tracker.state(at: 1.82),.estimatingFace)
        body(2.12,latency: 0.6)
        XCTAssertEqual(tracker.state(at: 2.72),.holding)
        tracker.resetSession()
        for t in [3.0,3.12] {
            tracker.observeLandmark(SIMD3(0,0.02,0.55),filmingLens: true,mount: mount,captured: t,now: t+0.04)
        }
        XCTAssertEqual(tracker.state(at: 3.17),.filmingLens)
        XCTAssertTrue(EyeAlignment.State.filmingLens.enabled)
    }

    func testLensRangeUnderTiltAndRoll() throws {
        for yaw: Float in [-0.75,0,0.6] {
            for roll: Float in [0,1.3,2.7] {
                let q = simd_quatf(angle: roll,axis: SIMD3(0,0,1)) * simd_quatf(angle: yaw,axis: SIMD3(0,1,0))
                let lens = SIMD3<Float>(0.09,-0.05,0.65)
                func marker(_ x: Float) -> SIMD3<Float>? {
                    let corners: [SIMD2<Float>] = [SIMD2(-1,1),SIMD2(1,1),SIMD2(1,-1),SIMD2(-1,-1)]
                    return FilmingLensMarker.center(of: corners.map { corner in
                        let p = lens + q.act(SIMD3(x+0.014*corner.x,0.014*corner.y,0))
                        return SIMD2(p.x,p.y)/p.z
                    })
                }
                let measured = try XCTUnwrap(FilmingLensMarker.lens(between: marker(-0.05),and: marker(0.05)))
                XCTAssertLessThan(simd_distance(lens,measured),0.0001)
            }
        }
        XCTAssertNil(FilmingLensMarker.lens(between: nil,and: SIMD3(0,0,0.5)))
        XCTAssertNil(FilmingLensMarker.lens(between: SIMD3(0,0,0.5),and: SIMD3(0.3,0,0.5)))
    }

    func testVisionReadsBundledCardAtItsPrintedScale() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "FilmingLensCard",withExtension: "pdf"))
        let pdf = try XCTUnwrap(CGPDFDocument(url as CFURL))
        let page = try XCTUnwrap(pdf.page(at: 1))
        let width = 800, height = 500
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil,width,height,kCVPixelFormatType_32BGRA,
                                           [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,&buffer),kCVReturnSuccess)
        let image = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(image,[])
        do {
            defer { CVPixelBufferUnlockBaseAddress(image,[]) }
            let ctx = try XCTUnwrap(CGContext(data: CVPixelBufferGetBaseAddress(image),width: width,height: height,
                bitsPerComponent: 8,bytesPerRow: CVPixelBufferGetBytesPerRow(image),space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue))
            ctx.setFillColor(gray: 1,alpha: 1)
            ctx.fill(CGRect(x: 0,y: 0,width: width,height: height))
            ctx.translateBy(x: 400,y: 250)
            let pxPerPoint = 5*25.4/72.0
            ctx.scaleBy(x: pxPerPoint,y: pxPerPoint)
            ctx.translateBy(x: -105*72/25.4,y: -183*72/25.4)
            ctx.drawPDFPage(page)
        }
        let inverse = simd_float4x4(diagonal: SIMD4(0.25,0.15625,-2,1))
        let geometry = TrackingImageGeometry(display: .identity,inverseProjection: inverse,mirroredView: false)
        let measured = try XCTUnwrap(FilmingLensMarker.detect(image,geometry: geometry))
        XCTAssertEqual(measured.x,0,accuracy: 0.004)
        XCTAssertEqual(measured.y,0,accuracy: 0.004)
        XCTAssertEqual(measured.z,0.32,accuracy: 0.012)
    }
}
