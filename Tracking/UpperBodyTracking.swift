import ARKit
import Vision

/// Converts Vision's upright, bottom-left image coordinates into camera rays
/// in the same axes as CameraMount.cameraOffset. Both ARKit transforms must
/// use the same viewport, including its aspect fill and front-camera mirror.
struct TrackingImageGeometry {
    let display: CGAffineTransform
    let inverseProjection: simd_float4x4
    let mirroredView: Bool

    var orientation: CGImagePropertyOrientation {
        let dx = display.determinantSign * display.a
        if abs(dx) >= abs(display.b) { return dx >= 0 ? .up : .down }
        return display.b >= 0 ? .right : .left
    }

    func ray(at point: CGPoint) -> SIMD2<Float> {
        let x = point.x, y = 1-point.y
        let native: CGPoint
        switch orientation {
        case .right: native = CGPoint(x: y,y: 1-x)
        case .down: native = CGPoint(x: 1-x,y: 1-y)
        case .left: native = CGPoint(x: 1-y,y: x)
        default: native = CGPoint(x: x,y: y)
        }
        let p = native.applying(display)
        let h = inverseProjection * SIMD4(Float(2*p.x-1),Float(1-2*p.y),0.5,1)
        return SIMD2(mirroredView ? h.x : -h.x,h.y) / -h.z
    }
}

private extension CGAffineTransform {
    var determinantSign: CGFloat { a*d-b*c < 0 ? -1 : 1 }
}

struct TorsoSegment {
    let center: SIMD2<Float>
    let span: Float

    init?(_ left: SIMD2<Float>?, _ right: SIMD2<Float>?) {
        guard let left, let right else { return nil }
        let width = simd_distance(left,right)
        guard (0.06...2.5).contains(width) else { return nil }
        center = (left+right)/2
        span = width
    }
}

struct UpperBodyPose {
    var shoulders: TorsoSegment?
    var hips: TorsoSegment?
    var imageUp: SIMD2<Float>

    var up: SIMD2<Float> {
        if let shoulders, let hips {
            let axis = shoulders.center-hips.center
            if simd_length(axis) > 0.12, simd_dot(axis,imageUp) > 0 {
                return simd_normalize(axis)
            }
        }
        return imageUp
    }
}

/// Learns projected body width and the offset to the eyes from the same
/// camera frame. Monocular range assumes the viewer is roughly front-facing.
struct UpperBodyEstimator {
    private struct Reference {
        var width: Float
        var side: Float
        var height: Float

        func eye(from segment: TorsoSegment, up: SIMD2<Float>) -> SIMD3<Float>? {
            let depth = width/segment.span
            guard (0.15...2.4).contains(depth) else { return nil }
            let p = segment.center*depth + SIMD2(up.y,-up.x)*side + up*height
            return SIMD3(p.x,p.y,depth)
        }
    }
    private var shoulders = Reference(width: 0.36,side: 0,height: 0.22)
    private var hips: Reference?

    private func reference(for segment: TorsoSegment?, eye: SIMD3<Float>, up: SIMD2<Float>,
                           widthRange: ClosedRange<Float>, heightRange: ClosedRange<Float>) -> Reference? {
        guard let segment else { return nil }
        let width = segment.span*eye.z
        let delta = SIMD2(eye.x,eye.y) - segment.center*eye.z
        let height = simd_dot(delta,up), side = simd_dot(delta,SIMD2(up.y,-up.x))
        guard widthRange.contains(width), heightRange.contains(height), abs(side) < 0.25 else { return nil }
        return Reference(width: width,side: side,height: height)
    }

    mutating func calibrate(_ pose: UpperBodyPose, eye: SIMD3<Float>) {
        let up = pose.up
        if let ref = reference(for: pose.shoulders,eye: eye,up: up,widthRange: 0.17...0.65,heightRange: 0.02...0.46) {
            shoulders = ref
        }
        if let ref = reference(for: pose.hips,eye: eye,up: up,widthRange: 0.12...0.57,heightRange: 0.23...0.95) {
            hips = ref
        }
    }

