import Foundation
import simd

struct RoomTrackingOptions: Equatable {
    var usesFaceFallback: Bool
    var usesBodyFallback: Bool
    var tracksFilmingLens: Bool
    var keepsRoomVisible: Bool
    private static let lensKey = "trackFilmingLens"
    private static let faceKey = "useFaceTrackingFallback"
    private static let bodyKey = "useUpperBodyFallback"
    private static let visibleKey = "keepRoomVisibleOnTrackingLoss"

    init(defaults: UserDefaults = .standard) {
        tracksFilmingLens = defaults.bool(forKey: Self.lensKey)
        usesFaceFallback = defaults.object(forKey: Self.faceKey) as? Bool ?? true
        // Honor a saved eyes-only choice when upgrading from a face-only build.
        usesBodyFallback = defaults.object(forKey: Self.bodyKey) as? Bool ?? usesFaceFallback
        keepsRoomVisible = defaults.object(forKey: Self.visibleKey) as? Bool ?? true
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(tracksFilmingLens,forKey: Self.lensKey)
        defaults.set(usesFaceFallback,forKey: Self.faceKey)
        defaults.set(usesBodyFallback,forKey: Self.bodyKey)
        defaults.set(keepsRoomVisible,forKey: Self.visibleKey)
    }

    func showsLossNotice(in state: EyeAlignment.State) -> Bool {
        !keepsRoomVisible && (state == .searching || state == .holding)
    }
}

struct RoomTuning: Equatable, Codable {
    enum Axis: Int, CaseIterable, Identifiable {
        case horizontal, height, depth
        var id: Self { self }
        var label: String { ["Horizontal", "Height", "Depth"][rawValue] }
    }

    private(set) var millimetres = SIMD3<Int>(repeating: 0)
    private(set) var sensitivity = 1.0
    static let limit = 150
    private static let key = "roomViewTuning"

    mutating func offset(_ axis: Axis, to value: Int) {
        millimetres[axis.rawValue] = max(-Self.limit, min(Self.limit, value))
    }

    mutating func setSensitivity(_ value: Double) {
        guard value.isFinite else { return }
        sensitivity = min(2, max(0.25, value))
    }

    /// Apply corrections after seated calibration and before fold projection.
    /// Axes are table-right, up, and toward the seated viewer respectively.
    func apply(to eye: SIMD3<Float>, metresPerUnit: Float) -> SIMD3<Float> {
        let shift = SIMD3<Float>(millimetres) / (1000 * metresPerUnit)
        let result = SIMD3(eye.x * Float(sensitivity), eye.y, eye.z) + shift
        return SIMD3(result.x, max(0.13, result.y), result.z)
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        var tuning = Self()
        guard let data = defaults.data(forKey: key),
              let saved = try? JSONDecoder().decode(Self.self, from: data) else { return tuning }
        for axis in Axis.allCases { tuning.offset(axis, to: saved.millimetres[axis.rawValue]) }
        tuning.setSensitivity(saved.sensitivity)
        return tuning
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}
