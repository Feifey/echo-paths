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

The camera only turns on after **Start**. To replay setup: **Helper → More tools → Replay setup guide**.

## Main screen

The screen is built for low vision: the live camera behind dark, see-through cards so the text stays readable (with Increase Contrast or Reduce Transparency on, the background turns solid black), one large readout, and five big buttons. From top to bottom:

1. **Readout.** Very large text, such as "Clear", "2.1 m" or "Arrived", with an arrow pointing the way. Tap it to hear it again.
2. **What's ahead?** Says what is in front of you (door, wall, seat, table, window) and how far it is. A two-finger double-tap does the same with VoiceOver on.
3. **Explore | Go to…** The two modes. The selected one is yellow with a checkmark.
4. **Pause | Helper.** Pause stops all sound, vibration and speech. Helper opens the screen for a sighted helper.

## Modes

| Mode | What it does |
|---|---|
| **Explore** | The default. The phone taps faster as something ahead gets closer, from 3 m in. Under 1.5 m, if a side is open, it plays a ping from the way around and the arrow points there. If every side is blocked, it says "Blocked. Turn slowly to find a way." |
| **Go to** | Pick a saved place. A sound comes from its direction and a soft tap means you're facing it. The distance is spoken every 8 s, obstacles still tap, and it says "Arrived" and switches back to Explore. |

Without headphones (or with Mono Audio on), Echo Paths says the direction out loud instead, such as "slightly left", and announces when headphones connect or disconnect.

## Helper screen

For a sighted helper setting up places before the walk. It shows the camera with a crosshair and says what it's aimed at.

- **Mark what I'm aiming at** or **Mark where I'm standing**, then pick a name (Door, Exit, Seat…) or type one.
- **More tools:** Save map (keeps places after the app closes), Load saved map, Show scan mesh, Replay setup guide.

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
3. **More tools → Save map**, then **Done**.
4. A blindfolded volunteer wearing AirPods walks in **Explore** to feel obstacle taps, then chooses **Go to… → Door** and walks there by sound and taps alone.
