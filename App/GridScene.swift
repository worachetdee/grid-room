import SceneKit
import UIKit

/// One open room is rendered through both panels. The floor is the tabletop
/// (y = 0), the fold is z = 0, and one unit is half the unfolded display height.
final class GridScene {
    let scene = SCNScene()
    private let shell = SCNNode()
    private let item = SCNNode()
    private let targetRing = SCNNode()
    private(set) var geometry: RoomGeometry?
    private(set) var itemLocation = SIMD2<Float>(0.06,-0.38)
    private lazy var groundMaterial = gridMaterial(axes: "xz", base: "0.020,0.058,0.077")
    private lazy var rearMaterial = gridMaterial(axes: "xy", base: "0.028,0.077,0.100")
    private lazy var sideMaterial = gridMaterial(axes: "zy", base: "0.020,0.055,0.080")
    private lazy var ceilingMaterial = gridMaterial(axes: "xz", base: "0.015,0.041,0.065")
    private typealias Point = SIMD3<Float>

    init() {
        scene.background.contents = UIColor(red: 0.025, green: 0.052, blue: 0.078, alpha: 1)
        scene.rootNode.addChildNode(shell)
        let gold = solid(UIColor(red: 1, green: 0.74, blue: 0.29, alpha: 1))
        let cube = SCNNode()
        let h = RoomGeometry.cubeHalf
        let block = SCNBox(width: CGFloat(2*h), height: CGFloat(2*h), length: CGFloat(2*h),
                           chamferRadius: 0.002)
        block.materials = [0.30, 0.22, 0.16, 0.24, 0.43, 0.16].map {
            solid(UIColor(red: $0, green: $0*0.72, blue: $0*0.36, alpha: 1))
        }
        cube.addChildNode(SCNNode(geometry: block))
        for a in [-h,h] {
            for b in [-h,h] {
                for (p,q) in [(Point(-h,a,b),Point(h,a,b)), (Point(a,-h,b),Point(a,h,b)),
                              (Point(a,b,-h),Point(a,b,h))] {
                    cube.addChildNode(rod(p,q,radius: 0.0028,material: gold))
                }
            }
        }
        let marker = cube.flattenedClone()
        marker.simdPosition = Point(0,h+RoomGeometry.hover,0)
        marker.eulerAngles.y = RoomGeometry.yaw
        item.addChildNode(marker)

        let foot = SCNNode()
        let dimGold = solid(UIColor(red: 0.59, green: 0.43, blue: 0.21, alpha: 1))
        for a in [-h,h] {
            foot.addChildNode(rod(Point(a,0,-h),Point(a,0,h),radius: 0.0016,material: dimGold))
            foot.addChildNode(rod(Point(-h,0,a),Point(h,0,a),radius: 0.0016,material: dimGold))
        }
        foot.simdPosition = Point(marker.simdPosition.x,0.002,marker.simdPosition.z)
        foot.eulerAngles.y = marker.eulerAngles.y
        item.addChildNode(foot)
        scene.rootNode.addChildNode(item)
        moveItem(to: itemLocation)

        let target = SCNTorus(ringRadius: 0.056, pipeRadius: 0.002)
        let ink = solid(UIColor(red: 0.62,green: 0.87,blue: 0.88,alpha: 1))
        target.materials = [ink]
        targetRing.geometry = target
        targetRing.eulerAngles.x = .pi/2
        scene.rootNode.addChildNode(targetRing)
    }

    func moveItem(to position: SIMD2<Float>) {
        itemLocation = geometry?.clamped(position) ?? position
        item.simdPosition = Point(itemLocation.x,0,itemLocation.y)
    }

    func fit(_ opening: RoomGeometry) {
        guard opening != geometry else { return }
        geometry = opening
        moveItem(to: itemLocation)
        shell.childNodes.forEach { $0.removeFromParentNode() }
        let w = opening.halfWidth, back = opening.back, front = opening.front
        let top = opening.upperEdge, h = opening.backHeight
        face([Point(-w,0,front),Point(w,0,front),Point(w,0,back),Point(-w,0,back)],groundMaterial)
        targetRing.isHidden = opening.flat
        guard !opening.flat else { return }
        targetRing.simdPosition = Point(0,h/2,back+0.002)
        targetRing.simdScale = Point(repeating: min(1,h/0.16))
        face([Point(-w,0,back),Point(w,0,back),Point(w,h,back),Point(-w,h,back)],rearMaterial)
        for x in [-w,w] {
            face([Point(x,0,0),Point(x,0,back),Point(x,h,back),Point(x,top.y,top.z)],sideMaterial)
        }
        face([Point(-w,top.y,top.z),Point(w,top.y,top.z),Point(w,h,back),Point(-w,h,back)],ceilingMaterial)
    }

    private func face(_ points: [Point],_ material: SCNMaterial) {
        let sources = [SCNGeometrySource(vertices: points.map(SCNVector3.init)),
                       SCNGeometrySource(textureCoordinates: [CGPoint(x:0,y:0),CGPoint(x:1,y:0),
                                                              CGPoint(x:1,y:1),CGPoint(x:0,y:1)])]
        let triangles = SCNGeometryElement(indices: [UInt16(0),1,2,0,2,3],primitiveType: .triangles)
        let mesh = SCNGeometry(sources: sources,elements: [triangles])
        mesh.materials = [material]
        let face = SCNNode(geometry: mesh)
        shell.addChildNode(face)
    }

    private func solid(_ color: UIColor) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = color
        material.isDoubleSided = true
        return material
    }

    private func gridMaterial(axes: String, base: String) -> SCNMaterial {
        let material = solid(.white)
        material.shaderModifiers = [.geometry: """
        #pragma varyings
        float3 roomPosition;
        #pragma body
        out.roomPosition = _geometry.position.xyz;
        """]
        material.shaderModifiers?[.surface] = """
        #pragma declaration
        float roomGrid(float2 cell, float weight) {
            float2 edge = abs(fract(cell + 0.5) - 0.5) / max(fwidth(cell), float2(0.0001));
            return 1.0 - smoothstep(weight,weight+0.9,min(edge.x,edge.y));
        }
        #pragma body
        float2 uv = _surface.diffuseTexcoord;
        float2 metric = in.roomPosition.\(axes);
        float fine = roomGrid(metric / 0.08,0.22);
        float major = roomGrid(metric / 0.32,0.42);
        float2 border = min(uv,1.0-uv)/max(fwidth(uv),float2(0.00001));
        float rim = 1.0-smoothstep(0.5,2.0,min(border.x,border.y));
        float3 base = float3(\(base))*(0.84+0.16*sin(uv.y*3.14159));
        _surface.diffuse.rgb = base + fine*float3(0.017,0.082,0.106)
                                    + major*float3(0.034,0.14,0.17) + rim*float3(0.11,0.40,0.43);
        """
        return material
    }

    private func rod(_ p: Point,_ q: Point,radius: Float,material: SCNMaterial) -> SCNNode {
        let axis = q-p
        let cylinder = SCNCylinder(radius: CGFloat(radius), height: CGFloat(simd_length(axis)))
        cylinder.radialSegmentCount = 8
        cylinder.materials = [material]
        let node = SCNNode(geometry: cylinder)
        node.simdPosition = (p+q)/2
        node.simdOrientation = simd_quatf(from: Point(0,1,0),to: simd_normalize(axis))
        return node
    }
}
