import ARKit
import AVFoundation
import UIKit

/// Lens location and eye displacement use the axes of the visible glass:
/// x right, y up, z out toward the player. The pitch uses y up from the table.
struct CameraMount {
    let lens: SIMD2<Float>     // half-screen heights from the hinge
    let metresPerUnit: Float
    let opening: Float
    let stageRotated: Bool

    func tablePosition(of offset: SIMD3<Float>) -> SIMD3<Float>? {
        guard metresPerUnit > 0, offset.z > 0.08, offset.z < 2.5 else { return nil }
        // Reverse lateral motion in pitch coordinates, after accounting for the
        // rotated stage. The lens origin and the depth along the panel stay fixed.
        let x = stageRotated ? offset.y : -offset.x
        let up = stageRotated ? offset.x : offset.y
        let tilt = lens.y > 0 ? Float.pi - opening : 0
        let alongPanel = lens.y + up / metresPerUnit
        let outward = offset.z / metresPerUnit
        let eye = SIMD3(lens.x + x / metresPerUnit,
                        alongPanel*sin(tilt) + outward*cos(tilt),
                        -alongPanel*cos(tilt) + outward*sin(tilt))
        guard eye.x.isFinite, eye.y.isFinite, eye.z.isFinite, eye.y > 0.12 else { return nil }
        return eye
    }

    static func eyeMidpoint(left: simd_float4x4, right: simd_float4x4) -> SIMD4<Float>? {
        let l = left.columns.3, r = right.columns.3
        guard l.w == 1, r.w == 1 else { return nil }
        let separation = simd_distance(l,r)
        guard (0.025...0.1).contains(separation) else { return nil }
        let midpoint = (l+r)*0.5
        guard simd_length(SIMD3(midpoint.x,midpoint.y,midpoint.z)) < 0.16 else { return nil }
        return midpoint
    }

    static func cameraOffset(of localPoint: SIMD4<Float>, face: simd_float4x4,
                             view: simd_float4x4) -> SIMD3<Float> {
        let eyes = view * face * localPoint
        // The front camera looks out at the player. Its optical forward is -z.
        // Convert camera-right to the player's screen-right, including a mirrored view only once.
        return SIMD3(view.determinant < 0 ? eyes.x : -eyes.x, eyes.y, -eyes.z)
    }

    static func eyeOffset(face: simd_float4x4, left: simd_float4x4, right: simd_float4x4,
                          view: simd_float4x4) -> SIMD3<Float>? {
        eyeMidpoint(left: left,right: right).map { cameraOffset(of: $0,face: face,view: view) }
    }
}

/// A neutral seat is a horizontal origin. Distance and height remain measured.
struct SeatedCenter {
    enum Status: Equatable { case ready, countdown(Int), centered, retry }
    private(set) var status: Status = .ready
    private var originX: Float = 0
    private var deadline: TimeInterval?

    func viewpoint(_ raw: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(raw.x - originX,raw.y,raw.z)
    }

    mutating func begin(at time: TimeInterval) {
        deadline = time + 2
        status = .countdown(2)
    }

    mutating func advance(at time: TimeInterval, eyeX: Float?, lastTracked: TimeInterval?) {
        guard let deadline else { return }
        if time < deadline {
            status = .countdown(Int(ceil(deadline-time)))
            return
        }
        self.deadline = nil
        guard let eyeX, let lastTracked, (0...0.25).contains(time-lastTracked) else {
            status = .retry
            return
        }
        originX = eyeX
        status = .centered
    }

    mutating func cancelPending() {
        if deadline != nil {
            deadline = nil
            status = .retry
        }
    }
}

/// Filters table-space positions. Motion thresholds are in metres, so display
/// zoom and screen size do not change what counts as a hand tremor or a lean.
struct EyePoseFilter {
    private(set) var position: SIMD3<Float>?
    private(set) var lastTracked: TimeInterval?
    private var previousRaw: SIMD3<Float>?
    private var candidate: (position: SIMD3<Float>, time: TimeInterval)?
    private static let lossDelay = 0.35

    func isFollowing(at now: TimeInterval) -> Bool {
        guard let lastTracked else { return false }
        return (0...Self.lossDelay).contains(now-lastTracked)
    }

    mutating func interrupt() {
        lastTracked = nil
        requireConfirmation()
    }

    mutating func requireConfirmation() {
        previousRaw = nil
        candidate = nil
    }

