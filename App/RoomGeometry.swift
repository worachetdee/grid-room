import simd

/// Stage points run from (0,0) at top left to (1,1) at bottom right.
/// World units are half the unfolded display height; positive z is toward the seat.
struct RoomGeometry: Equatable {
    static let cubeHalf: Float = 0.087
    static let hover: Float = 0.055
    static let yaw: Float = 0.36
    let halfWidth: Float
    let front: Float
    let upperEdge: SIMD3<Float>
    let flat: Bool

    init(_ projection: FoldProjection) {
        halfWidth = projection.aspect
        front = 1+projection.seam
        upperEdge = projection.farUp*(1-projection.seam)
        flat = projection.isFlat
    }

    var back: Float { flat ? upperEdge.z : min(0,upperEdge.z)-0.80 }
    var backHeight: Float { flat ? 0 : upperEdge.y*0.44 }
    private var cubeExtent: Float { Self.cubeHalf*(cos(Self.yaw)+sin(Self.yaw)) }

    func clamped(_ position: SIMD2<Float>) -> SIMD2<Float> {
        let xLimit = max(0,halfWidth-cubeExtent)
        let rearLimit = max(back,front-2)+cubeExtent
        return SIMD2(min(xLimit,max(-xLimit,position.x)),min(front-cubeExtent,max(rearLimit,position.y)))
    }

    func contact(at screen: SIMD2<Float>, item: SIMD2<Float>, size: SIMD2<Float>,
                 projection: FoldProjection) -> SIMD3<Float>? {
        if screen.y < (1-projection.seam)/2 && !flat && !projection.farFacesViewer { return nil }
        var low = SIMD2<Float>(repeating: .infinity)
        var high = -low
        for dx in [-Self.cubeHalf,Self.cubeHalf] {
            for dz in [-Self.cubeHalf,Self.cubeHalf] {
                let x = item.x + cos(Self.yaw)*dx + sin(Self.yaw)*dz
                let z = item.y - sin(Self.yaw)*dx + cos(Self.yaw)*dz
                for height in [Self.hover,Self.hover+2*Self.cubeHalf] {
                    if let point = projection.stagePoint(SIMD3(x,height,z)) {
                        low = simd_min(low,point)
                        high = simd_max(high,point)
                    }
                }
            }
        }
        guard low.x.isFinite else { return nil }
        let center = (low+high)/2
        let radius = simd_max((high-low)/2 + 3/size,22/size)
        let delta = abs(screen-center)
        guard delta.x <= radius.x, delta.y <= radius.y else { return nil }

        // Probe horizontal slices from the top face down. A plane hit inside
        // the rotated square estimates the visible surface under the finger.
        let c = cos(Self.yaw), s = sin(Self.yaw)
        for i in 0...8 {
            let height = Self.hover + 2*Self.cubeHalf*(1-Float(i)/8)
            guard height < projection.eye.y,
                  let hit = projection.tablePosition(for: screen,atHeight: height) else { continue }
            let d = hit-item
            if abs(c*d.x-s*d.y) <= Self.cubeHalf, abs(s*d.x+c*d.y) <= Self.cubeHalf {
                return SIMD3(d.x,height,d.y)
            }
        }
        // Within the touch margin, retain a screen offset to the lower face.
        return SIMD3(0,Self.hover,0)
    }
}
