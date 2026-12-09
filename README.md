# Grid Room

A standalone Swift and SceneKit demo of eye-tracked perspective on a folding iPhone. Drag the amber cube across the hinge, release it on the lower screen, then lean sideways. Its floor outline stays fixed to the glass while you see a different side of the cube.

![Two simulator views of the same cube on the lower screen. Leaning left reveals more of its side while the floor outline stays in place.](docs/lower-screen-parallax.jpg)

The two screenshots use manual eye positions. On a compatible iPhone, ARKit supplies the midpoint between your eyes. Moving your head changes the perspective. Looking sideways with your head still keeps the viewpoint steady.

The [experiment timeline](docs/experiment-timeline.md) follows the prototype from Touchline’s first curved kick to a room that can follow the lens filming it.

## Run

This project was built with Xcode 27.2 and targets iOS 17 or later. The checked-in Xcode project includes the shared **GridRoom** scheme.

```sh
git clone https://github.com/worachetdee/grid-room.git
cd grid-room
open GridRoom.xcodeproj
```

- **Simulator.** Choose an iPhone simulator and press **Run**. Open **Tune**, select **90°**, and close the panel. Drag the cube onto the lower screen. Drag empty grid space sideways to simulate leaning.
- **Physical Duo.** Select the app target in Xcode. Under **Signing & Capabilities**, choose your development team and an available bundle identifier. Select the device and press **Run**. Half-fold the phone, tap **Start tracking**, and allow camera access. If **Locate inner camera** appears, tap beside the inner lens. Sit straight, tap **Center view**, and hold still for two seconds. Drag the cube down, release it, and lean.
- **Tests.** Select an iPhone simulator and choose **Product → Test** (⌘U). The suite checks the camera geometry and exercises dragging across the fold, changing viewpoint, and saving offsets.

## Controls

- The display edges form the opening of the room. Tap the expand icon beside **Tune** for a clear view from edge to edge. Tap the room to restore the controls.
- **Drag the amber cube** by a visible face and slide it across the hinge in either direction. Release it on the lower glass, then lean left and right. The floor outline stays in place while your viewpoint changes which faces you see. Both halves use the same eye position.
- **Manual preview** starts with the camera off. Drag empty grid space to lean, drag vertically to change eye height, and pinch to change distance.
- **Start tracking** requests front-camera access. Sit straight and tap **Center view** to capture your horizontal centre after two seconds. Tracking and filtering run on the device. The app discards camera frames after use.
- **Tune → Face & head fallback** uses your face position and head rotation when the eye readings drop out. The status reads **Face estimate** while this is active. Turn off both viewer fallbacks for eyes-only updates.
- **Tune → Shoulder & torso fallback** follows the midpoint of two visible shoulders. While your face is visible, the app learns your proportions. If it also sees your hips, it can keep estimating from the hips alone. **Body estimate** identifies this lower-precision viewpoint.
- **Tune → Keep room visible** keeps both screens clear and the cube draggable when tracking drops out. The view holds the last known position until tracking returns. Before the first reading, it uses the manual viewpoint. Turn this switch off to show the upper-screen blur during acquisition and after 0.8 seconds of tracking loss. On a fresh install, both viewer fallbacks and **Keep room visible** are on. An upgrade preserves an existing eyes-only choice. Each switch persists independently.
- **Tune** lets you select horizontal, height, or depth offset. Drag the slider for coarse adjustment or tap minus or plus for 1 mm steps within ±150 mm. Positive offsets move the effective viewpoint right, up, or toward the viewer. Lateral sensitivity scales the calibrated sideways lean from 0.25× to 2×. Settings apply live and persist between launches. **Reset tuning** restores zero offsets and 1× sensitivity.
- The three readouts show the adjusted viewpoint in approximate millimetres relative to the hinge. Conversion uses the estimated physical display scale. **Center view** preserves tuning. In manual mode it returns the simulated viewer to the starting seat.
- On a Duo the app uses the hardware hinge and inner-camera location. If prompted, tap **Locate inner camera**, then tap beside its lens. On a conventional iPhone or simulator, the tuning panel has a fold preview slider. At full opening the whole room switches to an overhead plan.

## Film a demo with another phone or camera

1. Print the [filming lens card](App/Resources/FilmingLensCard.pdf) at **100%**. Its scale line should measure 50 mm. You can also share or print the PDF from **Tune → Filming camera → Share lens card**.
2. Cut out the center opening and mount the card flat around the lens you will actually record through. The two codes face the Duo. Keep the recording phone on that lens throughout the shot.
3. Half-fold the Duo, select **Tune → Filming camera**, close Tune, and tap **Start tracking** if the camera is off. When **Filming lens** appears, move the recording camera sideways. Both screens now project the room from that lens position. Tap **Full screen** on the Duo to hide the controls.
4. Keep both codes in the Duo's view. If either disappears, the last projection holds until the pair returns. Choose **Tune → Viewer** to return to eye and body tracking.

## How the hover works

The cube floats 0.055 half-screen heights above its floor outline. Each panel renders the same rigid cube through a window aligned with its physical glass. Both windows use the calibrated midpoint between the eyes, so the rays agree at the hinge and the floor grid on the lower glass stays fixed. As the hinge opens from 160° to 178°, the view blends into a single overhead plan.

A grab estimates the point on the cube under the finger. On either half, the app casts a ray through the touched pixel and intersects it with a horizontal plane at the original grab height. It updates this intersection as the finger, eye position, or hinge moves. Releasing fixes the cube in the room.

For the projection equations, camera calibration, and a hands-on check of the effect, see the [eye tracking and projection guide](docs/eye-tracking-and-projection.md).

## Source

| File | Responsibility |
| --- | --- |
| [EyeAlignment.swift](Tracking/EyeAlignment.swift) | ARKit session, eye midpoint, camera-to-table mapping, pose filtering, loss handling and seated centering |
| [UpperBodyTracking.swift](Tracking/UpperBodyTracking.swift) | Vision shoulder and hip detection, calibration and camera-image coordinates |
| [FilmingLensMarker.swift](Tracking/FilmingLensMarker.swift) | Estimates the recording lens position from the printed marker pair |
| [FoldLayout.swift](Tracking/FoldLayout.swift) | Physical split, stage rotation, lens location and approximate display scale |
| [FoldProjection.swift](Tracking/FoldProjection.swift) | Shared hinge geometry, seated viewpoint and transition to a flat display |
| [RoomProjection.swift](App/RoomProjection.swift) | Eye-dependent cameras for both panes, hinge-aligned projection and inverse touch rays |
| [RoomTuning.swift](App/RoomTuning.swift) | Applies lateral sensitivity to the centered pose, then adds three offsets in table coordinates |
| [RoomController.swift](App/RoomController.swift) | Connects frames, fold geometry, tuning and scene cameras |
| [GridScene.swift](App/GridScene.swift) | Room geometry, grid materials and depth references |
| [RoomGeometry.swift](App/RoomGeometry.swift) | Fits the opening to the panel edges, estimates the grabbed surface point and maps a drag back to the floor at a fixed hover height |
| [RoomControls.swift](App/RoomControls.swift) | Manual gestures, readouts, camera controls and tuning panel |

Grid Room originated as a standalone preview of the eye-tracking mechanism in the Touchline football prototype. All sources needed to build this app are included here.
