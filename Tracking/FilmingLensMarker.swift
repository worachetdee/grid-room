import Vision
import simd

/// Both printed QR symbols are 28 mm squares with centers 100 mm apart.
enum FilmingLensMarker {
    static let leftCode = "GRIDROOM-LENS-A"
    static let rightCode = "GRIDROOM-LENS-B"

    static func center(of corners: [SIMD2<Float>]) -> SIMD3<Float>? {
        guard corners.count == 4 else { return nil }
        let a = corners[0], b = corners[1], c = corners[2], d = corners[3]
        func cross(_ u: SIMD2<Float>, _ v: SIMD2<Float>) -> Float { u.x*v.y-u.y*v.x }

        // A square's physical center bisects both diagonals in 3D. Their
        // perspective intersection gives each corner's depth relative to it.
        let diagonal = cross(c-a,d-b)
        guard abs(diagonal) > 0.00001 else { return nil }
        let t = cross(b-a,d-b)/diagonal, s = cross(b-a,c-a)/diagonal
        guard (0.15...0.85).contains(t), (0.15...0.85).contains(s) else { return nil }
        let p = SIMD3(a,1)*(2*(1-t)), q = SIMD3(b,1)*(2*(1-s))
        let r = SIMD3(c,1)*(2*t), v = SIMD3(d,1)*(2*s)
        let across = q-p, down = v-p
        let w = simd_length(across), h = simd_length(down)
        guard w > 0, h > 0, (0.7...1.4).contains(w/h),
              abs(simd_dot(across,down)/(w*h)) < 0.28 else { return nil }
        let depth = 0.028 / ((w+h)/2)
        guard (0.10...2.4).contains(depth) else { return nil }
        return (p+r)*(0.5*depth)
    }

    static func lens(between left: SIMD3<Float>?, and right: SIMD3<Float>?) -> SIMD3<Float>? {
        guard let left, let right, (0.075...0.125).contains(simd_distance(left,right)) else { return nil }
        return (left+right)/2
    }

    static func detect(_ image: CVPixelBuffer, geometry: TrackingImageGeometry) -> SIMD3<Float>? {
        let request = VNDetectBarcodesRequest()
        #if targetEnvironment(simulator)
        // The simulator lacks the neural inference context used by newer revisions.
        request.revision = VNDetectBarcodesRequestRevision1
        #endif
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cvPixelBuffer: image,orientation: geometry.orientation,options: [:])
        do { try handler.perform([request]) } catch { return nil }
        var left: SIMD3<Float>?, right: SIMD3<Float>?
        for code in request.results ?? [] {
            guard let text = code.payloadStringValue, text == leftCode || text == rightCode else { continue }
            let rays = [code.topLeft,code.topRight,code.bottomRight,code.bottomLeft].map(geometry.ray)
            guard let point = center(of: rays) else { continue }
            if text == leftCode {
                guard left == nil else { return nil }
                left = point
            } else {
                guard right == nil else { return nil }
                right = point
            }
        }
        return lens(between: left,and: right)
    }
}
