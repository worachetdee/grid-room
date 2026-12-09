import SceneKit
import simd

extension FoldProjection {
    private var baseUp: SIMD3<Float> { SIMD3(0,0,-1) }

    // Homogeneous eye (C,w). At normal folds w=1 and C is the tracked eye.
    // As the phone opens, the common optical centre recedes vertically towards
    // infinity. At w=0 both panels give the exact overhead plan.
    private var opticalCenter: SIMD3<Float> {
        SIMD3(eye.x*hologramWeight,eye.y,eye.z*hologramWeight)
    }

    /// Two windows onto the same unmodified geometry. The bounds of each
    /// window are measured from the hinge, in its own physical glass plane.
    func configureRoomCamera(_ node: SCNNode, upper: Bool) {
        guard let camera = node.camera else { return }
        let up = upper ? farUp : baseUp
        let normal = upper ? farNormal : SIMD3<Float>(0,1,0)
        let bottom = upper ? 0 : -(1+seam)
        let top = upper || isFlat ? 1-seam : 0
        let halfSpan = (top-bottom)/2
        let center = up*((top+bottom)/2)
        let w = hologramWeight
        let offset = opticalCenter - w*center
        let d = simd_dot(normal,offset)
        guard d > 0.005 else { return }
        node.simdTransform = simd_float4x4(columns: (
            SIMD4(1,0,0,0), SIMD4(up,0), SIMD4(normal,0), SIMD4(center+offset,1)))
        let near = Float(camera.zNear)
        let far = max(Float(32),d+4)
        camera.zFar = Double(far)
        // Clip w = d*(1-w) - w*viewZ. Using homogeneous coordinates keeps the
        // transition to parallel rays finite. Preserve the near/far depth range.
        let constant = d*(1-w)
        let nearW = constant+w*near, farW = constant+w*far
        let depthScale = -(farW+nearW)/(far-near)
        camera.projectionTransform = SCNMatrix4(simd_float4x4(columns: (
            SIMD4(d/aspect,0,0,0), SIMD4(0,d/halfSpan,0,0),
            SIMD4(-offset.x/aspect,-simd_dot(offset,up)/halfSpan,depthScale,-w),
            SIMD4(0,0,near*depthScale-nearW,constant))))
    }

    /// A hovering point can project onto the upper glass even when its foot is
    /// on the lower half. Select the panel by the ray's intersection with glass.
    func stagePoint(_ p: SIMD3<Float>) -> SIMD2<Float>? {
        let c = opticalCenter
        let ray = c - hologramWeight*p
        if ray.y > 0.0001 {
            let baseHit = (c.y*p - p.y*c)/ray.y
            if isFlat || baseHit.z >= 0 {
                return SIMD2((1+baseHit.x/aspect)/2,(1-seam+baseHit.z)/2)
            }
        }
        let depth = simd_dot(ray,farNormal)
        guard farFacesViewer, depth > 0.0001 else { return nil }
        let glass = (simd_dot(c,farNormal)*p - simd_dot(p,farNormal)*c)/depth
        return SIMD2((1+glass.x/aspect)/2,(1-seam-simd_dot(glass,farUp))/2)
    }

    /// Intersect the eye ray through the touched pixel with the plane of the
    /// grabbed face. Rays from either panel coincide along the physical hinge.
    func tablePosition(for screen: SIMD2<Float>, atHeight height: Float) -> SIMD2<Float>? {
        let alongGlass = 1-seam-2*screen.y
        let upper = alongGlass > 0 && !isFlat
        guard !upper || farFacesViewer else { return nil }
        let glass = SIMD3((2*screen.x-1)*aspect,0,0) + alongGlass*(upper ? farUp : baseUp)
        let ray = opticalCenter-hologramWeight*glass
        guard abs(ray.y) > 0.0001 else { return nil }
        let t = (height-glass.y)/ray.y
        guard 1-hologramWeight*t > 0.0001 else { return nil }
        let hit = glass+t*ray
        return SIMD2(hit.x,hit.z)
    }
}
