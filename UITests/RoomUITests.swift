import XCTest

final class RoomUITests: XCTestCase {
    func testDragCubeAcrossHingeAndBackInFullScreen() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["tune"].tap()
        app.buttons["Reset tuning"].tap()
        app.buttons["90°"].tap()
        app.buttons["tune"].tap()
        app.buttons["Full screen"].tap()
        XCTAssertTrue(app.buttons["tune"].waitForNonExistence(timeout: 2))
        // Locate the visible amber edges so this exercises touch picking and
        // the rendered result, including the colour and shape on both panels.
        func cubeCenter() throws -> CGVector {
            let image = try XCTUnwrap(app.screenshot().image.cgImage)
            let w = 180, h = Int(Double(w)*Double(image.height)/Double(image.width))
            var pixels = [UInt8](repeating: 0,count: 4*w*h)
            try pixels.withUnsafeMutableBytes { bytes in
                let context = try XCTUnwrap(CGContext(data: bytes.baseAddress,width: w,height: h,
                    bitsPerComponent: 8,bytesPerRow: 4*w,space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(image,in: CGRect(x: 0,y: 0,width: w,height: h))
            }
            var xs = 0, ys = 0, hits = 0
            for i in stride(from: 0,to: pixels.count,by: 4) {
                let r = Int(pixels[i]), g = Int(pixels[i+1]), b = Int(pixels[i+2])
                if r > 145 && r > g+24 && g > b+35 {
                    xs += i/4 % w; ys += i/4 / w; hits += 1
                }
            }
            XCTAssertGreaterThan(hits,15)
            return CGVector(dx: Double(xs)/Double(max(1,hits)*w),dy: Double(ys)/Double(max(1,hits)*h))
        }
        func drag(_ from: CGVector, _ x: Double, _ y: Double) {
            app.coordinate(withNormalizedOffset: from).press(forDuration: 0.1,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x,dy: y)))
        }
        let start = try cubeCenter()
        XCTAssertLessThan(start.dy,0.5)
        drag(start,0.34,0.72)
        let lower = try cubeCenter()
        XCTAssertEqual(lower.dx,0.34,accuracy: 0.06)
        XCTAssertEqual(lower.dy,0.72,accuracy: 0.06)
        snapshot("Cube on lower glass",app)
        // Simulate a sideways lean by dragging empty space after releasing
        // the cube. Its image should shift against the stationary lower grid.
        drag(CGVector(dx: 0.09,dy: 0.55),0.72,0.55)
        let leaned = try cubeCenter()
        XCTAssertGreaterThan(leaned.dx-lower.dx,0.025)
        XCTAssertEqual(leaned.dy,lower.dy,accuracy: 0.025)
        snapshot("Lower glass after leaning",app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5,dy: 0.55)).tap()
        app.buttons["center"].tap()
        app.buttons["Full screen"].tap()
        let recentered = try cubeCenter()
        XCTAssertEqual(recentered.dx,lower.dx,accuracy: 0.012)
        drag(recentered,0.66,0.32)
        let upper = try cubeCenter()
        XCTAssertEqual(upper.dx,0.66,accuracy: 0.06)
        XCTAssertEqual(upper.dy,0.32,accuracy: 0.06)
        snapshot("Edge to edge room",app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5,dy: 0.55)).tap()
        XCTAssertTrue(app.buttons["tune"].exists)
        XCTAssertEqual(app.staticTexts["pose-0"].label,"0 mm")
    }

    func testManualPoseFoldAndPersistentTuning() {
        let app = XCUIApplication()
        app.launch()
        let tune = app.buttons["tune"]
        XCTAssertTrue(tune.waitForExistence(timeout: 10))
        tune.tap()
        app.buttons["Reset tuning"].tap()
        app.buttons["90°"].tap()
        app.buttons["Add one millimetre"].tap()
        XCTAssertEqual(app.staticTexts["offset"].label,"1 mm")
        app.buttons["Depth"].tap()
        app.buttons["Subtract one millimetre"].tap()
        XCTAssertEqual(app.staticTexts["offset"].label,"-1 mm")
        app.buttons["180°"].tap()
        tune.tap()
        XCTAssertTrue(app.staticTexts["Overhead"].exists)
        snapshot("Flat room",app)
        app.terminate()
        app.launch()
        tune.tap()
        XCTAssertEqual(app.staticTexts["offset"].label,"1 mm")
        app.buttons["Depth"].tap()
        XCTAssertEqual(app.staticTexts["offset"].label,"-1 mm")
        snapshot("Tuning",app)
        app.buttons["Reset tuning"].tap()
        tune.tap()
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.32,dy: 0.44))
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.68,dy: 0.44))
        left.press(forDuration: 0.1,thenDragTo: right)
        XCTAssertNotEqual(app.staticTexts["pose-0"].label,"0 mm")
        app.buttons["center"].tap()
        XCTAssertTrue(app.staticTexts["pose-0"].wait(for: \.label,toEqual: "0 mm",timeout: 2))
        snapshot("Folded room",app)
    }

    func testTrackingSwitchesPersistAfterRelaunch() throws {
        let app = XCUIApplication()
        func openTrackingOptions() {
            app.launch()
            app.buttons["tune"].tap()
            app.scrollViews.firstMatch.swipeUp()
        }
        openTrackingOptions()
        app.buttons["Viewer"].tap()
        let face = app.switches["Face & head fallback"]
        let visible = app.switches["Keep room visible"]
        let body = app.switches["Shoulder & torso fallback"]
        let originalBody = try XCTUnwrap(body.value as? String)
        let originalFace = try XCTUnwrap(face.value as? String)
        let originalVisible = try XCTUnwrap(visible.value as? String)
        func flip(_ toggle: XCUIElement) {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93,dy: 0.5)).tap()
        }
        flip(body)
        flip(face)
        XCTAssertEqual(visible.value as? String,originalVisible)
        flip(visible)
        app.terminate()
        openTrackingOptions()
        XCTAssertEqual(body.value as? String,originalBody == "1" ? "0" : "1")
        XCTAssertEqual(face.value as? String,originalFace == "1" ? "0" : "1")
        XCTAssertEqual(visible.value as? String,originalVisible == "1" ? "0" : "1")
        flip(face)
        flip(body)
        flip(visible)
        app.buttons["Filming camera"].tap()
        XCTAssertTrue(app.buttons["Share lens card"].exists)
        XCTAssertFalse(body.exists)
        app.terminate()
        openTrackingOptions()
        XCTAssertTrue(app.buttons["Share lens card"].exists)
        app.buttons["Viewer"].tap()
        XCTAssertTrue(body.exists)
    }

    private func snapshot(_ name: String,_ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
