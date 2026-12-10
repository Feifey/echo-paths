# Echo Paths: prototype

A spatial audio and haptic wayfinding app for blind and low-vision visitors. It needs an iPhone with LiDAR (a Pro model).

## Accessibility

Built to work with VoiceOver, Voice Control, Dynamic Type, Increase Contrast, Reduce Motion, Mono Audio and other iOS accessibility settings, and to meet WCAG 2.2 AA. See [ACCESSIBILITY.md](ACCESSIBILITY.md) for the full checklist and what still needs testing on a device.

## Onboarding

On first launch, a 7-step setup reads itself aloud, or speaks through VoiceOver when it's on. Every step starts with "Step N of 7", so you always know where you are and how much is left. The first step says it takes about 2 minutes. **Hear again** repeats the current step, and **Skip setup** is always there.

1. Welcome
2. Hold it like a flashlight (chest height, pointing ahead)
3. Put on headphones. Directional sound needs headphones with separate left and right sound, like AirPods; spatial-audio headphones work best. The step shows live whether headphones are connected and plays a sound from the left, ahead and right.
4. Feel the taps: far, very close, facing your goal, arrived
5. Two modes: Explore and Go to
6. The main screen, described from top to bottom
7. Ready to start

The camera only turns on after **Start**. Replay setup any time with **How to use** at the top of the main screen. Setup also plays again automatically after an update that changes how the app works.

## Main screen

Black background behind the live camera, one large readout, and buttons placed by how often they're used. From top to bottom:

1. **Pause · Guide · Maps · Helper.** Small icon-only buttons (48 pt tall) for rare actions. VoiceOver and Voice Control still use their names, and with large text, touch and hold shows the name. Pause stops all sound, vibration and speech. Guide plays setup again. Maps is one tap to everything about maps (below). Helper is for a sighted helper.
2. **Readout.** Very large text, such as "Clear", "1.4 m" or "Arrived", with an arrow toward the path or place. Tap it to hear it again.
3. **Explore | Go to…** The two modes. The selected one is yellow with a checkmark.
4. **What's ahead?** The largest button (130 pt), along the bottom edge, where the thumb reaches it while holding the phone like a flashlight. Says at most two things: the object in the middle of the view and the nearest person, with rough distances ("Chair, 2 meters", "Person, within reach, 1 o'clock"). Sign text follows as a second sentence. Recognition runs in the background once a second, so the answer starts immediately.

Directions are clock positions, the convention taught in orientation and mobility training: 12 o'clock is straight ahead, 3 o'clock right, 6 o'clock behind, 9 o'clock left.

## Hands-free shortcuts

The phone is held like a flashlight, so Echo Paths offers two shortcuts that don't need the screen: **What's Ahead** and **Pause or Resume**.

