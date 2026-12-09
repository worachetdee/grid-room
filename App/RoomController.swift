import SceneKit
import SwiftUI
import UIKit

final class RoomController: UIViewController {
    private let stage = UIView()
    private let room = GridScene()
    private let panels = [SCNView(), SCNView()]
    private let cameras = [SCNNode(), SCNNode()]
    private let loss = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
    private let lossLabel = UILabel()
    private let model = RoomModel()
    private lazy var controls = UIHostingController(rootView: RoomControls(model: model))
    private lazy var tracker = EyeAlignment(layer: view.layer)
    private var displayLink: CADisplayLink?
    private var layout: FoldLayout?
    private var physicalOpening: Float?
    private var receivedHinge = false
    private var markedLens: CGPoint?
    private var previousProjection: FoldProjection?
    private var grip: (finger: SIMD2<Float>, offset: SIMD2<Float>, contact: SIMD3<Float>)?
    private var nextReadout: TimeInterval = 0
    private var visible = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.addSubview(stage)
        for (panel,cameraNode) in zip(panels,cameras) {
            let camera = SCNCamera()
            camera.zNear = 0.02
            camera.zFar = 32
            camera.automaticallyAdjustsZRange = false
            cameraNode.camera = camera
            room.scene.rootNode.addChildNode(cameraNode)
            panel.scene = room.scene
            panel.pointOfView = cameraNode
            panel.antialiasingMode = .multisampling2X
            panel.isUserInteractionEnabled = false
            stage.addSubview(panel)
        }
        loss.isHidden = true
        loss.isUserInteractionEnabled = false
        let label = lossLabel
        label.text = "Eyes not detected"
        label.textColor = .white
        label.font = .preferredFont(forTextStyle: .headline)
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        loss.contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: loss.contentView.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: loss.contentView.centerYAnchor)
        ])
        stage.addSubview(loss)
        controls.safeAreaRegions = []
        controls.view.backgroundColor = .clear
        addChild(controls)
        stage.addSubview(controls.view)
        controls.didMove(toParent: self)

        model.eyeState = tracker.state
        tracker.useFaceFallback(model.trackingOptions.usesFaceFallback)
        applyTrackingTarget()
        model.trackingOptionsChanged = { [weak self] in
            guard let self else { return }
            self.tracker.useFaceFallback(self.model.trackingOptions.usesFaceFallback)
            self.applyTrackingTarget()
            self.loss.isHidden = !self.model.trackingOptions.showsLossNotice(in: self.model.eyeState)
        }
        tracker.onStateChange = { [weak self] state in
            guard let self else { return }
            self.model.eyeState = state
            self.loss.isHidden = !self.model.trackingOptions.showsLossNotice(in: state)
            self.view.setNeedsLayout()
        }
        model.toggleTracking = { [weak self] in
            guard let self else { return }
            self.tracker.setEnabled(!self.tracker.state.enabled)
        }
        model.center = { [weak self] in
            guard let self else { return }
            if self.tracker.state.enabled { self.tracker.beginCentering(at: CACurrentMediaTime()) }
            else { self.model.manualEye = RoomModel.home }
        }
        model.markLens = { [weak self] point in
            guard let self else { return }
            self.markedLens = FoldLayout.screenPoint(point,in: self.stage)
            self.view.setNeedsLayout()
        }
        model.grab = { [weak self] point in self?.grab(at: point) ?? false }
        model.drag = { [weak self] point in
            guard let self, self.grip != nil, let projection = self.previousProjection else { return }
            self.grip?.finger = self.normalized(point)
            self.updateGrip(projection)
        }
        model.release = { [weak self] in self?.grip = nil }
        if #available(iOS 27.1, *) {
            view.addInteraction(UIHingeInteraction { [weak self] _,update in
                guard let self else { return }
                self.physicalOpening = update.hinge.flatMap { hinge in
                    if hinge.status == .fullyOpen { return Float.pi }
                    return hinge.angle.isFinite ? Float(hinge.angle) : nil
                }
                if self.physicalOpening != nil { self.receivedHinge = true }
                self.view.setNeedsLayout()
            })
        }
        NotificationCenter.default.addObserver(self,selector: #selector(suspend),name: UIApplication.willResignActiveNotification,object: nil)
        NotificationCenter.default.addObserver(self,selector: #selector(resume),name: UIApplication.didBecomeActiveNotification,object: nil)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let geometry = FoldLayout.measure(view: view,stage: stage,physicalOpening: physicalOpening,markedLensOnScreen: markedLens)
        layout = geometry
        let live = physicalOpening != nil || receivedHinge || geometry.hasHingeRegion
        if model.liveHinge != live { model.liveHinge = live }
        if model.needsLens != geometry.needsLens { model.needsLens = geometry.needsLens }
        if model.edges != geometry.insets { model.edges = geometry.insets }
        loss.frame = CGRect(x: 0,y: 0,width: geometry.size.width,height: geometry.split)
        controls.view.frame = stage.bounds
        previousProjection = nil
        drawRoom()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        visible = true
        let link = CADisplayLink(target: self,selector: #selector(tick))
        link.preferredFramesPerSecond = 60
        link.add(to: .main,forMode: .common)
        displayLink = link
        if UIApplication.shared.applicationState == .active { resume() } else { suspend() }
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        visible = false
        suspend()
        displayLink?.invalidate()
        displayLink = nil
    }
    @objc private func suspend() { grip = nil; tracker.setForeground(false); displayLink?.isPaused = true }
    @objc private func resume() { tracker.setForeground(visible); displayLink?.isPaused = !visible }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        if let layout, let mount = layout.mount, tracker.takeSampleSlot(at: now) {
            tracker.update(mount: mount,orientation: layout.orientation,now: now)
        }
        tracker.expireStaleTracking(at: now)
        tracker.updateCenter(at: now)
        if model.centerStatus != tracker.center.status { model.centerStatus = tracker.center.status }
        drawRoom()
    }

    private func applyTrackingTarget() {
        let options = model.trackingOptions
        tracker.configureLandmarks(bodyFallback: options.usesBodyFallback,filmingLens: options.tracksFilmingLens)
        lossLabel.text = options.tracksFilmingLens ? "Camera markers not detected" : "Eyes not detected"
    }

    private func drawRoom() {
        guard let layout, layout.metresPerUnit > 0, layout.size.width > 0 else { return }
        let size = layout.size
        let opening = physicalOpening ?? (model.liveHinge ? .pi : Float(model.previewAngle)*Float.pi/180)
        let degrees = Int((opening*180/Float.pi).rounded())
        if model.degrees != degrees { model.degrees = degrees }
        var projection = FoldProjection(aspect: Float(size.width/size.height),
                                        seam: Float(1-2*layout.split/size.height),opening: opening)
        let raw = tracker.state.enabled ? (tracker.eye ?? model.manualEye) : model.manualEye
        let adjusted = tracker.tracksFilmingLens && tracker.state.enabled ? raw : model.tuning.apply(to: raw,metresPerUnit: layout.metresPerUnit)
        projection.trackedEye = adjusted
        let now = CACurrentMediaTime()
        if now >= nextReadout {
            let mm = SIMD3<Int>((adjusted * (1000*layout.metresPerUnit)).rounded(.toNearestOrAwayFromZero))
            if model.readout != mm { model.readout = mm }
            nextReadout = now + 0.1
        }
        if let previousProjection, projection.aspect == previousProjection.aspect,
           projection.seam == previousProjection.seam, projection.opening == previousProjection.opening,
           projection.eye == previousProjection.eye { return }
        let flat = projection.isFlat
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        if previousProjection == nil || flat != previousProjection?.isFlat {
            let split = layout.split
            panels[0].frame = flat ? stage.bounds : CGRect(x: 0,y: split,width: size.width,height: size.height-split)
            panels[1].frame = CGRect(x: 0,y: 0,width: size.width,height: split)
        }
        room.fit(RoomGeometry(projection))
        updateGrip(projection)
        panels[1].isHidden = flat || !projection.farFacesViewer
        projection.configureRoomCamera(cameras[0],upper: false)
        if !panels[1].isHidden { projection.configureRoomCamera(cameras[1],upper: true) }
        SCNTransaction.commit()
        previousProjection = projection
    }

    private func normalized(_ point: CGPoint) -> SIMD2<Float> {
        SIMD2(Float(point.x/stage.bounds.width),Float(point.y/stage.bounds.height))
    }

    private func grab(at point: CGPoint) -> Bool {
        guard let projection = previousProjection, let geometry = room.geometry else { return false }
        let finger = normalized(point), item = room.itemLocation
        let size = SIMD2(Float(stage.bounds.width),Float(stage.bounds.height))
        guard let contact = geometry.contact(at: finger,item: item,size: size,projection: projection),
              let anchor = projection.stagePoint(SIMD3(item.x,0,item.y)+contact) else { return false }
        grip = (finger,anchor-finger,contact)
        return true
    }

    private func updateGrip(_ projection: FoldProjection) {
        guard let grip else { return }
        let height = min(grip.contact.y,max(RoomGeometry.hover,projection.eye.y-0.01))
        guard let position = projection.tablePosition(for: grip.finger+grip.offset,atHeight: height) else { return }
        room.moveItem(to: position-SIMD2(grip.contact.x,grip.contact.z))
    }
}
