import SceneKit
import simd

/// Scene coordinates are expressed in half-screen heights. The hinge is the x axis,
/// the near glass is y = 0, and positive z points towards the viewer.
struct FoldProjection {
    static let overheadTransition: Float = 0.28
    var elevation: Float = 38 * .pi/180
    var aspect: Float
    var seam: Float
    var opening: Float

    var trackedEye: SIMD3<Float>?
    // A little tolerance accommodates a fully open hinge that reports just under 180°.
    private static let flatOpening: Float = 178 * .pi/180
    private static let hologramOpening: Float = 160 * .pi/180
    var isFlat: Bool { opening >= Self.flatOpening }
    var hologramWeight: Float {
        let t = min(1,max(0,(Self.flatOpening-opening)/(Self.flatOpening-Self.hologramOpening)))
        return t*t*(3-2*t)
    }
    var eye: SIMD3<Float> {
        let seated = trackedEye ?? SIMD3(0,4.9*sin(elevation),4.9*cos(elevation))
        let overhead = SIMD3<Float>(0,3,seam)
        return simd_mix(overhead,seated,SIMD3(repeating: hologramWeight))
    }
    private var tilt: Float { (.pi - min(.pi,max(0,opening))) * hologramWeight }
    var farUp: SIMD3<Float> { SIMD3(0,sin(tilt),-cos(tilt)) }
    var farNormal: SIMD3<Float> { SIMD3(0,cos(tilt),sin(tilt)) }
    // At an edge-on or rear-facing angle there is no visible front surface to project onto.
    var farFacesViewer: Bool { simd_dot(farNormal,eye) > 0.025 }

    func configureOverhead(_ node: SCNNode, wholePitch: Bool) {
        let front = 1 + seam
        let back = wholePitch ? seam - 1 : 0
        node.simdTransform = simd_float4x4(columns: (
            SIMD4(1,0,0,0), SIMD4(0,0,-1,0), SIMD4(0,1,0,0), SIMD4(0,3,(front+back)/2,1)))
        node.camera?.usesOrthographicProjection = true
        node.camera?.orthographicScale = Double(front-back)/2
    }

    func configureGoalHalf(_ node: SCNNode) {
        guard let camera = node.camera else { return }
        let right = SIMD4<Float>(1,0,0,0)
        let nearClip = Float(camera.zNear), farClip = Float(camera.zFar)
        let transform = simd_float4x4(columns: (right,SIMD4(farUp,0),SIMD4(farNormal,0),SIMD4(eye,1)))
        let scale = nearClip / max(0.025,simd_dot(farNormal,eye))
        let lower = -simd_dot(farUp,eye) * scale
        let upper = lower + (1-seam) * scale
        let offAxis = simd_float4x4(columns: (
            SIMD4(nearClip/(aspect*scale),0,0,0), SIMD4(0,2*nearClip/(upper-lower),0,0),
            SIMD4(-eye.x/aspect,(upper+lower)/(upper-lower),-(farClip+nearClip)/(farClip-nearClip),-1),
            SIMD4(0,0,-2*farClip*nearClip/(farClip-nearClip),0)))
        node.simdTransform = transform
        camera.projectionTransform = SCNMatrix4(offAxis)
    }

    // Give raised objects overhead sightlines at the crease, gradually restoring
    // their physical height towards the goal. This keeps the silhouette connected across both panels.
    static let alignFarGeometry = """
    #pragma body
    float3 viewer = scn_frame.inverseViewTransform[3].xyz;
    if (scn_frame.projectionTransform[3][3] < 0.5) {
        float4 world = scn_node.modelTransform * _geometry.position;
        float atSeam = smoothstep(-\(overheadTransition), 0.0, world.z);
        float panelUp = scn_frame.inverseViewTransform[2].y;
        float atFlat = smoothstep(\(cos(Float.pi - hologramOpening)), 1.0, panelUp);
        float overhead = mix(atSeam, 1.0, atFlat);
        world.xz += (viewer.xz - world.xz) * (world.y / viewer.y) * overhead;
        _geometry.position = scn_node.inverseModelTransform * world;
    }
    """

}
