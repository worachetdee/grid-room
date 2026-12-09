# Experiment timeline

Touchline began with a finger on a football and a goal on the other half of a folded iPhone Duo. Grid Room grew out of a question the game left open. Could an object appear to hover above the lower glass, stay under a finger as it crossed the hinge, and still look solid to someone filming it?

## November 20–21, 2026 · Touchline

| Experiment | What happened |
| --- | --- |
| Kick across the fold | The first sketch explored two people sharing the folded screen. The first playable prototype narrowed that to one player against an AI goalkeeper. A straight flick drove the ball forward and a hook at the end of the stroke added spin and curve. |
| Make two screens read as one pitch | The lower half stayed top-down so the ball was easy to touch. The goal view followed the hinge angle so the grass met at the crease. Opening the Duo flat gave the player one overhead pitch. |
| Move the seat, keep the field still | The front camera estimated the midpoint between the player’s eyes. Leaning changed the view through the raised glass. Feedback led to reversing the sideways response and adding **Center view** so a player sitting straight could set a neutral position. Sustained tracking loss blurred the goal panel and displayed **Eyes not detected**. |
| Make a curved shot worth taking | Stronger kicks climbed, dipped, and bent late. A lit corner was worth two points, and the keeper shaded the side of the previous shot. A simulator gesture test produced both a keeper save and a two-point corner goal. |

The first physical build exposed a signing problem. Configuring the development team allowed Touchline to install on the Duo, where 15 unit tests passed. The gesture test exercised the shot and scoring logic. Judging the illusion from a player’s seat still required a person at the device.

## December 9, 2026 · From turf to a test room

**Touchline field pass.** Leaning back could make the distant goal look hazy. The original stadium used distance fog, while tracking loss triggered a separately labeled blur. The later pitch used repeating ryegrass grain, field-scale chalk, mowing stripes, and worn turf in front of the keeper. These simulator views show the same pitch flat and half folded.

![Touchline in the simulator. At 180 degrees the ball and goal are overhead. At 90 degrees the keeper faces the player while the ball stays on the overhead kicking surface.](touchline-fold-comparison.jpg)

**Grid Room, build 1.** A separate app replaced the stadium with an edge-to-edge grid, a hovering amber cube, and an outline on the floor. Manual lean, fold preview, and millimetre offsets made it possible to change one variable at a time. Dragging the cube exposed a flaw the football game had hidden. On the raised panel the cube showed its side faces. On the overhead lower panel it looked like a flat square.

**Grid Room, build 2.** Both panels began rendering the same rigid cube from the same eye position, each through the edges of its own glass. A drag carried the grabbed point across the hinge at its original height. The check was to release the cube on the lower screen and lean. Its side face changed width while the floor outline stayed on the same grid cells. Fully opening the phone still produced a single overhead plan. This was the first version published in the public repository. [Build 2 commit](https://github.com/worachetdee/grid-room/commit/708101972a75d920732bfb88f7ac1fd23c4ccfb9)

![Two simulator views after releasing the cube on the lower screen. A simulated lean to the left reveals more of its side above the fixed outline.](lower-screen-parallax.jpg)

## December 9, 2026 · Choosing whose viewpoint to render

| Public commit time in Japan | Experiment | Result |
| --- | --- | --- |
| 11:35 · Build 3 | Could a blink leave the room responsive? | With the face still visible, head position and rotation carried the last reliable eye midpoint through a blink. Losing the whole face held the last view for 0.8 seconds before the upper panel blurred. [Build 3 commit](https://github.com/worachetdee/grid-room/commit/165d8e661bf0351cd16a1ee2b4d166a270487a3f) |
| 13:30 · Build 4 | Could the player keep dragging during a longer dropout? | **Face & head fallback** controlled which observations could move the viewpoint. **Keep room visible** independently kept the scene clear and draggable while the viewpoint was held. A relaunch test verified that both choices persisted. [Build 4 commit](https://github.com/worachetdee/grid-room/commit/23ee4158843153545fe82e778d3fbb75facde720) |
| 13:49 · Build 5 | Could the room follow a viewer whose face left the frame? | Two visible shoulders supplied an approximate viewpoint. Seeing the face and torso together calibrated the estimate and allowed a visible hip pair to take over later. Fresh eye or face readings took priority when they returned. [Body tracking implementation](../Tracking/UpperBodyTracking.swift) |
| 13:49 · Build 5 | Could a second phone record the illusion from its own position? | **Filming camera** used two printed QR markers mounted around the recording lens. Their 3D midpoint drove both panels, so the filmer could move their head without changing the recorded perspective. [Build 5 commit](https://github.com/worachetdee/grid-room/commit/d4364bdd43ae068936bb5fb771e4887a8a6af8cf) · [Printable lens card](../App/Resources/FilmingLensCard.pdf) |

Build 5 launched on the Duo and passed 16 device tests. One test decoded the bundled card and recovered its known distance from a rendered image. Shoulder detection was also checked on a sample photograph. The remaining physical check is to mount the printed card around a real recording lens, film a sideways move with the cube at rest, and check that its outline stays on the same grid cells while its visible faces change. A second shot dragging it across the hinge can reveal a break in the silhouette. [Device test source](../Tests/CameraLandmarkTests.swift) · [Filming instructions](../README.md#film-a-demo-with-another-phone-or-camera)