    mutating func accept(_ sample: SIMD3<Float>, metresPerUnit: Float,
                         captured: TimeInterval, now: TimeInterval, maxAge: TimeInterval = 0.18,
                         confirmationWindow: TimeInterval = 0.14) -> Bool {
        guard (0...maxAge).contains(now-captured), captured > (lastTracked ?? -.infinity),
              captured > (candidate?.time ?? -.infinity) else { return false }
        let dt = Float(captured-(lastTracked ?? captured))
        // Confirm initial acquisition, a return after loss, or an implausibly
        // large displacement with a second, nearby camera observation.
        let continuous = isFollowing(at: now) && previousRaw.map {
            simd_distance(sample,$0)*metresPerUnit <= 0.012 + 1.8*dt
        } == true
        if !continuous {
            let confirmed = candidate.map {
                let gap = captured-$0.time
                return gap <= confirmationWindow && simd_distance(sample,$0.position)*metresPerUnit <= 0.012 + 1.8*Float(gap)
            } == true
            guard confirmed else {
                candidate = (sample,captured)
                return false
            }
        }
        candidate = nil
        previousRaw = sample
        lastTracked = captured
        if let current = position {
            let delta = sample-current
            let distance = simd_length(delta)*metresPerUnit
            if distance > 0.0012 {
                // Suppress millimetre-scale noise, then shorten the time constant
                // for purposeful movement as the eye leaves the resting position.
                let moving = min(1,max(0,(distance-0.002)/0.016))
                let tau = 0.11 - 0.08*moving
                let weight = 1-exp(-min(0.05,dt > 0 ? dt : 1/30)/tau)
                position = current + weight*delta
            }
        } else { position = sample }
        return true
    }
}

/// A reliable eye pair gives us a point attached to the head. During a blink
/// we can still move that point with each newly tracked face transform.
struct FaceViewpointTracker {
    var usesFaceFallback = true {
        didSet {
            guard oldValue && !usesFaceFallback else { return }
            // A face-only observation cannot confirm an eyes-only acquisition.
            if source == .estimatingFace { filter.interrupt() }
            else { filter.requireConfirmation() }
        }
    }
    private(set) var filter = EyePoseFilter()
    private var anchorID: UUID?
    private var learnedMidpoint: SIMD4<Float>?
    private var source = EyeAlignment.State.searching

    private var lastHeadObservation = -Double.infinity

    @discardableResult
    mutating func observe(id: UUID, face: simd_float4x4, left: simd_float4x4,
                          right: simd_float4x4, eyesClosed: Bool, view: simd_float4x4,
                          mount: CameraMount, captured: TimeInterval, now: TimeInterval) -> SIMD3<Float>? {
        guard (0...0.18).contains(now-captured), captured > (filter.lastTracked ?? -.infinity) else { return nil }
        if anchorID != id {
            filter.requireConfirmation()
            learnedMidpoint = nil
            source = .reacquiring
            anchorID = id
        }
        let measured = eyesClosed ? nil : CameraMount.eyeMidpoint(left: left,right: right)
        guard measured != nil || usesFaceFallback else { return nil }
        let point = measured ?? learnedMidpoint ?? SIMD4(0,0,0,1)
        let offset = CameraMount.cameraOffset(of: point,face: face,view: view)
        guard let pose = mount.tablePosition(of: offset),
              filter.accept(pose,metresPerUnit: mount.metresPerUnit,captured: captured,now: now) else { return nil }
        lastHeadObservation = captured
        if let measured { learnedMidpoint = measured }
        source = measured == nil ? .estimatingFace : .following
        return offset
    }

    mutating func observeLandmark(_ offset: SIMD3<Float>, filmingLens: Bool, mount: CameraMount, captured: TimeInterval, now: TimeInterval) {
        guard filmingLens || captured-lastHeadObservation > 0.18, let position = mount.tablePosition(of: offset),
              filter.accept(position,metresPerUnit: mount.metresPerUnit,captured: captured,now: now,
                            maxAge: 0.35,confirmationWindow: 0.35) else { return }
        source = filmingLens ? .filmingLens : .estimatingBody
    }

    mutating func stopBodyEstimates() {
        if source == .estimatingBody { filter.interrupt() }
        else { filter.requireConfirmation() }
    }

    func state(at now: TimeInterval) -> EyeAlignment.State {
        if filter.isFollowing(at: now) { return source }
        if let last = filter.lastTracked, (0...0.8).contains(now-last) { return .reacquiring }
        return filter.position == nil ? .searching : .holding
    }

