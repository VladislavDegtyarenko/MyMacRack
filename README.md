![MyMacRack in black and light themes with a sample three-effect chain](docs/MyMacRack.png)

# MyMacRack

*Your Mac. Your plugins. Your sound.*

MyMacRack applies audio effects to your Mac’s stereo output. Open the slider icon in the menu bar to run music, calls and browser audio through the same chain of Audio Unit (AU), VST3 and CLAP plug-ins.

Use one chain everywhere or keep different settings for speakers and headphones. The plug-ins in the screenshot are examples and are sold or distributed separately.

## Project layout

| Path | Purpose |
| --- | --- |
| `Sources/` | Menu bar panel, device selection, presets and session storage |
| `Sources/Audio/` | System capture, playback, volume and meters |
| `Helper/` | Separate process that runs the effects and their editors |
| `Vendor/` | CLAP and VST3 headers and licenses |
| `Tests/` | Audio, state, recovery and plug-in checks |

## Build and launch

Use an Apple Silicon Mac with macOS 14.2 or later and current Xcode Command Line Tools. The first build downloads Sparkle 2.11.0 and verifies its SHA-256 checksum. No audio driver is required.

Quit the previous build before upgrading so it can save the latest plug-in settings. From the repository root, run the following commands.

```sh
./build.sh
./test.sh
open build/MyMacRack.app
```

Local builds use an ad hoc signature and are not notarized by Apple. The first launch imports your previous session if the new workspace does not exist. The original file stays in place.

## Updates

