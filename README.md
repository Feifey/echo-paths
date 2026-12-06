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

The screen is built for low vision: the live camera behind dark, see-through cards so the text stays readable (with Increase Contrast or Reduce Transparency on, the background turns solid black), one large readout, and five big buttons. From top to bottom:

1. **How to use.** Plays the setup guide again.
2. **Readout.** Very large text, such as "Clear", "2.1 m" or "Arrived", with an arrow pointing the way. Tap it to hear it again.
3. **What's ahead?** Says at most two things, shortest first: the object in the middle of the view (curtain, chair, door, stairs…), the nearest person, or sign text, with rough distances ("Chair, 2 meters", "Person, within reach, slightly left"). It uses Apple's on-device Vision models with LiDAR for distance; nothing leaves the phone. When unsure it says "maybe". A two-finger double-tap does the same with VoiceOver on.
4. **Explore | Go to…** The two modes. The selected one is yellow with a checkmark.
5. **Pause | Helper.** Pause stops all sound, vibration and speech. Helper opens the screen for a sighted helper.

## Hands-free shortcuts

The phone is held like a flashlight, so Echo Paths offers two shortcuts that don't need the screen: **What's Ahead** and **Pause or Resume**.

- **Siri:** "What's ahead in Echo Paths", or "Pause Echo Paths".
- **Action button** (iPhone 15 Pro and later): Settings → Action Button → Shortcut → Echo Paths → What's Ahead.
- **Back Tap:** Settings → Accessibility → Touch → Back Tap → Double Tap → What's Ahead. If it isn't listed, add it first in the Shortcuts app (+ → Echo Paths → What's Ahead).

Each shortcut brings Echo Paths to the front, because the camera only works while it's open.

## Modes

| Mode | What it does |
|---|---|
| **Explore** | The default. The phone taps faster as something in your 60 cm walking corridor gets closer, from 2 m in. **Path sound:** when something is within 1.5 m and the open path bends, a soft tick comes from the path's direction (the smallest turn whose own walking corridor has at least 1.2 m free). Turn toward it; one centered tick means you've lined up, and silence means straight ahead is open. Ticks only play while you're walking or turning. **Blocked** is spoken once, only within 0.5 m with nowhere open, and not while you're standing still or pointing the phone down (sitting down, reaching for a chair). The floor is found with ARKit, so it isn't mistaken for an obstacle. |
| **Go to** | Pick a saved place. A sound comes from its direction and a soft tap means you're facing it. The distance is spoken every 8 s, obstacles still tap, and it says "Arrived" and switches back to Explore. |

The sounds are short clicks with overtones, which ears can place much better than pure tones, and small angles are exaggerated so "slightly left" is easy to hear. Without headphones (or with Mono Audio on), Echo Paths says the direction out loud instead, such as "slightly left", and announces when headphones connect or disconnect.

## Helper screen

For a sighted helper setting up places before the walk. A short guide opens the first time (and from the **?** button). It shows the camera with a crosshair and says what it's aimed at.

- **Mark what I'm aiming at** or **Mark where I'm standing**, then pick a name (Door, Exit, Seat…) or type one. "Where I'm standing" saves the spot under your feet; there's no need to point the phone down.
- **More tools:** Save map… (you name it, such as "Studio"; the same name replaces that map), Saved maps… (pick one to load, swipe or long-press to delete), Show scan mesh, Replay setup guide.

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
3. **More tools → Save map…**, name it (for example "Classroom"), then **Done**. On demo day, **More tools → Saved maps… → Classroom**.
4. A blindfolded volunteer wearing AirPods walks in **Explore** to feel obstacle taps, then chooses **Go to… → Door** and walks there by sound and taps alone.