    func estimate(_ pose: UpperBodyPose) -> SIMD3<Float>? {
        if let pair = pose.shoulders, let estimate = shoulders.eye(from: pair,up: pose.up) { return estimate }
        guard let pair = pose.hips else { return nil }
        return hips?.eye(from: pair,up: pose.up)
    }
}

final class CameraLandmarkDetector {
    private enum Observation {
        case body(UpperBodyPose)
        case lens(SIMD3<Float>)
    }
    private let queue = DispatchQueue(label: "gridroom.camera-landmarks",qos: .userInitiated)
    private var estimator = UpperBodyEstimator()
    private var busy = false
    private var generation = 0
    private var lastSubmission = -Double.infinity
    private var anchor: UUID?

    func reset() {
        generation += 1
        lastSubmission = -.infinity
        estimator = UpperBodyEstimator()
        anchor = nil
    }

    /// Called on the main queue. The worker owns only the current pixel buffer
    /// during inference. Dropping frames while busy avoids camera-pool pressure.
    func sample(frame: ARFrame, orientation: UIInterfaceOrientation, angle: CGFloat?,
                view: simd_float4x4, anchorID: UUID?, eye: SIMD3<Float>?, filmingLens: Bool,
                receive: @escaping (SIMD3<Float>, TimeInterval) -> Void) {
        if let anchorID, anchorID != anchor {
            reset()
            anchor = anchorID
        }
        let captured = frame.timestamp
        let interval = filmingLens ? 1.0/15 : (eye == nil ? 0.10 : 0.75)
        guard !busy, captured-lastSubmission >= interval else { return }
        let viewport = CGSize(width: 640,height: 640)
        let display: CGAffineTransform, projection: simd_float4x4
        if #available(iOS 27, *), let angle {
            display = frame.displayTransform(viewRotationAngle: angle,viewportSize: viewport)
            projection = frame.camera.projectionMatrix(viewRotationAngle: angle,viewportSize: viewport,zNear: 0.01,zFar: 10)
        } else {
            guard orientation != .unknown else { return }
            display = frame.displayTransform(for: orientation,viewportSize: viewport)
            projection = frame.camera.projectionMatrix(for: orientation,viewportSize: viewport,zNear: 0.01,zFar: 10)
        }
        let image = frame.capturedImage
        let geometry = TrackingImageGeometry(display: display,inverseProjection: projection.inverse,mirroredView: view.determinant < 0)
        let ticket = generation
        busy = true
        lastSubmission = captured
        queue.async { [weak self] in
            let observation: Observation? = autoreleasepool {
                if filmingLens { return FilmingLensMarker.detect(image,geometry: geometry).map(Observation.lens) }
                return Self.detectBody(image,geometry: geometry).map(Observation.body)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                guard ticket == self.generation, CACurrentMediaTime()-captured <= 0.35, let observation else { return }
                switch observation {
                case .lens(let position): receive(position,captured)
                case .body(let pose):
                    if let eye { self.estimator.calibrate(pose,eye: eye) }
                    else if let position = self.estimator.estimate(pose) { receive(position,captured) }
                }
            }
        }
    }

    static func detectBody(_ image: CVPixelBuffer, geometry: TrackingImageGeometry) -> UpperBodyPose? {
        let request = VNDetectHumanBodyPoseRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: image,orientation: geometry.orientation,options: [:])
        do { try handler.perform([request]) } catch { return nil }
        guard let people = request.results, people.count == 1,
              let joints = try? people[0].recognizedPoints(.all) else { return nil }
        func ray(_ name: VNHumanBodyPoseObservation.JointName) -> SIMD2<Float>? {
            guard let p = joints[name], p.confidence >= 0.45 else { return nil }
            return geometry.ray(at: p.location)
        }
        let shoulders = TorsoSegment(ray(.leftShoulder),ray(.rightShoulder))
        let hips = TorsoSegment(ray(.leftHip),ray(.rightHip))
        guard shoulders != nil || hips != nil else { return nil }
        let up = geometry.ray(at: CGPoint(x: 0.5,y: 0.6))-geometry.ray(at: CGPoint(x: 0.5,y: 0.5))
        return UpperBodyPose(shoulders: shoulders,hips: hips,imageUp: simd_normalize(up))
    }
}