    mutating func interrupt() {
        filter.interrupt()
        lastHeadObservation = -.infinity
        learnedMidpoint = nil
        anchorID = nil
    }

    mutating func resetSession() {
        interrupt()
        filter = EyePoseFilter()
        source = .searching
    }
}

final class EyeAlignment: NSObject, ARSessionDelegate {
    enum State: Equatable {
        case off, permission, searching, following, estimatingFace, estimatingBody, filmingLens, reacquiring, holding, denied, unsupported, failed
        var hasLivePose: Bool { self == .following || self == .estimatingFace || self == .estimatingBody || self == .filmingLens }
        var enabled: Bool {
            switch self {
            case .permission, .searching, .following, .estimatingFace, .estimatingBody, .filmingLens, .reacquiring, .holding: return true
            default: return false
            }
        }
        var message: String {
            switch self {
            case .off: return "Use the front camera to follow your head."
            case .permission: return "Waiting for camera permission."
            case .searching: return "Look toward the inner camera."
            case .following: return "Following your eyes."
            case .estimatingFace: return "Using your face position to estimate eye height and distance."
            case .filmingLens: return "Following the filming lens between the two markers."
            case .estimatingBody: return "Estimating your viewpoint from your upper body."
            case .reacquiring: return "Looking for a fresh viewpoint."
            case .holding: return "Holding the last view. Face the camera to resume."
            case .denied: return "Allow camera access in Settings to use eye alignment."
            case .unsupported: return "Face tracking is unavailable on this device."
            case .failed: return "Camera unavailable. Turn eye alignment on to retry."
            }
        }
    }

    private(set) var state: State = .off {
        didSet { if state != oldValue { onStateChange?(state) } }
    }
    var onStateChange: ((State) -> Void)?
    private weak var viewLayer: CALayer?
    private var session: ARSession?
    private var requested = false
    private var foreground = false
    private var previousFrame: TimeInterval = -1
    private var lastSlot = -1
    private var interrupted = false
    private var viewpoint = FaceViewpointTracker()
    private let landmarks = CameraLandmarkDetector()
    private var usesBodyFallback = false
    private(set) var tracksFilmingLens = false
    private(set) var center = SeatedCenter()
    var eye: SIMD3<Float>? { tracksFilmingLens ? viewpoint.filter.position : viewpoint.filter.position.map(center.viewpoint) }

    func useFaceFallback(_ enabled: Bool) {
        guard viewpoint.usesFaceFallback != enabled else { return }
        viewpoint.usesFaceFallback = enabled
        expireStaleTracking(at: CACurrentMediaTime())
    }

    func configureLandmarks(bodyFallback: Bool, filmingLens: Bool) {
        guard bodyFallback != usesBodyFallback || filmingLens != tracksFilmingLens else { return }
        landmarks.reset()
        if filmingLens != tracksFilmingLens {
            viewpoint.resetSession()
            center.cancelPending()
        } else if !bodyFallback { viewpoint.stopBodyEstimates() }
        usesBodyFallback = bodyFallback
        tracksFilmingLens = filmingLens
        expireStaleTracking(at: CACurrentMediaTime())
    }

    func beginCentering(at now: TimeInterval) {
        guard state.hasLivePose, !tracksFilmingLens else { return }
        center.begin(at: now)
    }

    func updateCenter(at now: TimeInterval) {
        guard !tracksFilmingLens else { return }
        center.advance(at: now,eyeX: state.hasLivePose ? viewpoint.filter.position?.x : nil,
                       lastTracked: viewpoint.filter.lastTracked)
    }

    init(layer: CALayer) {
        viewLayer = layer
        super.init()
        if !ARFaceTrackingConfiguration.isSupported { state = .unsupported }
    }

