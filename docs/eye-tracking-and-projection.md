# Eye tracking and projection across a fold

Grid Room paints two views of one cube. From the tracked seat, each pixel lies on a line from the viewer's eye position through a point on that cube. The floor grid gives the viewer a fixed reference. Once you release the cube on the lower screen, leaning reveals its height above the grid.

![The lower screen viewed from the center and from the left. The cube changes shape in the image while its floor outline occupies the same grid cells.](lower-screen-parallax.jpg)

## From camera measurements to a seat position

The app tracks one face. It averages the two ARKit eye positions, transforms that midpoint into camera coordinates, then uses the lens location and hinge angle to express the eye in the room. The origin is at the center of the hinge. The x-axis runs right along the hinge, y points up from the table, and z points toward the seated viewer. One room unit is half the unfolded display height.

The tracker samples up to 30 times per second. In **Live eyes** mode it remembers the eye midpoint in the face anchor's coordinate system. During a blink or an invalid eye reading, **Face estimate** applies the current head rotation and translation to that saved point. If the first usable frames contain only a tracked face, it starts from the anchor's center. The same motion filter feeds both screens in either mode. The app discards the learned offset when the face anchor changes or the camera session stops. [ARKit face coordinates](https://developer.apple.com/documentation/arkit/arfaceanchor)

**Tune → Face & head fallback** controls whether face-only readings can update the viewpoint. An independent **Shoulder & torso fallback** can supply **Body estimate** when higher-priority readings drop out. Turn both fallbacks off for eyes-only tracking. **Tune → Keep room visible** controls how the room appears during that wait. All three switches default to on for new installations. An upgrade honors a saved eyes-only preference.

If the camera loses all enabled viewpoint sources, the room holds its last viewpoint and you can still drag the cube. After about 0.35 seconds the status changes to **Reacquiring viewer**, then to **Last tracked pose** after 0.8 seconds. With **Keep room visible** off, the upper screen also blurs at that point and during initial acquisition. Two consistent observations from an enabled source can restore tracking. The app processes camera data on the device.

Tap **Center view** while seated straight to set the horizontal origin. Measured eye height and distance still determine how much of the cube's top and sides you see. **Tune** scales sideways movement first, then applies horizontal, height, and depth offsets. Each offset spans ±150 mm in 1 mm steps. The physical display scale is estimated, so these are approximate corrections. [Tracking implementation](../Tracking/EyeAlignment.swift) · [Offset and sensitivity settings](../App/RoomTuning.swift)

## Upper-body fallback

The same front-camera stream feeds a Vision body-pose request. With a single person in view, the tracker uses a confident shoulder pair, or a previously calibrated hip pair. Before calibration, shoulder width supplies a rough distance. When it sees a face and body together it learns the apparent body width and the offset to the eyes for that seat. Turning sideways can foreshorten the shoulders and affect the estimate. For a demo, start facing the Duo with both shoulders visible. [Apple Vision body pose](https://developer.apple.com/documentation/vision/vndetecthumanbodyposerequest)

Body detection runs periodically alongside reliable face readings and up to ten times per second during a dropout. The detector processes one image at a time off the display thread. Fresh eye or face readings take precedence over delayed body results. Calibration clears on camera interruptions, changes of face anchor or a tracking target change.

## Filming-camera viewpoint

Select **Filming camera** to track the active recording lens of another device. The card places a 28 mm QR square on each side of the lens, with 100 mm between their centers. The app projects the four corners of each square onto calibrated camera rays. Their diagonal intersection and known edge length determine each center in 3D. A pair with a plausible separation supplies the midpoint at the card opening. Center the opening on the lens and keep the card close to its front surface. [Printable filming lens card](../App/Resources/FilmingLensCard.pdf)

The lens target uses its physical table coordinates directly. Seated centering, viewer sensitivity, and eye offsets apply only to the viewer. Losing either marker holds the last viewpoint while the Duo searches. **Keep room visible** controls whether the upper panel blurs during a loss. At full opening, both tracking targets use the overhead plan.

## Why the lower screen shows depth

At a half fold, each SceneKit camera uses an off-axis projection through the four edges of its own glass panel. Both cameras share the same eye position. A point on the lower glass projects onto itself from every seat. A point above it projects onto different pixels as the viewer moves. That difference makes the cube appear to hover and keeps its floor outline anchored.

For a folded device, let **E** be the tracked eye and **P** a point on the cube. On the lower glass, where height is zero, the projected point **G** lies at

```text
t = E.y / (E.y − P.y)
G = E + t × (P − E)
```

If this ray meets the base plane beyond the hinge, the app intersects it with the raised glass. At the hinge both panels share the same edge, so a cube that straddles the fold can appear on both panels at once. As the opening goes from 160° to 178°, the projection blends toward parallel overhead rays. At 178° and above, one top-down view fills the display. [Room camera and projection](../App/RoomProjection.swift) · [Hinge angle and flat transition](../Tracking/FoldProjection.swift)

## Keeping the cube under the finger

When you touch the cube, the app estimates the visible surface point under your finger and remembers its height. On each drag update, it finds the touched pixel on the appropriate glass panel and casts a ray through it from the eye. Intersecting that ray with a horizontal plane at the remembered height gives the new grab position. The app translates the cube by that amount, within the room bounds. The same calculation runs if the viewpoint changes while your finger is down. On release, the cube keeps its world position. [Picking a cube face](../App/RoomGeometry.swift) · [Updating a drag](../App/RoomController.swift)

## Check the effect on a Duo

| Action | What to look for |
| --- | --- |
| Half-fold the phone, start tracking, then center while sitting straight. | The horizontal readout settles near zero with the horizontal offset set to zero. |
| Drag the cube to the lower screen and lift your finger. Lean sideways while keeping the phone still. | The floor outline stays on the same grid cells. The cube shifts relative to that outline and reveals a different amount of its side. |
| Drag a visible face slowly across the hinge and back. | The grabbed part follows your finger through the seam. The rest of the cube can span both screens. |
| Open the phone fully and lean again. | The view becomes a single overhead plan. The cube and floor outline align from above. |
| Half-fold again, close your eyes briefly, and lean while the inner camera can see your face. | The status can switch to **Face estimate**. The readouts and cube perspective continue to follow your head. |
| With **Keep room visible** on, cover the inner camera for more than a second and drag the cube. | The room stays clear, the cube follows your finger, and the status shows **Last tracked pose**. Uncover the lens and lean to see perspective updates resume. |
| Turn **Keep room visible** off during that dropout. | The upper panel displays **Eyes not detected**. Switching it on again clears the overlay immediately. |

The simulator can reproduce the first three views using **Tune → 90°** and a drag on empty space for a simulated lean. Use **180°** for the flat view. A physical device is needed to check the camera, lens placement, and hinge readings together. [Projection tests](../Tests/RoomTests.swift) · [Gesture and rendering tests](../UITests/RoomUITests.swift)
