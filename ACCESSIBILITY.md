# Echo Paths: accessibility notes

**Status:** designed and coded to the items below, **but not yet tested on a device**. Before calling it conformant, run the checks at the end of this document.

WCAG is written for web content. For a native app, this document follows WCAG 2.2 Level AA as applied to software in the W3C's *WCAG2ICT* guidance.

## Apple accessibility features

| Feature (iOS Settings › Accessibility) | How Echo Paths supports it |
|---|---|
| **VoiceOver** | Every control has a label, a hint and the right traits (button, selected, header). The decorative icons and the camera view are hidden from VoiceOver. Spoken guidance goes through VoiceOver announcements, so there aren't two voices at once, and urgent messages interrupt. In onboarding, VoiceOver focus moves to each new step's title. |
| **VoiceOver Magic Tap** | A two-finger double-tap anywhere on the main screen runs **What's ahead?** |
| **VoiceOver actions rotor** | Saved points have a **Delete** action, so no swipe is needed. |
| **Siri, Back Tap, Action button** | **What's Ahead** and **Pause or Resume** are App Shortcuts, so they work by voice, by tapping the back of the phone, or with the Action button, without finding a button on screen. |
| **Voice Control** | Each button's spoken name matches its visible label ("Explore", "Go to", "Pause", "Helper", "What's ahead"), and some have extra names ("Places", "Describe", "Resume"). |
| **Larger Text (Dynamic Type)** | All text uses system text styles and grows up to the largest accessibility size. Nothing shrinks or truncates. At accessibility sizes, the main buttons stack in one scrolling column with the icon beside the label. Onboarding scrolls. |
| **Bold Text** | Handled automatically by the system text styles. |
| **Increase Contrast** | The camera picture is hidden behind solid black, cards become fully opaque, and borders become solid white. |
| **Reduce Transparency** | The camera picture is hidden and cards become fully opaque. |
| **Reduce Motion** | The moving scan-mesh overlay is off by default. No other custom animations are used. |
| **Differentiate Without Color** | The selected mode shows a checkmark and a thicker border, not just yellow. |
| **Button Shapes** | Every button has a visible filled or outlined shape. |
| **Mono Audio / no headphones** | Left and right sound can't be heard with Mono Audio or through the phone speaker. Echo Paths checks the audio route live and says the direction out loud in either case. Setup step 3 explains that directional sound needs left-and-right headphones and shows whether they're connected. |
| **Full Keyboard Access / Switch Control** | Only standard SwiftUI buttons, menus, lists and text fields are used, so they're all reachable without touch. |
| **Spoken Content / Speak Screen** | Works on all text. |
| **Hearing (Deaf or hard of hearing)** | Each sound cue has a visual equivalent in the yellow readout ("Door · 3.2 m · slightly left") and a haptic equivalent. |

## WCAG 2.2 AA checklist

| Criterion | How it's met |
|---|---|
| 1.1.1 Non-text content | Icons are hidden as decoration; each button has a text label. The camera view is hidden, and what it shows is given as text and speech. |
| 1.3.1 Info and relationships | Titles are marked as headers. Forms have section headings. The list of points is a real list. |
| 1.3.3 Sensory characteristics | Instructions name each button and number the main screen from top to bottom, never only a location or color. Every setup step is announced as "Step N of 7". |
| 1.3.4 Orientation | Portrait and landscape both work. |
| 1.4.1 Use of color | The selected state uses a checkmark and border, and the selected trait for VoiceOver. |
| 1.4.3 Contrast (minimum) | Text sits on cards that are 80% black over the camera, so even over a white wall white text is about 10:1 and yellow about 9:1. Black on yellow and on white buttons is about 14:1 and 21:1. |
| 1.4.4 Resize text | Dynamic Type works up to the largest size, with no text shrinking. |
| 1.4.10 Reflow | Content scrolls instead of being cut off at large text sizes and in landscape. |
| 1.4.11 Non-text contrast | Button borders are at least 70% white on dark, or solid white with Increase Contrast. |
| 2.1.1 Keyboard | All functions work with Full Keyboard Access and Switch Control. |
| 2.2.1 Timing adjustable | There are no time limits. |
| 2.2.2 Pause, stop, hide | The **Pause** button on the main screen stops all automatic sound, vibration and speech. |
| 2.4.2 Page titled | Each sheet has a navigation title. |
| 2.4.3 Focus order | The readout comes first, then What's ahead?, the modes, then Pause and Helper, matching the visual order. |
| 2.4.6 Headings and labels | Labels describe what each control does. |
| 2.5.1 Pointer gestures | Swipe-to-delete has alternatives: the Edit button, a long-press menu and the VoiceOver Delete action. |
| 2.5.3 Label in name | The accessible names start with the visible text. |
| 2.5.4 Motion actuation | Turning your body to steer is **essential** to wayfinding, which is an allowed exception. Nothing else depends on motion. |
| 2.5.8 Target size (minimum) | What's ahead? is 130 pt tall, the mode buttons 80 pt, and Pause, Guide and Helper 48 pt and other controls at least 44 pt, above both Apple's 44 pt and WCAG's 24 px. |
| 3.2.6 Consistent help | **How to use** is always at the top of the main screen, and the Helper screen has its own **?** guide in the same place. |
| 3.3.2 Labels or instructions | The text field has a visible section label ("Or type a name"), not just a placeholder. |
| 4.1.2 Name, role, value | Built from native controls, with traits for the selected state. |
| 4.1.3 Status messages | Status changes (saved, arrived, paused, headphones connected or disconnected, map loaded) are announced without moving focus. |

## Still to check on a device

1. **Xcode Accessibility Inspector › Audit** on each screen, including the onboarding steps, which also run in the simulator.
2. **VoiceOver walkthrough:** first launch → setup → mark a place in Helper → Go to it, without looking at the screen.
3. **Largest text size** (Settings › Accessibility › Display & Text Size › Larger Text, at maximum): check that nothing is cut off.
4. **Increase Contrast, Reduce Transparency, Reduce Motion, Mono Audio:** turn each on and recheck.
5. **Contrast over bright scenes:** point the camera at a white wall and check the readout with a contrast checker.
6. **Test with low-vision users,** ideally through a local organization, since a checklist doesn't replace that.

## App Store Accessibility Nutrition Labels (if the app is ever published)

Likely supported: VoiceOver, Voice Control, Larger Text, Dark Interface, Differentiate Without Color Alone, Sufficient Contrast, Reduced Motion. Claim them only after the device checks above pass.