    func setEnabled(_ enabled: Bool) {
        guard ARFaceTrackingConfiguration.isSupported else { state = .unsupported; return }
        requested = enabled
        guard enabled else {
            stopSession()
            viewpoint.resetSession()
            center = SeatedCenter()
            state = .off
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: startIfReady()
        case .notDetermined:
            state = .permission
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, self.requested else { return }
                    if granted { self.startIfReady() } else { self.fail(.denied) }
                }
            }
        default: fail(.denied)
        }
    }

    func setForeground(_ active: Bool) {
        foreground = active
        if active {
            if requested && AVCaptureDevice.authorizationStatus(for: .video) == .authorized { startIfReady() }
        } else {
            stopSession()
            if requested && state != .permission { state = eye == nil ? .searching : .holding }
        }
    }

    private func stopSession() {
        center.cancelPending()
        session?.delegate = nil
        session?.pause()
        session = nil
        previousFrame = -1
        lastSlot = -1
        interrupted = false
        landmarks.reset()
        viewpoint.interrupt()
    }

    private func fail(_ reason: State) {
        requested = false
        stopSession()
        viewpoint.resetSession()
        center = SeatedCenter()
        state = reason
    }

    private func startIfReady() {
        guard requested, foreground, session == nil else { return }
        let config = ARFaceTrackingConfiguration()
        let native = config.videoFormat
        if native.framesPerSecond > 30, let matched = ARFaceTrackingConfiguration.supportedVideoFormats.first(where: {
            $0.framesPerSecond == 30 && $0.captureDeviceType == native.captureDeviceType &&
            $0.captureDevicePosition == native.captureDevicePosition && $0.imageResolution == native.imageResolution
        }) { config.videoFormat = matched }
        config.maximumNumberOfTrackedFaces = 1
        config.isLightEstimationEnabled = false
        config.providesAudioData = false
        config.isWorldTrackingEnabled = false
        config.worldAlignment = .camera
        let next = ARSession()
        next.delegateQueue = .main
        next.delegate = self
        if #available(iOS 27, *) { next.viewLayer = viewLayer }
        session = next
        state = eye == nil ? .searching : .holding
        next.run(config)
    }

    /// Run after sampling, even if the camera mount or a new AR frame is unavailable.
    func expireStaleTracking(at now: TimeInterval) {
        guard session != nil, !interrupted else { return }
        state = viewpoint.state(at: now)
        if state == .holding { center.cancelPending() }
    }

    func takeSampleSlot(at now: TimeInterval) -> Bool {
        guard session != nil, !interrupted else { return false }
        let slot = Int(now*30)
        guard slot != lastSlot else { return false }
        lastSlot = slot
        return true
    }

    /// Face sampling runs on the display thread. Optional body inference uses one
    /// frame at a time on a worker queue. Camera images are processed on device.
    func update(mount: CameraMount, orientation: UIInterfaceOrientation, now: TimeInterval) {
        guard let session else { return }
        guard let frame = session.currentFrame, frame.timestamp > previousFrame else { return }
        previousFrame = frame.timestamp
        let face = tracksFilmingLens ? nil : frame.anchors.first { ($0 as? ARFaceAnchor)?.isTracked == true } as? ARFaceAnchor
        guard face != nil || usesBodyFallback || tracksFilmingLens else { return }
        let view: simd_float4x4
        var rotationAngle: CGFloat?
        if #available(iOS 27, *), let angle = session.viewRotationAngle {
            rotationAngle = angle
            view = frame.camera.viewMatrix(viewRotationAngle: angle)
        } else {
            guard orientation != .unknown else { return }
            view = frame.camera.viewMatrix(for: orientation)
        }
        var referenceEye: SIMD3<Float>?
        if let face {
            let expression = face.blendShapes
            let closed = (expression[.eyeBlinkLeft]?.floatValue ?? 0) > 0.85 &&
                         (expression[.eyeBlinkRight]?.floatValue ?? 0) > 0.85
            referenceEye = viewpoint.observe(id: face.identifier,face: face.transform,left: face.leftEyeTransform,
                                             right: face.rightEyeTransform,eyesClosed: closed,view: view,
                                             mount: mount,captured: frame.timestamp,now: now)
        }
        guard usesBodyFallback || tracksFilmingLens else { return }
        let filmingLens = tracksFilmingLens
        landmarks.sample(frame: frame,orientation: orientation,angle: rotationAngle,view: view,
                             anchorID: face?.identifier,eye: referenceEye,filmingLens: filmingLens) { [weak self] position,captured in
            self?.viewpoint.observeLandmark(position,filmingLens: filmingLens,mount: mount,captured: captured,now: CACurrentMediaTime())
        }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        guard session === self.session else { return }
        fail(.failed)
    }
    func sessionWasInterrupted(_ session: ARSession) {
        guard session === self.session else { return }
        interrupted = true
        landmarks.reset()
        viewpoint.interrupt()
        center.cancelPending()
        state = eye == nil ? .searching : .holding
    }
    func sessionInterruptionEnded(_ session: ARSession) {
        guard session === self.session else { return }
        stopSession()
        startIfReady()
    }
}