- **Siri:** "What's ahead in Echo Paths", or "Pause Echo Paths".
- **Action button** (iPhone 15 Pro and later): Settings → Action Button → Shortcut → Echo Paths → What's Ahead.
- **Back Tap:** Settings → Accessibility → Touch → Back Tap → Double Tap → What's Ahead. If it isn't listed, add it first in the Shortcuts app (+ → Echo Paths → What's Ahead).

Each shortcut brings Echo Paths to the front, because the camera only works while it's open.

## Modes

| Mode | What it does |
|---|---|
| **Explore** | The default. The phone taps faster as an obstacle in your 60 cm walking corridor gets closer, from 1.5 m. **Path sound:** a steady soft tick every 0.8 s from the direction of the open path, also when it's straight ahead. When an obstacle is within 1.5 m, the path moves to the smallest open turn (at least 1.2 m free). The tick pauses while the phone points steeply down (sitting down, reaching). If you turn to face a wall or a dead end, the tick keeps coming from the last open path for 30 s, from behind you if that's where it is (the low double pulse), and the readout says "Open path behind you". When something is right in front of the phone (closer than about 35 cm, where LiDAR readings get unreliable), the taps are at their fastest and it says "Too close. Step back." instead of "Clear". At a dead end (nothing open in view), it says which way to turn, "Turn left" or "Turn right", and the tick comes from that side: the side with more room in view, or else the side of the last open path. **Blocked. Turn left.** is spoken once, only within 0.5 m with no open path, and not while you're standing still or pointing the phone down. |
| **Go to** | Pick a saved place. It says the distance and clock direction, then a sound comes from the place, including from behind you (a low, muffled double pulse, and "Door is behind you. Turn around." is said once). A quick double tap means you're facing it. The distance is spoken every 8 s, obstacles within 0.9 m still tap, and at 0.8 m it says "Arrived at Door" and switches back to Explore. To stop earlier, choose Explore, or Go to… → Stop. |
| **QR codes** | Works in any mode, for museum and exhibition labels. When the camera first sees a QR code, a chime comes from its direction and it says the artwork's name: "QR code: Water Lilies, 3 meters, 2 o'clock. To go to it, choose Go to." The name is the first phrase of a text code ("Untitled (Echo), 2026. A large…" → "Untitled (Echo)"), the title of a linked web page (fetched once, from the code's own address), or a sound file's name. Two codes with the same name become "Water Lilies" and "Water Lilies 2". Each code is remembered where it is in the room, saved with the map, and listed under **Go to… → QR codes found**. Go to guides you there and, within 1 m, reads it (reading stops with **Stop reading**, **Done**, a VoiceOver two-finger double-tap, or by walking 1 m away, which also turns walking feedback back on; pointing the phone away doesn't stop it, since the phone sways while you listen): text is read aloud, a link to a sound file (.mp3, .m4a) plays in the app, and a web page gets an **Open page** button (an in-app browser VoiceOver can read). **What's ahead?** reads a code within 1.2 m right away. A code is found from about 10 times its width, so a 15 cm code from about 1.5 m. |

The sounds are short clicks with overtones, which ears can place much better than pure tones, and small angles are exaggerated so "slightly left" is easy to hear. Without headphones (or with Mono Audio on), Echo Paths says the direction out loud instead, such as "slightly left", and announces when headphones connect or disconnect.

## Helper screen

For a sighted helper setting up places before the walk. A short guide opens the first time (and from the **?** button). It shows the camera with a crosshair and says what it's aimed at.

- **Mark what I'm aiming at** or **Mark where I'm standing**, then pick a name (Door, Exit, Seat…) or type one. "Where I'm standing" saves the spot under your feet; there's no need to point the phone down.
- **More tools:** Save map… (you name it, such as "Studio"; the same name replaces that map), Maps and 3D scan…, Show scan mesh, Replay setup guide.

## Maps screen

**Maps** on the main screen opens it directly:

- **In use:** the open map's name and when it was last saved, **Save map…** / **Save as…**, **View 3D scan**, and **Save automatically**.
- **Saved maps:** tap a name to open it; the cube button views its 3D scan; swipe or long-press to delete.
- **3D scan:** the LiDAR surfaces, colored by type (walls gray, floor blue, furniture orange, doors yellow), with places as yellow balls and QR codes as white tiles, each with its name. The ceiling is hidden so you can look into the room from above. Drag to turn, pinch to zoom. It also says how many square meters of floor were scanned. Gaps show spots the scan missed; walk there to fill them in. ARKit's map file only keeps the points it needs to recognize the room, so the surfaces are saved next to it in their own file. Maps saved before this version show those points only.

**Learning a space:** the map saves itself every 30 seconds while the space is well scanned, and when the app goes to the background (turn off under Maps → Save automatically). It saves into the open map, so each visit adds new areas, places and QR codes; with no map open, it saves as a new map named after the time, like "Walk Dec 10 3.42 PM", so an earlier map is never overwritten (rename it under Maps). Next time the app opens, it opens the last map and looks for it. Obstacle taps work while it looks; Go to waits. After 30 seconds it reminds you to go to where the map was scanned; if the map isn't found within 90 seconds, it learns the current space as a new map. Places can only be saved or moved while tracking is steady.

Maps are stored only on the phone, in the app's private storage, one file per map. After loading a map, stand where it was scanned and look around slowly; the app says "Found Studio. Your places are back."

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

1. Open **Helper** and walk around the room for 20 to 30 seconds so the scan fills in.
2. Aim at the door, tap **Mark what I'm aiming at**, then **Door**. Mark another object too.
3. **Maps → Save map…**, name it (for example "Classroom"). Check **View 3D scan** to see that the whole room was picked up. On demo day, **Maps → Classroom**.
4. A blindfolded volunteer wearing AirPods walks in **Explore** to feel obstacle taps, then chooses **Go to… → Door** and walks there by sound and taps alone.
5. **Museum label:** print a code from `design/qr-demo/` (at least 15 cm wide) and tape it on a wall next to a "painting". Walk past it in Explore: a chime and "QR code, 2 meters, 1 o'clock". Choose **Go to… → QR codes found**, follow the sound, and hear the artwork's description on arrival.

### Adding to a map and renaming it

- Places a helper saves while a map is open are added to that map right away ("Saved Door, added to Studio"). Its old places stay.
- **Maps → Save to (map name)** updates the open map. Saving is blocked while the phone is still finding the map, so its places can't be lost.
- Typing the name of a map that isn't open offers **Open (map) to add to it**; **Replace** asks first.
- Rename a saved map by swiping right on it, or with the context menu or the VoiceOver Rename action. Its places, QR codes and 3D scan stay.
- In **Go to…**, swipe right on a place (or use the context menu or VoiceOver action) to **Rename** it.
- **Helper → More tools → Edit places…** lists saved places. Tap one to **Rename**, **Move** or **Delete** it (also by swipe or VoiceOver actions). Move closes the list; on the Helper screen, aim the cross at the new spot and choose **Move to the cross**, or **Move to where I'm standing**. Changes are saved into the open map.
- The 3D scan of a map grows with every visit: when saving, the scan from earlier visits is merged with this visit's (areas scanned again are replaced by the newer scan, 20 cm cells). **View 3D scan** shows the whole map, not only what was scanned since opening it. While the map is still being found, it shows the saved scan.
- On the Helper screen, the scan mesh is shown by default, and **tapping a yellow ball** picks that place: **Move**, **Rename** or **Delete**. (VoiceOver users can do the same from Edit places.)
