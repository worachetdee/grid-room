import UIKit

/// Positions the two panels and maps the optical centre into the same tabletop
/// coordinates on both the inner display and a conventional iPhone.
@MainActor struct FoldLayout {
    let size: CGSize
    let split: CGFloat
    let hasHingeRegion: Bool
    let needsLens: Bool
    let insets: UIEdgeInsets
    let mount: CameraMount?
    let metresPerUnit: Float
    let orientation: UIInterfaceOrientation

    static func measure(view: UIView, stage: UIView, physicalOpening: Float?,
                        markedLensOnScreen: CGPoint?) -> Self {
        var division: CGRect?
        if #available(iOS 27.1, *) {
            division = view.reservedRegions(kind: .division,options: [.includeInactive]).first?.frame
        }
        // Rotate the stage when the hardware hinge runs vertically in view coordinates.
        let rotated = division.map { $0.height > $0.width } ?? false
        let b = view.bounds
        let size = rotated ? CGSize(width: b.height,height: b.width) : b.size
        stage.bounds = CGRect(origin: .zero,size: size)
        stage.center = CGPoint(x: b.midX,y: b.midY)
        stage.transform = rotated ? CGAffineTransform(rotationAngle: .pi/2) : .identity
        var split = division.map { stage.convert($0,from: view).midY } ?? size.height/2
        split = min(size.height*0.85,max(size.height*0.15,split))
        let hasHingeRegion = division != nil
        var lensInStage: CGPoint?
        if #available(iOS 27.1, *) {
            // The inner camera's occlusion appears when the camera is active.
            // Strip interaction margins to locate the lens on either panel.
            let active = view.reservedRegions(kind: .occlusion)
            let regions = active.isEmpty ? view.reservedRegions(kind: .occlusion,options: [.includeInactive]) : active
            let candidates = regions.map { region in
                let core = region.frame.inset(by: region.margins)
                return core.isEmpty ? region.frame : core
            }.filter { !$0.isEmpty && b.contains(CGPoint(x: $0.midX,y: $0.midY)) }
            if candidates.count == 1, let rect = candidates.first {
                lensInStage = stage.convert(CGPoint(x: rect.midX,y: rect.midY),from: view)
            }
        }
        if let marked = markedLensOnScreen, let window = view.window, let screen = window.windowScene?.screen {
            let point = stage.convert(window.convert(marked,from: screen.fixedCoordinateSpace),from: window)
            if stage.bounds.contains(point), hasHingeRegion { lensInStage = point }
        }
        let safe = stage.convert(view.safeAreaLayoutGuide.layoutFrame, from: view)
        let insets = UIEdgeInsets(top: max(0,safe.minY), left: max(0,safe.minX), bottom: max(0,size.height-safe.maxY), right: max(0,size.width-safe.maxX))
        let scene = view.window?.windowScene
        let orientation: UIInterfaceOrientation
        if #available(iOS 26, *) { orientation = scene?.effectiveGeometry.interfaceOrientation ?? .unknown }
        else { orientation = scene?.interfaceOrientation ?? .unknown }
        let ppi: CGFloat = hasHingeRegion ? 430 : 460
        let metres = Float(size.height/2 * (scene?.screen.nativeScale ?? 1) * 0.0254 / ppi)
        let mount: CameraMount? = {
            guard scene != nil, metres > 0 else { return nil }
            // On the inner screen, wait for the actual camera occlusion rather than
            // assuming which panel carries the lens. On a slab use the top safe area.
            let lens: CGPoint
            if let known = lensInStage { lens = known }
            else if hasHingeRegion { return nil }
            else {
                lens = stage.convert(CGPoint(x: view.bounds.midX,y: view.safeAreaInsets.top/2),from: view)
            }
            let halfHeight = size.height/2
            let offset = SIMD2(Float((lens.x-size.width/2)/halfHeight),Float((split-lens.y)/halfHeight))
            return CameraMount(lens: offset, metresPerUnit: metres,
                               opening: hasHingeRegion ? (physicalOpening ?? .pi) : .pi, stageRotated: rotated)
        }()
        return Self(size: size, split: split, hasHingeRegion: hasHingeRegion,
                    needsLens: hasHingeRegion && lensInStage == nil, insets: insets,
                    mount: mount, metresPerUnit: metres, orientation: orientation)
    }

    static func screenPoint(_ point: CGPoint, in stage: UIView) -> CGPoint? {
        guard let window = stage.window, let screen = window.windowScene?.screen else { return nil }
        return window.convert(stage.convert(point,to: window),to: screen.fixedCoordinateSpace)
    }
}