Install the first Sparkle-enabled release manually from [GitHub Releases](https://github.com/VladislavDegtyarenko/MyMacRack/releases). In that build, open **Settings → Updates** to check immediately or enable daily checks. Checks are off by default. You choose when to install. If audio processing is active, confirm the restart. MyMacRack cancels the restart if it cannot save the session.

Local builds only show these controls when both `SPARKLE_PUBLIC_KEY` and `SPARKLE_FEED_URL` are supplied to `./build.sh`. Use a signed feed accessible without GitHub credentials. Never embed a private key or an access token in the app.

## Set up your first chain

1. Click the slider icon in the menu bar. Choose the system default or a specific output. Selecting a device also changes the macOS output.
2. Click the power button next to **MyMacRack** and allow system audio recording when macOS asks. Start at a low volume. Check that the meters respond to playback.
3. Choose **Global** to share a chain across outputs or **Device** for the selected output only.
4. Click the empty chain or **Add Effect**. Search and filter installed plug-ins by format. Use the grouping menu to browse by vendor or effect type, or choose **No Grouping** for a flat list. Click the star next to a plug-in to mark or unmark it, and switch between **All Effects** and **Favorites** as needed. MyMacRack remembers your grouping and favorites. Use **Rescan** if you just installed a plug-in.
5. Drag effects into order using the handle on the left. Click the plug-in icon or name to open its editor. Closing the window releases the editor while audio processing continues. Reopening it keeps the current settings and restores the window position. **Shift-click** the same area or click the row’s power button to bypass or re-enable the effect. Bypass fades to the original signal at the same delay, saves the effect’s settings, closes its editor and unloads the instance.
6. Drag the **Dry/Wet** knob or its percentage up for more processed signal or down for more original signal. Hold **Command (⌘)** while dragging for four times finer control. You can press or release Command at any point in the drag.
7. Save a named preset to reuse a copy of the chain. Loading the preset and editing the copy leaves the saved preset intact.

If you deny system audio access, click **Open System Settings** in the panel. In **Privacy & Security → Screen & System Audio Recording**, enable MyMacRack under **System Audio Recording Only**. Screen recording access is unnecessary. Return to the app and click **Try Again** or the power button. If macOS asks you to reopen MyMacRack, do so before enabling processing.

If a fixed output disconnects, playback stays muted until it returns or you select another output. For devices without hardware volume control, software attenuation works while processing is active. Volume keys on those devices require Accessibility permission. **Lower the hardware level before stopping processing**, since direct playback removes software attenuation.

At startup, after wake and when the output changes, MyMacRack waits for another Mac app to start playback on any output before it starts playback. On the first playback after sleep, MyMacRack creates a new system audio capture. The wait also applies to the built-in speakers, so waking the Mac alone should leave AirPods with your phone. If you fixed the output to Bluetooth headphones, automatic restoration waits for Mac audio activity. You can still select the headphones manually at any time.

After two seconds of input below −60 dBFS, MyMacRack pauses playback and capture once other apps stop playback on all outputs. Noise from effects does not keep the output open.

Use the power button next to **Presets** to bypass the active chain while keeping system audio capture and volume controls active. The effect rows dim together. By default, MyMacRack fades to the dry signal and keeps the total plug-in delay. Once the fade finishes, MyMacRack saves and unloads the effects. Enabling the chain restores their settings, including Dry/Wet and individual bypass.

The power button next to **MyMacRack** stops capture, returns to direct macOS playback and stops the chain worker. To open an editor, enable audio, the chain and the effect.

If a plug-in cannot save its settings, MyMacRack stops sending it audio and keeps the instance in memory to protect its settings.

In **Settings → Plugin management → Global Bypass**, choose **Bypass without plug-in delay** to remove the plug-in delay while bypassed. With this mode selected, turning Global Bypass on or off can cause a click or a brief jump in playback when the chain has delay.

Open **…** next to **Presets** to copy or paste a chain. Pasting into an empty chain inserts the copy immediately. For a nonempty chain, choose **Replace** or **Append**.

## Icon appearance

Right-click the menu bar icon and choose **About MyMacRack** to see the version and build number. Builds from Git also show the commit ID. You can also open **About MyMacRack** in **Settings**.

The menu bar uses a monochrome slider symbol. The panel icon follows the panel theme. On macOS 26, Finder uses the system icon style. Select **Automatic** for icons in System Settings if you want them to follow the system appearance. Older systems use the light Finder icon.

## How audio and settings work

Core Audio taps capture system output. MyMacRack sends audio blocks through shared memory to MyMacRackChain, which processes effects in order. The app measures peak and root mean square (RMS) levels before output volume. Click either meter to reset both channels.

The output spectrum shows the frequencies present in the stereo signal after effects, before output volume. It updates while the panel is open and audio processing is on. In **Settings → Analyzers**, **Refresh rate** sets the speed of both displays (5, 10, 20, 30, 60 or 120 FPS). **FFT size** applies only to the spectrum (1024, 2048, 4096 or 8192 samples). The defaults are 20 FPS and 8192 samples. Larger windows resolve nearby frequencies more precisely. The audio buffer and display refresh rate limit how often the graph can show new data.

Enable **Spectrum Trail** in **Settings → Analyzers** or right-click the spectrum to see six translucent traces behind the live spectrum. Each shows an earlier reading, about 190 ms apart. Older traces appear lower and fainter. It is off by default. The frequency labels run from 20 Hz to 20 kHz.

Choose **Compact**, **Normal**, **Large** or **Extra Large** for each analyzer in **Settings → Analyzers** or its right-click menu. Drag the bottom edge of either analyzer for a custom height. The guide shows the height in points until you release the mouse. Double-click the edge to restore **Normal**. The app remembers both heights separately.

Use **Show dB Meter** and **Show Output Spectrum** to control the displays independently. **Show on top** selects which display appears first. It is available only when both displays are visible. Right-click either display for its settings and the shared refresh rate. Use Settings to enter custom RMS and hold times. Hiding either display stops its measurements and frees its space in the panel. Turn off **Settings → Appearance → Always Keep Analyzers Dark** to match the panel theme.

If an effect fails to load, **Mute & Ask** keeps playback silent until you choose an action. **Auto Bypass** skips the failed effect. The app tries one automatic restart if the helper crashes.

MyMacRack saves chains, plug-in state, presets and settings to `~/Library/Application Support/MyMacRack/Workspace-v1.plist`. Quit the app before copying or restoring this file. Keep the same plug-ins installed to reopen their settings.

## Develop and test

Start with [GitHub Issues](https://github.com/VladislavDegtyarenko/MyMacRack/issues). Run `./test.sh` after changes. For plug-in or session changes, build the app and run the relevant checks in a logged-in macOS session with Pro-Q 4 AU, Pro-C 3 CLAP and ValhallaSupermassive VST3 installed.

```sh
bash Tests/plugins.sh
bash Tests/parameters.sh
bash Tests/daily.sh
```

The vector masters are in `Assets/`. The app bundles the compiled icons in `Resources/` so local builds work without full Xcode. After editing the artwork, run **Check adaptive icon** in GitHub Actions or use Xcode 26 to regenerate both resources from the repository root.

```sh
mkdir -p build
swift Tools/RenderIcons.swift
bash Tools/CompileIcon.sh
cp build/catalog/{AppIcon.icns,Assets.car} Resources/
```

See the [changelog](CHANGELOG.md) for version history and manual release instructions.
