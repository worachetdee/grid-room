import SwiftUI

@MainActor final class RoomModel: ObservableObject {
    static let home = SIMD3<Float>(0,3.05,3.85)
    @Published var manualEye = home
    @Published var previewAngle = 90.0
    @Published var degrees = 90
    @Published var liveHinge = false
    @Published var needsLens = false
    @Published var edges = UIEdgeInsets.zero
    @Published var eyeState = EyeAlignment.State.off
    @Published var centerStatus = SeatedCenter.Status.ready
    @Published var readout = SIMD3<Int>(repeating: 0)
    @Published var tuning = RoomTuning.load() {
        didSet { if oldValue != tuning { tuning.save() } }
    }
    @Published var trackingOptions = RoomTrackingOptions() {
        didSet {
            guard oldValue != trackingOptions else { return }
            trackingOptions.save()
            trackingOptionsChanged()
        }
    }
    var trackingOptionsChanged: () -> Void = {}
    var toggleTracking: () -> Void = {}
    var center: () -> Void = {}
    var markLens: (CGPoint) -> Void = { _ in }
    var grab: (CGPoint) -> Bool = { _ in false }
    var drag: (CGPoint) -> Void = { _ in }
    var release: () -> Void = {}
}

struct RoomControls: View {
    @ObservedObject var model: RoomModel
    @State private var adjusting = false
    @State private var locating = false
    @State private var axis = RoomTuning.Axis.horizontal
    @State private var dragOrigin: SIMD3<Float>?
    @State private var depthOrigin: Float?
    @State private var draggingItem: Bool?
    @GestureState private var dragging = false
    @State private var fullScreen = false
    @ScaledMetric private var gutter: CGFloat = 16
    private let mint = Color(red: 0.48, green: 0.90, blue: 0.86)
    private let panelColor = Color(red: 0.035, green: 0.080, blue: 0.105).opacity(0.96)

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 3).updating($dragging) { _,state,_ in
                        state = true
                    }.onChanged { drag in
                        if draggingItem == nil { draggingItem = model.grab(drag.startLocation) }
                        if draggingItem == true { model.drag(drag.location); return }
                        guard !model.eyeState.enabled else { return }
                        let start = dragOrigin ?? model.manualEye
                        dragOrigin = start
                        let scale = Float(geometry.size.height)
                        model.manualEye.x = max(-2.5,min(2.5,start.x-Float(drag.translation.width)/scale*5))
                        model.manualEye.y = max(0.6,min(7,start.y-Float(drag.translation.height)/scale*5))
                    }.onEnded { drag in
                        if draggingItem == true { model.drag(drag.location) }
                        releaseDrag()
                    })
                    .onChange(of: dragging) { _,active in if !active { releaseDrag() } }
                    .simultaneousGesture(MagnificationGesture().onChanged { zoom in
                        guard !model.eyeState.enabled, draggingItem != true else { return }
                        let start = depthOrigin ?? model.manualEye.z
                        depthOrigin = start
                        model.manualEye.z = max(0.65,min(8,start/Float(zoom)))
                    }.onEnded { _ in depthOrigin = nil })
                    .simultaneousGesture(TapGesture().onEnded { fullScreen = false })
                    .accessibilityLabel("Show room controls")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { fullScreen = false }
                    .accessibilityHidden(!fullScreen)

                if !fullScreen { hud(height: geometry.size.height) }

                if locating {
                    Color.black.opacity(0.22).contentShape(Rectangle())
                        .gesture(SpatialTapGesture().onEnded { tap in
                            model.markLens(tap.location)
                            locating = false
                        })
                    VStack(spacing: 8) {
                        Text("Tap beside the inner camera.").font(.headline)
                        Button("Cancel") { locating = false }
                    }.padding().background(panelColor,in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }.foregroundStyle(.white).tint(mint).preferredColorScheme(.dark)
    }

    private func hud(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading,spacing: 3) {
                    Text("Grid Room").font(.system(size: 24,weight: .semibold,design: .rounded))
                    HStack(spacing: 6) {
                        Circle().fill(model.eyeState.hasLivePose ? mint : .secondary).frame(width: 6,height: 6)
                        Text(mode)
                        Text("·")
                        Text(model.degrees >= 178 ? "Overhead" : "\(model.degrees)° fold")
                    }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                Button { fullScreen = true } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .frame(width: 44,height: 44).background(panelColor,in: Circle())
                }.accessibilityLabel("Full screen")
                .accessibilityHint("Tap the room to show controls again.")
                Button {
                    adjusting.toggle()
                } label: {
                    Label(adjusting ? "Done" : "Tune",systemImage: adjusting ? "checkmark" : "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold)).padding(.horizontal,14).frame(minHeight: 44)
                        .background(panelColor,in: Capsule())
                }.accessibilityIdentifier("tune")
            }
            .padding(.horizontal,gutter).padding(.top,max(6,model.edges.top))
            .padding(.bottom,10)
            .background(LinearGradient(colors: [.black.opacity(0.72),.clear],startPoint: .top,endPoint: .bottom))
            Spacer(minLength: 0)
            if adjusting {
                ScrollView { tuningPanel.padding(14) }
                    .frame(maxWidth: 440)
                    .frame(height: min(height*0.51,model.liveHinge ? 277 : 323))
                    .background(panelColor,in: RoundedRectangle(cornerRadius: 18))
                    .padding(.horizontal,gutter)
            } else {
                VStack(spacing: 10) {
                    HStack {
                        ForEach(RoomTuning.Axis.allCases) { axis in
                            VStack(alignment: .leading,spacing: 3) {
                                Text(axis.label).font(.caption).foregroundStyle(.secondary)
                                Text(hasReadout ? "\(model.readout[axis.rawValue]) mm" : "—")
                                    .font(.subheadline.weight(.medium).monospacedDigit())
                                    .accessibilityIdentifier("pose-\(axis.rawValue)")
                            }.frame(maxWidth: .infinity,alignment: .leading)
                        }
                    }
                    HStack(spacing: 10) {
                        Button(action: model.toggleTracking) {
                            Label(model.eyeState.enabled ? "Stop tracking" : "Start tracking",systemImage: "eye")
                                .frame(maxWidth: .infinity,minHeight: 42)
                        }
                        .background(mint,in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(Color.black)
                        .disabled(model.eyeState == .unsupported)
                        .opacity(model.eyeState == .unsupported ? 0.55 : 1)
                        Button(action: model.center) {
                            Label(centerTitle,systemImage: "scope").frame(minHeight: 42)
                                .padding(.horizontal,12)
                        }.background(.white.opacity(0.10),in: RoundedRectangle(cornerRadius: 10))
                        .disabled(model.eyeState.enabled && (!model.eyeState.hasLivePose || model.trackingOptions.tracksFilmingLens) || centering)
                        .accessibilityIdentifier("center")
                    }.font(.subheadline.weight(.semibold))
                    if model.needsLens && model.eyeState.enabled {
                        Button("Locate inner camera") { locating = true }.font(.subheadline)
                    } else if model.eyeState == .denied {
                        Link("Allow camera in Settings",destination: URL(string: UIApplication.openSettingsURLString)!)
                    } else {
                        Text(hint).font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(13).frame(maxWidth: 440)
                .background(panelColor,in: RoundedRectangle(cornerRadius: 18))
                .padding(.horizontal,gutter)
            }
        }
        .padding(.bottom,max(6,model.edges.bottom))
        .padding(.leading,model.edges.left).padding(.trailing,model.edges.right)
    }

    private func releaseDrag() {
        model.release()
        draggingItem = nil
        dragOrigin = nil
    }

    private var tuningPanel: some View {
        VStack(alignment: .leading,spacing: 10) {
            HStack {
                Text("View offset").font(.headline)
                Spacer()
                Button("Reset tuning") { model.tuning = RoomTuning() }.font(.caption)
            }
            Picker("Offset axis",selection: $axis) {
                ForEach(RoomTuning.Axis.allCases) { Text($0.label).tag($0) }
            }.pickerStyle(.segmented)
            HStack(spacing: 12) {
                nudge(-1)
                Slider(value: Binding(get: { Double(offset) },set: { model.tuning.offset(axis,to: Int($0.rounded())) }),
                       in: -150...150, step: 1)
                    .accessibilityLabel("\(axis.label) offset")
                nudge(1)
                Text("\(offset) mm").monospacedDigit().frame(minWidth: 63,alignment: .trailing)
                    .accessibilityIdentifier("offset")
            }
            HStack {
                Text("Lateral sensitivity")
                Spacer()
                Text(String(format: "%.2f×",model.tuning.sensitivity)).monospacedDigit()
            }
            Slider(value: Binding(get: { model.tuning.sensitivity },set: { model.tuning.setSensitivity($0) }),
                   in: 0.25...2, step: 0.05).accessibilityLabel("Lateral sensitivity")
            if !model.liveHinge {
                HStack {
                    Text("Preview fold")
                    Spacer()
                    Button("90°") { model.previewAngle = 90 }
                    Button("180°") { model.previewAngle = 180 }
                }
                Slider(value: $model.previewAngle,in: 65...180,step: 1)
                    .accessibilityLabel("Preview fold")
            }
            if model.eyeState.enabled {
                Button("Locate inner camera") { locating = true }
                    .disabled(!model.liveHinge)
            }
            Divider()
            Picker("Tracking target",selection: $model.trackingOptions.tracksFilmingLens) {
                Text("Viewer").tag(false)
                Text("Filming camera").tag(true)
            }.pickerStyle(.segmented)
            if model.trackingOptions.tracksFilmingLens {
                Text("Center the printed card on the recording lens and face both codes toward the Duo.")
                    .font(.caption)
                if let card = Bundle.main.url(forResource: "FilmingLensCard",withExtension: "pdf") {
                    ShareLink(item: card) { Label("Share lens card",systemImage: "square.and.arrow.up") }
                }
            } else {
                viewerFallbacks
            }
            Toggle("Keep room visible",isOn: $model.trackingOptions.keepsRoomVisible)
                .accessibilityHint("Keep the last viewpoint clear while the camera searches.")
        }.font(.subheadline)
    }

    @ViewBuilder private var viewerFallbacks: some View {
        Toggle("Face & head fallback",isOn: $model.trackingOptions.usesFaceFallback)
            .accessibilityHint("Use head movement when the eyes are unclear.")
        Toggle("Shoulder & torso fallback",isOn: $model.trackingOptions.usesBodyFallback)
            .accessibilityHint("Estimate your viewpoint from visible shoulders or calibrated hips.")
    }

    private func nudge(_ step: Int) -> some View {
        Button { model.tuning.offset(axis,to: offset+step) } label: {
            Image(systemName: step < 0 ? "minus.circle" : "plus.circle")
                .font(.title3).frame(minWidth: 34,minHeight: 40)
        }.accessibilityLabel(step < 0 ? "Subtract one millimetre" : "Add one millimetre")
        .disabled(abs(offset+step) > RoomTuning.limit)
    }
    private var offset: Int { model.tuning.millimetres[axis.rawValue] }
    private var hasReadout: Bool { model.eyeState != .permission && model.eyeState != .searching }
    private var mode: String {
        switch model.eyeState {
        case .filmingLens: return "Filming lens"
        case .following: return "Live eyes"
        case .estimatingFace: return "Face estimate"
        case .estimatingBody: return "Body estimate"
        case .reacquiring: return model.trackingOptions.tracksFilmingLens ? "Reacquiring markers" : "Reacquiring viewer"
        case .searching, .permission: return model.trackingOptions.tracksFilmingLens ? "Finding markers" : "Acquiring eyes"
        case .holding: return "Last tracked pose"
        default: return "Manual"
        }
    }
    private var centering: Bool {
        if case .countdown = model.centerStatus { return true }
        return false
    }
    private var centerTitle: String {
        if case .countdown(let n) = model.centerStatus { return "Center in \(n)s" }
        return "Center view"
    }
    private var hint: String {
        if model.trackingOptions.tracksFilmingLens {
            switch model.eyeState {
            case .holding,.searching,.reacquiring: return "Point both markers toward the Duo."
            case .off: return "Start tracking to follow the printed lens card."
            case .filmingLens: return model.eyeState.message
            default: break
            }
        }
        if model.centerStatus == .retry { return "Look toward the camera and center again." }
        if centering { return "Sit straight and hold still." }
        if model.eyeState == .following { return "Drag the cube across the fold, then lean to see its depth." }
        if model.eyeState == .unsupported || model.eyeState == .off {
            return "Drag cube to move · Drag grid to lean · Pinch for distance"
        }
        return model.eyeState.message
    }
}
