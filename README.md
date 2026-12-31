# CmdGlide

Hold **Command** and conduct your Mac from the trackpad, or write a letter to open an app. Tailcoat not included.

**[Download the latest DMG](https://github.com/AchilleDellis99/CmdGlide/releases/latest)** (macOS 14 or later, Apple Silicon and Intel)

![Map of the trackpad zones in CmdGlide's settings](docs/trackpad.png)

## Gestures

Hold Command, then:

| Where | Gesture | Default action |
|---|---|---|
| Right edge | slide up / down | Volume |
| Left edge | slide up / down | Brightness of the built-in display |
| Top edge | slide, tap or click right / left | Skip forward / back in a video |
| Top edge | tap or click in the middle | Play / pause |
| Bottom edge | slide, tap or click right / left | Full screenshot / Mission Control |
| Bottom edge | tap or click in the middle | Screenshot of an area |
| Center | draw a circle | Copy an area of the screen to the clipboard |
| Center | draw a square | Show the desktop |
| Center | draw a Z | Lock the screen |
| Anywhere | tap with 3 / 4 fingers side by side | Mute / screenshot tools (a 2-finger tap is off by default) |
| Anywhere | turn two fingers like a knob | Scrub through a video |
| Anywhere, with Command **and Option** | write a letter | Open the app with that initial |

You can change every action in the settings. You can also draw your own shapes and link them to an app,
a URL, a shortcut from the Shortcuts app or a key combination.

### Shapes

Your squares can look like potatoes. If CmdGlide still gets one wrong, open **Forme** (Shapes) in the settings,
draw it again and pick the right shape from **Era…** (It was…). It learns how you draw.

While the settings window is in front, shapes are only a test and their action does not run. Close it to use them.

### Write a letter, open an app

![Letters assigned to apps in CmdGlide's settings](docs/letters.png)

Hold **Command and Option** and write a capital letter anywhere on the trackpad, in as many strokes as you need.
Your most used app with that initial is highlighted: let go of the keys to open it.

- **Tap** to move to the next app.
- **Pause briefly, then write another letter** to narrow it down: S, then P, for Spotify.
- **If a letter could be two different ones, nothing opens** until you choose.

You can also assign a letter yourself in the **Lettere** (Letters) tab, to an app, a URL, a shortcut or any action.
Your choice always comes first.

If it misreads your handwriting, teach it in the same tab. Everything stays on your Mac.

### More fingers

![The knob and finger taps in CmdGlide's settings](docs/fingers.png)

- **Knob:** put two fingers down, a little apart, and move **both** of them as if turning a dial. It scrubs through a
  video, or controls zoom, volume or brightness.
- **Finger taps:** tap with your fingers side by side and lift them right away.

Both are in the **Più dita** (More fingers) tab.

The app's interface is currently in Italian.

## Install

1. Download the DMG from the [latest release](https://github.com/AchilleDellis99/CmdGlide/releases/latest),
   open it and drag CmdGlide to Applications.
2. Open CmdGlide. macOS will block it the first time: see below.
3. Click **Concedi…** (Grant) and turn on CmdGlide under
   **System Settings > Privacy & Security > Accessibility**. The app needs this to detect the Command key
   and to hold the cursor still during a gesture.

### macOS says it can't open the app

CmdGlide is not notarized by Apple, so macOS blocks it on first launch. To open it anyway:

1. Try to open CmdGlide once, then close the warning.
2. Go to **System Settings > Privacy & Security** and scroll down to the message about CmdGlide.
3. Click **Open Anyway** and confirm.

You only need to do this once per version. If you would rather not, you can build the app from source.

### Updating

1. Quit CmdGlide, then drag the new version to Applications and replace the old one.
2. Open it with **Open Anyway**, as above.
3. macOS may treat the new version as a different app, and gestures stop working. In
   **Privacy & Security > Accessibility**, remove CmdGlide with the minus button, then add it again.

Your settings and shapes are kept. See the [release notes](https://github.com/AchilleDellis99/CmdGlide/releases) for what changed.

## Good to know

- Skipping in a video presses the left and right arrow keys, so the video must be in the active window.
- Command-clicks on the top and bottom edges run that zone's action. To Command-click a link, use the rest of
  the trackpad, or set that zone to **Nessuna azione** (No action).
- Pressing another key or adding a second finger halfway through cancels the gesture, so Command-C and friends work as usual.
- Two-finger scrolling with Command held still reaches the app you are using.
- Finger taps are ignored if one finger is at the very bottom of the trackpad, where your thumb rests.
- While you hold Command and Option and write, the cursor stays still. Shortcuts such as Command-Option-Esc still work.
- Apps are sorted by how often you open them, using the count macOS already keeps for Spotlight.
- Screenshots use the standard macOS shortcuts.
- Finger positions and brightness come from private Apple frameworks (`MultitouchSupport`, `DisplayServices`), and so does locking the screen (`login`).
  A macOS update could break them, and the app can't be on the Mac App Store.
- CmdGlide makes no network connections and does not record what you type.

## Build from source

Requires Xcode 26 or later.

```bash
./scripts/build-app.sh   # dist/CmdGlide.app
./scripts/make-dmg.sh    # dist/CmdGlide-<version>.dmg
swift test
```

To keep the Accessibility permission across builds, sign with your own certificate:

```bash
CODESIGN_IDENTITY="Apple Development: ..." ./scripts/build-app.sh
```

`CmdGlideCore` holds the gesture logic and shape recognition, with no system dependencies.
`CmdGlide` holds trackpad input, actions and the interface.
