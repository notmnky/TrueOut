# TrueOut

A free, open-source menu bar app for macOS 15+ that corrects your headphones' frequency response system-wide. It ships 10,186 correction profiles covering more than 6,000 headphone and IEM models, including 1,336 hand-tuned presets by oratory1990.

- **No driver, no kernel extension.** It uses Apple's Core Audio process-tap API. Quit the app and audio goes straight back to normal.
- **Follows your output.** Pick a profile once per device. TrueOut re-applies it whenever that device becomes the output, and does nothing on outputs without a profile.
- **Light.** The DSP core is about 150 lines of C that never blocks the audio thread: no allocation, and new settings are picked up with a non-blocking try-lock. The engine is fully torn down whenever there's nothing to correct, and the profile database is loaded only while you're browsing it.
- **Private.** TrueOut has no networking code, no analytics and no accounts. Audio is processed in memory and never recorded or sent anywhere. Profiles and fonts are bundled inside the app. The only link (OPRA's page in the profile picker) opens in your browser, and only when you click it.
- **Readable, open fonts.** The interface uses [Atkinson Hyperlegible Next](https://github.com/googlefonts/atkinson-hyperlegible-next) and [Atkinson Hyperlegible Mono](https://github.com/googlefonts/atkinson-hyperlegible-next-mono) by the Braille Institute, designed so similar characters such as `1 l I` and `0 O` are easy to tell apart. They ship inside the app under the SIL Open Font License, and nothing is installed system-wide.

## Install

You need macOS 15 or later on an Apple Silicon Mac (M1 or newer).

1. Download `TrueOut-<version>.zip` from [Releases](https://github.com/notmnky/TrueOut/releases/latest), unzip it, and move **TrueOut.app** to your **Applications** folder.
2. Open TrueOut. Because it's a free app that isn't notarised by Apple (that needs a paid developer account), macOS says it can't verify the app. Click **Done**.
3. Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to the TrueOut message. Confirm with your password. You only need to do this once.
4. Click the TrueOut icon in the menu bar, pick your headphones' profile, and allow **system audio recording** when asked.

If you prefer the Terminal, step 3 can be replaced with `xattr -dr com.apple.quarantine /Applications/TrueOut.app`. Each release lists the zip's SHA-256 checksum so you can check the download with `shasum -a 256 TrueOut-<version>.zip`. Or build it yourself from source, below.

## Build

You need macOS 15 or later on Apple Silicon, and the Xcode command-line tools (`xcode-select --install`). No Xcode project is required.

```bash
git clone https://github.com/notmnky/TrueOut.git
cd TrueOut
./build.sh            # → build/TrueOut.app
./build.sh run        # build and launch
./build.sh install    # build, copy to /Applications, launch (needed for "Launch at login")
```

On first use, macOS asks for permission to record system audio. TrueOut needs it to route audio through the filter, and keeps the engine off (audio plays normally) until you allow it. To change it later, open **System Settings → Privacy & Security → Screen & System Audio Recording → System Audio Recording Only**. The app has a shortcut to that pane.

The build is ad-hoc signed, so macOS may ask for the permission again after each rebuild.

To verify a build end to end, follow [`docs/VERIFY.md`](docs/VERIFY.md). `bash scripts/verify.sh log` streams the engine log.

## How it works

```
all apps' audio ─▶ global process tap (muted when tapped, excludes TrueOut)
                ─▶ private aggregate device  [tap + your current output, one clock]
                ─▶ IOProc → preamp → up to 16 biquads → soft clip → output
```

| File | Role |
|---|---|
| `Sources/DSP/TODSP.c`, `TODSP.h` | Real-time core: biquad cascade, crossfaded A/B bypass, soft clipper, any channel layout |
| `Sources/App/AudioEngine.swift` | Tap, aggregate device and render callback lifecycle |
| `Sources/App/CoreAudioHelpers.swift` | Device queries and change listeners |
| `Sources/App/AppState.swift` | Device→profile bindings, auto-switching and launch at login |
| `Sources/App/Permission.swift` | System audio recording permission and the engine log |
| `Sources/App/Profiles.swift` | Profile format, on-demand loading and search |
| `Sources/App/EQ.swift` | RBJ cookbook coefficients and the curve shown in the graph |
| `Sources/App/TrueOutApp.swift`, `Panels.swift`, `ResponseGraph.swift`, `Theme.swift` | Interface |
| `Resources/Fonts/` | Atkinson Hyperlegible Next and Mono (variable fonts) and their licence, `OFL.txt` |
| `scripts/build_profiles.py` | Rebuilds `Resources/profiles.json` from an AutoEq checkout |
| `scripts/import_opra.py` | Merges oratory1990's presets from OPRA into `Resources/profiles.json` |
| `scripts/verify.sh` | Helpers for `docs/VERIFY.md`: engine log, test tones, permission reset |

## Updating the profile database

```bash
git clone --depth 1 --filter=blob:none --sparse https://github.com/jaakkopasanen/AutoEq.git /tmp/AutoEq
git -C /tmp/AutoEq sparse-checkout set --no-cone '/results/**/*ParametricEQ.txt'
python3 scripts/build_profiles.py /tmp/AutoEq/results Resources/profiles.json
curl -sSL -o /tmp/opra.jsonl https://opra.roonlabs.net/database_v1.jsonl
python3 scripts/import_opra.py Resources/profiles.json /tmp/opra.jsonl
```

The first step rebuilds the AutoEq part. AutoEq's results were last updated upstream on 2025-07-20, so it adds nothing new today. The second step merges oratory1990's hand-tuned presets from [OPRA](https://github.com/opra-project/OPRA), which is updated monthly. OPRA's own AutoEQ presets are skipped because they duplicate the first step, and running the import again replaces the earlier OPRA entries.

## Known limits (v0.2.0)

- **A brief glitch when an app starts or stops playing.** While correction is on, Core Audio sometimes reports a short overload at the moment an app starts or stops playing, which can be heard as a tiny click at the start of a track. Steady playback is not affected. In testing it happened at 4 of 10 start/stop moments with TrueOut on and never with it off.
- **Headphones and IEMs only.** Speaker and monitor profiles (Spinorama data, non-commercial licence) and room measurement with a mic come next.
- **The tap is global.** An app that plays to a *different* device from the system output is also routed to the current output while correction is on.
- **Apps with their own audio handling** (DAWs, some VoIP tools) may not like being tapped. Turn TrueOut off while you use them.
- **AirPods and other DSP-heavy wireless headphones** are corrected only approximately, because their sound changes with mode (ANC, transparency, Adaptive EQ).

## Licence

- **Code:** MIT. See [`LICENSE`](LICENSE).
- **Fonts** (`Resources/Fonts/`): Atkinson Hyperlegible Next and Mono, SIL Open Font License 1.1. See [`Resources/Fonts/OFL.txt`](Resources/Fonts/OFL.txt).
- **Profile data** (`Resources/profiles.json`) has two parts:
  - Profiles built from [AutoEq](https://github.com/jaakkopasanen/AutoEq): MIT, licence bundled as [`Resources/AutoEq-LICENSE.txt`](Resources/AutoEq-LICENSE.txt).
  - Profiles whose id starts with `OPRA/` (shown as "via OPRA"), plus the OPRA logo: from [OPRA](https://github.com/opra-project/OPRA), CC BY-SA 4.0. See [`Resources/OPRA-LICENSE.txt`](Resources/OPRA-LICENSE.txt). Under the ShareAlike terms, these entries stay CC BY-SA 4.0 in any copy or adaptation.
- The underlying measurements remain the work of the reviewers credited below.

## Credits

Measurements and EQ fits come from [AutoEq](https://github.com/jaakkopasanen/AutoEq) by Jaakko Pasanen. The original measurements are by oratory1990, crinacle, Rtings, Innerfidelity, Super Review and other reviewers.

The presets marked "via OPRA" are by [oratory1990](https://www.reddit.com/r/oratory1990/), distributed through [OPRA](https://github.com/opra-project/OPRA) (Open Profiles for Revealing Audio), an open, community-maintained directory of headphone EQ started by Roon Labs.
