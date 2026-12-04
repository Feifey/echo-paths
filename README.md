# Echo Paths: prototype

A spatial audio and haptic wayfinding app for blind and low-vision visitors. It needs an iPhone with LiDAR (a Pro model).

## Accessibility

Built to work with VoiceOver, Voice Control, Dynamic Type, Increase Contrast, Reduce Motion, Mono Audio and other iOS accessibility settings, and to meet WCAG 2.2 AA. See [ACCESSIBILITY.md](ACCESSIBILITY.md) for the full checklist and what still needs testing on a device.

## Onboarding

On first launch, a 7-step walkthrough reads itself aloud, or speaks through VoiceOver when it's on:

1. Welcome
2. How to hold the phone (like a flashlight, at chest height)
3. Headphone check: play a sound from the left, ahead, and right
4. Feel the taps: far, very close, facing your goal, arrived
5. The three modes
6. Saving places with a helper
7. Camera note, then **Start**

The camera only turns on after **Start**. Replay the walkthrough from **More → How it works**. For a demo, use it to explain the app before the blindfolded walk.

## Modes

| Mode | What it does |
|---|---|
| **Sense** | Works like a haptic cane. The phone taps faster and harder as an obstacle in a body-wide corridor ahead gets closer, from 3 m in. The floor and ceiling are ignored. |
| **Path** | Plays a ping from the most open direction. Follow the sound. It says "Blocked" when every direction is closer than 1 m. |
| **Guide** | Guides you to a saved point. 3D sound comes from the point's direction and gets higher in pitch when you face it, a soft tap means you're on course, the distance is spoken every 8 s, and it announces when you arrive. Obstacle taps still warn you. |

**Buttons**
- **What's ahead?** speaks the surface type at the center of the screen (door, wall, seat, table, window, floor) and its distance, using the LiDAR scan.
- **Mark** saves a named point, either *what you're pointing at* or *where you're standing*.
- **Points** lists saved points. Tap one to start guiding there, or swipe to delete it.
- **More** has Save map (keeps the scan and points after the app closes), Load saved map, and Show scan mesh.

Wear headphones (AirPods work best) so the direction of the sound is clear.

## Running it on the iPhone

1. Install **Xcode** from the Mac App Store and open it once.
2. Double-click `EchoPaths.xcodeproj`.
3. In Xcode, click **EchoPaths** (blue icon, top left), then **Signing & Capabilities**:
   - **Team**: choose **Add an Account…** and sign in with your Apple ID, then pick your *(Personal Team)*.
   - If it complains about the **Bundle Identifier**, change it to something unique, such as `studio.echopaths.yourname`.
4. Connect the iPhone with a cable and tap **Trust** on the phone.
5. On the iPhone, go to **Settings → Privacy & Security → Developer Mode**, turn it on, and restart the phone.
6. In Xcode's top bar, pick the iPhone as the run destination and press **▶︎ Run**.
7. The first time, the iPhone blocks the app. Go to **Settings → General → VPN & Device Management**, tap your Apple ID, and choose **Trust**.

With a free Apple ID, the app stops opening after 7 days. Press Run again to renew it, and do this the day before the demo.

## Demo script

1. Open the app and walk around the room for 20–30 seconds so the mesh fills in.
2. Point at the door, tap **Mark**, then **Door**. Mark an object too.
3. **More → Save map**.
4. Have a blindfolded volunteer choose **Points → Door** and walk there using sound and taps only.
